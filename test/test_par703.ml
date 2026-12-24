open Ocaml_opencode_lib

(* par703 dialogs/connect/model: auth login target URL detection
   (auth.rs is_web_url over api-types js.rs parse_url). A target
   that parses as an http(s) URL names a provider to discover --
   scheme case, surrounding C0/space, embedded tab/LF/CR, and
   backslash or missing slashes read as the WHATWG parser reads
   them. A non-ASCII special-scheme host errors naming the
   target, whatever the scheme, before any discovery or load.
   Anything else that does not parse, or parses under another
   scheme, is an integration name. *)

let check name condition =
  if not condition then failwith ("failed: " ^ name)

let expect_web name target expected =
  match Auth_login.is_web_url target with
  | Ok value -> check name (value = expected)
  | Error message -> failwith (name ^ ": unexpected error " ^ message)

let expect_host_error target =
  let expected =
    target
    ^ ": a host name must be ASCII; write an international name in its \
       punycode (xn--) form"
  in
  match Auth_login.is_web_url target with
  | Error message -> check ("host error " ^ target) (message = expected)
  | Ok _ -> failwith ("expected host error: " ^ target)

let key_method = Auth_login.Key_method { label = None; form = None }

let integration id =
  {
    Auth_login.id;
    name = id;
    metadata_source = None;
    experimental_status = None;
    methods = [ key_method ];
    connections = [];
  }

let discovered = ref []
let loads = ref 0

let client integrations =
  {
    Auth_login.load_integrations =
      (fun () ->
        incr loads;
        Ok integrations);
    wellknown_add =
      (fun url ->
        discovered := url :: !discovered;
        Ok ());
    connect_key = (fun ~integration_id:_ ~key:_ ~answer:_ -> Ok ());
    connect_external =
      (fun ~integration_id:_ ~method_id:_ ~answer:_ -> Ok ());
    oauth_connect =
      (fun ~integration_id:_ ~method_id:_ ~answer:_ ~label:_ ->
        Error "not implemented");
    oauth_status =
      (fun ~integration_id:_ ~attempt_id:_ -> Ok Auth_login.Complete);
    oauth_complete = (fun ~integration_id:_ ~attempt_id:_ ~code:_ -> Ok ());
    oauth_cancel = (fun ~integration_id:_ ~attempt_id:_ -> ());
    command_connect =
      (fun ~integration_id:_ ~method_id:_ -> Error "not implemented");
    command_status =
      (fun ~integration_id:_ ~attempt_id:_ -> Ok Auth_login.Command_complete);
    command_cancel = (fun ~integration_id:_ ~attempt_id:_ -> ());
    select_integration = (fun _ -> Error "no picker");
    select_method = (fun _ -> Error "no picker");
    prompt_secret = (fun _ -> Ok "sk-test");
    prompt_code = (fun _ -> Ok "code-1");
    prompt_field = (fun _ -> Error "no field prompt");
    sleep_ms = (fun _ -> ());
    emit = (fun _ -> ());
  }

let login target integrations =
  discovered := [];
  loads := 0;
  Auth_login.login (client integrations)
    {
      Auth_login.target = Some target;
      method_target = None;
      answers = [];
      interactive = true;
    }

let () =
  (* parses as http(s): discovery targets *)
  List.iter
    (fun target -> expect_web ("web " ^ target) target true)
    [
      "https://xn--bcher-kva.example";
      "HTTPS://example.com";
      "Http://example.com/path";
      " https://example.com ";
      "\x01https://example.com\x1f";
      "htt\tps://example.com";
      "https:example.com";
      "https:\\\\example.com";
      "https:/\\/example.com";
      "http://user@example.com:8080/x?y#z";
      "http://127.0.0.1:4000";
    ];
  (* names, other schemes, and unparseable URLs *)
  List.iter
    (fun target -> expect_web ("not web " ^ target) target false)
    [
      "anthropic";
      "ftp://example.com";
      "ws://example.com";
      "file:///tmp/provider";
      "example.com";
      "https://";
      "https:///";
      "http://exa mple.com";
      "http://example.com:99999";
      "http://999.1.1.1";
      "https://[foo]";
    ];
  (* non-ASCII special-scheme hosts error, any scheme *)
  List.iter expect_host_error
    [
      "https://bücher.example";
      "https://Bücher.example";
      "https://%42%C3%BCcher.example";
      "ftp://bücher.example";
      "ws://bücher.example";
    ];
  (* the login flow discovers an uppercase-scheme target, raw *)
  let target = "HTTPS://example.com" in
  (match login target [ integration target ] with
   | Ok () -> check "uppercase discovered" (!discovered = [ target ])
   | Error message -> failwith ("uppercase login: " ^ message));
  (* a non-ASCII host errors before discovery and before loading *)
  let target = "https://bücher.example" in
  (match login target [ integration target ] with
   | Error message ->
       check "host error message"
         (message
          = target
            ^ ": a host name must be ASCII; write an international name \
               in its punycode (xn--) form");
       check "host error no discovery" (!discovered = []);
       check "host error no load" (!loads = 0)
   | Ok () -> failwith "non-ascii host login should fail");
  (* an unparseable URL is an integration name, not a discovery *)
  (match login "https:///" [] with
   | Error message ->
       check "unparseable name"
         (message = "Integration not found: https:///");
       check "unparseable no discovery" (!discovered = [])
   | Ok () -> failwith "unparseable login should fail");
  (* another scheme resolves as a name without discovery *)
  let target = "ftp://example.com" in
  (match login target [ integration target ] with
   | Ok () -> check "ftp no discovery" (!discovered = [])
   | Error message -> failwith ("ftp login: " ^ message));
  print_endline "test_par703 ok"
