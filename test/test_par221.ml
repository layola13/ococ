(* par221: Web bundle feature gaps (Batch 15) — attachments /
   @mentions, diff/review panel, file browser, terminal, model
   variant picker, session rename/fork/revert/export/archive,
   settings, rich part rendering, lite service worker, theme.
   Endpoints already existed; this locks the bundle seams that
   call them (live-probed against serve on 127.0.0.1). *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par221: " ^ name)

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
  let asset name =
    match List.assoc_opt name Web_bundle.files with
    | Some body -> body
    | None -> failwith ("par221: missing bundle asset " ^ name)
  in
  let app = asset "assets/app.js" in
  List.iter
    (fun marker -> check ("app.js " ^ marker) (contains app marker))
    [
      (* attachments + @mentions *)
      "addAttachmentFiles";
      "readAsDataURL";
      "mentionFiles";
      "/api/fs/find?query=";
      "pickMention";
      "dataTransfer";
      "clipboardData";
      (* diff / files panels *)
      "loadDiffPanel";
      "/diff`";
      "loadFilesPanel";
      "/api/fs/list";
      "/api/fs/read/";
      "viewFile";
      (* terminal *)
      "loadTerminalPanel";
      "/api/pty";
      "connect-token";
      "x-opencode-ticket";
      "new WebSocket";
      "stripAnsi";
      (* variant picker *)
      "renderVariants";
      "model.variant";
      (* session actions *)
      "renameSession";
      "forkSession";
      "/fork`";
      "exportSession";
      "/api/experimental/session/";
      "archiveSession";
      "stageRevert";
      "/revert/stage";
      "/revert/commit";
      "data-revert";
      "data-fork";
      (* settings + theme + service worker *)
      "loadSettingsPanel";
      "/api/config";
      "/api/experimental/config";
      "opencode-web-theme";
      "serviceWorker";
      "/sw.js";
      (* rich rendering *)
      "attachmentsHtml";
      "fileChipHtml";
      "toolContentHtml";
      "compaction";
      "agent-switched";
      "model-switched";
    ];
  let css = asset "assets/app.css" in
  List.iter
    (fun marker -> check ("css " ^ marker) (contains css marker))
    [ "[data-theme=light]"; "prefers-color-scheme:light"; ".panel";
      ".mention-list"; ".term"; ".chips" ];
  (* service worker: shell-only cache, API network-only, and the
     server actually serves it as a static asset. *)
  let sw = asset "sw.js" in
  List.iter
    (fun marker -> check ("sw " ^ marker) (contains sw marker))
    [ "opencode-web-v1"; "/api/"; "navigate"; "skipWaiting" ];
  check "sw static" (Server9.is_static_asset_path "sw.js");
  (match Http_server.web_ui_response (request_of "GET" "/sw.js") with
   | Some response ->
       check "sw 200" (response.Http_server.status = 200);
       check "sw body" (contains response.Http_server.body "opencode-web-v1")
   | None -> failwith "par221: sw.js no response");
  (* still lightweight *)
  check "bundle under 128KiB" (Web_bundle.total_bytes < 128 * 1024);
  check "bundle grew" (Web_bundle.total_bytes > 47835);
  print_endline "test_par221 ok"
