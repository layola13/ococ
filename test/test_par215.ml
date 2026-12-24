(* par215: Web UI wrap-up (Batch 11).
   1. web-ui.ts static-asset set completed: plugins/ prefix,
      chunk-loader.js / split-manifest.json / terminal.wasm,
      split-chunk wasm pattern, favicon.ico not static.
   2. Bundle seams: pairing/URL credentials, ?session= deep
      link, queue/steer delivery, typed form fields, pending
      restore, index/manifest PWA metadata. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par215: " ^ name)

let contains haystack needle =
  let hl = String.length haystack and nl = String.length needle in
  let rec go i =
    i + nl <= hl && (String.sub haystack i nl = needle || go (i + 1))
  in
  nl = 0 || go 0

let request_of method_ path =
  match
    Http_server.parse_request
      (Printf.sprintf "%s %s HTTP/1.1\r\nhost: localhost\r\n\r\n" method_
         path)
  with
  | Ok request -> request
  | Error message -> failwith message

let () =
  Http_server.register_web_assets ~files:Web_bundle.files ~brotli:[];
  (* 1. static set *)
  let static = Server9.is_static_asset_path in
  check "plugins prefix" (static "plugins/foo.psbcpack");
  check "chunk-loader" (static "chunk-loader.js");
  check "split-manifest" (static "split-manifest.json");
  check "terminal wasm" (static "terminal.wasm");
  check "split chunk" (static "editor.0123456789ab.wasm");
  check "split chunk tagged" (static "editor-x.v2.0123456789ab.wasm");
  check "split chunk short hash"
    (not (static "editor.0123456789a.wasm"));
  check "split chunk upper hash"
    (not (static "editor.0123456789AB.wasm"));
  check "split chunk two tags"
    (not (static "a.b.c.0123456789ab.wasm"));
  check "split chunk bad name" (not (static "-a.0123456789ab.wasm"));
  check "favicon not static" (not (static "favicon.ico"));
  check "session route not static" (not (static "session/abc"));
  check "psbcpack mime"
    (Server9.asset_content_type "plugins/x.psbcpack"
     = "application/octet-stream");

  (* Missing static assets 404 no-store instead of SPA HTML,
     including the newly covered names (Rune bundle mount). *)
  List.iter
    (fun path ->
      match Http_server.web_ui_response (request_of "GET" path) with
      | Some response ->
          check ("404 " ^ path) (response.Http_server.status = 404);
          check
            ("no-store " ^ path)
            (List.assoc_opt "cache-control" response.Http_server.headers
             = Some "no-store")
      | None -> failwith ("par215: no web response for " ^ path))
    [
      "/plugins/missing.psbcpack";
      "/chunk-loader.js";
      "/split-manifest.json";
      "/terminal.wasm";
      "/editor.0123456789ab.wasm";
    ];
  (* favicon.ico still serves the synthesized icon. *)
  (match Http_server.web_ui_response (request_of "GET" "/favicon.ico") with
   | Some response -> check "favicon 200" (response.Http_server.status = 200)
   | None -> failwith "par215: favicon no response");

  (* 2. bundle seams *)
  let asset name =
    match List.assoc_opt name Web_bundle.files with
    | Some body -> body
    | None -> failwith ("par215: missing bundle asset " ^ name)
  in
  let app = asset "assets/app.js" in
  List.iter
    (fun marker ->
      check ("app.js " ^ marker) (contains app marker))
    [
      "extractUrlAuth";
      "/auth/connect/";
      "opencode-rune.signin";
      "opencode-rune.session-token";
      "deepLinkSessionId";
      "parentID=null&archived=false&order=desc&limit=500";
      {|delivery: mode|};
      {|"queue"|};
      "data-choice";
      "_custom";
      "restorePending";
      "/permission`";
      "/form`";
    ];
  let index = asset "index.html" in
  List.iter
    (fun marker -> check ("index " ^ marker) (contains index marker))
    [
      {|name="referrer" content="no-referrer"|};
      {|name="color-scheme" content="light dark"|};
      "#fafafa";
      "#080808";
      "apple-mobile-web-app-title";
      {|crossorigin="use-credentials"|};
      "You need to enable JavaScript to run this app.";
    ];
  let manifest = asset "manifest.webmanifest" in
  List.iter
    (fun marker -> check ("manifest " ^ marker) (contains manifest marker))
    [
      {|"id":"./"|};
      {|"scope":"./"|};
      "display_override";
      "color_scheme_dark";
      "New session";
    ];
  check "bundle bytes" (Web_bundle.total_bytes > 37717);
  print_endline "test_par215 ok"
