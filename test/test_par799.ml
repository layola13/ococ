(* par799: serve content-headers exactness.
   Original basis (read-only text): server/src/content-headers.ts
   download() downgrades the content-type to text/plain only when
   /^(text\/html|text\/javascript|application\/(x-)?javascript)\b|
   [/+]xml\b/i matches -- both alternatives end in a word
   boundary, so text/html5, text/html_, application/javascriptx
   and application/foo+xml2 keep their mime, while text/html;
   charset, image/svg+xml and application/xml;charset downgrade.
   disposition() percent-encodes filename* with
   encodeURIComponent plus escaping '()* : only A-Za-z0-9 and
   - _ . ! ~ survive raw, so $ & + , ; = @ are %XX. A download
   with no path (handlers/blob.ts content: download({mime}))
   gets disposition("") = bare "attachment".
   The replica matched mime prefixes/substrings with no word
   boundary, left $ & + , / : ; = @ raw in filename*, and ran
   Filename.basename "" (".") for the path-less blob download.
   Failures are collected so the red count is visible. *)

open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let ctype mime =
  List.assoc_opt "content-type"
    (Server_gap.download_headers ~path:"/tmp/file.bin" ~mime)

let () =
  (* word boundary: longer subtype names keep their mime *)
  check "text/html5 kept" (ctype "text/html5" = Some "text/html5");
  check "text/html_ kept" (ctype "text/html_" = Some "text/html_");
  check "TEXT/HTML5 kept" (ctype "TEXT/HTML5" = Some "TEXT/HTML5");
  check "text/javascriptx kept"
    (ctype "text/javascriptx" = Some "text/javascriptx");
  check "application/javascriptx kept"
    (ctype "application/javascriptx" = Some "application/javascriptx");
  check "application/x-javascript2 kept"
    (ctype "application/x-javascript2" = Some "application/x-javascript2");
  check "application/foo+xml2 kept"
    (ctype "application/foo+xml2" = Some "application/foo+xml2");
  check "application/xmlfoo kept"
    (ctype "application/xmlfoo" = Some "application/xmlfoo");
  (* controls: true matches still downgrade to text/plain *)
  check "text/html plain"
    (ctype "text/html" = Some "text/plain; charset=utf-8");
  check "text/html;charset plain"
    (ctype "text/html; charset=utf-8" = Some "text/plain; charset=utf-8");
  check "text/html- plain"
    (ctype "text/html-" = Some "text/plain; charset=utf-8");
  check "application/javascript plain"
    (ctype "application/javascript" = Some "text/plain; charset=utf-8");
  check "application/x-javascript plain"
    (ctype "application/x-javascript" = Some "text/plain; charset=utf-8");
  check "image/svg+xml plain"
    (ctype "image/svg+xml" = Some "text/plain; charset=utf-8");
  check "application/xml;charset plain"
    (ctype "application/xml; charset=utf-8"
    = Some "text/plain; charset=utf-8");
  check "application/json kept"
    (ctype "application/json" = Some "application/json");
  (* filename*: encodeURIComponent set, $ & + , ; = @ escaped *)
  check "disposition specials"
    (Server_gap.content_disposition "a$b&c+d,e;f=g@h.txt"
    = "attachment; filename=\"a$b&c+d,e;f=g@h.txt\"; \
       filename*=UTF-8''a%24b%26c%2Bd%2Ce%3Bf%3Dg%40h.txt");
  check "disposition colon slash"
    (Server_gap.content_disposition "a:b/c.txt"
    = "attachment; filename=\"a:b/c.txt\"; \
       filename*=UTF-8''a%3Ab%2Fc.txt");
  (* controls: ! ~ - _ . stay raw, '()* escaped, fallback rules *)
  check "disposition raw set"
    (Server_gap.content_disposition "a!~-_.txt"
    = "attachment; filename=\"a!~-_.txt\"; filename*=UTF-8''a!~-_.txt");
  check "disposition quotes parens"
    (Server_gap.content_disposition "a'b(c)d*e.txt"
    = "attachment; filename=\"a'b(c)d*e.txt\"; \
       filename*=UTF-8''a%27b%28c%29d%2Ae.txt");
  check "disposition empty"
    (Server_gap.content_disposition "" = "attachment");
  check "disposition percent fallback"
    (Server_gap.content_disposition "100%.txt"
    = "attachment; filename=\"100_.txt\"; filename*=UTF-8''100%25.txt");
  (* path-less download (blob content) is bare attachment *)
  check "no-path disposition"
    (List.assoc_opt "content-disposition"
       (Server_gap.download_headers ~path:"" ~mime:"application/json")
    = Some "attachment");
  check "named disposition"
    (List.assoc_opt "content-disposition"
       (Server_gap.download_headers ~path:"/tmp/a$b.txt"
          ~mime:"application/json")
    = Some
        "attachment; filename=\"a$b.txt\"; filename*=UTF-8''a%24b.txt");
  if !failures <> [] then
    failwith
      (Printf.sprintf "par799: %d/%d failed: %s" (List.length !failures)
         !total
         (String.concat ", " (List.rev !failures)));
  Printf.printf "par799 ok (%d checks)\n" !total
