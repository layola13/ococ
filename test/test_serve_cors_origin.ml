(* serve CORS opencode origin: exact label shape.
   Original basis (read-only text, ~/workspace/opencode v2.5.1;
   alignment baseline v2.6.6, version-diff residual noted):
   server/src/cors.ts isAllowedCorsOrigin allows an opencode
   origin only via /^https:\/\/([a-z0-9-]+\.)*opencode\.ai$/ --
   every subdomain label is non-empty [a-z0-9-]+. Empty labels
   (leading dot, doubled dot, trailing dot before the suffix)
   are not allowed origins: no CORS echo, and request-site.ts
   rejects a cross-site request carrying one.
   Failures are collected so the red-probe count is visible. *)

open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let request_of headers =
  match
    Http_server.parse_request
      (Printf.sprintf "GET /api/session HTTP/1.1\r\nhost: localhost:4096\r\n%s\r\n"
         headers)
  with
  | Ok request -> request
  | Error message -> failwith message

let echoed origin =
  Http_server.cors_headers (request_of ("origin: " ^ origin ^ "\r\n"))
  |> List.assoc_opt "access-control-allow-origin"

let () =
  let allowed =
    [
      "https://opencode.ai";
      "https://app.opencode.ai";
      "https://a-b1.c2.opencode.ai";
      "https://-.opencode.ai";
      "http://localhost:5173";
      "tauri://localhost";
    ]
  in
  let rejected =
    [
      (* empty labels: the gap *)
      "https://.opencode.ai";
      "https://a..opencode.ai";
      "https://.a.opencode.ai";
      "https://a.b..opencode.ai";
      "https://..opencode.ai";
      (* shape guards that must stay rejected *)
      "https://app.opencode.ai:443";
      "https://app.opencode.ai.";
      "https://app_opencode.ai";
      "https://APP.opencode.ai";
      "http://app.opencode.ai";
      "https://opencode.ai.evil.example";
      "https://evilopencode.ai";
    ]
  in
  List.iter
    (fun origin ->
      check ("echo allowed " ^ origin) (echoed origin = Some origin);
      check ("service allowed " ^ origin)
        (Service.is_allowed_cors_origin (Some origin)))
    allowed;
  List.iter
    (fun origin ->
      check ("no echo " ^ origin) (echoed origin = None);
      check ("service rejected " ^ origin)
        (not (Service.is_allowed_cors_origin (Some origin))))
    rejected;
  (* request-site: a cross-site request from an empty-label
     origin is rejected; a real subdomain passes *)
  let cross_site origin =
    Http_server.request_site_rejected
      (request_of
         ("sec-fetch-site: cross-site\r\norigin: " ^ origin ^ "\r\n"))
  in
  check "cross-site empty-label rejected"
    (cross_site "https://a..opencode.ai");
  check "cross-site leading-dot rejected"
    (cross_site "https://.opencode.ai");
  check "cross-site real subdomain passes"
    (not (cross_site "https://app.opencode.ai"));
  if !failures = [] then
    Printf.printf "test_serve_cors_origin ok (%d checks)\n" !total
  else begin
    Printf.printf "test_serve_cors_origin FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
