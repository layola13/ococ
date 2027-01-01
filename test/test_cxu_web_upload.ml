(* cxu-web terminal upload: controlled temp store behind the
   serve-auth /cxu-web/api/* gate. Filename sanitization must
   defeat path traversal, size cap is explicit, stored bytes
   round-trip, and same-name uploads never overwrite. *)
open Ocaml_opencode_lib

let assert_true name cond =
  if not cond then failwith ("assert failed: " ^ name)

let assert_eq name expected actual =
  if expected <> actual then
    failwith
      (Printf.sprintf "assert failed: %s\nexpected: %s\nactual:   %s"
         name expected actual)

let contains haystack needle =
  let lh = String.length haystack and ln = String.length needle in
  let rec go i =
    i + ln <= lh && (String.sub haystack i ln = needle || go (i + 1))
  in
  ln = 0 || go 0

let read_file path =
  let ic = open_in_bin path in
  let len = in_channel_length ic in
  let buf = Bytes.create len in
  really_input ic buf 0 len;
  close_in ic;
  Bytes.to_string buf

let () =
  (* isolated config dir so uploads land in the test sandbox *)
  let dir = Filename.temp_file "cxu-web-upload-test" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.putenv "OPENCODE_CONFIG_DIR" dir;
  Unix.putenv "CXU_WEB_ASSET" (Filename.concat dir "index.html");

  assert_true "cap is 20MiB (front-end terminal cap)"
    (Web_backend.upload_max_bytes = 20 * 1024 * 1024);

  (* sanitization: traversal, separators, dotfiles, controls *)
  assert_eq "plain name kept" "shot.png"
    (Web_backend.sanitize_upload_name "shot.png");
  assert_eq "unix traversal stripped to basename" "passwd"
    (Web_backend.sanitize_upload_name "../../etc/passwd");
  assert_eq "windows traversal stripped" "evil.png"
    (Web_backend.sanitize_upload_name "..\\..\\evil.png");
  assert_eq "absolute path stripped" "a.png"
    (Web_backend.sanitize_upload_name "/tmp/a.png");
  assert_eq "dotfile not hidden" "bashrc"
    (Web_backend.sanitize_upload_name ".bashrc");
  assert_eq "dots only falls back" "file"
    (Web_backend.sanitize_upload_name "../..");
  assert_eq "empty falls back" "file"
    (Web_backend.sanitize_upload_name "");
  assert_true "no separator survives"
    (not
       (String.contains
          (Web_backend.sanitize_upload_name "a/b\\c:d.png") '/'));
  assert_true "control chars replaced"
    (not
       (String.contains
          (Web_backend.sanitize_upload_name "a\nb\rc.png") '\n'));
  assert_true "long name capped"
    (String.length
       (Web_backend.sanitize_upload_name (String.make 300 'a' ^ ".png"))
     <= 120);

  (* store: bytes round-trip inside the upload dir only *)
  let body = "\x89PNG\r\n\x1a\nfake-image-bytes" in
  let path1 =
    match Web_backend.store_upload ~name:"../../shot 1.png" ~body () with
    | Ok path -> path
    | Error (status, msg) ->
        failwith
          (Printf.sprintf "store failed %d %s" status msg)
  in
  assert_true "stored under upload dir"
    (contains path1 "cxu-web-uploads");
  assert_true "stored name sanitized"
    (contains (Filename.basename path1) "shot_1.png"
     || contains (Filename.basename path1) "shot");
  assert_true "no traversal in stored path"
    (not (contains path1 ".."));
  assert_eq "bytes round-trip" body (read_file path1);
  assert_true "file is owner-only"
    ((Unix.stat path1).Unix.st_perm land 0o777 = 0o600);

  (* same name again: distinct path, first file intact *)
  let path2 =
    match Web_backend.store_upload ~name:"../../shot 1.png" ~body:"second" () with
    | Ok path -> path
    | Error _ -> failwith "second store failed"
  in
  assert_true "same-name uploads do not overwrite" (path1 <> path2);
  assert_eq "first file intact" body (read_file path1);
  assert_eq "second file content" "second" (read_file path2);

  (* empty file is a valid upload *)
  (match Web_backend.store_upload ~name:"empty.txt" ~body:"" () with
   | Ok path -> assert_eq "empty round-trip" "" (read_file path)
   | Error _ -> failwith "empty store failed");

  (* oversize: 413, nothing stored *)
  (match
     Web_backend.store_upload ~name:"big.bin"
       ~body:(String.make (Web_backend.upload_max_bytes + 1) 'x') ()
   with
   | Error (413, _) -> ()
   | Error (status, _) ->
       failwith (Printf.sprintf "oversize status %d" status)
   | Ok _ -> failwith "oversize upload was stored");

  (* route: disabled plugin -> None (404 upstream, zero presence) *)
  assert_true "disabled: upload route absent"
    (Web_backend.handle ~method_:"POST"
       ~path:"/cxu-web/api/terminal/upload"
       ~query:[ ("name", "a.png") ] ~body:"x"
     = None);
  (* enable via state file, then the route answers *)
  let oc = open_out_bin (Filename.concat dir "cxu-web.json") in
  output_string oc "{\"enabled\":true,\"port\":4096}";
  close_out oc;
  (match
     Web_backend.handle ~method_:"POST"
       ~path:"/cxu-web/api/terminal/upload"
       ~query:[ ("name", "../route.png") ] ~body:"route-bytes"
   with
   | Some (200, _, resp) ->
       assert_true "route returns path" (contains resp "\"path\"");
       assert_true "route path in upload dir"
         (contains resp "cxu-web-uploads");
       assert_true "route name sanitized"
         (not (contains resp ".."))
   | Some (status, _, resp) ->
       failwith (Printf.sprintf "route status %d %s" status resp)
   | None -> failwith "route missing when enabled");
  (match
     Web_backend.handle ~method_:"GET"
       ~path:"/cxu-web/api/terminal/upload"
       ~query:[ ("name", "a.png") ] ~body:""
   with
   | None -> ()
   | Some (status, _, _) ->
       failwith (Printf.sprintf "GET upload status %d" status));

  (* auto-cleanup: an upload far past the retention period
     must not linger forever once a new upload lands *)
  let uploads = Filename.concat dir "cxu-web-uploads" in
  let ancient = Filename.concat uploads "ancient-orphan.png" in
  let oc = open_out_bin ancient in
  output_string oc "orphan";
  close_out oc;
  let long_ago = Unix.gettimeofday () -. (30. *. 24. *. 3600.) in
  Unix.utimes ancient long_ago long_ago;
  (match Web_backend.store_upload ~name:"fresh.png" ~body:"fresh" () with
   | Ok path ->
       assert_true "fresh upload kept" (Sys.file_exists path)
   | Error _ -> failwith "fresh store failed");
  assert_true "ancient upload auto-cleaned"
    (not (Sys.file_exists ancient));

  (* cleanup policy defaults: 7-day TTL, 256MiB total cap *)
  assert_true "ttl default is 7 days"
    (Web_backend.upload_ttl_seconds = 7. *. 24. *. 3600.);
  assert_true "total cap default is 256MiB"
    (Web_backend.upload_max_total_bytes = 256 * 1024 * 1024);

  let now = Unix.gettimeofday () in
  let write_aged path content age =
    let oc = open_out_bin path in
    output_string oc content;
    close_out oc;
    Unix.utimes path (now -. age) (now -. age)
  in
  let unit = Filename.concat dir "cleanup-unit" in
  Unix.mkdir unit 0o755;
  let aged name size age =
    let path = Filename.concat unit name in
    write_aged path (String.make size 'x') age;
    path
  in

  (* TTL: expired deleted, fresh and just-inside-boundary kept
     (exact-boundary age is flaky: utimes truncates to microseconds,
     which can push age a hair past the TTL) *)
  let expired = aged "expired.bin" 4 1001. in
  let boundary = aged "boundary.bin" 4 999. in
  let fresh = aged "fresh.bin" 4 10. in
  let removed =
    Web_backend.cleanup_uploads ~dir:unit ~now ~ttl_seconds:1000.
      ~max_total_bytes:1_000_000 ()
  in
  assert_true "ttl removes exactly the expired file" (removed = 1);
  assert_true "expired gone" (not (Sys.file_exists expired));
  assert_true "boundary kept" (Sys.file_exists boundary);
  assert_true "fresh kept" (Sys.file_exists fresh);
  (* idempotent: a second pass removes nothing, no error
     for files already gone *)
  assert_true "cleanup idempotent"
    (Web_backend.cleanup_uploads ~dir:unit ~now ~ttl_seconds:1000.
       ~max_total_bytes:1_000_000 ()
     = 0);

  (* capacity: oldest evicted first until within the cap *)
  Sys.remove boundary;
  Sys.remove fresh;
  let a = aged "a.bin" 80 300. in
  let b = aged "b.bin" 80 200. in
  let c = aged "c.bin" 80 100. in
  let removed =
    Web_backend.cleanup_uploads ~dir:unit ~now
      ~ttl_seconds:1_000_000. ~max_total_bytes:100 ()
  in
  assert_true "capacity evicts two oldest" (removed = 2);
  assert_true "oldest evicted" (not (Sys.file_exists a));
  assert_true "second oldest evicted" (not (Sys.file_exists b));
  assert_true "newest kept within cap" (Sys.file_exists c);

  (* keep: the just-written file is never evicted, even
     when it is the oldest and alone exceeds the cap *)
  let a = aged "a.bin" 80 300. in
  let b = aged "b.bin" 80 200. in
  let removed =
    Web_backend.cleanup_uploads ~dir:unit ~now
      ~ttl_seconds:1_000_000. ~max_total_bytes:10 ~keep:[ a ] ()
  in
  assert_true "keep evicts the others" (removed = 2);
  assert_true "kept file survives over cap" (Sys.file_exists a);
  assert_true "unkept evicted" (not (Sys.file_exists b));
  assert_true "unkept newest evicted" (not (Sys.file_exists c));
  Sys.remove a;

  (* safety: symlinks and subdirectories are never deleted
     or recursed into, whatever their age *)
  let outside = Filename.concat dir "outside-target.bin" in
  write_aged outside "target" 100_000.;
  let link = Filename.concat unit "link.bin" in
  Unix.symlink outside link;
  let subdir = Filename.concat unit "subdir" in
  Unix.mkdir subdir 0o755;
  let inner = Filename.concat subdir "inner.bin" in
  write_aged inner "inner" 100_000.;
  let old_regular = aged "old-regular.bin" 4 100_000. in
  let removed =
    Web_backend.cleanup_uploads ~dir:unit ~now ~ttl_seconds:1000.
      ~max_total_bytes:0 ()
  in
  assert_true "only the regular file removed" (removed = 1);
  assert_true "old regular gone" (not (Sys.file_exists old_regular));
  assert_true "symlink kept"
    ((Unix.lstat link).Unix.st_kind = Unix.S_LNK);
  assert_true "symlink target kept" (Sys.file_exists outside);
  assert_true "subdir kept" (Sys.file_exists subdir);
  assert_true "subdir contents untouched" (Sys.file_exists inner);

  (* cleanup failure is silent, never an exception *)
  assert_true "cleanup of missing dir is a no-op"
    (Web_backend.cleanup_uploads
       ~dir:(Filename.concat dir "no-such-dir") ()
     = 0);
  assert_true "cleanup of a regular file is a no-op"
    (Web_backend.cleanup_uploads ~dir:outside () = 0);

  (* integration: upload triggers cleanup; a symlink and a
     subdir sitting in the upload dir neither break the
     upload nor get deleted, and the new file survives
     even a cap smaller than itself *)
  let up_link = Filename.concat uploads "planted-link" in
  Unix.symlink outside up_link;
  let up_subdir = Filename.concat uploads "planted-subdir" in
  Unix.mkdir up_subdir 0o755;
  let stale = Filename.concat uploads "stale.bin" in
  write_aged stale (String.make 64 'y') 100_000.;
  (match
     Web_backend.store_upload ~ttl_seconds:1000. ~max_total_bytes:1
       ~name:"brand-new.png" ~body:"new-bytes" ()
   with
   | Ok path ->
       assert_true "new upload survives its own cleanup"
         (Sys.file_exists path);
       assert_eq "new upload bytes intact" "new-bytes"
         (read_file path)
   | Error (status, msg) ->
       failwith
         (Printf.sprintf "store with cleanup failed %d %s" status
            msg));
  assert_true "stale upload cleaned by new upload"
    (not (Sys.file_exists stale));
  assert_true "planted symlink untouched"
    ((Unix.lstat up_link).Unix.st_kind = Unix.S_LNK);
  assert_true "planted subdir untouched" (Sys.file_exists up_subdir);
  assert_true "symlink target still intact"
    (Sys.file_exists outside);

  (* count cap: many tiny fresh files never reach the byte
     cap, so without a file-count cap they pile up for the
     whole TTL (and every upload's cleanup scan is O(n)).
     Default policy must bound the count too: 600 tiny fresh
     files -> oldest evicted down to the cap. *)
  let count_dir = Filename.concat dir "count-unit" in
  Unix.mkdir count_dir 0o755;
  for i = 0 to 599 do
    let path =
      Filename.concat count_dir (Printf.sprintf "f%03d.bin" i)
    in
    write_aged path "x" (float_of_int (600 - i))
  done;
  let removed = Web_backend.cleanup_uploads ~dir:count_dir ~now () in
  let remaining = Array.length (Sys.readdir count_dir) in
  assert_true "count cap evicts down to 512 files"
    (remaining = 512 && removed = 88);
  assert_true "count cap evicts oldest first"
    (not
       (Sys.file_exists (Filename.concat count_dir "f000.bin")));
  assert_true "count cap keeps newest"
    (Sys.file_exists (Filename.concat count_dir "f599.bin"));
  assert_true "file count cap default is 512"
    (Web_backend.upload_max_files = 512);

  (* count cap, injected small limit: oldest evicted first,
     and symlinks/subdirectories neither counted nor deleted
     (unit still holds the planted link + subdir) *)
  let g1 = aged "g1.bin" 1 30. in
  let g2 = aged "g2.bin" 1 20. in
  let g3 = aged "g3.bin" 1 10. in
  let removed =
    Web_backend.cleanup_uploads ~dir:unit ~now
      ~ttl_seconds:1_000_000. ~max_total_bytes:1_000_000
      ~max_files:2 ()
  in
  assert_true "small count cap evicts exactly one" (removed = 1);
  assert_true "small count cap evicts oldest" (not (Sys.file_exists g1));
  assert_true "small count cap keeps newer"
    (Sys.file_exists g2 && Sys.file_exists g3);
  assert_true "link still not counted or deleted"
    ((Unix.lstat link).Unix.st_kind = Unix.S_LNK);
  assert_true "subdir still not counted or deleted"
    (Sys.file_exists inner);

  (* keep beats the count cap too: kept oldest survives,
     everything else evicted even at max_files=0 *)
  let removed =
    Web_backend.cleanup_uploads ~dir:unit ~now
      ~ttl_seconds:1_000_000. ~max_total_bytes:1_000_000
      ~max_files:0 ~keep:[ g2 ] ()
  in
  assert_true "keep over count cap evicts the rest" (removed = 1);
  assert_true "kept file survives count cap" (Sys.file_exists g2);
  assert_true "unkept evicted by count cap"
    (not (Sys.file_exists g3));

  (* integration: an upload under a 1-file count cap keeps
     itself, evicts older regular uploads, and still leaves
     the planted symlink/subdir and its target alone *)
  (match
     Web_backend.store_upload ~max_files:1 ~name:"only.png"
       ~body:"only" ()
   with
   | Ok path ->
       assert_true "upload survives 1-file count cap"
         (Sys.file_exists path);
       assert_eq "upload bytes intact under count cap" "only"
         (read_file path)
   | Error (status, msg) ->
       failwith
         (Printf.sprintf "store under count cap failed %d %s"
            status msg));
  assert_true "older upload evicted by count cap"
    (not (Sys.file_exists path1));
  assert_true "planted symlink survives count cap"
    ((Unix.lstat up_link).Unix.st_kind = Unix.S_LNK);
  assert_true "planted subdir survives count cap"
    (Sys.file_exists up_subdir);
  assert_true "symlink target survives count cap"
    (Sys.file_exists outside);

  (* multipart attachment upload (composer / side-chat /
     terminal paste): browser FormData shape, file part
     after a cwd text field, binary bytes with CRLF and a
     boundary-like prefix inside must round-trip *)
  let boundary = "----WebKitFormBoundary7MA4YWxkTrZu0gW" in
  let payload = "\x89PNG\r\n\x1a\n--not-the-boundary\r\nbytes\x00\xff" in
  let multipart =
    "--" ^ boundary
    ^ "\r\nContent-Disposition: form-data; name=\"cwd\"\r\n\r\n/tmp\r\n--"
    ^ boundary
    ^ "\r\nContent-Disposition: form-data; name=\"file\"; \
       filename=\"../../clip board.png\"\r\nContent-Type: \
       image/png\r\n\r\n"
    ^ payload ^ "\r\n--" ^ boundary ^ "--\r\n"
  in
  let status, json =
    Web_backend.attachments_upload_json
      ~content_type:
        ("multipart/form-data; boundary=" ^ boundary)
      ~body:multipart
  in
  assert_true "multipart upload 200" (status = 200);
  let resp = Json.to_string json in
  assert_true "multipart returns path+mediaType+size"
    (contains resp "\"path\"" && contains resp "cxu-web-uploads"
    && contains resp "\"mediaType\":\"image/png\""
    && contains resp
         ("\"size\":" ^ string_of_int (String.length payload)));
  assert_true "multipart filename sanitized"
    (not (contains resp ".."));
  (match Json.find "path" json with
   | Some (Json.String path) ->
       assert_eq "multipart bytes round-trip" payload
         (read_file path)
   | _ -> failwith "multipart path missing");
  (* no boundary / no file part: explicit 400, nothing stored *)
  let status, _ =
    Web_backend.attachments_upload_json
      ~content_type:"multipart/form-data" ~body:multipart
  in
  assert_true "missing boundary 400" (status = 400);
  let status, _ =
    Web_backend.attachments_upload_json
      ~content_type:
        ("multipart/form-data; boundary=" ^ boundary)
      ~body:
        ("--" ^ boundary
       ^ "\r\nContent-Disposition: form-data; name=\"cwd\"\r\n\r\n/tmp\r\n--"
       ^ boundary ^ "--\r\n")
  in
  assert_true "no file part 400" (status = 400);
  (* media type falls back to the extension *)
  assert_eq "media type by extension" "image/jpeg"
    (Web_backend.media_type_of_name "a.JPG");
  print_endline "test_cxu_web_upload: ok"
