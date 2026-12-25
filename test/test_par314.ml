open Ocaml_opencode_lib

(* par314 composer/input/history/autocomplete/mention/paste/queue/steer
   scan vs original v2.6.6 TS TUI (packages/tui):
   - prompt/attachment.ts promptAttachmentLabel: the file: video
     pattern /^file:.*\.(mp4|mov|m4v)$/i stops at every JS line
     terminator (U+2028/U+2029 too), and the count is a JS double
     (Number(match[1])), not a saturating integer.
   - prompt/history.tsx isServerFile: !file.path, so an empty path
     is no local path (server recording, kept-media copy, send).
   - component/prompt/metadata.tsx model truncation:
     .replace(/\s+…$/, "…") with JS \s (NBSP included). *)

let check name cond = if not cond then failwith ("par314: " ^ name)

let chip ?(label = "") ?path ?server uri : Tui_input.file_chip =
  {
    uri;
    name = None;
    description = None;
    path;
    server;
    label;
    start = 0;
    stop = String.length label;
  }

let () =
  (* --- attachment label: line terminators in a file: video uri --- *)
  check "plain file video"
    (Prompt_attach.label_for [] "file:///tmp/clip.mp4" = Some "[Video 1]");
  check "uppercase FILE video"
    (Prompt_attach.label_for [] "FILE:///tmp/CLIP.MOV" = Some "[Video 1]");
  check "newline breaks video pattern"
    (Prompt_attach.label_for [] "file:///tmp/a\nb.mp4" = None);
  check "U+2028 breaks video pattern"
    (Prompt_attach.label_for [] "file:///tmp/a\xe2\x80\xa8b.mp4" = None);
  check "U+2029 breaks video pattern"
    (Prompt_attach.label_for [] "file:///tmp/a\xe2\x80\xa9b.m4v" = None);
  (* --- attachment label: JS double count --- *)
  let big = chip ~label:"[Image 9999999999]" "data:image/png;base64,AA==" in
  check "count past 1e9 keeps counting"
    (Prompt_attach.label_for [ big ] "data:image/png;base64,BB=="
    = Some "[Image 10000000000]");
  let huge =
    chip ~label:"[Image 999999999999999999999]" "data:image/png;base64,AA=="
  in
  check "count prints as JS number"
    (Prompt_attach.label_for [ huge ] "data:image/png;base64,BB=="
    = Some "[Image 1e+21]");
  check "ordinary count"
    (Prompt_attach.label_for
       [ chip ~label:"[PDF 2]" "data:application/pdf;base64,AA==" ]
       "data:application/pdf;base64,BB=="
    = Some "[PDF 3]");
  (* --- empty path is no local path --- *)
  check "is_server_file empty path"
    (Prompt_attach.is_server_file (chip ~path:"" "file:///srv/a.png"));
  check "is_server_file real path"
    (not (Prompt_attach.is_server_file (chip ~path:"/tmp/a.png" "file:///tmp/a.png")));
  check "is_server_file mention"
    (not
       (Prompt_attach.is_server_file
          (chip ~label:"@a.png" ~path:"" "file:///srv/a.png")));
  let entry =
    match
      Prompt_attach.parse_history
        "{\"text\":\"hi\",\"pasted\":[],\"files\":[{\"uri\":\"file:///srv/a.png\",\"path\":\"\"}]}\n"
    with
    | [ entry ] -> entry
    | _ -> failwith "par314: parse_history entry"
  in
  (match entry.Tui_input.files with
   | [ file ] ->
       check "empty path loads as no path" (file.Tui_input.path = None);
       check "server recorded for empty path" (file.Tui_input.server = Some "")
   | _ -> failwith "par314: parse_history files");
  check "kept_uri empty path sends uri as-is"
    (Prompt_attach.kept_uri (chip ~path:"" "file:///srv/a.png")
    = Some "file:///srv/a.png");
  check "unreadable_names empty path"
    (Prompt_attach.unreadable_names [ chip ~path:"" "file:///srv/a.png" ] = []);
  (* persistable: a data: image with an empty path gets a kept copy,
     its uri is not rewritten to the empty path *)
  let state_dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "par314-%d" (Unix.getpid ()))
  in
  (try Unix.mkdir state_dir 0o755 with Unix.Unix_error _ -> ());
  let data_uri = "data:image/png;base64,iVBORw0KGgo=" in
  let persisted =
    Prompt_attach.persistable_entry state_dir
      {
        Tui_input.text = "hi";
        mode = Tui_input.Normal;
        pasted = [];
        mentions = [];
        files = [ chip ~label:"[Image 1]" ~path:"" data_uri ];
        raw = None;
      }
  in
  (match persisted.Tui_input.files with
   | [ file ] ->
       check "persistable empty path kept copy"
         (match file.Tui_input.path with
          | Some path -> path <> "" && Sys.file_exists path
          | None -> false);
       check "persistable uri is the kept file"
         (String.length file.Tui_input.uri > 7
         && String.sub file.Tui_input.uri 0 7 = "file://")
   | _ -> failwith "par314: persistable files");
  (* --- metadata model truncation trims JS whitespace --- *)
  let session = Session.create_new ~title:"Par314" () in
  let tui =
    Tui.create ~agent:"build" ~model:"abcdefg\xc2\xa0hijklm"
      ~provider:"p0" ~directory:"/tmp/proj" ~color_enabled:false session
  in
  let layout = Tui.metadata_layout ~width:12 ~terminal_width:80 tui in
  check "metadata NBSP before ellipsis trimmed"
    (layout.Tui.m_model = "abcdefg\xe2\x80\xa6");
  print_endline "par314 ok"
