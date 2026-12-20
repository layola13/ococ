(* mcp_remote differential oracle: drives the real
   lib/mcp_remote.ml + real lib/json.ml + real lib/stream.ml
   over verbatim stub faces (mcp/credential/auth_login/
   provider_bedrock/message) and the scripted http_engine
   stub. The SLA harness mirrors every scenario into MrHost.
   Output is deterministic: no pids, wall clock, deadlines or
   urandom bytes are printed (random state/verifier are
   shape-checked only). *)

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

let () =
  section_pure ();
  Http_engine.reap_children ()
