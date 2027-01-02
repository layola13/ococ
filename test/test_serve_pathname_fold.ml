(* serve request-site pathname: duplicate-slash folding.
   Original basis (read-only text, ~/workspace/opencode v2.5.1;
   alignment baseline v2.6.6, version-diff residual noted):
   server/src/request-site.ts requestPathname(url):
     withoutOrigin = url.startsWith("/") ? url
       : url.replace(/^[^/]*\/\/[^/]*/, "")
     raw = withoutOrigin.split(/[?;#]/, 1)[0]
     try decodeURI(raw).replace(/\/+/g, "/")
     catch raw.replace(/\/+/g, "/")
   rejected() then lowercases and tests /api, /api/... with the
   artifact-view exemption. decodeURI leaves reserved escapes
   (%2F %3F %23 %3B ...) encoded and throws on malformed or
   invalid-UTF-8 escapes, in which case nothing is decoded.
   The live serve path (Http_server.request_site_rejected) and
   the Service mirror must both follow this: //api/... is an
   API path for cross-site purposes even though routing also
   collapses leading slashes (par162), and /api%2f... is not.
   Failures are collected so the red-probe count is visible. *)

open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let nav =
  [ ("sec-fetch-site", "cross-site"); ("sec-fetch-mode", "navigate") ]

(* Live path: parse a raw request target, then the site check. *)
let live_rejected target =
  let raw =
    Printf.sprintf
      "GET %s HTTP/1.1\r\nhost: localhost:4096\r\n\
       sec-fetch-site: cross-site\r\nsec-fetch-mode: navigate\r\n\r\n"
      target
  in
  match Http_server.parse_request raw with
  | Ok request -> Http_server.request_site_rejected request
  | Error message -> failwith ("parse " ^ target ^ ": " ^ message)

let service_rejected url =
  Service.request_site_rejected ~url ~headers:nav ()

let () =
  (* --- live serve path --- *)
  (* duplicate slashes fold into the API prefix *)
  check "live //api/info rejected" (live_rejected "//api/info");
  check "live ///api//info rejected" (live_rejected "///api//info");
  check "live /api//info rejected" (live_rejected "/api//info");
  check "live //api/ rejected" (live_rejected "//api/");
  check "live //API/info rejected" (live_rejected "//API/info");
  (* percent-encoded first segment decodes (decodeURI) *)
  check "live /%61pi/info rejected" (live_rejected "/%61pi/info");
  check "live //%61pi/info rejected" (live_rejected "//%61pi/info");
  (* ; and # terminate the pathname like ? does *)
  check "live /api;foo=1 rejected" (live_rejected "/api;foo=1");
  check "live /api#foo rejected" (live_rejected "/api#foo");
  check "live //api/info?x=//evil rejected"
    (live_rejected "//api/info?x=//evil");
  (* artifact view exemption survives folding *)
  check "live artifact view allowed"
    (not
       (live_rejected "/api/experimental/artifacts/art_1/view/index.html"));
  check "live artifact // allowed"
    (not (live_rejected "/api//experimental/artifacts/art_1/view/"));
  check "live artifact leading // allowed"
    (not (live_rejected "//api/experimental/artifacts/art_1/view"));
  (* guards: not API paths *)
  check "live //a:b/api/info allowed" (not (live_rejected "//a:b/api/info"));
  check "live /foo//api/info allowed" (not (live_rejected "/foo//api/info"));
  check "live /foo;/api/info allowed" (not (live_rejected "/foo;/api/info"));
  check "live /foo?next=/api/info allowed"
    (not (live_rejected "/foo?next=/api/info"));
  (* %2F is reserved: decodeURI keeps it, no folding into /api/ *)
  check "live /api%2finfo allowed" (not (live_rejected "/api%2finfo"));
  check "live /api%2Finfo allowed" (not (live_rejected "/api%2Finfo"));
  (* malformed escape: decodeURI throws, nothing decodes *)
  check "live /%61pi/%zz allowed" (not (live_rejected "/%61pi/%zz"));
  (* --- Service mirror (original unit-test surface) --- *)
  check "service //api/machine/read rejected"
    (service_rejected "//api/experimental/machine/file/read");
  check "service ///api//path rejected" (service_rejected "///api//path");
  check "service /API/path rejected" (service_rejected "/API/path");
  check "service /%61pi/path rejected" (service_rejected "/%61pi/path");
  check "service /api;foo=1 rejected" (service_rejected "/api;foo=1");
  check "service traversal rejected"
    (service_rejected
       "/api/fs/read/../../../api/experimental/artifacts/art_1/view/");
  check "service //a:b/api/info allowed"
    (not (service_rejected "//a:b/api/info"));
  check "service artifact view allowed"
    (not (service_rejected "/api/experimental/artifacts/art_1/view/"));
  (* decodeURI reserved escapes stay encoded *)
  check "service /api%2finfo allowed" (not (service_rejected "/api%2finfo"));
  check "service /api%3finfo allowed" (not (service_rejected "/api%3finfo"));
  (* malformed / invalid UTF-8: whole decode falls back to raw *)
  check "service /%61pi/%zz allowed" (not (service_rejected "/%61pi/%zz"));
  check "service /%61pi/%ff allowed" (not (service_rejected "/%61pi/%ff"));
  check "service /%61pi/%ed%a0%80 allowed"
    (not (service_rejected "/%61pi/%ed%a0%80"));
  check "service /%61pi/caf%C3%A9 rejected"
    (service_rejected "/%61pi/caf%C3%A9");
  (* origin strip is anchored: ^[^/]*//[^/]* only *)
  check "service http://host//api/info rejected"
    (service_rejected "http://host//api/info");
  check "service foo/bar//api/info allowed"
    (not (service_rejected "foo/bar//api/info"));
  check "service a/b//c/api/info allowed"
    (not (service_rejected "a/b//c/api/info"));
  if !failures = [] then
    Printf.printf "test_serve_pathname_fold ok (%d checks)\n" !total
  else begin
    Printf.printf "test_serve_pathname_fold FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
