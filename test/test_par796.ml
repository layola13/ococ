(* par796: serve server.connect redirect encoding exactness.
   Original basis (read-only text, ~/workspace/opencode v2.5.1;
   alignment baseline v2.6.6, version-diff residual noted):
   server/src/handlers/server.ts server.connect, browser
   navigation branch:
     HttpServerResponse.redirect(`/#pair=${encodeURIComponent(code)}`)
       .pipe(setHeader("cache-control", "no-store"))
   encodeURIComponent leaves A-Za-z0-9 and - _ . ! ~ * ' ( )
   literal and percent-encodes every other byte of the UTF-8
   form. The code is the router-decoded path parameter, so a
   code carrying &, =, +, ;, @, : or non-ASCII must not reach
   the Location header raw. Failures are collected so the
   red-probe count is visible. *)

open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let state = Server_gap.make_state ()

let connect target accept =
  let raw =
    Printf.sprintf
      "GET %s HTTP/1.1\r\nhost: localhost:4096\r\naccept: %s\r\n\r\n"
      target accept
  in
  match Http_server.parse_request raw with
  | Ok request -> Http_server.handle ~handler:(Server_gap.handler state) request
  | Error message -> failwith ("parse " ^ target ^ ": " ^ message)

let location target =
  let resp = connect target "text/html" in
  (resp.Http_server.status, List.assoc_opt "location" resp.headers,
   List.assoc_opt "cache-control" resp.headers)

let () =
  (* plain base64url code: unchanged *)
  check "plain code redirect"
    (location "/auth/connect/AbC-123_xYz"
     = (302, Some "/#pair=AbC-123_xYz", Some "no-store"));
  (* encodeURIComponent unreserved marks stay literal *)
  check "unreserved marks literal"
    (location "/auth/connect/a!~*'().-_" 
     = (302, Some "/#pair=a!~*'().-_", Some "no-store"));
  (* reserved characters in the decoded code are encoded *)
  check "amp equals encoded"
    (location "/auth/connect/a&b=c"
     = (302, Some "/#pair=a%26b%3Dc", Some "no-store"));
  check "plus semi at colon encoded"
    (location "/auth/connect/a+b;c@d:e"
     = (302, Some "/#pair=a%2Bb%3Bc%40d%3Ae", Some "no-store"));
  check "dollar comma slash encoded"
    (location "/auth/connect/a$b,c%2Fd"
     = (302, Some "/#pair=a%24b%2Cc%2Fd", Some "no-store"));
  check "question hash encoded"
    (location "/auth/connect/a%3Fb%23c"
     = (302, Some "/#pair=a%3Fb%23c", Some "no-store"));
  check "space encoded"
    (location "/auth/connect/a%20b"
     = (302, Some "/#pair=a%20b", Some "no-store"));
  (* non-ASCII: UTF-8 bytes percent-encoded, uppercase hex *)
  check "bmp encoded utf8"
    (location "/auth/connect/%E4%B8%AD"
     = (302, Some "/#pair=%E4%B8%AD", Some "no-store"));
  check "lowercase escape normalized"
    (location "/auth/connect/%e4%b8%ad"
     = (302, Some "/#pair=%E4%B8%AD", Some "no-store"));
  (* guards: non-browser accept does not redirect *)
  let resp = connect "/auth/connect/a&b=c" "application/json" in
  check "json accept no redirect" (resp.Http_server.status = 401);
  if !failures = [] then
    Printf.printf "test_par796 ok (%d checks)\n" !total
  else begin
    Printf.printf "test_par796 FAIL %d/%d\n" (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
