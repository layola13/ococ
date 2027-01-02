(* par797: serve isAllowedRequestOrigin / sameHost exactness.
   Original basis (read-only text, ~/workspace/opencode;
   alignment baseline v2.6.6, version-diff residual noted):
   server/src/cors.ts isAllowedRequestOrigin(input, host, opts):
     if (!input) return true            (* absent OR empty *)
     if (host && sameHost(input, host)) return true
     return isAllowedCorsOrigin(input, opts)
   sameHost is `new URL(origin).host === host` inside try/catch:
   the WHATWG URL parser normalizes the origin side (scheme and
   host lowercased, default port dropped, port leading zeros
   dropped, userinfo stripped, query/fragment terminate the
   authority, IPv4/IPv6 canonicalized) and throws on a missing
   scheme or an out-of-range/non-numeric port, while the Host
   header side is compared raw. Callers: request-site.ts
   rejected(), handlers/{pty,persistent-pty,mcp}.ts and
   handlers/experimental/browser-tunnel.ts origin checks.
   The replica compared the raw authority text, so a same-host
   origin spelled with uppercase host, a default port, userinfo,
   a query terminator, or a non-canonical IP was rejected
   (request-site 403 / WS connect 403), an empty Origin was
   rejected, and a scheme-less origin was accepted on the PTY
   surface. Failures are collected so the red count is visible. *)

open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

(* (origin, host, allowed) per cors.ts. Hosts here are never on
   the CORS allowlist, so sameHost alone decides. *)
let cases =
  [
    (* empty input is allowed, like absent *)
    ("", "example.com:4096", true);
    (* WHATWG host normalization on the origin side *)
    ("http://EXAMPLE.com:4096", "example.com:4096", true);
    ("HTTP://example.com:4096", "example.com:4096", true);
    ("http://example.com:80", "example.com", true);
    ("https://example.com:443", "example.com", true);
    ("ws://example.com:80", "example.com", true);
    ("wss://example.com:443", "example.com", true);
    ("http://example.com:080", "example.com", true);
    ("http://example.com:04096", "example.com:4096", true);
    ("http://example.com:", "example.com", true);
    ("http://user:pass@example.com:4096", "example.com:4096", true);
    ("http://example.com:4096/path?x#y", "example.com:4096", true);
    ("http://example.com:4096?x", "example.com:4096", true);
    ("http://example.com:4096#x", "example.com:4096", true);
    ("http://%65xample.com:4096", "example.com:4096", true);
    (* IP canonicalization *)
    ("http://127.000.0.1:4096", "127.0.0.1:4096", true);
    ("http://2130706433:4096", "127.0.0.1:4096", true);
    ("http://0x7f.1:4096", "127.0.0.1:4096", true);
    ("http://[0:0:0:0:0:0:0:1]:4096", "[::1]:4096", true);
    ("http://[::ffff:127.0.0.1]:4096", "[::ffff:7f00:1]:4096", true);
    (* URL constructor throws: not same-host *)
    ("example.com:4096", "example.com:4096", false);
    ("//example.com:4096", "example.com:4096", false);
    ("http://example.com:99999", "example.com:99999", false);
    ("http://example.com:40x96", "example.com:40x96", false);
    ("http://999.1.1.1:4096", "999.1.1.1:4096", false);
    ("null", "example.com", false);
    (* Host header side stays raw; wrong host/port still denied *)
    ("http://example.com:4096", "EXAMPLE.com:4096", false);
    ("http://example.com:4097", "example.com:4096", false);
    ("http://sub.example.com:4096", "example.com:4096", false);
    ("https://example.com:80", "example.com", false);
  ]

let handler _ _ _ =
  Some { Http_server.status = 200; headers = []; body = "{}" }

let request_site_status origin host =
  let request : Http_server.request =
    {
      method_ = "GET";
      path = "/api/info";
      query = [];
      headers =
        [
          ("sec-fetch-site", "cross-site");
          ("origin", origin);
          ("host", host);
        ];
      body = "";
    }
  in
  (Http_server.handle ~handler request).status

let pty_allowed origin host =
  let request : Http_server.request =
    {
      method_ = "GET";
      path = "/api/pty/pty_1/connect";
      query = [];
      headers = [ ("origin", origin); ("host", host) ];
      body = "";
    }
  in
  Pty_socket.origin_allowed request

let () =
  List.iter
    (fun (origin, host, allowed) ->
      check
        (Printf.sprintf "service %S vs %S" origin host)
        (Service.is_allowed_request_origin (Some origin) (Some host)
        = allowed);
      check
        (Printf.sprintf "request-site %S vs %S" origin host)
        (request_site_status origin host = if allowed then 200 else 403);
      check
        (Printf.sprintf "pty %S vs %S" origin host)
        (pty_allowed origin host = allowed))
    cases;
  (* absent origin / absent host keep their original answers *)
  check "service absent origin"
    (Service.is_allowed_request_origin None (Some "example.com"));
  check "service absent host denied"
    (not
       (Service.is_allowed_request_origin
          (Some "http://example.com:4096") None));
  check "service empty origin absent host"
    (Service.is_allowed_request_origin (Some "") None);
  check "service empty cors origin"
    (Service.is_allowed_cors_origin (Some ""));
  (match !failures with
  | [] -> Printf.printf "par797: %d checks passed\n" !total
  | failures ->
      Printf.printf "par797: %d/%d FAILED:\n" (List.length failures) !total;
      List.iter (Printf.printf "  %s\n") (List.rev failures);
      exit 1)
