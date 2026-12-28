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

  assert_true "cap is 12MiB"
    (Cxu_web.upload_max_bytes = 12 * 1024 * 1024);

  (* sanitization: traversal, separators, dotfiles, controls *)
  assert_eq "plain name kept" "shot.png"
    (Cxu_web.sanitize_upload_name "shot.png");
  assert_eq "unix traversal stripped to basename" "passwd"
    (Cxu_web.sanitize_upload_name "../../etc/passwd");
  assert_eq "windows traversal stripped" "evil.png"
    (Cxu_web.sanitize_upload_name "..\\..\\evil.png");
  assert_eq "absolute path stripped" "a.png"
    (Cxu_web.sanitize_upload_name "/tmp/a.png");
  assert_eq "dotfile not hidden" "bashrc"
    (Cxu_web.sanitize_upload_name ".bashrc");
  assert_eq "dots only falls back" "file"
    (Cxu_web.sanitize_upload_name "../..");
  assert_eq "empty falls back" "file"
    (Cxu_web.sanitize_upload_name "");
  assert_true "no separator survives"
    (not
       (String.contains
          (Cxu_web.sanitize_upload_name "a/b\\c:d.png") '/'));
  assert_true "control chars replaced"
    (not
       (String.contains
          (Cxu_web.sanitize_upload_name "a\nb\rc.png") '\n'));
  assert_true "long name capped"
    (String.length
       (Cxu_web.sanitize_upload_name (String.make 300 'a' ^ ".png"))
     <= 120);

  (* store: bytes round-trip inside the upload dir only *)
  let body = "\x89PNG\r\n\x1a\nfake-image-bytes" in
  let path1 =
    match Cxu_web.store_upload ~name:"../../shot 1.png" ~body with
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
    match Cxu_web.store_upload ~name:"../../shot 1.png" ~body:"second" with
    | Ok path -> path
    | Error _ -> failwith "second store failed"
  in
  assert_true "same-name uploads do not overwrite" (path1 <> path2);
  assert_eq "first file intact" body (read_file path1);
  assert_eq "second file content" "second" (read_file path2);

  (* empty file is a valid upload *)
  (match Cxu_web.store_upload ~name:"empty.txt" ~body:"" with
   | Ok path -> assert_eq "empty round-trip" "" (read_file path)
   | Error _ -> failwith "empty store failed");

  (* oversize: 413, nothing stored *)
  (match
     Cxu_web.store_upload ~name:"big.bin"
       ~body:(String.make (Cxu_web.upload_max_bytes + 1) 'x')
   with
   | Error (413, _) -> ()
   | Error (status, _) ->
       failwith (Printf.sprintf "oversize status %d" status)
   | Ok _ -> failwith "oversize upload was stored");

  (* route: disabled plugin -> None (404 upstream, zero presence) *)
  assert_true "disabled: upload route absent"
    (Cxu_web.handle ~method_:"POST"
       ~path:"/cxu-web/api/terminal/upload"
       ~query:[ ("name", "a.png") ] ~body:"x"
     = None);
  (* enable via state file, then the route answers *)
  let oc = open_out_bin (Filename.concat dir "cxu-web.json") in
  output_string oc "{\"enabled\":true,\"port\":4096}";
  close_out oc;
  (match
     Cxu_web.handle ~method_:"POST"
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
     Cxu_web.handle ~method_:"GET"
       ~path:"/cxu-web/api/terminal/upload"
       ~query:[ ("name", "a.png") ] ~body:""
   with
   | None -> ()
   | Some (status, _, _) ->
       failwith (Printf.sprintf "GET upload status %d" status));
  print_endline "test_cxu_web_upload: ok"
