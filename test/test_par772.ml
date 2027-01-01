(* par772: serve experimental.media.get (handlers/media.ts +
   core/session/blob.ts read). Original (read-only text,
   ~/workspace/opencode, clone 2.5.1 vs aligned 2.6.6): only a
   blob some message/inbox item still references is served --
   blob_v2 row with a blob_ref_v2 link, bytes from
   <data>/blobs/<hash>; failing that, a legacy blob row with a
   blob_ref link, bytes from its data column. Anything else is
   FileNotFoundError path=/api/experimental/media/<hash>
   "Media blob not found: <hash>". Served bytes carry
   cache-control private,max-age=31536000,immutable, etag
   "<hash>", content-disposition attachment, CSP, referrer-policy
   no-referrer, nosniff; content-type is the blob mime only for
   png/jpeg/gif/webp, else application/octet-stream.
   If-None-Match (star, weak, list) answers 304 with same headers.
   The true gap: ococ had no media.get handler at all, so the
   route fell into the generic CRUD suffix dispatch and answered
   400 "id is required" for every hash.
   Failures are collected so the red count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

let hash_of char = String.make 64 char

let () =
  let dir = Filename.temp_file "par772" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.mkdir (Filename.concat dir "blobs") 0o755;
  let db =
    match Sqlite_store.open_store (Filename.concat dir "test.db") with
    | Ok db -> db
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  let exec sql =
    match Sqlite_store.exec db sql with
    | Ok _ -> ()
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  exec
    (Printf.sprintf
       "INSERT INTO project (id, worktree, sandboxes, time_created, \
        time_updated) VALUES ('proj_772', %s, '[]', 1, 1);"
       (Sqlite_store.sql_text dir));
  exec
    (Printf.sprintf
       "INSERT INTO session_v2 (id, project_id, slug, directory, version, \
        time_created, time_updated) VALUES ('ses_772', 'proj_772', 's', \
        %s, '2.6.6', 1, 1);"
       (Sqlite_store.sql_text dir));
  let png_hash = hash_of 'a' in
  let unref_hash = hash_of 'b' in
  let legacy_hash = hash_of 'c' in
  let svg_hash = hash_of 'd' in
  let missing_hash = hash_of 'e' in
  let write_blob hash bytes =
    let oc = open_out_bin (Filename.concat (Filename.concat dir "blobs") hash) in
    output_string oc bytes;
    close_out oc
  in
  write_blob png_hash "PNG-BYTES-772";
  write_blob unref_hash "UNREF-BYTES";
  write_blob svg_hash "<svg/>";
  (* blob_v2 rows: png + svg referenced, unref not, missing-file
     referenced but no bytes on disk and no legacy row. *)
  List.iter
    (fun (id, hash, mime, referenced) ->
      exec
        (Printf.sprintf
           "INSERT INTO blob_v2 (id, session_id, hash, mime, bytes, \
            time_created, time_updated) VALUES (%s, 'ses_772', %s, %s, 1, \
            1, 1);"
           (Sqlite_store.sql_text id) (Sqlite_store.sql_text hash)
           (Sqlite_store.sql_text mime));
      if referenced then
        exec
          (Printf.sprintf
             "INSERT INTO blob_ref_v2 (session_id, message_id, blob_id, \
              seq) VALUES ('ses_772', 'msg_772', %s, 1);"
             (Sqlite_store.sql_text id)))
    [
      ("blob_png772", png_hash, "image/png", true);
      ("blob_unref772", unref_hash, "image/png", false);
      ("blob_svg772", svg_hash, "image/svg+xml", true);
      ("blob_missing772", missing_hash, "image/png", true);
    ];
  (* Legacy rows: legacy_hash referenced (html mime), png_hash also
     has a legacy row that must lose to the v2 file. *)
  List.iter
    (fun (hash, mime, data, referenced) ->
      exec
        (Printf.sprintf
           "INSERT INTO blob (hash, mime, bytes, data, time_created) \
            VALUES (%s, %s, %d, %s, 1);"
           (Sqlite_store.sql_text hash) (Sqlite_store.sql_text mime)
           (String.length data) (Sqlite_store.sql_text data));
      if referenced then
        exec
          (Printf.sprintf
             "INSERT INTO blob_ref (session_id, message_id, hash, seq) \
              VALUES ('ses_772', 'msg_772', %s, 1);"
             (Sqlite_store.sql_text hash)))
    [
      (legacy_hash, "text/html", "<b>legacy</b>", true);
      (png_hash, "text/plain", "LEGACY-LOSES", true);
      (unref_hash, "image/png", "LEGACY-UNREF", false);
    ];
  Server_gap.default_state.Server_gap.directory <- dir;
  Server_gap.default_state.Server_gap.project_id <- "proj_772";
  Server_gap.attach_db Server_gap.default_state db;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:dir ~project_id:"proj_772"
      ~version:"2.6.6" store
  in
  let call ?(headers = "") path =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf "GET %s HTTP/1.1\r\nhost: localhost\r\n%s\r\n" path
             headers)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  let header response name = List.assoc_opt name response.Http_server.headers in
  (* Unknown hash: tagged 404 with the media path. *)
  let unknown = hash_of 'f' in
  let r = call ("/api/experimental/media/" ^ unknown) in
  check
    (Printf.sprintf "unknown hash 404 (got %d %s)" r.status r.body)
    (r.status = 404
     && contains r.body {|"_tag":"FileNotFoundError"|}
     && contains r.body
          (Printf.sprintf {|"path":"/api/experimental/media/%s"|} unknown)
     && contains r.body ("Media blob not found: " ^ unknown));
  (* Referenced png: bytes, inline mime, immutable validators. *)
  let r = call ("/api/experimental/media/" ^ png_hash) in
  check
    (Printf.sprintf "referenced png 200 (got %d %s)" r.status r.body)
    (r.status = 200 && r.body = "PNG-BYTES-772");
  check "png content-type inline"
    (header r "content-type" = Some "image/png");
  check "etag is quoted hash"
    (header r "etag" = Some (Printf.sprintf {|"%s"|} png_hash));
  check "cache-control immutable"
    (header r "cache-control"
     = Some "private, max-age=31536000, immutable");
  check "disposition attachment" (header r "content-disposition" = Some "attachment");
  check "csp sandbox"
    (header r "content-security-policy"
     = Some "default-src 'none'; img-src 'self'; media-src 'self'; sandbox");
  check "referrer + nosniff"
    (header r "referrer-policy" = Some "no-referrer"
     && header r "x-content-type-options" = Some "nosniff");
  (* If-None-Match: exact, weak, star and list all 304; miss 200. *)
  List.iter
    (fun (name, value) ->
      let r =
        call
          ~headers:(Printf.sprintf "if-none-match: %s\r\n" value)
          ("/api/experimental/media/" ^ png_hash)
      in
      check
        (Printf.sprintf "if-none-match %s 304 (got %d)" name r.status)
        (r.status = 304 && r.body = ""
         && header r "etag" = Some (Printf.sprintf {|"%s"|} png_hash)
         && header r "cache-control"
            = Some "private, max-age=31536000, immutable"))
    [
      ("exact", Printf.sprintf {|"%s"|} png_hash);
      ("weak", Printf.sprintf {|W/"%s"|} png_hash);
      ("star", "*");
      ("list", Printf.sprintf {|"other", "%s"|} png_hash);
    ];
  let r =
    call ~headers:"if-none-match: \"nope\"\r\n"
      ("/api/experimental/media/" ^ png_hash)
  in
  check "if-none-match miss 200" (r.status = 200 && r.body = "PNG-BYTES-772");
  (* Unreferenced v2 + legacy rows read as missing. *)
  let r = call ("/api/experimental/media/" ^ unref_hash) in
  check
    (Printf.sprintf "unreferenced 404 (got %d %s)" r.status r.body)
    (r.status = 404 && contains r.body "Media blob not found:");
  (* Referenced but file gone and no legacy: missing. *)
  let r = call ("/api/experimental/media/" ^ missing_hash) in
  check "referenced missing file 404" (r.status = 404);
  (* Legacy referenced html: bytes served as octet-stream. *)
  let r = call ("/api/experimental/media/" ^ legacy_hash) in
  check
    (Printf.sprintf "legacy 200 octet (got %d %s)" r.status r.body)
    (r.status = 200 && r.body = "<b>legacy</b>"
     && header r "content-type" = Some "application/octet-stream");
  (* Svg is not in the inline set. *)
  let r = call ("/api/experimental/media/" ^ svg_hash) in
  check "svg octet-stream"
    (r.status = 200 && r.body = "<svg/>"
     && header r "content-type" = Some "application/octet-stream");
  (* Bad hash shape stays a Params decode error. *)
  let r = call "/api/experimental/media/XYZ" in
  check
    (Printf.sprintf "bad hash 400 params (got %d %s)" r.status r.body)
    (r.status = 400 && contains r.body "Expected a string matching the RegExp");
  if !failures <> [] then begin
    Printf.eprintf "test_par772: %d/%d failed\n" (List.length !failures)
      !total;
    List.iter (fun name -> Printf.eprintf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_par772 ok (%d checks)\n" !total
