(* Differential oracle for browser_tools: the original
   lib/browser_tools.ml at e5af7620 with real json/global_paths/
   message/browser_connection/browser_rpc and the PRE oracle
   stubs for permission/provider_bedrock. Rows are
   name=escaped-value; the SLA harness prints the same rows. *)

let fixdir = Sys.getenv "FIXDIR"
let ws = fixdir ^ "/ws"

let esc s =
  let buf = Buffer.create (String.length s) in
  String.iter
    (fun c ->
      match c with
      | '\\' -> Buffer.add_string buf "\\\\"
      | '\n' -> Buffer.add_string buf "\\n"
      | '\t' -> Buffer.add_string buf "\\t"
      | '\r' -> Buffer.add_string buf "\\r"
      | c when c >= ' ' && c <= '~' -> Buffer.add_char buf c
      | c -> Buffer.add_string buf (Printf.sprintf "\\x%02x" (Char.code c)))
    s;
  Buffer.contents buf

let replace_all s needle replacement =
  let n = String.length s and m = String.length needle in
  if m = 0 then s
  else
    let buf = Buffer.create n in
    let rec go i =
      if i >= n then Buffer.contents buf
      else if i + m <= n && String.sub s i m = needle then begin
        Buffer.add_string buf replacement;
        go (i + m)
      end
      else begin
        Buffer.add_char buf s.[i];
        go (i + 1)
      end
    in
    go 0

let is_hex c =
  (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')

(* Mask uuids (36-char 8-4-4-4-12 hex) for determinism. *)
let mask_uuid s =
  let n = String.length s in
  let buf = Buffer.create n in
  let uuid_at i =
    i + 36 <= n
    && List.for_all
         (fun k ->
           if k = 8 || k = 13 || k = 18 || k = 23 then s.[i + k] = '-'
           else is_hex s.[i + k])
         (List.init 36 (fun k -> k))
  in
  let rec go i =
    if i >= n then Buffer.contents buf
    else if uuid_at i then begin
      Buffer.add_string buf "<uuid>";
      go (i + 36)
    end
    else begin
      Buffer.add_char buf s.[i];
      go (i + 1)
    end
  in
  go 0

let mask s =
  let s = replace_all s fixdir "$FIX" in
  let s = replace_all s "/home/oracle" "$HOME" in
  mask_uuid s

let line name value = Printf.printf "%s=%s\n" name (esc (mask value))
let b v = if v then "1" else "0"
let opt = function Some s -> s | None -> "-"
let result_s = function Ok s -> "ok:" ^ s | Error e -> "err:" ^ e
let result_json = function
  | Ok j -> "ok:" ^ Json.to_string j
  | Error e -> "err:" ^ e

let tab_id = "tab_123e4567-e89b-42d3-a456-426614174000"
let file_id = "file_123e4567-e89b-42d3-a456-426614174000"

let tab_json =
  Json.Object
    [
      ("id", Json.String tab_id);
      ("url", Json.String "https://example.com/");
      ("title", Json.String "Example");
      ("loading", Json.Bool false);
      ("canGoBack", Json.Bool true);
      ("canGoForward", Json.Bool false);
      ("generation", Json.Number "3");
    ]

let file_json id name mime data =
  Json.Object
    [
      ("id", Json.String id);
      ("name", Json.String name);
      ("mime", Json.String mime);
      ("data", Json.String (Browser_rpc.base64_encode data));
    ]

let () =
  (* ---- PRE 6 rows (exact) ---- *)
  line "browser_tools.strings"
    (b (Browser_tools.starts_with_ci "HTTP" "http://x")
    ^ b (Browser_tools.contains_word "cat" "the cat sat")
    ^ b (Browser_tools.contains_word "cat" "concatenate")
    ^ "/" ^ Browser_tools.js_number 1.5
    ^ "/" ^ Browser_tools.json_stringify "a\"b");
  line "browser_tools.paths"
    (Browser_tools.strip_trailing_slash "/a/b/"
    ^ "|" ^ Browser_tools.resolve_path "/work" "sub/file.txt"
    ^ "|" ^ Browser_tools.resolve_path "/work" "/abs/file.txt"
    ^ "|" ^ b (Browser_tools.contains_path "/work" "/work/sub")
    ^ b (Browser_tools.contains_path "/work" "/workshop")
    ^ "|" ^ Browser_tools.relative_path "/work" "/work/sub/file.txt"
    ^ "|" ^ Browser_tools.basename "/a/b/c.txt"
    ^ "|" ^ Browser_tools.dirname "/a/b/c.txt"
    ^ "|" ^ Browser_tools.extname "/a/b/c.txt");
  line "browser_tools.fields"
    (let json =
       Json.Object [ ("a", Json.String "1"); ("n", Json.Number "2.5") ]
     in
     opt (Browser_tools.string_field "a" json)
     ^ "/"
     ^ opt (Option.map (Printf.sprintf "%.1f") (Browser_tools.number_field "n" json))
     ^ "/"
     ^ Json.to_string
         (Browser_tools.remove_field "a"
            (Browser_tools.set_field "b" (Json.Bool true) json)));
  line "browser_tools.message_json_roundtrip"
    (Json.to_string
       (Browser_tools.json_of_message
          (Browser_tools.message_of_json
             (Json.Object
                [
                  ("s", Json.String "x");
                  ("i", Json.Number "3");
                  ("f", Json.Number "2.5");
                  ("b", Json.Bool false);
                  ("n", Json.Null);
                ]))));
  line "browser_tools.authorize_files"
    (result_s
       (Result.map (fun () -> "unit")
          (Browser_tools.authorize_files ~directory:"/work" "read"
             [ "/work/a.txt"; "/outside/b.txt" ])));
  line "browser_tools.percent_decode"
    (opt (Browser_tools.percent_decode "a%20b%2Fc"));

  (* ---- strings / numbers ---- *)
  line "strings2"
    (b (Browser_tools.starts_with "ab" "abc")
    ^ b (Browser_tools.starts_with "abcd" "abc")
    ^ b (Browser_tools.contains_sub "hello" "")
    ^ b (Browser_tools.contains_sub "hello" "ell")
    ^ b (Browser_tools.contains_sub "hello" "z")
    ^ b (Browser_tools.contains_word "await" "await x")
    ^ b (Browser_tools.contains_word "await" "xawait")
    ^ b (Browser_tools.contains_word "await" "(await)")
    ^ "/" ^ Browser_tools.js_number 0.
    ^ "/" ^ Browser_tools.js_number 2.
    ^ "/" ^ Browser_tools.js_number (-3.25)
    ^ "/" ^ Browser_tools.js_number 123456789.123
    ^ "/" ^ Browser_tools.js_number 0.00001
    ^ "/" ^ Browser_tools.js_number 1e15
    ^ "/" ^ Browser_tools.js_number 1e21
    ^ "/" ^ Browser_tools.json_stringify "a\nb\t\\c\x01\x7f");
  line "message_floats"
    (Json.to_string (Browser_tools.json_of_message (Message.Float 0.1))
    ^ "|" ^ Json.to_string (Browser_tools.json_of_message (Message.Float 2.5))
    ^ "|" ^ Json.to_string (Browser_tools.json_of_message (Message.Float 1e17))
    ^ "|" ^ Json.to_string
        (Browser_tools.json_of_message
           (Message.Array [ Message.Int (-5); Message.Float (-0.) ])));
  let moj raw =
    match Browser_tools.message_of_json (Json.Number raw) with
    | Message.Int i -> "int:" ^ string_of_int i
    | Message.Float f -> "float:" ^ Printf.sprintf "%.17g" f
    | Message.String s -> "str:" ^ s
    | _ -> "other"
  in
  line "message_numbers"
    (String.concat "|"
       (List.map moj
          [ "1e3"; "-0"; "0x10"; "inf"; "abc"; "9007199254740993";
            "2.50"; "-7" ]));
  line "fields2"
    (let json =
       Json.Object
         [ ("a", Json.Number "1"); ("a", Json.Number "2");
           ("b", Json.String "x") ]
     in
     Json.to_string (Browser_tools.set_field "a" (Json.Number "9") json)
     ^ "|" ^ Json.to_string (Browser_tools.set_field "a" (Json.Number "9") (Json.String "s"))
     ^ "|" ^ Json.to_string (Browser_tools.remove_field "a" (Json.Array []))
     ^ "|" ^ opt (Browser_tools.string_field "b" json)
     ^ "|" ^ opt (Browser_tools.string_field "a" json)
     ^ "|" ^ opt (Browser_tools.string_field "zz" json)
     ^ "|" ^ string_of_int (List.length (Browser_tools.fields_of json))
     ^ string_of_int (List.length (Browser_tools.fields_of (Json.Null))));

  (* ---- paths ---- *)
  line "paths2"
    (Browser_tools.resolve_path "/work" "../etc/passwd"
    ^ "|" ^ Browser_tools.resolve_path "/work/sub" "../../x"
    ^ "|" ^ Browser_tools.resolve_path "/work" "./a/./b"
    ^ "|" ^ Browser_tools.resolve_path "/" "a"
    ^ "|" ^ b (Browser_tools.contains_path "/" "/anything")
    ^ b (Browser_tools.contains_path "/work/" "/work")
    ^ "|" ^ Browser_tools.relative_path "/" "/a/b"
    ^ "|" ^ Browser_tools.relative_path "/work" "/work"
    ^ "|" ^ Browser_tools.relative_path "/work" "/other/x"
    ^ "|" ^ Browser_tools.basename "/a/b/"
    ^ "|" ^ Browser_tools.basename "file.txt"
    ^ "|" ^ Browser_tools.dirname "/file.txt"
    ^ "|" ^ Browser_tools.dirname "file.txt"
    ^ "|" ^ Browser_tools.dirname "/a/b/"
    ^ "|" ^ Browser_tools.extname "/a/.hidden"
    ^ "|" ^ Browser_tools.extname "/a/x.TXT"
    ^ "|" ^ Browser_tools.extname "/a/noext"
    ^ "|" ^ Browser_tools.strip_trailing_slash "/"
    ^ "|" ^ Browser_tools.strip_trailing_slash "/a//");
  line "home_upload"
    (Browser_tools.home_directory ()
    ^ "|" ^ Browser_tools.upload_path ~directory:ws "~"
    ^ "|" ^ Browser_tools.upload_path ~directory:ws "~/docs/a.txt"
    ^ "|" ^ Browser_tools.upload_path ~directory:ws "rel/b.txt"
    ^ "|" ^ Browser_tools.upload_path ~directory:ws "/abs/c.txt");
  line "authorize2"
    (result_s
       (Result.map (fun () -> "unit")
          (Browser_tools.authorize_files ~directory:ws "edit"
             [ ws ^ "/a.txt" ]))
    ^ "|" ^ result_s
        (Result.map (fun () -> "unit")
           (Browser_tools.authorize_files ~directory:ws "read" []))
    ^ "|" ^ result_s
        (Result.map (fun () -> "unit")
           (Browser_tools.authorize_files ~directory:ws "read"
              [ "/x/1.txt"; "/x/2.txt"; "/y/3.txt" ])));
  line "failures"
    (Browser_tools.unix_failure "read" "realpath" "/nope.txt" Unix.ENOENT
    ^ "|" ^ Browser_tools.unix_failure "save" "open" "/root/x" Unix.EACCES
    ^ "|" ^ Browser_tools.unix_failure "read" "open" "/x" Unix.EINVAL
    ^ "|" ^ string_of_int
        (String.length (Browser_tools.file_failure "read" (String.make 500 'x'))));
  line "capture_name"
    (String.concat "|"
       (List.map Browser_tools.capture_name
          [ "shot 1.png"; "con.txt"; "COM1"; ".."; ""; ".hidden";
            "a/b\\c:d"; "nul"; "lpt9.log"; "com10.txt" ])
    ^ "|" ^ string_of_int
        (String.length (Browser_tools.capture_name (String.make 200 'a'))));
  line "preview_workspace"
    (b (Browser_tools.preview_path "a/b.html")
    ^ b (Browser_tools.preview_path "../x")
    ^ b (Browser_tools.preview_path "a//b")
    ^ b (Browser_tools.preview_path "a\\b")
    ^ b (Browser_tools.preview_path "C:/x")
    ^ b (Browser_tools.preview_path "a/./b")
    ^ b (Browser_tools.preview_path "ok name.txt")
    ^ "|" ^ Browser_tools.workspace_prefix "Ses_ABC"
    ^ "|" ^ opt (Browser_tools.percent_decode "a%2")
    ^ "|" ^ opt (Browser_tools.percent_decode "a%zz")
    ^ "|" ^ opt (Browser_tools.percent_decode "a+b")
    ^ "|" ^ opt (Browser_tools.remote_path
             "workspace://ses_1/report.html?x=1" "workspace://ses_1/")
    ^ "|" ^ opt (Browser_tools.remote_path
             "WORKSPACE://SES_1/a%20b.txt#frag" "workspace://ses_1/")
    ^ "|" ^ opt (Browser_tools.remote_path
             "workspace://ses_1/a%2fb" "workspace://ses_1/")
    ^ "|" ^ opt (Browser_tools.remote_path
             "workspace://ses_1/../x" "workspace://ses_1/")
    ^ "|" ^ opt (Browser_tools.remote_path
             "workspace://other/x" "workspace://ses_1/"));
  line "address_local"
    (b (Browser_tools.is_address "https://x")
    ^ b (Browser_tools.is_address "file:///x")
    ^ b (Browser_tools.is_address "a:b")
    ^ b (Browser_tools.is_address "1http://x")
    ^ b (Browser_tools.is_address "C:/x")
    ^ b (Browser_tools.is_address "  skill:foo ")
    ^ "|" ^ opt (Browser_tools.local_path "file:///a%20b.txt")
    ^ "|" ^ opt (Browser_tools.local_path "file://host/x")
    ^ "|" ^ opt (Browser_tools.local_path "file:relative.txt")
    ^ "|" ^ opt (Browser_tools.local_path "a\\b\\c.txt")
    ^ "|" ^ opt (Browser_tools.local_path "file:%zz"));
  line "strip_suffix"
    (String.concat "|"
       (List.map Browser_tools.strip_line_suffix
          [ "a.txt#L12"; "a.txt#L12C3-L20"; "a.txt:12"; "a.txt:12:3";
            "a.txt:12-20:"; "a.txt"; "a.txt:abc"; "a.txt#L"; "/x/y.md:3-5" ]));
  let entry_s = function
    | None -> "none"
    | Some Browser_tools.Entry_unresolved -> "unresolved"
    | Some (Browser_tools.Entry_outside p) -> "outside:" ^ p
    | Some (Browser_tools.Entry_invalid p) -> "invalid:" ^ p
    | Some (Browser_tools.Entry_inside p) -> "inside:" ^ p
  in
  line "entry"
    (String.concat "|"
       (List.map
          (fun p -> entry_s (Browser_tools.entry_of ~directory:ws p))
          [ "https://example.com/x"; "report.html"; "../outside.txt";
            "file:%zz"; "file://host/x"; "sub/inner.txt:12";
            "a\x01b.txt"; "/etc/passwd" ]));
  let located_s = function
    | Error e -> "err:" ^ e
    | Ok None -> "none"
    | Ok (Some l) ->
        Printf.sprintf "%s found=%s dir=%s out=%s inv=%s" l.Browser_tools.absolute
          (b l.found) (b l.is_directory) (b l.outside) (b l.invalid)
  in
  line "locate"
    (String.concat "|"
       (List.map
          (fun p -> located_s (Browser_tools.locate ~directory:ws p))
          [ "report.html"; "missing.txt"; "dir1"; "../outside.txt";
            "escape.txt"; "link.txt"; "https://example.com";
            "file:%zz"; "sub" ]));
  line "is_html"
    (b (Browser_tools.is_html_path "x.html")
    ^ b (Browser_tools.is_html_path "x.htm")
    ^ b (Browser_tools.is_html_path ".html")
    ^ b (Browser_tools.is_html_path "/a/x.HTML")
    ^ b (Browser_tools.is_html_path "x.txt"));

  (* ---- normalize ---- *)
  line "parameter"
    (result_s (Browser_tools.parameter (Some "a") (Some "b") "text" "query")
    ^ "|" ^ result_s (Browser_tools.parameter (Some "a") (Some "a") "text" "query")
    ^ "|" ^ result_s (Browser_tools.parameter None (Some "b") "text" "query")
    ^ "|" ^ result_s (Browser_tools.parameter None None "text" "query"));
  line "async_body"
    (String.concat "|"
       (List.map Browser_tools.async_body
          [ "document.title"; "await fetch(x)"; "return 1";
            "const x = await y; return x"; "a(); b(); await c()";
            "await x;"; "function f() { return 1 }" ]));
  let obj fields = Json.Object fields in
  let str k v = (k, Json.String v) in
  line "evaluate"
    (result_json (Browser_tools.evaluate_action (obj [ str "script" "1+1" ]))
    ^ "|" ^ result_json
        (Browser_tools.evaluate_action (obj [ str "expression" "await x" ]))
    ^ "|" ^ result_json
        (Browser_tools.evaluate_action
           (obj [ str "script" "a"; str "code" "b" ]))
    ^ "|" ^ result_json (Browser_tools.evaluate_action (obj []))
    ^ "|" ^ result_json
        (Browser_tools.evaluate_action
           (obj [ str "ref" "e1"; str "script" "return x" ]))
    ^ "|" ^ result_json
        (Browser_tools.evaluate_action
           (obj [ str "script" "same"; str "expression" "same" ])));
  line "url_href"
    (String.concat "|"
       (List.map opt
          (List.map Browser_tools.url_href
             [ "https://Example.COM:443/a/../b?x=1 2";
               "http://example.com:80/";
               "http://example.com:8080";
               "https://user@example.com/";
               "https://example.com/a/./b/";
               "http://[::1]:8080/x";
               "https://example.com:99999/";
               "about:blank";
               "ftp://example.com/";
               "https://example.com";
               "HTTP://EXAMPLE.COM/PATH" ])));
  line "navigate"
    (result_json (Browser_tools.navigate_action "tabs.open"
        (obj [ str "url" "example.com/docs" ]))
    ^ "|" ^ result_json (Browser_tools.navigate_action "tabs.open"
        (obj [ str "url" "localhost:3000/x" ]))
    ^ "|" ^ result_json (Browser_tools.navigate_action "tabs.open"
        (obj [ str "path" "report.html" ]))
    ^ "|" ^ result_json (Browser_tools.navigate_action "navigate"
        (obj [ str "tabID" tab_id; str "path" "report.html" ]))
    ^ "|" ^ result_json (Browser_tools.navigate_action "tabs.open"
        (obj [ str "url" "https://x.com"; str "path" "r.html" ]))
    ^ "|" ^ result_json (Browser_tools.navigate_action "tabs.open" (obj []))
    ^ "|" ^ result_json (Browser_tools.navigate_action "navigate"
        (obj [ str "tabID" tab_id ])));
  line "navigate2"
    (result_json (Browser_tools.navigate_action "tabs.open"
        (obj [ str "url" "oc-preview:report.html" ]))
    ^ "|" ^ result_json (Browser_tools.navigate_action "tabs.open"
        (obj [ str "url" "/tmp/x.html" ]))
    ^ "|" ^ result_json (Browser_tools.navigate_action "tabs.open"
        (obj [ str "url" "chrome-extension://abc/page.html" ]))
    ^ "|" ^ result_json (Browser_tools.navigate_action "tabs.open"
        (obj [ str "url" "file:///ws/report.html" ]))
    ^ "|" ^ result_json (Browser_tools.navigate_action "tabs.open"
        (obj [ str "url" "" ]))
    ^ "|" ^ result_json (Browser_tools.navigate_action "tabs.open"
        (obj [ str "url" "https://user:pw@example.com/" ]))
    ^ "|" ^ result_json (Browser_tools.navigate_action "navigate"
        (obj [ str "tabID" tab_id; str "url" "about:blank" ])));
  line "normalize_alias"
    (result_json (Browser_tools.normalize_action "find"
        (obj [ str "query" "hello" ]))
    ^ "|" ^ result_json (Browser_tools.normalize_action "fill"
        (obj [ str "value" "v" ]))
    ^ "|" ^ result_json (Browser_tools.normalize_action "files.get"
        (obj [ str "id" file_id ]))
    ^ "|" ^ result_json (Browser_tools.normalize_action "network.get"
        (obj [ str "requestID" "r1" ]))
    ^ "|" ^ result_json (Browser_tools.normalize_action "snapshot"
        (obj [ str "tabID" tab_id ]))
    ^ "|" ^ result_json (Browser_tools.normalize_action "find"
        (obj [ str "text" "a"; str "query" "b" ])));
  let plan_s input =
    match Browser_tools.wait_plan input with
    | Error e -> "err:" ^ e
    | Ok plan ->
        let kind =
          match plan.Browser_tools.kind with
          | Browser_tools.Wait_desktop action ->
              "desktop:" ^ Json.to_string action
          | Browser_tools.Wait_delay -> "delay"
          | Browser_tools.Wait_url url -> "url:" ^ url
          | Browser_tools.Wait_element e ->
              Printf.sprintf "element sel=%s ref=%s gone=%s frame=%s"
                (opt e.selector) (opt e.ref_) (b e.gone) (opt e.frame_id)
        in
        Printf.sprintf "tab=%s timeout=%d waited=%s %s" plan.tab_id
          plan.timeout_ms plan.waited kind
  in
  let num k v = (k, Json.Number v) in
  line "wait_plan"
    (String.concat "|"
       (List.map plan_s
          [ obj [ str "tabID" tab_id; num "delayMs" "500" ];
            obj [ str "tabID" tab_id; num "time" "2" ];
            obj [ str "tabID" tab_id; num "time" "2500" ];
            obj [ str "tabID" tab_id; str "url" "/dash" ];
            obj [ str "tabID" tab_id; str "selector" "#save" ];
            obj [ str "tabID" tab_id; str "ref" "e3"; str "state" "hidden" ] ]));
  line "wait_plan2"
    (String.concat "|"
       (List.map plan_s
          [ obj [ str "tabID" tab_id; str "text" "Saved" ];
            obj [ str "tabID" tab_id; str "text" "Saved"; str "state" "detached" ];
            obj [ str "tabID" tab_id ];
            obj [ str "tabID" tab_id; str "text" "a"; str "url" "/x" ];
            obj [ str "tabID" tab_id; str "condition" "text" ];
            obj [ str "tabID" tab_id; str "condition" "element" ];
            obj [ str "tabID" tab_id; str "text" "Hi"; num "timeoutMs" "999999";
                  str "frameID" "f1" ];
            obj [ str "tabID" tab_id; num "timeout" "3000" ] ]));

  (* ---- dispatch / decode / model ---- *)
  line "dispatch_not_attached"
    (match
       Browser_tools.dispatch ~session_id:"ses_none"
         ~action:(obj [ str "type" "tabs.list" ]) ()
     with
     | Ok _ -> "ok"
     | Error e -> e.Browser_connection.code ^ ":" ^ e.message);
  line "is_attached"
    (b (Browser_tools.is_attached "ses_none")
    ^ b (Browser_tools.any_attached ()));
  let decode_s name response =
    match Browser_tools.decode_result ~name response with
    | Error e -> "err:" ^ e
    | Ok (value, files) ->
        "ok:" ^ Json.to_string value ^ " files="
        ^ string_of_int (List.length files)
  in
  line "decode_result"
    (decode_s "snapshot"
       (obj [ ("value", obj [ str "title" "Hi" ]); ("files", Json.Array []) ])
    ^ "|" ^ decode_s "screenshot"
        (obj
           [ ("value", obj [ str "tab" "x" ]);
             ( "files",
               Json.Array
                 [ file_json file_id "shot.png" "image/png" "PNGDATA";
                   file_json file_id "note.txt" "text/plain" "hello" ] ) ])
    ^ "|" ^ decode_s "snapshot" (obj [ str "nope" "x" ])
    ^ "|" ^ decode_s "screenshot"
        (obj
           [ ("value", Json.String "notobject");
             ("files", Json.Array [ file_json file_id "a.png" "image/png" "x" ]) ])
    ^ "|" ^ decode_s "screenshot"
        (obj
           [ ("value", obj []);
             ("files", Json.Array [ file_json "bad" "a.png" "image/png" "x" ]) ]));
  let pending_s () =
    match !Permission.pending_tool_content with
    | None -> "none"
    | Some items ->
        String.concat ","
          (List.map
             (function
               | Message.ToolText { text } -> "text:" ^ text
               | Message.ToolFile { uri; mime; name } ->
                   "file:" ^ uri ^ ";" ^ mime ^ ";" ^ opt name)
             items)
  in
  let exec_s = function
    | Error e -> "err:" ^ e
    | Ok (text, output, _) ->
        "ok:" ^ text ^ "|"
        ^ (match output with
           | None -> "-"
           | Some json -> Json.to_string (Browser_tools.json_of_message json))
  in
  Permission.pending_tool_content := None;
  line "model_result"
    (let result = Browser_tools.model_result (obj [ str "a" "1" ]) [] [] in
     exec_s result ^ " pending=" ^ pending_s ());
  line "model_result_image"
    (let file : Browser_rpc.file =
       { file_id; file_name = "shot.png"; file_mime = "image/png";
         data = "PNG" }
     in
     let saved =
       [ obj [ str "id" file_id; str "path" "/tmp/shot.png" ] ]
     in
     let result =
       Browser_tools.model_result (obj [ str "a" "1" ]) [ file ] saved
     in
     exec_s result ^ " pending=" ^ pending_s ());
  Permission.pending_tool_content := None;
  line "visibility_rename"
    (Browser_tools.ref_visibility
    ^ "|" ^ Browser_tools.selector_visibility "#a\"b"
    ^ "|" ^ Browser_tools.rename_internal_action "preview" "browser.tabs.open"
        "browser.preview failed; browser.preview_unavailable stays; browser.preview.x too"
    ^ "|" ^ Browser_tools.bare_not_attached "[browser.not_attached] No browser"
    ^ "|" ^ Browser_tools.bare_not_attached "plain"
    ^ "|" ^ Browser_tools.invalid_result_message "snapshot"
    ^ "|" ^ Browser_tools.untrusted_content);

  (* ---- previewable / show ---- *)
  let preview_s input call =
    result_s
      (Browser_tools.previewable ~session_id:"ses_1" ~directory:ws input call)
  in
  line "previewable"
    (String.concat "|"
       [ preview_s "report.html" "browser.tabs.open";
         preview_s "../outside.txt" "browser.tabs.open";
         preview_s "missing.txt" "browser.tabs.open";
         preview_s "dir1" "browser.tabs.open";
         preview_s "workspace://ses_1/report.html" "browser.tabs.open";
         preview_s "workspace://other/report.html" "browser.tabs.open";
         preview_s "a\x01b.txt" "browser.tabs.open" ]);
  line "show_errors"
    (exec_s
       (Browser_tools.show ~session_id:"ses_none" ~directory:ws
          (obj [ str "type" "navigate.path"; str "path" "note.txt";
                 str "tabID" tab_id ])
          "navigate")
    ^ "|" ^ exec_s
        (Browser_tools.show ~session_id:"ses_none" ~directory:ws
           (obj [ str "type" "preview"; str "path" "report.html" ])
           "tabs.open"));

  (* ---- uploads / exports ---- *)
  let uploads_s paths =
    match Browser_tools.read_uploads ~directory:ws paths with
    | Error e -> "err:" ^ e
    | Ok files ->
        "ok:"
        ^ String.concat ","
            (List.map
               (fun (f : Browser_rpc.file) ->
                 f.file_id ^ ";" ^ f.file_name ^ ";" ^ f.file_mime ^ ";"
                 ^ f.data)
               files)
  in
  line "read_uploads"
    (uploads_s [ ws ^ "/note.txt"; ws ^ "/pic.png" ]
    ^ "|" ^ uploads_s []
    ^ "|" ^ uploads_s [ ws ^ "/missing.txt" ]
    ^ "|" ^ uploads_s [ ws ^ "/dir1" ]
    ^ "|" ^ uploads_s [ ws ^ "/big.bin" ]
    ^ "|" ^ uploads_s [ ws ^ "/link.txt" ]);
  line "export_root_plan"
    (Browser_tools.export_root "ses_1"
    ^ "|" ^ (let directory, paths =
               Browser_tools.export_plan "ses_1"
                 [ { Browser_rpc.file_id; file_name = "my shot.png";
                     file_mime = "image/png"; data = "PNG" };
                   { Browser_rpc.file_id; file_name = "con.txt";
                     file_mime = "text/plain"; data = "hi" } ]
             in
             directory ^ " [" ^ String.concat "," paths ^ "]"));
  line "save_exports"
    (let files : Browser_rpc.file list =
       [ { file_id; file_name = "a.txt"; file_mime = "text/plain";
           data = "alpha" };
         { file_id; file_name = "b.bin";
           file_mime = "application/octet-stream"; data = "\x00\x01\x02" } ]
     in
     let plan = Browser_tools.export_plan "ses_save" files in
     let first =
       match Browser_tools.save_exports files plan with
       | Error e -> "err:" ^ e
       | Ok saved ->
           "ok:" ^ Json.to_string (Json.Array saved)
           ^ " contents="
           ^ String.concat ","
               (List.map
                  (fun path ->
                    let ic = open_in_bin path in
                    let data = really_input_string ic (in_channel_length ic) in
                    close_in ic;
                    data)
                  (snd plan))
     in
     let second =
       match Browser_tools.save_exports files plan with
       | Error e -> "err:" ^ e
       | Ok _ -> "ok"
     in
     let empty =
       match Browser_tools.save_exports [] (Browser_tools.export_plan "ses_save" []) with
       | Error e -> "err:" ^ e
       | Ok saved -> "ok:" ^ string_of_int (List.length saved)
     in
     let big =
       match
         Browser_tools.save_exports
           [ { file_id; file_name = "big"; file_mime = "x";
               data = String.make (Browser_rpc.max_file_bytes + 1) 'x' } ]
           (Browser_tools.export_plan "ses_save" [])
       with
       | Error e -> "err:" ^ e
       | Ok _ -> "ok"
     in
     first ^ "|" ^ second ^ "|" ^ empty ^ "|" ^ big);
  line "uuid_shape"
    (let u = Browser_tools.uuid () in
     Printf.sprintf "len=%d v=%c varok=%s" (String.length u) u.[14]
       (b (u.[19] = '8' || u.[19] = '9' || u.[19] = 'a' || u.[19] = 'b')));

  (* ---- rpc pure helpers ---- *)
  line "rpc_helpers"
    (Browser_rpc.base64_encode "hello?"
    ^ "|" ^ result_s (Browser_rpc.base64_decode "aGVsbG8/")
    ^ "|" ^ result_s (Browser_rpc.base64_decode "aGVsbG8")
    ^ "|" ^ result_s (Browser_rpc.base64_decode "aGVs*bG8=")
    ^ "|" ^ b (Browser_rpc.extension_origin "blob:chrome-extension://x/y")
    ^ b (Browser_rpc.extension_origin "https://example.com")
    ^ "|" ^ Browser_rpc.extension_page_refusal "chrome-extension://x/"
    ^ "|" ^ b (Browser_rpc.loopback_address "localhost:3000/x")
    ^ b (Browser_rpc.loopback_address "sub.localhost")
    ^ b (Browser_rpc.loopback_address "127.0.0.1:8080")
    ^ b (Browser_rpc.loopback_address "[::1]/x")
    ^ b (Browser_rpc.loopback_address "example.com")
    ^ b (Browser_rpc.loopback_address "localhost.evil.com")
    ^ "|" ^ (match Browser_rpc.url_protocol "  HTTPS://Example.com/x " with
             | Some (p, rest) -> p ^ rest
             | None -> "-"));
  line "rpc_codecs"
    ((match Browser_rpc.tab_of_json tab_json with
      | Ok tab -> Json.to_string (Browser_rpc.tab_to_json tab)
      | Error e -> "err:" ^ e)
    ^ "|" ^ (match Browser_rpc.tab_of_json (obj [ str "id" "bad" ]) with
             | Ok _ -> "ok"
             | Error e -> "err:" ^ e)
    ^ "|" ^ (match
               Browser_rpc.shown_of_json
                 (obj [ str "path" "report.html"; str "tabID" tab_id;
                        str "url" "workspace://ses/report.html";
                        ("tab", tab_json) ])
             with
             | Ok shown ->
                 Json.to_string (Browser_rpc.shown_to_json shown)
             | Error e -> "err:" ^ e)
    ^ "|" ^ (match Browser_rpc.outcome_of_json (obj [ str "type" "weird" ]) with
             | Ok _ -> "ok"
             | Error e -> "err:" ^ e)
    ^ "|" ^ (match
               Browser_rpc.tunnel_target_of_json
                 (obj [ str "host" "example.com"; num "port" "443" ])
             with
             | Ok t -> t.host ^ ":" ^ string_of_int t.port
             | Error e -> "err:" ^ e)
    ^ "|" ^ (match
               Browser_rpc.tunnel_target_of_json
                 (obj [ str "host" "bad host!"; num "port" "443" ])
             with
             | Ok _ -> "ok"
             | Error e -> "err:" ^ e)
    ^ "|" ^ (match
               Browser_rpc.tunnel_target_of_json
                 (obj [ str "host" "example.com"; num "port" "70000" ])
             with
             | Ok _ -> "ok"
             | Error e -> "err:" ^ e));
  let validate_s schema value =
    match Browser_rpc.validate_against schema value with
    | Ok () -> "ok"
    | Error e -> "err:" ^ e
  in
  let mobj fields = Message.Object fields in
  let mstr s = Message.String s in
  line "validate_against"
    (String.concat "|"
       [ validate_s
           (mobj [ ("type", mstr "object");
                   ("properties", mobj [ ("a", mobj [ ("type", mstr "string") ]) ]);
                   ("required", Message.Array [ mstr "a" ]) ])
           (obj []);
         validate_s
           (mobj [ ("type", mstr "string");
                   ("pattern", mstr "^tab_[a-f0-9-]{36}$") ])
           (Json.String "nope");
         validate_s
           (mobj [ ("type", mstr "integer"); ("minimum", Message.Int 1);
                   ("maximum", Message.Int 5) ])
           (Json.Number "9");
         validate_s
           (mobj [ ("type", mstr "array");
                   ("items", mobj [ ("type", mstr "boolean") ]) ])
           (Json.Array [ Json.Bool true; Json.String "x" ]);
         validate_s
           (mobj [ ("anyOf", Message.Array
                      [ mobj [ ("const", mstr "x") ];
                        mobj [ ("type", mstr "null") ] ]) ])
           (Json.String "y");
         validate_s
           (mobj [ ("type", mstr "string");
                   ("enum", Message.Array [ mstr "a"; mstr "b" ]) ])
           (Json.String "c");
         validate_s
           (mobj [ ("type", mstr "string");
                   ("contentEncoding", mstr "base64");
                   ("maxBytes", Message.Int 2) ])
           (Json.String "aGVsbG8=") ]);

  (* ---- rpc_call ---- *)
  let rpc_s method_ input =
    match Browser_tools.rpc_call ~method_ ~input with
    | Ok None -> "ok:-"
    | Ok (Some json) -> "ok:" ^ Json.to_string json
    | Error (code, message, data) ->
        "err:" ^ code ^ ":" ^ message ^ ":"
        ^ (match data with None -> "-" | Some json -> Json.to_string json)
  in
  let attach_fields =
    [ str "sessionID" "ses_rpc"; str "connectionID" "conn_1" ]
  in
  line "rpc_call"
    (String.concat "|"
       [ rpc_s "attach" None;
         rpc_s "attach" (Some (Json.String "x"));
         rpc_s "bogus" (Some (obj []));
         rpc_s "attach" (Some (obj []));
         rpc_s "attach" (Some (obj attach_fields));
         rpc_s "attach"
           (Some (obj (attach_fields @ [ str "version" "4" ])));
         rpc_s "attach"
           (Some (obj (attach_fields @ [ num "version" "3" ])));
         rpc_s "state" (Some (obj attach_fields));
         rpc_s "state"
           (Some (obj (attach_fields @ [ ("state", obj []) ])));
         rpc_s "state"
           (Some
              (obj
                 (attach_fields
                 @ [ ( "state",
                       obj
                         [ ("tabs", Json.Array []);
                           ("focusedTabID", Json.Null) ] ) ])));
         rpc_s "command"
           (Some (obj (attach_fields @ [ str "requestID" "req_1" ])));
         rpc_s "result"
           (Some (obj (attach_fields @ [ str "requestID" "req_1" ])));
         rpc_s "result"
           (Some
              (obj
                 (attach_fields
                 @ [ str "requestID" "req_1";
                     ("outcome", obj [ str "type" "weird" ]) ])));
         rpc_s "result"
           (Some
              (obj
                 (attach_fields
                 @ [ str "requestID" "req_1";
                     ( "outcome",
                       obj
                         [ str "type" "failure"; str "code" "operation_failed";
                           str "message" "boom" ] ) ])));
         rpc_s "result"
           (Some
              (obj
                 (attach_fields
                 @ [ str "requestID" "req_1";
                     ( "outcome",
                       obj
                         [ str "type" "success";
                           ( "result",
                             obj
                               [ ("value", obj [ str "a" "1" ]);
                                 ("files", Json.Array []) ] ) ] ) ]))) ]);
  line "rpc_tunnel"
    (String.concat "|"
       [ rpc_s "tunnel.open" (Some (obj attach_fields));
         rpc_s "tunnel.open"
           (Some
              (obj
                 (attach_fields
                 @ [ ( "target",
                       obj [ str "host" "bad host!"; num "port" "443" ] )
                   ])));
         rpc_s "tunnel.open"
           (Some
              (obj
                 (attach_fields
                 @ [ ( "target",
                       obj [ str "host" "example.com"; num "port" "70000" ] )
                   ])));
         rpc_s "tunnel.open"
           (Some
              (obj
                 (attach_fields
                 @ [ ( "target",
                       obj [ str "host" "example.com"; num "port" "443" ] )
                   ])));
         rpc_s "tunnel.read"
           (Some (obj (attach_fields @ [ str "tunnelID" "tun_1" ])));
         rpc_s "tunnel.write"
           (Some
              (obj
                 (attach_fields
                 @ [ str "tunnelID" "tun_1"; str "data" "aGk=" ])));
         rpc_s "tunnel.write"
           (Some
              (obj
                 (attach_fields
                 @ [ str "tunnelID" "tun_1"; str "data" "aGk=";
                     str "end" "yes" ])));
         rpc_s "tunnel.close"
           (Some (obj (attach_fields @ [ str "tunnelID" "tun_1" ])));
         rpc_s "tunnel.ticket" (Some (obj attach_fields));
         rpc_s "tunnel.grant" (Some (obj [])) ]);

  (* ---- execute ---- *)
  let exec path input =
    exec_s
      (Browser_tools.execute ~session_id:"ses_exec" ~directory:ws ~path
         input)
  in
  Browser_tools.refuse_hook :=
    Some
      (fun ~session_id:_ operations ->
        if List.mem "navigate" operations then
          Some "denied: navigate is not allowed"
        else None);
  let refused =
    exec "browser.navigate"
      (mobj [ ("tabID", mstr tab_id); ("url", mstr "https://example.com/") ])
  in
  Browser_tools.refuse_hook :=
    Some
      (fun ~session_id:_ operations ->
        if List.mem "preview" operations then
          Some "denied: preview is not allowed"
        else None);
  let preview_refused =
    exec "browser.tabs.open" (mobj [ ("path", mstr "report.html") ])
  in
  Browser_tools.refuse_hook := None;
  line "execute"
    (String.concat "|"
       [ refused;
         preview_refused;
         exec "browser.nope" (mobj []);
         exec "browser.tabs.list" (mobj [ ("bogus", mstr "x") ]);
         exec "browser.tabs.list" (mobj []);
         exec "tabs.list" (mobj []);
         exec "browser.navigate"
           (mobj
              [ ("tabID", mstr tab_id); ("url", mstr "https://example.com/") ]);
         exec "browser.wait"
           (mobj [ ("tabID", mstr tab_id); ("delayMs", Message.Int 5) ]);
         exec "browser.evaluate" (mobj [ ("tabID", mstr tab_id) ]);
         exec "browser.tabs.open" (mobj [ ("path", mstr "report.html") ]) ])
