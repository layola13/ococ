(* par811: the rest of the internal pseudo-header family must
   not survive parse as client input, and server-set pseudo
   headers must not be forwarded to a plugin-web upstream.

   Original (read-only text, local clone): none of the
   replica's pseudo headers exist in packages/; they are
   internal state carried in the header list. par808-par810
   dropped the client copies of x-original-method,
   x-expect-unread, x-raw-path, x-ococ-remote-loopback and
   x-http-version at parse. The remaining markers were never
   filtered on the request side: a client could send
   x-plugin-web-spliced / -secret / -loopback / -authorized /
   -host-port / -fallthrough and the response-side markers
   x-no-content-length / x-no-compress / x-chunked /
   x-preflight / x-connection-close-first, and they stayed in
   request.headers -- visible to every header-list consumer
   and forwarded verbatim to the plugin upstream by
   Plugin_web_proxy.forward_headers (which only stripped
   the x-plugin-web- prefix). Symmetrically, forward_headers passed the
   server-set x-raw-path, x-http-version, x-original-method
   and x-expect-unread through to the upstream, so the plugin
   backend saw internal markers the original never sends.
   The one x-plugin-web- header that is genuine inbound
   input is x-plugin-web-dispatch, the plugin backend's
   callback credential; it must keep working. Failures are
   collected so the red count shows. *)

open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name condition =
  incr total;
  if not condition then failures := name :: !failures

let parse raw =
  match Http_server.parse_request raw with
  | Ok request -> request
  | Error message -> failwith message

let entry : Plugin_web_proxy.entry =
  {
    id = "probe";
    enabled = true;
    upstream_port = 9;
    pid = None;
    secret = "probe-secret-0123456789";
    prefixes = [ "/probe" ];
    auth_prefixes = [];
    gated_prefixes = [];
    ws_paths = [];
    root_redirect = None;
    credential = None;
    token_exchange = None;
  }

let client_forgeable =
  [
    "x-plugin-web-spliced";
    "x-plugin-web-secret";
    "x-plugin-web-loopback";
    "x-plugin-web-authorized";
    "x-plugin-web-host-port";
    "x-plugin-web-fallthrough";
    "x-no-content-length";
    "x-no-compress";
    "x-chunked";
    "x-preflight";
    "x-connection-close-first";
  ]

let server_set =
  [
    "x-raw-path";
    "x-http-version";
    "x-original-method";
    "x-expect-unread";
    "x-ococ-remote-loopback";
  ]

let () =
  (* Guards: ordinary headers and the dispatch credential
     survive parse; server-set values are still recorded. *)
  let plain =
    parse
      "GET /api/health HTTP/1.1\r\nhost: localhost\r\n\
       x-custom: keep\r\nx-plugin-web-dispatch: abc\r\n\r\n"
  in
  check "ordinary header kept"
    (Http_server.header plain "x-custom" = Some "keep");
  check "dispatch credential kept"
    (Http_server.header plain "x-plugin-web-dispatch" = Some "abc");
  check "server raw-path recorded"
    (Http_server.header plain "x-raw-path" = Some "/api/health");
  check "server version recorded"
    (Http_server.header plain "x-http-version" = Some "HTTP/1.1");
  (* The spoof: every remaining internal marker sent by the
     client must be gone after parse (case variants too). *)
  let forged_head =
    String.concat ""
      (List.map (fun name -> name ^ ": forged\r\n") client_forgeable)
  in
  let spoof =
    parse
      ("GET /api/health HTTP/1.1\r\nhost: localhost\r\n" ^ forged_head
     ^ "X-No-Compress: forged\r\nX-Plugin-Web-Spliced: forged\r\n\r\n")
  in
  List.iter
    (fun name ->
      check ("parse drops " ^ name)
        (Http_server.header spoof name = None))
    client_forgeable;
  check "spoof keeps ordinary routing"
    (spoof.path = "/api/health" && spoof.method_ = "GET");
  (* Forwarding: neither client-forged markers nor server-set
     pseudo headers reach the plugin upstream; the injected
     x-plugin-web- trust headers and ordinary headers do. *)
  let forwarded =
    Plugin_web_proxy.forward_headers entry
      ~headers:
        (spoof.headers
        @ List.map (fun name -> (name, "server")) server_set
        @ [ ("x-plugin-web-dispatch", "abc") ])
      ~loopback:true ~authorized:false ~host_port:(Some 4321)
  in
  List.iter
    (fun name ->
      check ("forward drops " ^ name)
        (not (List.mem_assoc name forwarded)))
    (List.filter
       (fun name ->
         not
           (List.mem name
              [
                "x-plugin-web-secret";
                "x-plugin-web-loopback";
                "x-plugin-web-authorized";
                "x-plugin-web-host-port";
              ]))
       client_forgeable
    @ server_set);
  List.iter
    (fun name ->
      check ("forward single injected " ^ name)
        (List.length (List.filter (fun (n, _) -> n = name) forwarded)
        = 1))
    [
      "x-plugin-web-secret";
      "x-plugin-web-loopback";
      "x-plugin-web-authorized";
      "x-plugin-web-host-port";
    ];
  check "forward keeps dispatch out"
    (not (List.mem_assoc "x-plugin-web-dispatch" forwarded));
  check "forward injects secret"
    (List.assoc_opt "x-plugin-web-secret" forwarded
    = Some "probe-secret-0123456789");
  check "forward injects loopback"
    (List.assoc_opt "x-plugin-web-loopback" forwarded = Some "1");
  check "forward injects authorized"
    (List.assoc_opt "x-plugin-web-authorized" forwarded = Some "0");
  check "forward injects host port"
    (List.assoc_opt "x-plugin-web-host-port" forwarded = Some "4321");
  check "forward keeps host out"
    (not (List.mem_assoc "host" forwarded));
  if !failures = [] then
    Printf.printf "test_par811 ok (%d checks)\n" !total
  else begin
    Printf.printf "test_par811 FAIL %d/%d: %s\n" (List.length !failures)
      !total
      (String.concat ", " (List.rev !failures));
    exit 1
  end
