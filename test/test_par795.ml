(* par795: serve content-headers exactness.
   Original basis (read-only text, ~/workspace/opencode v2.5.1;
   alignment baseline v2.6.6, version-diff residual noted):
   server/src/content-headers.ts download() downgrades the
   content type only when
   /^(text\/html|text\/javascript|application\/(x-)?javascript)\b|[/+]xml\b/i
   matches -- the \b means text/htmlx, text/javascript2 and
   image/svg+xml2 keep their type. disposition() builds the
   ASCII fallback per UTF-16 code unit (a BMP character is one
   underscore, an astral character two) and filename* via
   encodeURIComponent with '()* additionally escaped, so
   $ & + , / : ; = @ are percent-encoded, never literal.
   Failures are collected so the red-probe count is visible. *)

open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let disposition name = Server_gap.content_disposition name

let content_type mime =
  Server_gap.download_headers ~path:"x.bin" ~mime
  |> List.assoc_opt "content-type"

let () =
  (* disposition: filename* percent-encodes the sub-delims
     encodeURIComponent does not leave literal *)
  check "plus amp equals encoded"
    (disposition "a+b&c=d.txt"
     = "attachment; filename=\"a+b&c=d.txt\"; \
        filename*=UTF-8''a%2Bb%26c%3Dd.txt");
  check "dollar comma semi at colon encoded"
    (disposition "a$b,c;d@e:f.txt"
     = "attachment; filename=\"a$b,c;d@e:f.txt\"; \
        filename*=UTF-8''a%24b%2Cc%3Bd%40e%3Af.txt");
  check "quote apostrophe parens star encoded"
    (disposition "it's (1)*.txt"
     = "attachment; filename=\"it's (1)*.txt\"; \
        filename*=UTF-8''it%27s%20%281%29%2A.txt");
  check "percent fallback and encoded"
    (disposition "100%.txt"
     = "attachment; filename=\"100_.txt\"; filename*=UTF-8''100%25.txt");
  check "quote backslash fallback and encoded"
    (disposition "a\"b\\c.txt"
     = "attachment; filename=\"a_b_c.txt\"; filename*=UTF-8''a%22b%5Cc.txt");
  (* fallback counts UTF-16 code units, not UTF-8 bytes *)
  check "bmp fallback one underscore each"
    (disposition "\xe4\xb8\xad\xe6\x96\x87.txt"
     = "attachment; filename=\"__.txt\"; \
        filename*=UTF-8''%E4%B8%AD%E6%96%87.txt");
  check "accent fallback one underscore"
    (disposition "caf\xc3\xa9.txt"
     = "attachment; filename=\"caf_.txt\"; filename*=UTF-8''caf%C3%A9.txt");
  check "astral fallback two underscores"
    (disposition "\xf0\x9f\x98\x80.txt"
     = "attachment; filename=\"__.txt\"; filename*=UTF-8''%F0%9F%98%80.txt");
  (* guards that must stay *)
  check "plain name unchanged"
    (disposition "a-b_c.d~e!f.txt"
     = "attachment; filename=\"a-b_c.d~e!f.txt\"; \
        filename*=UTF-8''a-b_c.d~e!f.txt");
  check "empty name bare attachment" (disposition "" = "attachment");
  (* mime downgrade: word boundary after the matched type *)
  let downgraded =
    [
      "text/html";
      "text/html; charset=utf-8";
      "TEXT/HTML";
      "text/javascript";
      "application/javascript";
      "application/x-javascript";
      "application/javascript; charset=utf-8";
      "image/svg+xml";
      "application/xml";
      "application/atom+xml;type=feed";
      "text/xml";
      "a+xml-foo";
    ]
  in
  List.iter
    (fun mime ->
      check ("downgrade " ^ mime)
        (content_type mime = Some "text/plain; charset=utf-8"))
    downgraded;
  let kept =
    [
      "text/htmlx";
      "text/javascript2";
      "application/javascriptx";
      "application/x-javascriptx";
      "text/html_";
      "text/xmlfoo";
      "image/svg+xml2";
      "application/xml_";
      "image/png";
      "text/plain";
      "application/json";
      "xtext/html";
      " text/html";
    ]
  in
  List.iter
    (fun mime -> check ("keep " ^ mime) (content_type mime = Some mime))
    kept;
  (* integration: fs.read serves the disposition for a real
     file whose name carries sub-delims / non-ASCII *)
  let dir = Filename.temp_file "par795" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  let write name contents =
    let oc = open_out_bin (Filename.concat dir name) in
    output_string oc contents;
    close_out oc
  in
  write "a+b&c.txt" "hi\n";
  write "\xe4\xb8\xad\xe6\x96\x87.txt" "hi\n";
  let state = Server_gap.make_state ~directory:dir () in
  let call path =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf "GET %s HTTP/1.1\r\nhost: localhost\r\n\r\n" path)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_gap.handler state) request
  in
  let resp = call "/api/fs/read/a%2Bb%26c.txt" in
  check "fs.read subdelim status" (resp.status = 200);
  check "fs.read subdelim disposition"
    (List.assoc_opt "content-disposition" resp.headers
     = Some
         "attachment; filename=\"a+b&c.txt\"; \
          filename*=UTF-8''a%2Bb%26c.txt");
  let resp = call "/api/fs/read/%E4%B8%AD%E6%96%87.txt" in
  check "fs.read bmp status" (resp.status = 200);
  check "fs.read bmp disposition"
    (List.assoc_opt "content-disposition" resp.headers
     = Some
         "attachment; filename=\"__.txt\"; \
          filename*=UTF-8''%E4%B8%AD%E6%96%87.txt");
  if !failures = [] then
    Printf.printf "test_par795 ok (%d checks)\n" !total
  else begin
    Printf.printf "test_par795 FAIL %d/%d\n" (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
