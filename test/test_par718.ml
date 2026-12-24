(* par718 probe pins: editor context pure slice vs opencode v2.6.6
   context/editor.ts + component/prompt/index.tsx (text only). *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par718: " ^ name)

let pos line character : Editor_context.position = { line; character }

let range text sl sc el ec : Editor_context.range =
  { text; start = pos sl sc; end_ = pos el ec }

let () =
  (* env port: CLAUDE_CODE_SSE_PORT wins, 1..65535 only *)
  check "port claude wins"
    (Editor_context.env_port (function
       | "CLAUDE_CODE_SSE_PORT" -> Some "1234"
       | _ -> Some "9999")
     = Some 1234);
  check "port fallback"
    (Editor_context.env_port (function
       | "OPENCODE_EDITOR_SSE_PORT" -> Some "4321"
       | _ -> None)
     = Some 4321);
  check "port invalid"
    (Editor_context.parse_port (Some "0") = None
    && Editor_context.parse_port (Some "65536") = None
    && Editor_context.parse_port (Some "abc") = None
    && Editor_context.parse_port None = None);
  (* selection key *)
  check "key none" (Editor_context.selection_key None = "");
  let sel : Editor_context.selection =
    {
      file_path = "/a/b.ml";
      source = Some "websocket";
      ranges = [ range "let x = 1" 3 0 3 9 ];
    }
  in
  check "key shape"
    (Editor_context.selection_key (Some sel) = "/a/b.ml\0003\0000\0003\0009\000let x = 1");
  (* labels *)
  check "range label same line"
    (Editor_context.range_label (range "x" 3 0 3 9) = Some "#3");
  check "range label span"
    (Editor_context.range_label (range "x" 3 0 5 1) = Some "#3-5");
  check "range label empty"
    (Editor_context.range_label (range "" 3 2 3 2) = None);
  check "file label" (Editor_context.file_label sel = "b.ml#3");
  let index_sel : Editor_context.selection =
    {
      file_path = "/a/prompt/index.tsx";
      source = None;
      ranges = [ range "x" 10 0 12 0; range "y" 20 0 20 5 ];
    }
  in
  check "file label index +N"
    (Editor_context.file_label index_sel = "prompt/index.tsx#10-12 +1");
  (* format: opened-file form *)
  let opened : Editor_context.selection =
    { file_path = "/a/b.ml"; source = None; ranges = [ range "" 3 2 3 2 ] }
  in
  check "format opened"
    (Editor_context.format_context opened
     = "<system-update>Note: The user opened the file \"/a/b.ml\". This may or may not be relevant to the current task.</system-update>\n");
  check "format single"
    (Editor_context.format_context sel
     = "<system-update>Note: The user selected #3 from \"/a/b.ml\". ```let x = 1```\n\n This may or may not be relevant to the current task.</system-update>\n");
  check "format multi prefix"
    (let text = Editor_context.format_context index_sel in
     String.length text > 0
     && (let needle = "Selection 1: #10-12" in
         let rec go i =
           i + String.length needle <= String.length text
           && (String.sub text i (String.length needle) = needle || go (i + 1))
         in
         go 0));
  (* label state *)
  check "label none"
    (Editor_context.label_state ~selection:None ~sent:false
     = Editor_context.None_state);
  check "label pending"
    (Editor_context.label_state ~selection:(Some sel) ~sent:false
     = Editor_context.Pending);
  check "label sent"
    (Editor_context.label_state ~selection:(Some sel) ~sent:true
     = Editor_context.Sent);
  (* JSON decode: ranges form, legacy form, rejects *)
  let decode text = Editor_context.selection_of_json (Json.parse_exn text) in
  (match
     decode
       {|{"filePath":"/a/b.ml","source":"zed","ranges":[{"text":"x","selection":{"start":{"line":1,"character":0},"end":{"line":1,"character":1}}}]}|}
   with
   | Some decoded ->
       check "decode ranges"
         (decoded.file_path = "/a/b.ml" && decoded.source = Some "zed"
         && List.length decoded.ranges = 1)
   | None -> check "decode ranges" false);
  (match
     decode
       {|{"filePath":"/a/b.ml","text":"x","selection":{"start":{"line":1,"character":0},"end":{"line":2,"character":0}}}|}
   with
   | Some decoded -> check "decode legacy" (List.length decoded.ranges = 1)
   | None -> check "decode legacy" false);
  check "decode rejects empty ranges"
    (decode {|{"filePath":"/a/b.ml","ranges":[]}|} = None);
  check "decode rejects no path" (decode {|{"ranges":[]}|} = None);
  print_endline "par718 ok"
