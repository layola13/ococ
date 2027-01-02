(* par801: FSUtil.mimeType lookup breadth on serve file reads.

   Original (read-only text, ~/workspace/opencode, clone 2.5.1
   vs aligned 2.6.6): util/src/fs-util.ts mimeType(p) is
   lookup(p) || "application/octet-stream" with lookup from
   the mime-types package (mime-db), and core/src/artifact.ts
   detectFileMime uses the same lookup, falling back to
   Mime.detect(bytes) only when lookup misses. fs.read
   (core/src/filesystem.ts) and machine fileRead pass
   FSUtil.mimeType(name) into ContentHeaders.download, which
   downgrades text/html, text/javascript, application/
   (x-)javascript and [/+]xml types to text/plain;
   charset=utf-8.

   The replica answered those reads from
   Mime.extension_media_type, which is the ai media-type
   EXTENSIONS table (25 media extensions, correct for
   attachments) -- so .html/.js/.svg/.css/.json/.zip/.wasm
   and friends all went out application/octet-stream instead
   of the lookup mime (or its download downgrade), and the
   artifact view had no Mime.detect fallback either. The
   attachment table itself must NOT grow: fileMediaType for
   an .html stays undefined in the original. Failures are
   collected so the red count shows. *)

open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name condition =
  incr total;
  if not condition then failures := name :: !failures

let write_file path text =
  let oc = open_out_bin path in
  output_string oc text;
  close_out oc

let () =
  let dir = Filename.temp_file "par801-" "" in
  Unix.unlink dir;
  Unix.mkdir dir 0o755;
  let files =
    [
      ("page.html", "<h1>x</h1>");
      ("UPPER.HTML", "<h1>x</h1>");
      ("app.js", "let x = 1");
      ("script.mjs", "let x = 1");
      ("icon.svg", "<svg/>");
      ("doc.xml", "<x/>");
      ("style.css", "a { color: red }");
      ("data.json", "{}");
      ("archive.zip", "PK\003\004");
      ("mod.wasm", "\000asm");
      ("favicon.ico", "\000\000\001\000");
      ("photo.bmp", "BMxxxx");
      ("sheet.xlsx", "PK\003\004");
      ("font.woff2", "wOF2");
      ("img.tiff", "II*\000");
      ("notes.unknownext", "hi");
      ("noext", "hi");
    ]
  in
  List.iter
    (fun (name, body) -> write_file (Filename.concat dir name) body)
    files;
  let state = Server_gap.make_state ~directory:dir () in
  Server_gap.set_flags state
    (Json.Object [ ("artifacts", Json.Bool true) ]);
  Server_gap.seed state "artifact"
    [
      Json.Object
        [
          ( "info",
            Json.Object
              [
                ("id", Json.String "art_mime801");
                ("provider", Json.String "local");
                ("title", Json.String "Mime 801");
                ("entry", Json.String "index.html");
                ("url", Json.String "/view/art_mime801");
                ( "time",
                  Json.Object
                    [
                      ("created", Json.Number "1000");
                      ("updated", Json.Number "1000");
                    ] );
              ] );
          ( "files",
            Json.Object
              [
                ("index.html", Json.String "<h1>x</h1>");
                ("app.js", Json.String "let x = 1");
                ("icon.svg", Json.String "<svg/>");
                ("style.css", Json.String "a { color: red }");
                ("data.json", Json.String "{}");
                ("blob.unknownext", Json.String "plain text body");
                ( "pic.unknownext",
                  Json.String "\137PNG\r\n\026\nrest" );
              ] );
          ("projectID", Json.String (Project_id.resolve dir));
          ("directory", Json.String dir);
        ];
    ];
  let call path =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "GET %s HTTP/1.1\r\nhost: localhost\r\ncontent-length: \
              0\r\n\r\n"
             path)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_gap.handler state) request
  in
  let header (r : Http_server.response) name =
    List.assoc_opt name r.headers
  in
  let fs_type name expected =
    let r = call ("/api/fs/read/" ^ name) in
    check
      (Printf.sprintf "fs.read %s status 200 (got %d)" name r.status)
      (r.status = 200);
    check
      (Printf.sprintf "fs.read %s content-type %s (got %s)" name expected
         (Option.value (header r "content-type") ~default:"<none>"))
      (header r "content-type" = Some expected)
  in
  (* Download downgrade: html/js/svg/xml never render as a page. *)
  fs_type "page.html" "text/plain; charset=utf-8";
  fs_type "UPPER.HTML" "text/plain; charset=utf-8";
  fs_type "app.js" "text/plain; charset=utf-8";
  fs_type "script.mjs" "text/plain; charset=utf-8";
  fs_type "icon.svg" "text/plain; charset=utf-8";
  fs_type "doc.xml" "text/plain; charset=utf-8";
  (* Lookup mime passes through download unchanged. *)
  fs_type "style.css" "text/css";
  fs_type "data.json" "application/json";
  fs_type "archive.zip" "application/zip";
  fs_type "mod.wasm" "application/wasm";
  fs_type "favicon.ico" "image/vnd.microsoft.icon";
  fs_type "photo.bmp" "image/bmp";
  fs_type "sheet.xlsx"
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";
  fs_type "font.woff2" "font/woff2";
  fs_type "img.tiff" "image/tiff";
  (* Lookup miss stays octet-stream on fs.read. *)
  fs_type "notes.unknownext" "application/octet-stream";
  fs_type "noext" "application/octet-stream";
  (* Artifact view: lookup mime, charset on text/javascript/json,
     Mime.detect fallback on lookup miss. *)
  let view_type name expected =
    let r =
      call ("/api/experimental/artifacts/art_mime801/view/" ^ name)
    in
    check
      (Printf.sprintf "artifact %s status 200 (got %d)" name r.status)
      (r.status = 200);
    check
      (Printf.sprintf "artifact %s content-type %s (got %s)" name
         expected
         (Option.value (header r "content-type") ~default:"<none>"))
      (header r "content-type" = Some expected)
  in
  view_type "index.html" "text/html; charset=utf-8";
  view_type "app.js" "text/javascript; charset=utf-8";
  view_type "icon.svg" "image/svg+xml";
  view_type "style.css" "text/css; charset=utf-8";
  view_type "data.json" "application/json; charset=utf-8";
  view_type "blob.unknownext" "text/plain";
  view_type "pic.unknownext" "image/png";
  (* The ai attachment extension table does not grow. *)
  check "extension_media_type html still none"
    (Mime.extension_media_type "x.html" = None);
  check "file_media_type html still none"
    (Mime.file_media_type "<h1>x</h1>" "x.html" = None);
  if !failures = [] then
    Printf.printf "test_par801 ok (%d checks)\n" !total
  else begin
    Printf.printf "test_par801 FAIL %d/%d: %s\n"
      (List.length !failures) !total
      (String.concat ", " (List.rev !failures));
    exit 1
  end
