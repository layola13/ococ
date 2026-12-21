(* mcp_remote differential oracle: drives the real
   lib/mcp_remote.ml + real lib/json.ml + real lib/stream.ml
   over verbatim stub faces (mcp/credential/auth_login/
   provider_bedrock/message) and the scripted http_engine
   stub. The SLA harness mirrors every scenario into MrHost.
   Output is deterministic: no pids, wall clock, deadlines or
   urandom bytes are printed (random state/verifier are
   shape-checked only). AD12: pure + oauth + http + connect
   legacy/modern/failures + streams sections (1029 lines);
   thread-backed paths are synchronized by waiting for their
   log lines so the drained order matches the SLA tick model. *)

let esc = Http_engine.esc

let log line =
  Http_engine.log_lines := line :: !Http_engine.log_lines

let drain () =
  List.iter (fun line -> print_endline ("log " ^ line))
    (Http_engine.drain_log ())

let show label value = Printf.printf "%s=[%s]\n" label (esc value)
let show_bool label value =
  Printf.printf "%s=%s\n" label (if value then "true" else "false")
let show_int label value = Printf.printf "%s=%d\n" label value
let show_opt label = function
  | Some value -> show label value
  | None -> Printf.printf "%s=none\n" label
let show_list label values =
  Printf.printf "%s=[%s]\n" label
    (esc (String.concat ";" values))
let show_pairs label pairs =
  Printf.printf "%s=[%s]\n" label
    (esc
       (String.concat ";"
          (List.map (fun (k, v) -> k ^ "=" ^ v) pairs)))
let show_json label value = show label (Json.to_string value)

let parse text =
  match Json.parse text with
  | Ok value -> value
  | Error message -> failwith ("oracle json parse: " ^ Json.error_to_string message)

let show_error label (error : Mcp_remote.error) =
  let kind =
    match error with
    | Mcp_remote.Needs_auth _ -> "needs_auth"
    | Mcp_remote.Session_expired _ -> "session_expired"
    | Mcp_remote.Request_interrupted _ -> "request_interrupted"
    | Mcp_remote.Reply_lost _ -> "reply_lost"
    | Mcp_remote.Http _ -> "http"
    | Mcp_remote.Rpc _ -> "rpc"
    | Mcp_remote.Rpc_code _ -> "rpc_code"
    | Mcp_remote.Transport _ -> "transport"
  in
  Printf.printf "%s.kind=%s\n" label kind;
  show (label ^ ".text") (Mcp_remote.error_to_string error);
  (match error with
   | Mcp_remote.Needs_auth { server; message; challenge } ->
       show (label ^ ".server") server;
       show (label ^ ".message") message;
       show_opt (label ^ ".challenge_url")
         challenge.Mcp_remote.resource_metadata_url;
       show_opt (label ^ ".challenge_scope")
         challenge.Mcp_remote.scope
   | Mcp_remote.Session_expired { server }
   | Mcp_remote.Request_interrupted { server }
   | Mcp_remote.Reply_lost { server } ->
       show (label ^ ".server") server
   | Mcp_remote.Http { status; message } ->
       show_int (label ^ ".status") status;
       show (label ^ ".message") message
   | Mcp_remote.Rpc message -> show (label ^ ".message") message
   | Mcp_remote.Rpc_code { code; message } ->
       show_int (label ^ ".code") code;
       show (label ^ ".message") message
   | Mcp_remote.Transport message ->
       show (label ^ ".message") message);
  (match Mcp_remote.status_of_error error with
   | Mcp.Needs_auth message -> show (label ^ ".status") ("needs_auth:" ^ message)
   | Mcp.Failed message -> show (label ^ ".status") ("failed:" ^ message)
   | _ -> show (label ^ ".status") "other")

let show_challenge label (challenge : Mcp_remote.challenge) =
  show_opt (label ^ ".url") challenge.Mcp_remote.resource_metadata_url;
  show_opt (label ^ ".scope") challenge.Mcp_remote.scope

let section_pure () =
  print_endline "== pure ==";
  show_error "err_needs"
    (Mcp_remote.Needs_auth
       { server = "srv"; message = "login please";
         challenge =
           { Mcp_remote.resource_metadata_url = Some "https://x/prm";
             scope = Some "read write" } });
  show_error "err_expired" (Mcp_remote.Session_expired { server = "srv" });
  show_error "err_interrupted"
    (Mcp_remote.Request_interrupted { server = "srv" });
  show_error "err_reply_lost" (Mcp_remote.Reply_lost { server = "srv" });
  show_error "err_http" (Mcp_remote.Http { status = 503; message = "down" });
  show_error "err_rpc" (Mcp_remote.Rpc "boom");
  show_error "err_rpc_code"
    (Mcp_remote.Rpc_code { code = -32020; message = "mismatch" });
  show_error "err_transport" (Mcp_remote.Transport "refused");
  show "requires_auth"
    (Mcp_remote.requires_authorization "https://mcp.example.com/mcp");
  let challenges =
    [ "Bearer resource_metadata=\"https://x/prm\", scope=\"read write\"";
      "Bearer scope=read, resource_metadata=https://x/prm";
      "bearer error=\"invalid_token\"";
      "Basic realm=\"x\"";
      "Bearer";
      "Bearer resource_metadata=\"a\", resource_metadata=\"b\"";
      "Bearer scope=\"a\\\"b\", other=1";
      "";
      "Bearer  scope = \"spaced\" ";
      "Bearer resource_metadata=\"unterminated" ]
  in
  List.iteri
    (fun i value ->
      show_challenge
        (Printf.sprintf "challenge%d" i)
        (Mcp_remote.parse_www_authenticate value))
    challenges;
  show_challenge "challenge_headers"
    (Mcp_remote.challenge_of_headers
       [ ("Content-Type", "text/plain");
         ("WWW-Authenticate", "Bearer scope=\"s1\"");
         ("www-authenticate", "Bearer scope=\"s2\"") ]);
  show_challenge "challenge_headers_none"
    (Mcp_remote.challenge_of_headers [ ("x-a", "1") ]);
  let urls =
    [ "https://mcp.example.com/mcp";
      "https://user:pass@mcp.example.com:8443/a/b?x=1&y=2";
      "http://localhost:3000";
      "https://example.com/path?";
      "not a url";
      "://missing-scheme";
      "https:///path";
      "ftp://files.example.com/pub?codemode=1";
      "https://example.com/a:b?c=d:e" ]
  in
  List.iteri
    (fun i url ->
      let label = Printf.sprintf "url%d" i in
      match Mcp_remote.parse_url url with
      | None -> Printf.printf "%s=none\n" label
      | Some parts ->
          show (label ^ ".scheme") parts.Mcp_remote.scheme;
          show (label ^ ".authority") parts.Mcp_remote.authority;
          show (label ^ ".path") parts.Mcp_remote.path;
          show_opt (label ^ ".query") parts.Mcp_remote.query;
          show (label ^ ".origin") (Mcp_remote.origin_of parts);
          show (label ^ ".hostname")
            (Mcp_remote.hostname_of parts.Mcp_remote.authority))
    urls;
  List.iter
    (fun host ->
      show_bool ("rejects_" ^ host)
        (Mcp_remote.rejects_unknown_query host))
    [ "aiplatform.googleapis.com"; "googleapis.com";
      "x.googleapis.com.evil.com"; "example.com";
      "generativelanguage.googleapis.com" ];
  let dial_cases =
    [ (None, "https://mcp.example.com/mcp");
      (Some true, "https://mcp.example.com/mcp");
      (Some false, "https://mcp.example.com/mcp");
      (None, "https://mcp.example.com/mcp?codemode=1");
      (None, "https://mcp.example.com/mcp?x=1");
      (None, "https://aiplatform.googleapis.com/mcp");
      (None, "https://aiplatform.googleapis.com/mcp?x=1");
      (None, "not a url") ]
  in
  List.iteri
    (fun i (codemode, url) ->
      show_opt (Printf.sprintf "dial%d" i)
        (Mcp_remote.dial_url ~codemode url))
    dial_cases;
  show "without_dial1"
    (Mcp_remote.without_dial_params
       ~resource:"https://mcp.example.com/mcp?codemode=1&x=2"
       ~configured:"https://mcp.example.com/mcp");
  show "without_dial2"
    (Mcp_remote.without_dial_params
       ~resource:"https://mcp.example.com/mcp?x=2"
       ~configured:"https://mcp.example.com/mcp?x=2");
  show "without_dial3"
    (Mcp_remote.without_dial_params ~resource:"junk"
       ~configured:"https://mcp.example.com/mcp");
  List.iter
    (fun text -> show ("strip_" ^ text) (Mcp_remote.strip_trailing_slash text))
    [ "https://x/"; "https://x"; "/"; ""; "a//" ];
  List.iteri
    (fun i url ->
      show_opt (Printf.sprintf "prm%d" i)
        (Mcp_remote.protected_resource_metadata_url url))
    [ "https://mcp.example.com/mcp";
      "https://mcp.example.com/a/b/";
      "https://mcp.example.com";
      "junk" ];
  List.iteri
    (fun i issuer ->
      show_list (Printf.sprintf "asm%d" i)
        (Mcp_remote.authorization_server_metadata_urls issuer))
    [ "https://auth.example.com";
      "https://auth.example.com/tenant";
      "https://auth.example.com/tenant/";
      "junk" ];
  let select_cases =
    [ ("https://mcp.example.com/mcp", None);
      ("https://mcp.example.com/mcp",
       Some "https://mcp.example.com/mcp");
      ("https://mcp.example.com/mcp?codemode=1",
       Some "https://mcp.example.com/mcp");
      ("https://mcp.example.com/mcp",
       Some "https://other.example.com/mcp");
      ("https://mcp.example.com/mcp", Some "junk") ]
  in
  List.iteri
    (fun i (configured, published) ->
      match Mcp_remote.select_resource ~configured ~published with
      | Ok value -> show (Printf.sprintf "select%d" i) value
      | Error message ->
          show (Printf.sprintf "select%d.err" i) message)
    select_cases;
  List.iteri
    (fun i text ->
      show (Printf.sprintf "urlenc%d" i) (Mcp_remote.url_encode text))
    [ "abc XYZ-_.~"; "a+b&c=d"; "caf\xc3\xa9"; "100%"; "" ];
  show "form_encode"
    (Mcp_remote.form_encode
       [ ("grant_type", "authorization_code"); ("code", "a b+c");
         ("empty", "") ]);
  List.iteri
    (fun i url ->
      show_pairs (Printf.sprintf "query%d" i)
        (Mcp_remote.query_params url))
    [ "https://x/p?a=1&b=two&c";
      "https://x/p";
      "https://x/p?";
      "https://x/p?a=1&&b=2&";
      "junk?a=1" ];
  List.iteri
    (fun i text ->
      show (Printf.sprintf "pct%d" i) (Mcp_remote.percent_decode text))
    [ "a%20b"; "%41%42"; "100%"; "%zz"; "%4"; "a+b"; "%c3%a9" ];
  show "sha_abc" (Mcp_remote.sha256 "abc" |> fun raw ->
    let buf = Buffer.create 64 in
    String.iter
      (fun c -> Buffer.add_string buf (Printf.sprintf "%02x" (Char.code c)))
      raw;
    Buffer.contents buf);
  show "challenge_rfc7636"
    (Mcp_remote.code_challenge
       "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk");
  List.iteri
    (fun i text ->
      show (Printf.sprintf "b64url%d" i) (Mcp_remote.base64url text);
      show (Printf.sprintf "b64%d" i) (Mcp_remote.base64_encode text))
    [ ""; "f"; "fo"; "foo"; "hello world"; "\xff\xfe\xfd"; "\x00\x01\x02" ];
  let state = Mcp_remote.new_state () in
  show_int "state_len" (String.length state);
  show_bool "state_charset"
    (String.for_all
       (fun c ->
         (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')
         || (c >= '0' && c <= '9') || c = '-' || c = '_')
       state);
  let verifier = Mcp_remote.new_code_verifier () in
  show_int "verifier_len" (String.length verifier);
  show_int "random_bytes_len" (String.length (Mcp_remote.random_bytes 16))


(* ---------- AD12 coverage expansion helpers ---------- *)

let contains_sub text needle =
  let n = String.length text and m = String.length needle in
  let rec loop i = i + m <= n && (String.sub text i m = needle || loop (i + 1)) in
  m = 0 || loop 0

(* Thread-backed paths (GET/listen streams, changed callbacks,
   elicitation replies) log asynchronously in the oracle; the SLA
   port models them synchronously/tick-wise. Wait for the log
   line so the drained order is deterministic. *)
let wait_log needle =
  let rec loop tries =
    if List.exists (fun line -> contains_sub line needle) !Http_engine.log_lines
    then ()
    else if tries <= 0 then failwith ("wait_log timeout: " ^ needle)
    else begin
      Thread.delay 0.001;
      loop (tries - 1)
    end
  in
  loop 8000

let show_json_opt label = function
  | Some value -> show_json label value
  | None -> Printf.printf "%s=none\n" label

let show_credential label (credential : Credential.value) =
  match credential with
  | Credential.OAuth { method_id; refresh; access; expires; metadata } ->
      show (label ^ ".kind") "oauth";
      show (label ^ ".method") method_id;
      show (label ^ ".access") access;
      show (label ^ ".refresh") refresh;
      show_int (label ^ ".expires") expires;
      (match metadata with
       | Some fields -> show_json (label ^ ".metadata") (Json.Object fields)
       | None -> Printf.printf "%s.metadata=none\n" label)
  | Credential.Key { key; metadata } ->
      show (label ^ ".kind") "key";
      show (label ^ ".key") key;
      (match metadata with
       | Some fields -> show_json (label ^ ".metadata") (Json.Object fields)
       | None -> Printf.printf "%s.metadata=none\n" label)
  | Credential.External { method_id; metadata } ->
      show (label ^ ".kind") "external";
      show (label ^ ".method") method_id;
      (match metadata with
       | Some fields -> show_json (label ^ ".metadata") (Json.Object fields)
       | None -> Printf.printf "%s.metadata=none\n" label)

let show_client_info label (client : Mcp_remote.client_information) =
  show (label ^ ".id") client.Mcp_remote.client_id;
  show_opt (label ^ ".secret") client.Mcp_remote.client_secret;
  (match client.Mcp_remote.redirect_uris with
   | Some uris -> show_list (label ^ ".redirects") uris
   | None -> Printf.printf "%s.redirects=none\n" label);
  show_json (label ^ ".raw") client.Mcp_remote.raw

let show_discovery label (discovery : Mcp_remote.discovery) =
  show (label ^ ".server") discovery.Mcp_remote.authorization_server;
  show_opt (label ^ ".resource") discovery.Mcp_remote.resource;
  match discovery.Mcp_remote.metadata with
  | None -> Printf.printf "%s.metadata=none\n" label
  | Some metadata ->
      show_opt (label ^ ".issuer") metadata.Mcp_remote.issuer;
      show_opt (label ^ ".auth_ep")
        metadata.Mcp_remote.authorization_endpoint;
      show_opt (label ^ ".token_ep") metadata.Mcp_remote.token_endpoint

let show_tokens label (tokens : Mcp_remote.tokens) =
  show (label ^ ".access") tokens.Mcp_remote.access_token;
  show_opt (label ^ ".refresh") tokens.Mcp_remote.refresh_token;
  (match tokens.Mcp_remote.expires_in with
   | Some value -> show_int (label ^ ".expires_in") value
   | None -> Printf.printf "%s.expires_in=none\n" label);
  show_opt (label ^ ".scope") tokens.Mcp_remote.scope;
  show_opt (label ^ ".type") tokens.Mcp_remote.token_type;
  show_opt (label ^ ".issuer") tokens.Mcp_remote.issuer

let oauth_config ?client_id ?client_secret ?scope ?callback_port ?redirect_uri
    ?auth_server_metadata_url () : Mcp.oauth =
  { Mcp.client_id; client_secret; scope; callback_port; redirect_uri;
    auth_server_metadata_url }

let section_oauth () =
  print_endline "== oauth ==";
  show "client_metadata_url" Mcp_remote.client_metadata_url;
  show_int "refresh_ahead_ms" Mcp_remote.refresh_ahead_ms;
  let show_server_meta label = function
    | None -> Printf.printf "%s=none\n" label
    | Some (m : Mcp_remote.server_metadata) ->
        show_opt (label ^ ".issuer") m.Mcp_remote.issuer;
        show_opt (label ^ ".auth_ep") m.Mcp_remote.authorization_endpoint;
        show_opt (label ^ ".token_ep") m.Mcp_remote.token_endpoint;
        show_opt (label ^ ".reg_ep") m.Mcp_remote.registration_endpoint;
        show_list (label ^ ".scopes") m.Mcp_remote.scopes_supported;
        show_bool (label ^ ".cimd")
          m.Mcp_remote.client_id_metadata_document_supported;
        show_list (label ^ ".auth_methods")
          m.Mcp_remote.token_endpoint_auth_methods_supported
  in
  show_server_meta "srvmeta_full"
    (Mcp_remote.decode_server_metadata
       (parse
          "{\"issuer\":\"https://auth.example.com\",\"authorization_endpoint\":\"https://auth.example.com/authorize\",\"token_endpoint\":\"https://auth.example.com/token\",\"registration_endpoint\":\"https://auth.example.com/register\",\"scopes_supported\":[\"read\",7,\"write\"],\"client_id_metadata_document_supported\":true,\"token_endpoint_auth_methods_supported\":[\"none\",\"client_secret_post\"]}"));
  show_server_meta "srvmeta_sparse"
    (Mcp_remote.decode_server_metadata
       (parse "{\"issuer\":7,\"scopes_supported\":\"read\"}"));
  show_server_meta "srvmeta_nonobj"
    (Mcp_remote.decode_server_metadata (parse "[1,2]"));
  let show_resource_meta label = function
    | None -> Printf.printf "%s=none\n" label
    | Some (m : Mcp_remote.resource_metadata) ->
        show_opt (label ^ ".resource") m.Mcp_remote.resource;
        show_list (label ^ ".servers") m.Mcp_remote.authorization_servers;
        show_list (label ^ ".scopes") m.Mcp_remote.scopes_supported
  in
  show_resource_meta "resmeta_full"
    (Mcp_remote.decode_resource_metadata
       (parse
          "{\"resource\":\"https://mcp.example.com/mcp\",\"authorization_servers\":[\"https://auth.example.com\",3],\"scopes_supported\":[\"read\"]}"));
  show_resource_meta "resmeta_nonobj"
    (Mcp_remote.decode_resource_metadata (parse "\"x\""));
  List.iteri
    (fun i (expected, received) ->
      let label = Printf.sprintf "issuer%d" i in
      show (label ^ ".normalized")
        (Mcp_remote.normalize_expected_issuer expected);
      show_bool (label ^ ".matches")
        (Mcp_remote.issuer_matches ~expected ~received))
    [ ("https://Auth.Example.com:443/", "https://auth.example.com");
      ("https://auth.example.com", "https://auth.example.com/");
      ("http://auth.example.com:80/tenant", "http://auth.example.com/tenant/");
      ("https://auth.example.com/tenant", "https://auth.example.com/other");
      ("junk", "junk/");
      ("https://auth.example.com:8443", "https://auth.example.com:8443") ];
  let meta_with_issuer issuer =
    { Mcp_remote.issuer; authorization_endpoint = None; token_endpoint = None;
      registration_endpoint = None; scopes_supported = [];
      client_id_metadata_document_supported = false;
      token_endpoint_auth_methods_supported = [] }
  in
  List.iteri
    (fun i (expected, issuer) ->
      match
        Mcp_remote.validate_metadata_issuer ~expected (meta_with_issuer issuer)
      with
      | Ok () -> show (Printf.sprintf "validate_issuer%d" i) "ok"
      | Error message -> show (Printf.sprintf "validate_issuer%d.err" i) message)
    [ ("https://auth.example.com", Some "https://auth.example.com/");
      ("https://auth.example.com", Some "https://evil.example.com");
      ("https://auth.example.com", None) ];
  let cimd_meta =
    { (meta_with_issuer None) with
      Mcp_remote.client_id_metadata_document_supported = true;
      token_endpoint_auth_methods_supported = [ "none" ] }
  in
  let show_reg label oauth metadata =
    show label
      (match Mcp_remote.registration_kind ~oauth ~metadata with
       | `Static -> "static"
       | `Cimd -> "cimd"
       | `Dynamic -> "dynamic")
  in
  show_reg "reg_static"
    (Mcp.Oauth_config (oauth_config ~client_id:"cid" ())) (Some cimd_meta);
  show_reg "reg_cimd" Mcp.Oauth_default (Some cimd_meta);
  show_reg "reg_cimd_redirect"
    (Mcp.Oauth_config
       (oauth_config ~redirect_uri:"http://127.0.0.1:9/cb" ()))
    (Some cimd_meta);
  show_reg "reg_cimd_no_none" Mcp.Oauth_default
    (Some
       { cimd_meta with
         Mcp_remote.token_endpoint_auth_methods_supported =
           [ "client_secret_post" ] });
  show_reg "reg_dynamic_none" Mcp.Oauth_disabled None;
  show_reg "reg_disabled_cimd" Mcp.Oauth_disabled (Some cimd_meta);
  show_json "client_meta_full"
    (Mcp_remote.client_metadata
       ~redirect_uris:[ "http://127.0.0.1:9/cb"; "http://localhost:9/cb" ]
       ~scope:(Some "read write") ~has_secret:true);
  show_json "client_meta_bare"
    (Mcp_remote.client_metadata ~redirect_uris:[] ~scope:None
       ~has_secret:false);
  let show_client_opt label = function
    | None -> Printf.printf "%s=none\n" label
    | Some client -> show_client_info label client
  in
  show_client_opt "client_info_full"
    (Mcp_remote.decode_client_information
       (parse
          "{\"client_id\":\"cid\",\"client_secret\":\"sec\",\"redirect_uris\":[\"http://127.0.0.1:9/cb\",7],\"token_endpoint_auth_method\":\"client_secret_post\"}"));
  show_client_opt "client_info_bare"
    (Mcp_remote.decode_client_information (parse "{\"client_id\":\"cid\"}"));
  show_client_opt "client_info_redirect_scalar"
    (Mcp_remote.decode_client_information
       (parse "{\"client_id\":\"cid\",\"redirect_uris\":\"x\"}"));
  show_client_opt "client_info_no_id"
    (Mcp_remote.decode_client_information (parse "{\"client_secret\":\"s\"}"));
  show_client_opt "client_info_nonobj"
    (Mcp_remote.decode_client_information (parse "42"));
  let client_with_redirects =
    Option.get
      (Mcp_remote.decode_client_information
         (parse
            "{\"client_id\":\"cid\",\"redirect_uris\":[\"http://127.0.0.1:9/cb\",\"http://localhost:9/cb\"]}"))
  in
  let client_no_redirects =
    Option.get
      (Mcp_remote.decode_client_information (parse "{\"client_id\":\"cid\"}"))
  in
  show_bool "covers_all"
    (Mcp_remote.covers_redirects client_with_redirects
       [ "http://127.0.0.1:9/cb" ]);
  show_bool "covers_missing"
    (Mcp_remote.covers_redirects client_with_redirects
       [ "http://127.0.0.1:10/cb" ]);
  show_bool "covers_none_registered"
    (Mcp_remote.covers_redirects client_no_redirects
       [ "http://127.0.0.1:10/cb" ]);
  show_list "loopback" (Mcp_remote.loopback_redirects ~port:49152 ~path:"/cb");
  show "auth_url_full"
    (Mcp_remote.authorization_url
       ~endpoint:"https://auth.example.com/authorize"
       ~client_id:"cid x" ~redirect_uri:"http://127.0.0.1:9/cb"
       ~scope:(Some "read write") ~state:"st" ~verifier:"verifier-1"
       ~resource:(Some "https://mcp.example.com/mcp"));
  show "auth_url_bare"
    (Mcp_remote.authorization_url
       ~endpoint:"https://auth.example.com/authorize?prompt=consent"
       ~client_id:"cid" ~redirect_uri:"http://127.0.0.1:9/cb" ~scope:None
       ~state:"st" ~verifier:"verifier-1" ~resource:None);
  List.iteri
    (fun i url ->
      match
        Mcp_remote.prepare_authorization_url
          ~server_url:"https://mcp.example.com/mcp" url
      with
      | Ok value -> show (Printf.sprintf "prepare%d" i) value
      | Error message -> show (Printf.sprintf "prepare%d.err" i) message)
    [ "https://accounts.google.com/o/oauth2/auth?client_id=cid";
      "https://accounts.google.com/o/oauth2/auth?access_type=online";
      "https://accounts.google.com:443/auth";
      "https://auth.example.com/authorize";
      "ftp://auth.example.com/authorize";
      "not a url" ];
  let show_callback label (callback : Mcp_remote.callback) =
    match callback with
    | Mcp_remote.Callback_code { code; iss; host } ->
        show (label ^ ".kind") "code";
        show (label ^ ".code") code;
        show_opt (label ^ ".iss") iss;
        show_opt (label ^ ".host") host
    | Mcp_remote.Callback_wait -> show (label ^ ".kind") "wait"
    | Mcp_remote.Callback_cancelled -> show (label ^ ".kind") "cancelled"
    | Mcp_remote.Callback_error message ->
        show (label ^ ".kind") "error";
        show (label ^ ".message") message
  in
  List.iteri
    (fun i url ->
      show_callback
        (Printf.sprintf "callback%d" i)
        (Mcp_remote.parse_callback ~state:"st" ~host:(Some "127.0.0.1") url))
    [ "http://127.0.0.1:9/cb?code=a%20b&state=st&iss=https%3A%2F%2Fauth.example.com";
      "http://127.0.0.1:9/cb";
      "http://127.0.0.1:9/cb?error=access_denied&state=st";
      "http://127.0.0.1:9/cb?error=access_denied&state=other";
      "http://127.0.0.1:9/cb?error=server_error&error_description=it%20broke&code=x&state=st";
      "http://127.0.0.1:9/cb?code=x&state=other";
      "http://127.0.0.1:9/cb?state=st";
      "http://127.0.0.1:9/cb?code=x" ];
  let show_tokens_result label = function
    | Ok tokens -> show_tokens label tokens
    | Error message -> show (label ^ ".err") message
  in
  show_tokens_result "tokens_full"
    (Mcp_remote.decode_tokens
       (parse
          "{\"access_token\":\"at\",\"refresh_token\":\"rt\",\"expires_in\":3600,\"scope\":\"read\",\"token_type\":\"Bearer\",\"issuer\":\"https://auth.example.com\"}"));
  show_tokens_result "tokens_bare"
    (Mcp_remote.decode_tokens (parse "{\"access_token\":\"at\"}"));
  show_tokens_result "tokens_expires_float"
    (Mcp_remote.decode_tokens
       (parse "{\"access_token\":\"at\",\"expires_in\":60.0}"));
  show_tokens_result "tokens_no_access"
    (Mcp_remote.decode_tokens (parse "{\"refresh_token\":\"rt\"}"));
  show_tokens_result "tokens_nonobj"
    (Mcp_remote.decode_tokens (parse "\"at\""));
  List.iter
    (fun name ->
      show ("auth_method_of_" ^ name)
        (match Mcp_remote.token_auth_method_of_name name with
         | Some method_ -> Mcp_remote.token_auth_method_name method_
         | None -> "none-opt"))
    [ "client_secret_basic"; "client_secret_post"; "none"; "private_key_jwt" ];
  List.iteri
    (fun i (supported, registered, secret) ->
      show
        (Printf.sprintf "select_auth%d" i)
        (Mcp_remote.token_auth_method_name
           (Mcp_remote.select_token_auth_method ~supported
              ~registered_method:registered ~client_secret:secret)))
    [ ([ "client_secret_basic"; "client_secret_post" ], None, Some "sec");
      ([ "client_secret_post" ], None, Some "sec");
      ([ "none" ], None, Some "sec");
      ([], None, Some "sec");
      ([ "private_key_jwt" ], None, Some "sec");
      ([ "client_secret_basic" ], Some "client_secret_post", Some "sec");
      ([ "client_secret_basic" ], Some "bogus", Some "sec");
      ([ "client_secret_basic" ], None, None);
      ([ "client_secret_basic" ], None, Some "") ];
  let show_client_auth label (supported, registered, secret) =
    let headers, fields =
      Mcp_remote.token_client_auth ~supported ~registered_method:registered
        ~client_id:"cid x" ~client_secret:secret
    in
    show_pairs (label ^ ".headers") headers;
    show_pairs (label ^ ".fields") fields
  in
  show_client_auth "client_auth_basic"
    ([ "client_secret_basic" ], None, Some "s:e c");
  show_client_auth "client_auth_post"
    ([ "client_secret_post" ], None, Some "sec");
  show_client_auth "client_auth_none" ([ "none" ], None, None);
  let client_secret_post =
    Option.get
      (Mcp_remote.decode_client_information
         (parse
            "{\"client_id\":\"cid\",\"client_secret\":\"sec\",\"token_endpoint_auth_method\":\"client_secret_post\"}"))
  in
  show_opt "registered_method"
    (Mcp_remote.registered_token_auth_method client_secret_post);
  show_opt "registered_method_none"
    (Mcp_remote.registered_token_auth_method client_no_redirects);
  let show_token_request label supported client =
    let headers, body =
      Mcp_remote.token_request ~supported ~client
        [ ("grant_type", "refresh_token"); ("refresh_token", "rt") ]
    in
    show_pairs (label ^ ".headers") headers;
    show (label ^ ".body") body
  in
  show_token_request "token_request_basic" [ "client_secret_basic" ]
    (Option.get
       (Mcp_remote.decode_client_information
          (parse "{\"client_id\":\"cid\",\"client_secret\":\"sec\"}")));
  show_token_request "token_request_registered" [ "client_secret_basic" ]
    client_secret_post;
  show "token_body_code"
    (Mcp_remote.token_request_body ~grant:"authorization_code"
       ~client:client_secret_post
       ~redirect_uri:(Some "http://127.0.0.1:9/cb") ~code:(Some "code1")
       ~verifier:(Some "ver1") ~refresh_token:None ~scope:(Some "read")
       ~resource:(Some "https://mcp.example.com/mcp"));
  show "token_body_refresh"
    (Mcp_remote.token_request_body ~grant:"refresh_token"
       ~client:client_no_redirects ~redirect_uri:None ~code:None
       ~verifier:None ~refresh_token:(Some "rt") ~scope:None ~resource:None);
  List.iteri
    (fun i body ->
      let error = Mcp_remote.parse_oauth_error body in
      let label = Printf.sprintf "oauth_error%d" i in
      show (label ^ ".code") error.Mcp_remote.code;
      show (label ^ ".message") error.Mcp_remote.message;
      show_opt (label ^ ".uri") error.Mcp_remote.uri)
    [ "{\"error\":\"invalid_grant\",\"error_description\":\"expired\",\"error_uri\":\"https://auth.example.com/errors\"}";
      "{\"error\":\"invalid_client\"}";
      "{\"error\":\"invalid_client\",\"error_description\":\"\"}";
      "{\"error\":\"\"}";
      "<html>bad</html>";
      "[1]" ];
  let full_tokens =
    match
      Mcp_remote.decode_tokens
        (parse
           "{\"access_token\":\"at\",\"refresh_token\":\"rt\",\"expires_in\":3600,\"token_type\":\"Bearer\",\"issuer\":\"https://auth.example.com\"}")
    with
    | Ok tokens -> tokens
    | Error message -> failwith message
  in
  let discovery =
    { Mcp_remote.authorization_server = "https://auth.example.com";
      metadata = None; resource = Some "https://mcp.example.com/mcp" }
  in
  let credential =
    Mcp_remote.credential_of_tokens ~method_id:"mcp:srv"
      ~server_url:"https://mcp.example.com/mcp" ~tokens:full_tokens
      ~client:(Some client_secret_post) ~discovery:(Some discovery)
      ~requested_scope:(Some "read write") ~now_ms:1_000_000
  in
  show_credential "credential_full" credential;
  show_json_opt "credential_meta_scope"
    (Mcp_remote.metadata_field credential "scope");
  show_json_opt "credential_meta_missing"
    (Mcp_remote.metadata_field credential "nope");
  (match Mcp_remote.client_from_credential credential with
   | Some client -> show_client_info "credential_client" client
   | None -> print_endline "credential_client=none");
  (match Mcp_remote.discovery_from_credential credential with
   | Some found -> show_discovery "credential_discovery" found
   | None -> print_endline "credential_discovery=none");
  let bare_tokens =
    match Mcp_remote.decode_tokens (parse "{\"access_token\":\"at2\"}") with
    | Ok tokens -> tokens
    | Error message -> failwith message
  in
  show_credential "credential_bare"
    (Mcp_remote.credential_of_tokens ~method_id:"mcp:srv"
       ~server_url:"https://mcp.example.com/mcp" ~tokens:bare_tokens
       ~client:None ~discovery:None ~requested_scope:None ~now_ms:5);
  let key_credential =
    Credential.Key { key = "k"; metadata = Some [ ("scope", Json.String "x") ] }
  in
  show_json_opt "key_meta_scope"
    (Mcp_remote.metadata_field key_credential "scope");
  show_bool "key_client_none"
    (Mcp_remote.client_from_credential key_credential = None);
  List.iter
    (fun code ->
      show_bool ("refresh_rejected_" ^ code)
        (Mcp_remote.refresh_rejected code))
    [ "invalid_grant"; "invalid_client"; "unauthorized_client";
      "server_error" ];
  let expiring_credential =
    Mcp_remote.credential_of_tokens ~method_id:"mcp:srv"
      ~server_url:"https://mcp.example.com/mcp"
      ~tokens:{ full_tokens with Mcp_remote.expires_in = Some 10 }
      ~client:None ~discovery:(Some discovery) ~requested_scope:None
      ~now_ms:1_000_000
  in
  let show_decision label ~now_ms ~spent credential =
    match Mcp_remote.token_decision ~now_ms ~spent credential with
    | Mcp_remote.Present token -> show_opt (label ^ ".present") token
    | Mcp_remote.Refresh_ahead -> show label "refresh_ahead"
    | Mcp_remote.Needs_login -> show label "needs_login"
  in
  show_decision "decision_ahead" ~now_ms:1_000_000 ~spent:None
    (Some expiring_credential);
  show_decision "decision_spent" ~now_ms:1_000_000 ~spent:(Some "rt")
    (Some expiring_credential);
  show_decision "decision_not_due" ~now_ms:1_000_000 ~spent:None
    (Some credential);
  show_decision "decision_none" ~now_ms:1_000_000 ~spent:None None;
  show_decision "decision_key" ~now_ms:1_000_000 ~spent:None
    (Some key_credential);
  List.iteri
    (fun i (has_refresh, result) ->
      match Mcp_remote.unauthorized_outcome ~has_refresh ~refresh_result:result with
      | Mcp_remote.Retry_with_new_token ->
          show (Printf.sprintf "unauthorized%d" i) "retry"
      | Mcp_remote.Sign_out_and_needs_auth ->
          show (Printf.sprintf "unauthorized%d" i) "sign_out"
      | Mcp_remote.Keep_and_fail message ->
          show (Printf.sprintf "unauthorized%d.keep" i) message)
    [ (false, Ok ()); (true, Ok ()); (true, Error "invalid_grant");
      (true, Error "server_error") ];
  (* run_authorize over scripted steps; step logs mirror the SLA
     host log entries byte for byte. *)
  let run_authorize_case label ~discover ~register ~open_url ~callbacks
      ~exchange =
    let queue = ref callbacks in
    let steps : Mcp_remote.authorize_steps =
      { discover =
          (fun () ->
            log "authorize_discover";
            discover);
        register =
          (fun (found : Mcp_remote.discovery) ->
            log
              (Printf.sprintf "authorize_register discovery=[%s]"
                 (esc found.Mcp_remote.authorization_server));
            register);
        open_url =
          (fun url ->
            log (Printf.sprintf "authorize_open_url [%s]" (esc url));
            open_url);
        wait_callback =
          (fun () ->
            log "authorize_wait_callback";
            match !queue with
            | step :: rest ->
                queue := rest;
                step
            | [] -> Error "no scripted callback");
        exchange =
          (fun (found : Mcp_remote.discovery)
               (client : Mcp_remote.client_information) ~code ~redirect_uri
               ~verifier ->
            log
              (Printf.sprintf
                 "authorize_exchange discovery=[%s] client=[%s] code=[%s] redirect=[%s] verifier=[%s]"
                 (esc found.Mcp_remote.authorization_server)
                 (esc client.Mcp_remote.client_id) (esc code)
                 (esc redirect_uri) (esc verifier));
            exchange) }
    in
    (match
       Mcp_remote.run_authorize ~name:"srv"
         ~server_url:"https://mcp.example.com/mcp" ~method_id:"mcp:srv"
         ~scope:(Some "read") ~redirect_uri:"http://127.0.0.1:9/cb"
         ~state:"st" ~verifier:"ver1" ~now_ms:2_000_000 steps
     with
     | Ok result ->
         show (label ^ ".url") result.Mcp_remote.url;
         show (label ^ ".instructions") result.Mcp_remote.instructions;
         show_credential (label ^ ".credential") result.Mcp_remote.credential
     | Error message -> show (label ^ ".err") message);
    drain ()
  in
  let authorize_discovery =
    { Mcp_remote.authorization_server = "https://auth.example.com";
      metadata =
        Some
          { (meta_with_issuer None) with
            Mcp_remote.authorization_endpoint =
              Some "https://auth.example.com/authorize" };
      resource = Some "https://mcp.example.com/mcp" }
  in
  run_authorize_case "authorize_ok" ~discover:(Ok authorize_discovery)
    ~register:(Ok client_no_redirects) ~open_url:(Ok ())
    ~callbacks:
      [ Ok Mcp_remote.Callback_wait;
        Ok
          (Mcp_remote.Callback_code
             { code = "code1"; iss = None; host = None }) ]
    ~exchange:(Ok full_tokens);
  run_authorize_case "authorize_discover_err" ~discover:(Error "no discovery")
    ~register:(Ok client_no_redirects) ~open_url:(Ok ()) ~callbacks:[]
    ~exchange:(Ok full_tokens);
  run_authorize_case "authorize_register_err"
    ~discover:(Ok authorize_discovery) ~register:(Error "register failed")
    ~open_url:(Ok ()) ~callbacks:[] ~exchange:(Ok full_tokens);
  run_authorize_case "authorize_prepare_err"
    ~discover:
      (Ok
         { authorize_discovery with
           Mcp_remote.metadata =
             Some
               { (meta_with_issuer None) with
                 Mcp_remote.authorization_endpoint =
                   Some "ftp://auth.example.com/authorize" } })
    ~register:(Ok client_no_redirects) ~open_url:(Ok ()) ~callbacks:[]
    ~exchange:(Ok full_tokens);
  run_authorize_case "authorize_open_err" ~discover:(Ok authorize_discovery)
    ~register:(Ok client_no_redirects) ~open_url:(Error "no browser")
    ~callbacks:[] ~exchange:(Ok full_tokens);
  run_authorize_case "authorize_cancelled" ~discover:(Ok authorize_discovery)
    ~register:(Ok client_no_redirects) ~open_url:(Ok ())
    ~callbacks:[ Ok Mcp_remote.Callback_cancelled ] ~exchange:(Ok full_tokens);
  run_authorize_case "authorize_callback_err"
    ~discover:(Ok authorize_discovery) ~register:(Ok client_no_redirects)
    ~open_url:(Ok ())
    ~callbacks:[ Ok (Mcp_remote.Callback_error "state bad") ]
    ~exchange:(Ok full_tokens);
  run_authorize_case "authorize_wait_err" ~discover:(Ok authorize_discovery)
    ~register:(Ok client_no_redirects) ~open_url:(Ok ())
    ~callbacks:[ Error "callback timeout" ] ~exchange:(Ok full_tokens);
  run_authorize_case "authorize_exchange_err"
    ~discover:(Ok authorize_discovery) ~register:(Ok client_no_redirects)
    ~open_url:(Ok ())
    ~callbacks:
      [ Ok
          (Mcp_remote.Callback_code
             { code = "code1"; iss = None; host = None }) ]
    ~exchange:(Error "exchange failed");
  run_authorize_case "authorize_no_metadata"
    ~discover:
      (Ok
         { Mcp_remote.authorization_server = "https://auth.example.com";
           metadata = None; resource = None })
    ~register:(Ok client_no_redirects) ~open_url:(Ok ())
    ~callbacks:
      [ Ok
          (Mcp_remote.Callback_code
             { code = "code2"; iss = None; host = None }) ]
    ~exchange:(Ok bare_tokens);
  show "auth_intro" Mcp_remote.auth_intro;
  show "auth_no_servers" Mcp_remote.auth_no_servers;
  show "auth_example_info" Mcp_remote.auth_example_info;
  show "auth_not_found" (Mcp_remote.auth_not_found "srv");
  show "auth_not_oauth" (Mcp_remote.auth_not_oauth_capable "srv");
  show "auth_expired" (Mcp_remote.auth_expired "srv");
  show "auth_already_valid" (Mcp_remote.auth_already_valid "srv");
  show "auth_pass_name" Mcp_remote.auth_pass_name;
  show "authorize_instructions" (Mcp_remote.authorize_instructions "srv");
  List.iteri
    (fun i status ->
      show_opt (Printf.sprintf "status_hint%d" i)
        (Mcp_remote.status_hint status))
    [ Mcp.Needs_auth "x"; Mcp.Failed "x"; Mcp.Disabled; Mcp.Connected;
      Mcp.Pending ];
  let choices =
    Mcp_remote.auth_choices
      [ ("beta", "int-b", true, (Mcp.Failed "down", false));
        ("alpha", "int-a2", true, (Mcp.Connected, true));
        ("alpha", "int-a1", true, (Mcp.Needs_auth "login", false));
        ("gamma", "int-g", false, (Mcp.Connected, true)) ]
  in
  List.iteri
    (fun i (choice : Mcp_remote.auth_choice) ->
      let label = Printf.sprintf "auth_choice%d" i in
      show (label ^ ".id") choice.Mcp_remote.integration_id;
      show (label ^ ".label") choice.Mcp_remote.label;
      show_bool (label ^ ".connected") choice.Mcp_remote.connected;
      show_opt (label ^ ".hint") choice.Mcp_remote.hint)
    choices;
  show "logout_no_credentials" (Mcp_remote.logout_no_credentials "srv");
  show "logout_removed" (Mcp_remote.logout_removed "srv");
  show "identity_refused"
    (Mcp_remote.identity_refused ~server:"srv" ~identity:"google")

(* Scripted provider / elicitation handler / callbacks. The log
   lines mirror the SLA MrHost entries byte for byte. *)
let prov_token : string option ref = ref None
let unauth_queue : (bool * string * string option) list ref = ref []

let mk_provider () : Mcp_remote.auth_provider =
  { token =
      (fun () ->
        log "provider_token";
        !prov_token);
    on_unauthorized =
      (fun (challenge : Mcp_remote.challenge) ->
        let render = function
          | Some value -> "some:" ^ esc value
          | None -> "none"
        in
        log
          (Printf.sprintf "provider_on_unauthorized rm=[%s] scope=[%s]"
             (render challenge.Mcp_remote.resource_metadata_url)
             (render challenge.Mcp_remote.scope));
        match !unauth_queue with
        | (ok, error, token_after) :: rest ->
            unauth_queue := rest;
            (match token_after with
             | Some token -> prov_token := Some token
             | None -> ());
            if ok then Ok () else Error error
        | [] -> Error "no scripted unauthorized step") }

let ask_queue : (bool * (string * Json.t) list) list ref = ref []
let form_id_queue : string list ref = ref []

let render_opt_str = function
  | Some value -> "some:" ^ esc value
  | None -> "none"

let render_opt_int = function
  | Some value -> "some:" ^ string_of_int value
  | None -> "none"

let render_opt_float = function
  | Some value -> Printf.sprintf "some:%016Lx" (Int64.bits_of_float value)
  | None -> "none"

let render_pairs pairs =
  String.concat ";"
    (List.map (fun (k, v) -> esc k ^ "=" ^ esc v) pairs)

let render_form_field (field : Auth_login.form_field) =
  let when_text =
    String.concat ";"
      (List.map
         (fun (key, op, value) ->
           esc key ^ ":" ^ op ^ ":" ^ esc (Json.to_string value))
         field.Auth_login.when_)
  in
  Printf.sprintf
    "field{key=%s,type=%s,title=%s,desc=%s,req=%d,hidden=%d,when=[%s],format=%s,minlen=%s,maxlen=%s,pattern=%s,min=%s,max=%s,minitems=%s,maxitems=%s,options=[%s],optdesc=[%s],placeholder=%s,custom=%d,default=%s,url=%s}"
    (esc field.Auth_login.key) (esc field.Auth_login.field_type)
    (render_opt_str field.Auth_login.title)
    (render_opt_str field.Auth_login.description)
    (if field.Auth_login.required then 1 else 0)
    (if field.Auth_login.hidden then 1 else 0)
    when_text
    (render_opt_str field.Auth_login.format)
    (render_opt_int field.Auth_login.min_length)
    (render_opt_int field.Auth_login.max_length)
    (render_opt_str field.Auth_login.pattern)
    (render_opt_float field.Auth_login.minimum)
    (render_opt_float field.Auth_login.maximum)
    (render_opt_int field.Auth_login.min_items)
    (render_opt_int field.Auth_login.max_items)
    (render_pairs field.Auth_login.options)
    (render_pairs field.Auth_login.option_descriptions)
    (render_opt_str field.Auth_login.placeholder)
    (if field.Auth_login.custom then 1 else 0)
    (match field.Auth_login.default with
     | Some value -> "some:" ^ esc (Json.to_string value)
     | None -> "none")
    (render_opt_str field.Auth_login.url)

let render_form_request (request : Mcp.form_request) =
  Printf.sprintf "form{id=%s,session=%s,title=%s,metadata=%s,fields=[%s]}"
    (render_opt_str request.Mcp.id)
    (esc request.Mcp.session_id) (esc request.Mcp.title)
    (esc (Json.to_string request.Mcp.metadata))
    (String.concat ";" (List.map render_form_field request.Mcp.fields))

let mk_handler source : Mcp.elicitation_handler =
  { ask =
      (fun request ->
        log
          (Printf.sprintf "elicitation_ask[%s] %s" source
             (render_form_request request));
        match !ask_queue with
        | (answered, answer) :: rest ->
            ask_queue := rest;
            if answered then Mcp.Answered answer else Mcp.Not_answered
        | [] -> Mcp.Not_answered);
    complete =
      (fun ~server ~elicitation_id ->
        log
          (Printf.sprintf "elicitation_complete[%s] server=[%s] id=[%s]"
             source (esc server) (esc elicitation_id)));
    new_form_id =
      (fun () ->
        let id =
          match !form_id_queue with
          | id :: rest ->
              form_id_queue := rest;
              id
          | [] -> "form-0"
        in
        log
          (Printf.sprintf "elicitation_new_form_id[%s] [%s]" source (esc id));
        id) }

let changed_callback kind () = log ("callback_on_" ^ kind ^ "_changed")

let mk_remote ?headers ?(oauth = Mcp.Oauth_default) ?identity ?disabled
    ?codemode ?timeout ?protocol ?pool url : Mcp.remote =
  { Mcp.url; headers; oauth; identity; disabled; codemode; timeout; protocol;
    pool }

let collected raw : Http_engine.request_step =
  Http_engine.Req_collected
    { Http_engine.raw; stderr = ""; status = Unix.WEXITED 0;
      timed_out = false }

let push_req raw = Http_engine.push_request (collected raw)

let push_spawn_raw ?(hold = false) data =
  Http_engine.push_spawn (Http_engine.Spawn_stream { data; hold })

let http_raw status headers body =
  Printf.sprintf "HTTP/1.1 %d X\r\n%s\r\n%s" status
    (String.concat ""
       (List.map (fun (k, v) -> k ^ ": " ^ v ^ "\r\n") headers))
    body

let sse_raw status headers events =
  http_raw status
    (("Content-Type", "text/event-stream") :: headers)
    (String.concat "" (List.map (fun event -> "data: " ^ event ^ "\n\n") events))

let push_spawn_sse ?hold status headers events =
  push_spawn_raw ?hold (sse_raw status headers events)

let show_http_result label = function
  | Ok (response : Mcp_remote.http_response) ->
      show_int (label ^ ".status") response.Mcp_remote.status;
      show_pairs (label ^ ".headers") response.Mcp_remote.headers;
      show (label ^ ".body") response.Mcp_remote.body
  | Error error -> show_error (label ^ ".error") error

let show_json_result label = function
  | Ok value -> show_json (label ^ ".result") value
  | Error error -> show_error (label ^ ".error") error

let show_client_state label (client : Mcp_remote.client) =
  show (label ^ ".name") client.Mcp_remote.name;
  show (label ^ ".config_url") client.Mcp_remote.config.Mcp.url;
  show_opt (label ^ ".dial_url") client.Mcp_remote.dial_url;
  show_opt (label ^ ".session") client.Mcp_remote.session_id;
  show_int (label ^ ".next_id") client.Mcp_remote.next_id;
  show_opt (label ^ ".protocol") client.Mcp_remote.protocol_version;
  show_bool (label ^ ".modern") client.Mcp_remote.modern;
  show_opt (label ^ ".instructions") client.Mcp_remote.instructions;
  show_json_opt (label ^ ".server_info") client.Mcp_remote.server_info;
  show_json_opt (label ^ ".capabilities") client.Mcp_remote.capabilities;
  show_json (label ^ ".client_capabilities")
    client.Mcp_remote.client_capabilities;
  show_list (label ^ ".listen_kinds") client.Mcp_remote.listen_kinds;
  show_int (label ^ ".listen_backoff") client.Mcp_remote.listen_backoff_ms;
  show_bool (label ^ ".closed") client.Mcp_remote.closed;
  show_bool (label ^ ".session_reported") client.Mcp_remote.session_reported;
  show_bool (label ^ ".get_started") client.Mcp_remote.get_stream_started

let show_connect label = function
  | Ok client ->
      show (label ^ ".ok") "true";
      show_client_state label client;
      Some client
  | Error (failure : Mcp_remote.connect_error) ->
      show (label ^ ".ok") "false";
      show_error (label ^ ".error") failure.Mcp_remote.error;
      show (label ^ ".refusal")
        (match failure.Mcp_remote.refusal with
         | None -> "none"
         | Some Mcp.Refusal_answered -> "answered"
         | Some Mcp.Refusal_missing -> "missing"
         | Some Mcp.Refusal_repeats -> "repeats");
      None

let wait_until label predicate =
  let rec loop tries =
    if predicate () then ()
    else if tries <= 0 then failwith ("wait_until timeout: " ^ label)
    else begin
      Thread.delay 0.001;
      loop (tries - 1)
    end
  in
  loop 8000

let log_count needle =
  List.length
    (List.filter (fun line -> contains_sub line needle) !Http_engine.log_lines)

let section_http () =
  print_endline "== http ==";
  let request_case label step ?(curl_path = "curl") () =
    Http_engine.reset ();
    Http_engine.push_request step;
    show_http_result label
      (Mcp_remote.http_request ~curl_path ~method_name:"POST"
         ~url:"https://mcp.example.com/mcp"
         ~headers:[ ("accept", "application/json"); ("x-a", "1") ]
         ~body:"{\"ping\":1}" ~timeout_ms:5000 ());
    drain ()
  in
  request_case "http_ok"
    (collected
       (http_raw 200
          [ ("Content-Type", "application/json"); ("X-Custom", "v1");
            ("x-custom", "v2") ]
          "{\"ok\":true}"))
    ();
  request_case "http_interim"
    (collected
       ("HTTP/1.1 100 Continue\r\nX-Early: 1\r\n\r\n"
       ^ http_raw 201 [ ("Content-Type", "text/plain") ] "created"))
    ();
  request_case "http_lf"
    (collected "HTTP/1.1 200 OK\ncontent-type: text/plain\n\nhello")
    ~curl_path:"mycurl" ();
  request_case "http_bad_status"
    (collected "HTTP/1.1 nope OK\r\n\r\nbody") ();
  request_case "http_no_head" (collected "garbage without head") ();
  request_case "http_exit_stderr"
    (Http_engine.Req_collected
       { Http_engine.raw = ""; stderr = " curl: (7) refused \n";
         status = Unix.WEXITED 7; timed_out = false })
    ();
  request_case "http_exit_empty"
    (Http_engine.Req_collected
       { Http_engine.raw = ""; stderr = ""; status = Unix.WEXITED 7;
         timed_out = false })
    ();
  request_case "http_signaled"
    (Http_engine.Req_collected
       { Http_engine.raw = ""; stderr = ""; status = Unix.WSIGNALED 9;
         timed_out = false })
    ();
  request_case "http_timed_out"
    (Http_engine.Req_collected
       { Http_engine.raw = ""; stderr = ""; status = Unix.WEXITED 0;
         timed_out = true })
    ();
  request_case "http_engine_error"
    (Http_engine.Req_error "engine spawn failed") ();
  Http_engine.reset ();
  show_http_result "http_no_step"
    (Mcp_remote.http_request ~method_name:"GET"
       ~url:"https://mcp.example.com/mcp" ~headers:[] ~body:""
       ~timeout_ms:1000 ());
  drain ()

let result_event id result =
  Printf.sprintf "{\"jsonrpc\":\"2.0\",\"id\":%d,\"result\":%s}" id result

let error_event id code message =
  Printf.sprintf
    "{\"jsonrpc\":\"2.0\",\"id\":%d,\"error\":{\"code\":%d,\"message\":\"%s\"}}"
    id code message

let section_connect_legacy () =
  print_endline "== connect legacy ==";
  Http_engine.reset ();
  prov_token := Some "tok1";
  unauth_queue := [];
  ask_queue := [];
  form_id_queue := [];
  (* initialize: ping/roots/unknown server requests precede the
     result; answers are collected POSTs. *)
  push_spawn_sse 200
    [ ("Mcp-Session-Id", "sess1") ]
    [ "{\"jsonrpc\":\"2.0\",\"id\":90,\"method\":\"ping\"}";
      "{\"jsonrpc\":\"2.0\",\"id\":91,\"method\":\"roots/list\"}";
      "{\"jsonrpc\":\"2.0\",\"id\":92,\"method\":\"sampling/createMessage\"}";
      result_event 1
        "{\"protocolVersion\":\"2025-11-25\",\"capabilities\":{\"tools\":{\"listChanged\":true},\"prompts\":{},\"resources\":{\"listChanged\":true}},\"serverInfo\":{\"name\":\"srv\",\"title\":\"Srv Title\"},\"instructions\":\"  hello srv  \"}" ];
  push_req (http_raw 200 [] "{}");
  push_req (http_raw 200 [] "{}");
  push_req (http_raw 200 [] "{}");
  (* notifications/initialized *)
  push_req (http_raw 202 [ ("Mcp-Session-Id", "sess2") ] "");
  (* standalone GET stream: refused *)
  push_spawn_raw (http_raw 405 [] "no stream");
  let client =
    match
      show_connect "legacy"
        (Mcp_remote.connect_remote_ex ~version:"1.2.3"
           ~provider:(mk_provider ())
           ~elicitation:(mk_handler "client")
           ~on_tools_changed:(changed_callback "tools")
           ~on_prompts_changed:(changed_callback "prompts")
           ~on_resources_changed:(changed_callback "resources")
           ~on_session_expired:(fun () -> log "callback_on_session_expired")
           ~directory:"/work/proj" ~name:"srv" ~global_timeout:None
           (mk_remote ~headers:[ ("x-tenant", "acme") ]
              ~protocol:Mcp.Legacy "https://mcp.example.com/mcp"))
    with
    | Some client -> client
    | None -> failwith "legacy connect failed"
  in
  wait_log "http_spawn GET";
  drain ();
  show_opt "legacy.instructions_fn" (Mcp_remote.instructions client);
  show_opt "legacy.title" (Mcp_remote.server_title client);
  show_bool "legacy.advertised_tools" (Mcp_remote.advertised client "tools");
  show_bool "legacy.advertised_missing"
    (Mcp_remote.advertised client "sampling");
  show_bool "legacy.events_offered" (Mcp_remote.events_offered client);
  show_bool "legacy.skills_offered" (Mcp_remote.skills_offered client);
  show "legacy.client_url" (Mcp_remote.client_url client);
  show_pairs "legacy.request_headers" (Mcp_remote.request_headers client);
  drain ();
  (* tools/list with pagination *)
  push_spawn_sse 200 []
    [ result_event 2
        "{\"tools\":[{\"name\":\"echo\",\"title\":\"Echo\",\"description\":\"echo it\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"q\":{\"type\":\"string\",\"x-mcp-header\":\"X-Q\"},\"n\":{\"type\":\"integer\"}},\"required\":[\"q\"]},\"outputSchema\":{\"type\":\"object\"},\"annotations\":{\"readOnlyHint\":true},\"_meta\":{\"a\":1}},{\"description\":\"no name\"}],\"nextCursor\":\"page2\"}" ];
  push_spawn_sse 200 []
    [ result_event 3
        "{\"tools\":[{\"name\":\"ping2\",\"inputSchema\":{\"type\":\"object\",\"properties\":{}}}]}" ];
  (match Mcp_remote.tools_list ~timeout_ms:5000 client with
   | Ok tools ->
       show_int "tools.count" (List.length tools);
       List.iteri
         (fun i (tool : Mcp.tool) ->
           let label = Printf.sprintf "tool%d" i in
           show (label ^ ".server") tool.Mcp.server;
           show (label ^ ".name") tool.Mcp.name;
           show_opt (label ^ ".title") tool.Mcp.title;
           show_opt (label ^ ".description") tool.Mcp.description;
           show_json (label ^ ".schema") tool.Mcp.input_schema;
           show_json_opt (label ^ ".output") tool.Mcp.output_schema;
           show_json_opt (label ^ ".annotations") tool.Mcp.annotations;
           show_json_opt (label ^ ".meta") tool.Mcp.meta;
           show_bool (label ^ ".codemode") tool.Mcp.codemode)
         tools
   | Error error -> show_error "tools.error" error);
  drain ();
  (* tools/call: header param from the listed schema *)
  push_spawn_sse 200 []
    [ result_event 4
        "{\"isError\":false,\"content\":[{\"type\":\"text\",\"text\":\"hi back\"},{\"type\":\"image\",\"data\":\"aGk=\",\"mimeType\":\"image/png\"},{\"type\":\"resource_link\",\"uri\":\"file:///x\"}],\"structuredContent\":{\"n\":2},\"_meta\":{\"trace\":\"t1\"}}" ];
  (match
     Mcp_remote.tools_call ~session_id:"sess-abc" ~timeout_ms:5000 client
       ~name:"echo" ~arguments:(Some (parse "{\"q\":\"hi\",\"n\":2}"))
   with
   | Ok (result : Mcp.call_result) ->
       show_bool "call.is_error" result.Mcp.is_error;
       List.iteri
         (fun i content ->
           let label = Printf.sprintf "call.content%d" i in
           match content with
           | Mcp.Text text -> show label ("text:" ^ text)
           | Mcp.Media { data; mime_type; uri } ->
               show label ("media:" ^ data ^ ":" ^ mime_type);
               show_opt (label ^ ".uri") uri)
         result.Mcp.content;
       show_int "call.blocks" (List.length result.Mcp.blocks);
       show_json_opt "call.structured" result.Mcp.structured;
       show_json_opt "call.meta" result.Mcp.meta
   | Error error -> show_error "call.error" error);
  drain ();
  (* catalog lists *)
  push_spawn_sse 200 []
    [ result_event 5
        "{\"prompts\":[{\"name\":\"greet\",\"title\":\"Greet\",\"description\":\"say hi\",\"arguments\":[{\"name\":\"who\",\"title\":\"Who\",\"description\":\"person\",\"required\":true},{\"title\":\"noname\"}]},{\"title\":\"noname\"}]}" ];
  (match Mcp_remote.prompts_list ~timeout_ms:5000 client with
   | Ok prompts ->
       List.iteri
         (fun i (prompt : Mcp.prompt) ->
           let label = Printf.sprintf "prompt%d" i in
           show (label ^ ".server") prompt.Mcp.server;
           show (label ^ ".name") prompt.Mcp.name;
           show_opt (label ^ ".title") prompt.Mcp.title;
           show_opt (label ^ ".description") prompt.Mcp.description;
           List.iteri
             (fun j (argument : Mcp.prompt_argument) ->
               let alabel = Printf.sprintf "%s.arg%d" label j in
               show (alabel ^ ".name") argument.Mcp.name;
               show_opt (alabel ^ ".title") argument.Mcp.title;
               show_opt (alabel ^ ".description") argument.Mcp.description;
               show (alabel ^ ".required")
                 (match argument.Mcp.required with
                  | Some flag -> string_of_bool flag
                  | None -> "none"))
             prompt.Mcp.arguments;
           show_json (label ^ ".raw") prompt.Mcp.raw)
         prompts
   | Error error -> show_error "prompts.error" error);
  drain ();
  push_spawn_sse 200 []
    [ result_event 6
        "{\"resources\":[{\"name\":\"readme\",\"uri\":\"file:///readme\",\"title\":\"Readme\",\"description\":\"docs\",\"mimeType\":\"text/plain\"},{\"name\":\"nouri\"}]}" ];
  (match Mcp_remote.resources_list ~timeout_ms:5000 client with
   | Ok resources ->
       List.iteri
         (fun i (resource : Mcp.resource) ->
           let label = Printf.sprintf "resource%d" i in
           show (label ^ ".server") resource.Mcp.server;
           show (label ^ ".name") resource.Mcp.name;
           show (label ^ ".uri") resource.Mcp.uri;
           show_opt (label ^ ".title") resource.Mcp.title;
           show_opt (label ^ ".description") resource.Mcp.description;
           show_opt (label ^ ".mime") resource.Mcp.mime_type;
           show_json (label ^ ".raw") resource.Mcp.raw)
         resources
   | Error error -> show_error "resources.error" error);
  drain ();
  push_spawn_sse 200 []
    [ result_event 7
        "{\"resourceTemplates\":[{\"name\":\"file\",\"uriTemplate\":\"file:///{path}\",\"mimeType\":\"text/plain\"}]}" ];
  (match Mcp_remote.resource_templates_list ~timeout_ms:5000 client with
   | Ok templates ->
       List.iteri
         (fun i (template : Mcp.resource_template) ->
           let label = Printf.sprintf "template%d" i in
           show (label ^ ".server") template.Mcp.server;
           show (label ^ ".name") template.Mcp.name;
           show (label ^ ".uri_template") template.Mcp.uri_template;
           show_opt (label ^ ".mime") template.Mcp.mime_type;
           show_json (label ^ ".raw") template.Mcp.raw)
         templates
   | Error error -> show_error "templates.error" error);
  drain ();
  (* prompts/get with an input_required round: elicitation form
     plus roots, then the retry carries inputResponses *)
  ask_queue := [ (true, [ ("name", Json.String "Ada"); ("agree", Json.Bool true) ]) ];
  push_spawn_sse 200 []
    [ result_event 8
        "{\"resultType\":\"input_required\",\"requestState\":\"rs1\",\"inputRequests\":{\"a\":{\"method\":\"elicitation/create\",\"params\":{\"message\":\"who?\",\"requestedSchema\":{\"type\":\"object\",\"properties\":{\"name\":{\"type\":\"string\",\"title\":\"Name\",\"minLength\":1},\"agree\":{\"type\":\"boolean\"}},\"required\":[\"name\"]}}},\"b\":{\"method\":\"roots/list\"}}}" ];
  push_spawn_sse 200 []
    [ result_event 9
        "{\"description\":\"greeting\",\"messages\":[{\"role\":\"user\",\"content\":{\"type\":\"text\",\"text\":\"hi Ada\"}},{\"content\":{}}]}" ];
  (match
     Mcp_remote.prompt_get ~timeout_ms:5000 client ~name:"greet"
       ~args:[ ("who", "Ada") ]
   with
   | Ok (result : Mcp.prompt_result) ->
       show_opt "prompt_get.description" result.Mcp.description;
       List.iteri
         (fun i (message : Mcp.prompt_message) ->
           let label = Printf.sprintf "prompt_get.msg%d" i in
           show (label ^ ".role") message.Mcp.role;
           show_json (label ^ ".content") message.Mcp.content)
         result.Mcp.messages;
       show_json "prompt_get.raw" result.Mcp.raw
   | Error error -> show_error "prompt_get.error" error);
  drain ();
  (* resources/read *)
  push_spawn_sse 200 []
    [ result_event 10
        "{\"contents\":[{\"uri\":\"file:///readme\",\"text\":\"hello\",\"mimeType\":\"text/plain\",\"_meta\":{\"m\":1}},{\"uri\":\"file:///bin\",\"blob\":\"aGk=\",\"mimeType\":\"application/octet-stream\"},{\"uri\":\"file:///empty\"}]}" ];
  (match
     Mcp_remote.read_resource ~timeout_ms:5000 client ~uri:"file:///readme"
   with
   | Ok (Some (content : Mcp.resource_content)) ->
       show "read.server" content.Mcp.server;
       show "read.uri" content.Mcp.uri;
       List.iteri
         (fun i part ->
           let label = Printf.sprintf "read.part%d" i in
           match part with
           | Mcp.Resource_text { uri; text; mime_type; meta } ->
               show label ("text:" ^ uri ^ ":" ^ text);
               show_opt (label ^ ".mime") mime_type;
               show_json_opt (label ^ ".meta") meta
           | Mcp.Resource_blob { uri; blob; mime_type; meta } ->
               show label ("blob:" ^ uri ^ ":" ^ blob);
               show_opt (label ^ ".mime") mime_type;
               show_json_opt (label ^ ".meta") meta)
         content.Mcp.contents
   | Ok None -> show "read" "none"
   | Error error -> show_error "read.error" error);
  drain ();
  (* server-initiated URL elicitation inside a request stream *)
  form_id_queue := [ "form-9" ];
  ask_queue := [ (false, []) ];
  push_spawn_sse 200 []
    [ "{\"jsonrpc\":\"2.0\",\"id\":93,\"method\":\"elicitation/create\",\"params\":{\"mode\":\"url\",\"message\":\"sign in\",\"url\":\"https://auth.example.com/login\",\"elicitationId\":\"el-1\"}}";
      result_event 11 "{\"done\":true}" ];
  push_req (http_raw 200 [] "{}");
  show_json_result "request_elicit_url"
    (Mcp_remote.request client ~timeout_ms:5000 "custom/method"
       (parse "{\"x\":1}"));
  wait_log "elicitation_ask";
  wait_log "cancel";
  drain ();
  (* notifications: complete + ack synchronous, list_changed on
     its own thread (one per request for a stable log order) *)
  push_spawn_sse 200 []
    [ "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/elicitation/complete\",\"params\":{\"elicitationId\":\"el-1\"}}";
      "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/subscriptions/acknowledged\"}";
      result_event 12 "{}" ];
  show_json_result "request_notify"
    (Mcp_remote.request client ~timeout_ms:5000 "custom/notify"
       (Json.Object []));
  drain ();
  show_int "legacy.listen_backoff_after_ack" client.Mcp_remote.listen_backoff_ms;
  List.iteri
    (fun i kind ->
      push_spawn_sse 200 []
        [ Printf.sprintf
            "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/%s/list_changed\"}"
            kind;
          result_event (13 + i) "{}" ];
      show_json_result
        (Printf.sprintf "request_changed_%s" kind)
        (Mcp_remote.request client ~timeout_ms:5000 "custom/changed"
           (Json.Object []));
      wait_log ("callback_on_" ^ kind ^ "_changed");
      drain ())
    [ "tools"; "prompts"; "resources" ];
  (* rpc error reply *)
  push_spawn_sse 200 [] [ error_event 16 (-32602) "bad params" ];
  show_json_result "request_rpc_error"
    (Mcp_remote.request client ~timeout_ms:5000 "custom/bad" (Json.Object []));
  drain ();
  (* 401 refresh-and-retry on the streamed request *)
  unauth_queue := [ (true, "", Some "tok2") ];
  push_spawn_raw
    (http_raw 401
       [ ("WWW-Authenticate",
          "Bearer <redacted>\"https://mcp.example.com/prm\", scope=\"read\"") ]
       "unauthorized");
  push_spawn_sse 200 [] [ result_event 17 "{\"retried\":true}" ];
  show_json_result "request_401_retry"
    (Mcp_remote.request client ~timeout_ms:5000 "custom/retry"
       (Json.Object []));
  drain ();
  (* direct faces on the live client *)
  let messages label (response : Mcp_remote.http_response) =
    let values = Mcp_remote.messages_of_response response in
    show_int (label ^ ".count") (List.length values);
    List.iteri
      (fun i value -> show_json (Printf.sprintf "%s.%d" label i) value)
      values
  in
  messages "messages_sse"
    { Mcp_remote.status = 200;
      headers = [ ("content-type", "Text/Event-Stream; charset=utf-8") ];
      body = "data: {\"a\":1}\n\ndata: not json\n\ndata: {\"b\":2}\n" };
  messages "messages_json"
    { Mcp_remote.status = 200; headers = []; body = " {\"a\":1} " };
  messages "messages_invalid"
    { Mcp_remote.status = 200; headers = []; body = "nope" };
  show_bool "method_not_found_yes"
    (Mcp_remote.is_method_not_found
       "{\"error\":{\"code\":-32601,\"message\":\"x\"}}");
  show_bool "method_not_found_no"
    (Mcp_remote.is_method_not_found "{\"error\":{\"code\":-32602}}");
  show_bool "contains_yes" (Mcp_remote.contains "hello world" "o w");
  show_bool "contains_empty" (Mcp_remote.contains "hello" "");
  show_json "envelope_meta"
    (Mcp_remote.with_envelope client
       (parse "{\"x\":1,\"_meta\":{\"keep\":true}}"));
  show_json "envelope_nonobj"
    (Mcp_remote.with_envelope client (parse "[1]"));
  let classify label status headers body =
    show_error label
      (Mcp_remote.classify_failure client
         { Mcp_remote.status; headers; body })
  in
  classify "classify_401" 401
    [ ("www-authenticate", "Bearer <redacted>\"s1\"") ] "unauthorized";
  classify "classify_404_method" 404 []
    "{\"error\":{\"code\":-32601,\"message\":\"x\"}}";
  classify "classify_404_session" 404 [] "gone";
  classify "classify_400_session_again" 400 []
    "Bad Request: Server not initialized";
  show_bool "legacy.session_reported_after_classify"
    client.Mcp_remote.session_reported;
  drain ();
  client.Mcp_remote.session_reported <- false;
  classify "classify_500_empty" 500 [] "  ";
  classify "classify_403_body" 403 [] " scope refused ";
  drain ();
  (* notify + close (DELETE with the session id) *)
  push_req (http_raw 202 [] "");
  (match
     Mcp_remote.notify client ~timeout_ms:5000 "notifications/progress"
       (parse "{\"progress\":1}")
   with
   | Ok () -> show "notify" "ok"
   | Error error -> show_error "notify.error" error);
  drain ();
  push_req (http_raw 200 [] "");
  Mcp_remote.close client;
  show_bool "legacy.closed_after" client.Mcp_remote.closed;
  drain ();
  Mcp_remote.close client;
  drain ()

let section_connect_modern () =
  print_endline "== connect modern ==";
  Http_engine.reset ();
  prov_token := None;
  unauth_queue := [];
  push_spawn_sse 200 []
    [ result_event 1
        "{\"supportedVersions\":[\"2025-11-25\",\"2026-07-28\"],\"capabilities\":{\"tools\":{\"listChanged\":true},\"resources\":{},\"extensions\":{\"io.modelcontextprotocol/events\":{\"listChanged\":true},\"io.modelcontextprotocol/skills\":{}}},\"instructions\":\" modern srv \",\"_meta\":{\"io.modelcontextprotocol/serverInfo\":{\"name\":\"msrv\",\"title\":\"Modern Title\"}}}" ];
  (* subscriptions/listen stream: ack + tools list_changed, held *)
  push_spawn_sse ~hold:true 200 []
    [ "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/subscriptions/acknowledged\"}";
      "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/tools/list_changed\"}" ];
  let modern_result =
    Mcp_remote.connect_remote_ex ~version:"2.0.0"
      ~on_tools_changed:(changed_callback "tools")
      ~directory:"/work/proj" ~name:"msrv" ~global_timeout:None
      (mk_remote ~protocol:Mcp.V2026_07_28
         "https://modern.example.com/mcp")
  in
  wait_log "subscriptions/listen";
  wait_log "callback_on_tools_changed";
  let client =
    match show_connect "modern" modern_result with
    | Some client -> client
    | None -> failwith "modern connect failed"
  in
  drain ();
  show_opt "modern.title" (Mcp_remote.server_title client);
  show_bool "modern.events_offered" (Mcp_remote.events_offered client);
  show_bool "modern.skills_offered" (Mcp_remote.skills_offered client);
  (* events/list: one push type, one poll type, one bad entry *)
  let events_result =
    "{\"events\":[{\"name\":\"tick\",\"description\":\"ticks\",\"delivery\":[\"push\"],\"inputSchema\":{\"type\":\"object\",\"properties\":{\"topic\":{\"type\":\"string\"}},\"required\":[\"topic\"],\"additionalProperties\":false},\"payloadSchema\":{\"type\":\"object\",\"properties\":{\"n\":{\"type\":\"integer\"}},\"required\":[\"n\"],\"additionalProperties\":false}},{\"name\":\"poll\",\"delivery\":[\"poll\"],\"inputSchema\":{\"type\":\"object\"},\"payloadSchema\":{\"type\":\"object\"}},{\"name\":\"bad\"}]}"
  in
  push_spawn_sse 200 [] [ result_event 3 events_result ];
  (match Mcp_remote.events_list ~timeout_ms:5000 client with
   | Ok types ->
       List.iteri
         (fun i (event_type : Mcp.event_type) ->
           let label = Printf.sprintf "event_type%d" i in
           show (label ^ ".name") event_type.Mcp.name;
           show_opt (label ^ ".description") event_type.Mcp.description;
           show_list (label ^ ".delivery") event_type.Mcp.delivery;
           show_json (label ^ ".input") event_type.Mcp.input_schema;
           show_json (label ^ ".payload") event_type.Mcp.payload_schema)
         types
   | Error error -> show_error "events_list.error" error);
  drain ();
  let show_check label name arguments =
    match Mcp_remote.events_check ~timeout_ms:5000 client ~name ~arguments with
    | Ok () -> show label "ok"
    | Error (Mcp.Event_rejected { code; message }) ->
        show_int (label ^ ".code") code;
        show (label ^ ".message") message
    | Error (Mcp.Event_terminated error) ->
        show (label ^ ".terminated") error.Mcp.message
    | Error (Mcp.Event_failed message) -> show (label ^ ".failed") message
  in
  show_check "events_check_ok" "tick" (Some (parse "{\"topic\":\"a\"}"));
  show_check "events_check_bad_args" "tick" (Some (parse "{}"));
  show_check "events_check_poll" "poll" None;
  push_spawn_sse 200 [] [ result_event 4 events_result ];
  show_check "events_check_unknown" "nope" None;
  drain ();
  (* events/stream: active + event + heartbeat, then the result.
     The subscription id is the request id (5). *)
  push_spawn_sse 200 []
    [ "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/events/active\",\"params\":{\"_meta\":{\"io.modelcontextprotocol/subscriptionId\":5},\"cursor\":\"c1\",\"truncated\":true,\"heartbeatMs\":30000}}";
      "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/events/event\",\"params\":{\"_meta\":{\"io.modelcontextprotocol/subscriptionId\":5},\"eventId\":\"e1\",\"name\":\"tick\",\"timestamp\":\"2026-12-21T00:00:00Z\",\"data\":{\"n\":7},\"cursor\":\"c2\"}}";
      "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/events/heartbeat\",\"params\":{\"_meta\":{\"io.modelcontextprotocol/subscriptionId\":5},\"cursor\":\"c3\"}}";
      result_event 5 "{}" ];
  (match
     Mcp_remote.events_stream ~timeout_ms:5000 client ~name:"tick"
       ~arguments:(parse "{\"topic\":\"a\"}")
       ~cursor:(Some "c0")
       ~on_message:(fun message ->
         log
           ("events_on_message "
           ^ match message with
             | Mcp.Event_active { cursor; truncated } ->
                 Printf.sprintf "active cursor=[%s] truncated=%d"
                   (render_opt_str cursor) (if truncated then 1 else 0)
             | Mcp.Event_event { event_id; name; timestamp; data; cursor } ->
                 Printf.sprintf
                   "event id=[%s] name=[%s] timestamp=[%s] data=[%s] cursor=[%s]"
                   (esc event_id) (esc name) (esc timestamp)
                   (esc (Json.to_string data)) (render_opt_str cursor)
             | Mcp.Event_heartbeat { cursor } ->
                 Printf.sprintf "heartbeat cursor=[%s]"
                   (render_opt_str cursor)
             | Mcp.Event_error_message error ->
                 Printf.sprintf "error code=%d message=[%s]" error.Mcp.code
                   (esc error.Mcp.message)))
       ()
   with
   | Ok () -> show "events_stream" "ok"
   | Error error ->
       show "events_stream.error" (Mcp.event_stream_error_to_string error));
  drain ();
  (* skills: list (dynamic + files), get, read with digest check *)
  let skill_text = "name: demo\ndescription: Demo skill\nbody\n" in
  let skill_digest =
    "sha256:580bb5b7b388496340dc6460e1ee58494f43b7791f7931905db7f5ae47a5e70b"
  in
  let files_skill =
    Printf.sprintf
      "{\"uri\":\"https://modern.example.com/skills/demo/SKILL.md\",\"frontmatter\":{\"name\":\"demo\",\"description\":\"Demo skill\"},\"resources\":[{\"uri\":\"https://modern.example.com/skills/demo/SKILL.md\",\"digest\":\"%s\",\"size\":40}]}"
      skill_digest
  in
  push_spawn_sse 200 []
    [ result_event 6
        (Printf.sprintf
           "{\"skills\":[{\"uri\":\"https://modern.example.com/skills/dyn\",\"frontmatter\":{\"name\":\"dyn\",\"description\":\"Dynamic\"},\"resources\":\"dynamic\"},%s,{\"uri\":\"x\"}]}"
           files_skill) ];
  let show_skill label (skill : Mcp.skill) =
    show (label ^ ".uri") skill.Mcp.uri;
    show_json (label ^ ".frontmatter") skill.Mcp.frontmatter;
    (match skill.Mcp.resources with
     | `Dynamic -> show (label ^ ".resources") "dynamic"
     | `Files files ->
         List.iteri
           (fun i (file : Mcp.skill_file_entry) ->
             let flabel = Printf.sprintf "%s.file%d" label i in
             show (flabel ^ ".uri") file.Mcp.uri;
             show (flabel ^ ".digest") file.Mcp.digest;
             show_int (flabel ^ ".size") file.Mcp.size)
           files);
    show_json (label ^ ".raw") skill.Mcp.raw
  in
  let listed =
    match Mcp_remote.skills_list ~timeout_ms:5000 client with
    | Ok skills ->
        List.iteri
          (fun i skill -> show_skill (Printf.sprintf "skill%d" i) skill)
          skills;
        skills
    | Error error ->
        show_error "skills_list.error" error;
        []
  in
  drain ();
  push_spawn_sse 200 []
    [ result_event 7 (Printf.sprintf "{\"skill\":%s}" files_skill) ];
  let fetched =
    match
      Mcp_remote.skills_get ~timeout_ms:5000 client
        ~uri:"https://modern.example.com/skills/demo/SKILL.md"
    with
    | Ok skill ->
        show_skill "skill_get" skill;
        Some skill
    | Error error ->
        show_error "skill_get.error" error;
        None
  in
  drain ();
  (match fetched with
   | Some skill ->
       push_spawn_sse 200 []
         [ result_event 8
             (Printf.sprintf
                "{\"contents\":[{\"uri\":\"https://modern.example.com/skills/demo/SKILL.md\",\"text\":%s,\"mimeType\":\"text/markdown\"}]}"
                (Json.to_string (Json.String skill_text))) ];
       (match Mcp_remote.skills_read ~timeout_ms:5000 client skill () with
        | Ok (file : Mcp.skill_file) ->
            show "skill_read.uri" file.Mcp.uri;
            show_opt "skill_read.text" file.Mcp.text;
            show_opt "skill_read.blob" file.Mcp.blob
        | Error (`Failed message) -> show "skill_read.failed" message
        | Error (`Mismatch mismatch) ->
            show "skill_read.mismatch" mismatch.Mcp.message);
       drain ();
       (* mismatch: same size, wrong bytes *)
       push_spawn_sse 200 []
         [ result_event 9
             "{\"contents\":[{\"uri\":\"https://modern.example.com/skills/demo/SKILL.md\",\"text\":\"name: demo\\ndescription: Demo skill\\nXXXX\\n\"}]}" ];
       (match Mcp_remote.skills_read ~timeout_ms:5000 client skill () with
        | Ok _ -> show "skill_read_mismatch" "ok"
        | Error (`Failed message) -> show "skill_read_mismatch.failed" message
        | Error (`Mismatch mismatch) ->
            show "skill_read_mismatch.uri" mismatch.Mcp.uri;
            show "skill_read_mismatch.check"
              (match mismatch.Mcp.check with
               | `Unlisted -> "unlisted"
               | `Size -> "size"
               | `Digest -> "digest"
               | `Frontmatter -> "frontmatter");
            show "skill_read_mismatch.message" mismatch.Mcp.message);
       drain ()
   | None -> ());
  ignore listed;
  Mcp_remote.close client;
  show_bool "modern.closed_after" client.Mcp_remote.closed;
  drain ()

let section_connect_failures () =
  print_endline "== connect failures ==";
  Http_engine.reset ();
  prov_token := None;
  unauth_queue := [];
  ignore
    (show_connect "disabled"
       (Mcp_remote.connect_remote_ex ~directory:"/work" ~name:"srv"
          ~global_timeout:None
          (mk_remote ~disabled:true ~protocol:Mcp.Legacy
             "https://mcp.example.com/mcp")));
  drain ();
  (* legacy 401: needs_auth, no login started *)
  prov_token := Some "tok1";
  unauth_queue := [ (false, "no credential", None) ];
  push_spawn_raw
    (http_raw 401
       [ ("WWW-Authenticate",
          "Bearer <redacted>\"https://mcp.example.com/prm\"") ]
       "unauthorized");
  (match
     Mcp_remote.connect_remote ~provider:(mk_provider ()) ~directory:"/work"
       ~name:"srv" ~global_timeout:None
       (mk_remote ~protocol:Mcp.Legacy "https://mcp.example.com/mcp")
   with
   | Ok _ -> show "connect_401" "ok"
   | Error error -> show_error "connect_401.error" error);
  drain ();
  (* auto: method-not-found probe falls back to legacy *)
  prov_token := None;
  push_spawn_sse 200 [] [ error_event 1 (-32601) "Method not found" ];
  push_spawn_sse 200 [ ("Mcp-Session-Id", "sessA") ]
    [ result_event 2
        "{\"protocolVersion\":\"2025-11-25\",\"capabilities\":{},\"serverInfo\":{\"name\":\"srv\"}}" ];
  push_req (http_raw 202 [] "");
  push_spawn_raw (http_raw 404 [] "no stream");
  let auto_client =
    show_connect "auto_fallback"
      (Mcp_remote.connect_remote_ex ~directory:"/work" ~name:"srv"
         ~global_timeout:None
         (mk_remote ~protocol:Mcp.Auto "https://mcp.example.com/mcp"))
  in
  wait_log "http_spawn GET";
  drain ();
  (match auto_client with
   | Some client ->
       push_req (http_raw 200 [] "");
       Mcp_remote.close client;
       drain ()
   | None -> ());
  (* modern discover with no supported version *)
  push_spawn_sse 200 []
    [ result_event 1 "{\"supportedVersions\":[\"2025-11-25\"]}" ];
  ignore
    (show_connect "modern_unsupported"
       (Mcp_remote.connect_remote_ex ~directory:"/work" ~name:"srv"
          ~global_timeout:None
          (mk_remote ~protocol:Mcp.V2026_07_28
             "https://modern.example.com/mcp")));
  drain ();
  (* dial-url 400: retry once at the configured URL *)
  push_spawn_raw (http_raw 400 [] "unknown query param");
  push_spawn_sse 200 [ ("Mcp-Session-Id", "sessD") ]
    [ result_event 2
        "{\"protocolVersion\":\"2025-11-25\",\"capabilities\":{},\"serverInfo\":{\"name\":\"srv\"}}" ];
  push_req (http_raw 202 [] "");
  push_spawn_raw (http_raw 405 [] "no stream");
  let dial_client =
    show_connect "dial_retry"
      (Mcp_remote.connect_remote_ex ~directory:"/work" ~name:"srv"
         ~global_timeout:None
         (mk_remote ~protocol:Mcp.Legacy "https://mcp.example.com/mcp"))
  in
  wait_log "http_spawn GET";
  drain ();
  (match dial_client with
   | Some client ->
       push_req (http_raw 200 [] "");
       Mcp_remote.close client;
       drain ()
   | None -> ());
  (* transient spawn failure: one retry inside the deadline *)
  Http_engine.push_spawn (Http_engine.Spawn_error "connection refused");
  push_spawn_sse 200 [ ("Mcp-Session-Id", "sessT") ]
    [ result_event 2
        "{\"protocolVersion\":\"2025-11-25\",\"capabilities\":{},\"serverInfo\":{\"name\":\"srv\"}}" ];
  push_req (http_raw 202 [] "");
  push_spawn_raw (http_raw 405 [] "no stream");
  let transient_client =
    show_connect "transient_retry"
      (Mcp_remote.connect_remote_ex ~directory:"/work" ~name:"srv"
         ~global_timeout:None
         (mk_remote ~protocol:Mcp.Legacy "https://mcp.example.com/mcp"))
  in
  wait_log "http_spawn GET";
  drain ();
  (match transient_client with
   | Some client ->
       push_req (http_raw 200 [] "");
       Mcp_remote.close client;
       drain ()
   | None -> ());
  (* session expiry on a live legacy client, then interrupted *)
  push_spawn_sse 200 [ ("Mcp-Session-Id", "sessE") ]
    [ result_event 1
        "{\"protocolVersion\":\"2025-11-25\",\"capabilities\":{\"tools\":{}},\"serverInfo\":{\"name\":\"srv\"}}" ];
  push_req (http_raw 202 [] "");
  push_spawn_raw (http_raw 405 [] "no stream");
  let expiry_client =
    match
      show_connect "expiry"
        (Mcp_remote.connect_remote_ex
           ~on_session_expired:(fun () -> log "callback_on_session_expired")
           ~directory:"/work" ~name:"srv" ~global_timeout:None
           (mk_remote ~protocol:Mcp.Legacy "https://mcp.example.com/mcp"))
    with
    | Some client -> client
    | None -> failwith "expiry connect failed"
  in
  wait_log "http_spawn GET";
  drain ();
  push_spawn_raw (http_raw 404 [] "session gone");
  show_json_result "expiry.request"
    (Mcp_remote.request expiry_client ~timeout_ms:5000 "tools/list"
       (Json.Object []));
  drain ();
  show_json_result "expiry.request_again"
    (Mcp_remote.request expiry_client ~timeout_ms:5000 "tools/list"
       (Json.Object []));
  drain ();
  Mcp_remote.close expiry_client;
  drain ();
  (* refusal / transient classification matrix *)
  let matrix =
    [ Mcp_remote.Needs_auth
        { server = "srv"; message = "m";
          challenge =
            { Mcp_remote.resource_metadata_url = None; scope = None } };
      Mcp_remote.Http { status = 404; message = "m" };
      Mcp_remote.Http { status = 410; message = "m" };
      Mcp_remote.Http { status = 403; message = "m" };
      Mcp_remote.Http { status = 500; message = "m" };
      Mcp_remote.Http { status = 501; message = "m" };
      Mcp_remote.Http { status = 408; message = "m" };
      Mcp_remote.Http { status = 429; message = "m" };
      Mcp_remote.Rpc "m";
      Mcp_remote.Rpc_code { code = -1; message = "m" };
      Mcp_remote.Transport "m";
      Mcp_remote.Session_expired { server = "srv" } ]
  in
  List.iteri
    (fun i error ->
      show
        (Printf.sprintf "refusal%d" i)
        (match Mcp_remote.refusal_of_error error with
         | None -> "none"
         | Some Mcp.Refusal_answered -> "answered"
         | Some Mcp.Refusal_missing -> "missing"
         | Some Mcp.Refusal_repeats -> "repeats");
      show_bool (Printf.sprintf "transient%d" i)
        (Mcp_remote.is_transient error))
    matrix;
  (* retrying() over scripted outcomes *)
  let retry_case label timeout_ms outcomes =
    let queue = ref outcomes in
    show_json_result label
      (Mcp_remote.retrying ~timeout_ms (fun () ->
           log "retry_operation";
           match !queue with
           | outcome :: rest ->
               queue := rest;
               outcome
           | [] -> Error (Mcp_remote.Transport "no scripted retry step")));
    drain ()
  in
  retry_case "retry_ok_after_transient" 5000
    [ Error (Mcp_remote.Http { status = 503; message = "down" });
      Ok (parse "{\"ok\":true}") ];
  retry_case "retry_nontransient" 5000
    [ Error (Mcp_remote.Http { status = 403; message = "no" }) ];
  retry_case "retry_deadline" 100
    [ Error (Mcp_remote.Transport "refused"); Ok (parse "{}") ];
  retry_case "retry_exhausted" 5000
    [ Error (Mcp_remote.Transport "a"); Error (Mcp_remote.Transport "b");
      Error (Mcp_remote.Transport "c") ]

let section_streams () =
  print_endline "== streams ==";
  Http_engine.reset ();
  prov_token := None;
  unauth_queue := [];
  (* GET stream delivering ping + list_changed, then EOF: the
     loop backs off and respawns; second stream is refused. *)
  push_spawn_sse 200 [ ("Mcp-Session-Id", "sessG") ]
    [ result_event 1
        "{\"protocolVersion\":\"2025-11-25\",\"capabilities\":{\"tools\":{}},\"serverInfo\":{\"name\":\"srv\"}}" ];
  push_req (http_raw 202 [] "");
  push_spawn_sse 200 []
    [ "{\"jsonrpc\":\"2.0\",\"id\":80,\"method\":\"ping\"}";
      "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/tools/list_changed\"}" ];
  push_req (http_raw 200 [] "{}");
  push_spawn_raw (http_raw 405 [] "no stream");
  let get_client =
    match
      show_connect "get_stream"
        (Mcp_remote.connect_remote_ex
           ~on_tools_changed:(changed_callback "tools") ~directory:"/work"
           ~name:"srv" ~global_timeout:None
           (mk_remote ~protocol:Mcp.Legacy "https://mcp.example.com/mcp"))
    with
    | Some client -> client
    | None -> failwith "get_stream connect failed"
  in
  wait_until "get respawn" (fun () -> log_count "http_spawn GET" >= 2);
  drain ();
  push_req (http_raw 200 [] "");
  Mcp_remote.close get_client;
  drain ();
  (* listen refused (HTTP 400): kinds cleared, no retry *)
  push_spawn_sse 200 []
    [ result_event 1
        "{\"supportedVersions\":[\"2026-07-28\"],\"capabilities\":{\"tools\":{\"listChanged\":true}}}" ];
  push_spawn_raw (http_raw 400 [] "listen refused");
  let refused_result =
    Mcp_remote.connect_remote_ex ~directory:"/work" ~name:"msrv"
      ~global_timeout:None
      (mk_remote ~protocol:Mcp.V2026_07_28
         "https://modern.example.com/mcp")
  in
  (match refused_result with
   | Ok client ->
       wait_until "listen kinds cleared" (fun () ->
           client.Mcp_remote.listen_kinds = [])
   | Error _ -> ());
  let refused_client =
    match show_connect "listen_refused" refused_result with
    | Some client -> client
    | None -> failwith "listen_refused connect failed"
  in
  drain ();
  show_list "listen_refused.kinds_after" refused_client.Mcp_remote.listen_kinds;
  Mcp_remote.close refused_client;
  drain ();
  (* listen closed by the server: backoff, changed callbacks,
     respawn; the second stream acks and holds. *)
  push_spawn_sse 200 []
    [ result_event 1
        "{\"supportedVersions\":[\"2026-07-28\"],\"capabilities\":{\"tools\":{\"listChanged\":true},\"prompts\":{\"listChanged\":true}}}" ];
  push_spawn_sse 200 [] [ result_event 2 "{}" ];
  push_spawn_sse ~hold:true 200 []
    [ "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/subscriptions/acknowledged\"}" ];
  let closed_result =
    Mcp_remote.connect_remote_ex
      ~on_tools_changed:(changed_callback "tools")
      ~on_prompts_changed:(changed_callback "prompts")
      ~directory:"/work" ~name:"msrv" ~global_timeout:None
      (mk_remote ~protocol:Mcp.V2026_07_28
         "https://modern.example.com/mcp")
  in
  wait_until "listen respawn" (fun () ->
      log_count "subscriptions/listen" >= 2);
  (match closed_result with
   | Ok client ->
       wait_until "listen ack" (fun () ->
           client.Mcp_remote.listen_backoff_ms = 1_000)
   | Error _ -> ());
  let closed_client =
    match show_connect "listen_closed" closed_result with
    | Some client -> client
    | None -> failwith "listen_closed connect failed"
  in
  (* changed callbacks fire before the respawn, in kind order *)
  drain ();
  show_list "listen_closed.kinds_after" closed_client.Mcp_remote.listen_kinds;
  show_int "listen_closed.backoff_after"
    closed_client.Mcp_remote.listen_backoff_ms;
  Mcp_remote.close closed_client;
  drain ()

let () =
  section_pure ();
  section_oauth ();
  section_http ();
  section_connect_legacy ();
  section_connect_modern ();
  section_connect_failures ();
  section_streams ();
  Http_engine.reap_children ()
