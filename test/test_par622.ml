(* par622: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   feature-plugins/{home/footer,prompt/{footer,goal,btw}}.tsx,
   component/prompt/{index,autocomplete,metadata,move,
   draft-stash,local-attachment}.tsx/ts, component/dialog-stash.tsx,
   prompt/{attachment,codec,content,directory-completion,
   directory-recents,display,frecency,history,mention,parse,part,
   reference-completion,restore,stash,traits}.ts/tsx,
   routes/session/composer/{index,tabs}.tsx/ts).

   Gap fixed: the original keeps one files list -- insertPart and
   pasteAttachment push in composer order, and
   syncExtmarksWithPromptParts refills the mentioned slots in
   document order on every edit while
   preserveMentionlessPromptAttachments keeps a mentionless
   part's slot (prompt/attachment.ts, component/prompt/index.tsx).
   The replica splits file mentions from attachment chips and
   entry_to_json wrote every mention before every chip, so a
   prompt like "[Image 1] @a.ts" entered history/the stash with
   its files reordered, and an entry the original wrote in
   composer order came back reordered on rewrite (which also
   breaks isDuplicateEntry's whole-entry JSON comparison across
   terminals). The two lists now merge by mention start, each
   list's own order kept; a mentionless chip merges at its
   recorded start (0 for an absent mention) and a tie goes to
   the mention. The editor-context subsystem and the composer
   draft media strip remain the known gaps recorded earlier,
   not new findings. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par622: " ^ name)

let chip ?name ~uri ~label ~start () : Tui_input.file_chip =
  {
    uri;
    name;
    description = None;
    path = None;
    server = None;
    label;
    start;
    stop = start + String.length label;
  }

let file_mention name start : Tui_input.mention =
  {
    kind = Tui_input.File;
    name;
    start;
    stop = start + String.length name + 1;
    text = "@" ^ name;
    path = None;
  }

let mk_entry text mentions files : Tui_input.history_entry =
  { text; mode = Tui_input.Normal; pasted = []; mentions; files; raw = None }

(* The uris of the written files array, in order. *)
let written_uris entry =
  match Json.find "files" (Prompt_attach.entry_to_json entry) with
  | Some (Json.Array files) ->
      List.map
        (fun file ->
          match Json.find "uri" file with
          | Some (Json.String uri) -> uri
          | _ -> "?")
        files
  | _ -> []

let image =
  chip ~name:"clipboard" ~uri:"data:image/png;base64,AAA"
    ~label:"[Image 1]" ~start:0 ()

(* --- a chip before an @ mention keeps its place --- *)

let () =
  let entry =
    mk_entry "[Image 1] @a.ts" [ file_mention "/a.ts" 10 ] [ image ]
  in
  check "image before mention stays first"
    (written_uris entry
     = [ "data:image/png;base64,AAA"; "file:///a.ts" ]);
  let entry =
    mk_entry "@a.ts [Image 1]" [ file_mention "/a.ts" 0 ]
      [ { image with start = 6; stop = 15 } ]
  in
  check "mention before image stays first"
    (written_uris entry
     = [ "file:///a.ts"; "data:image/png;base64,AAA" ])

(* --- mentions and chips interleave by start --- *)

let () =
  let entry =
    mk_entry "@a.ts [Image 1] @b.ts"
      [ file_mention "/a.ts" 0; file_mention "/b.ts" 16 ]
      [ { image with start = 6; stop = 15 } ]
  in
  let uris = written_uris entry in
  check "interleaved by start"
    (uris
     = [
         "file:///a.ts";
         "data:image/png;base64,AAA";
         "file:///b.ts";
       ]);
  (* each list's own order is kept: two chips written in slot
     order stay in that order even when their starts descend *)
  let pdf =
    chip ~name:"doc.pdf" ~uri:"data:application/pdf;base64,BBB"
      ~label:"[PDF 1]" ~start:0 ()
  in
  let entry =
    mk_entry "[Image 1] [PDF 1]" []
      [ { image with start = 10; stop = 19 }; pdf ]
  in
  check "chip-only order kept"
    (written_uris entry
     = [ "data:image/png;base64,AAA"; "data:application/pdf;base64,BBB" ])

(* --- a mentionless chip merges at its recorded start --- *)

let () =
  let mentionless =
    chip ~uri:"data:image/png;base64,CCC" ~label:"" ~start:0 ()
  in
  let entry = mk_entry "look @a.ts" [ file_mention "/a.ts" 5 ] [ mentionless ] in
  check "mentionless before later mention"
    (written_uris entry
     = [ "data:image/png;base64,CCC"; "file:///a.ts" ]);
  let entry = mk_entry "@a.ts look" [ file_mention "/a.ts" 0 ] [ mentionless ] in
  check "mention at zero wins the tie"
    (written_uris entry
     = [ "file:///a.ts"; "data:image/png;base64,CCC" ])

(* --- an original-written entry round-trips in order --- *)

let () =
  let json =
    Json.Object
      [
        ("text", Json.String "[Image 1] @a.ts");
        ( "files",
          Json.Array
            [
              Json.Object
                [
                  ("uri", Json.String "data:image/png;base64,AAA");
                  ("name", Json.String "clipboard");
                  ( "mention",
                    Json.Object
                      [
                        ("start", Json.Number "0");
                        ("end", Json.Number "9");
                        ("text", Json.String "[Image 1]");
                      ] );
                ];
              Json.Object
                [
                  ("uri", Json.String "file:///a.ts");
                  ("name", Json.String "/a.ts");
                  ( "mention",
                    Json.Object
                      [
                        ("start", Json.Number "10");
                        ("end", Json.Number "15");
                        ("text", Json.String "@/a.ts");
                      ] );
                ];
            ] );
        ("agents", Json.Array []);
        ("skills", Json.Array []);
        ("pasted", Json.Array []);
        ("mode", Json.String "normal");
      ]
  in
  match Prompt_attach.entry_of_json json with
  | None -> check "original entry parses" false
  | Some parsed ->
      check "round-trip keeps file order"
        (written_uris parsed
         = [ "data:image/png;base64,AAA"; "file:///a.ts" ])
