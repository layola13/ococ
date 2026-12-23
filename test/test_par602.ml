(* par602: composer/home rescan vs opencode v2.6.6
   (prompt/codec.ts:14-38 projectedPromptInput,
   prompt/history.tsx:261-272 parsePromptInfo,
   component/prompt/index.tsx:1513/1554 submit files):
   a sent/history prompt's file part keeps uri, name,
   description and mention as written, whatever the mention
   text looks like. ococ turned every "@..." file part into a
   file mention and rebuilt the uri from the mention name on
   resubmit/history rewrite, so an inline data:/https:/media:
   attachment mentioned as "@x.png" (or a file part carrying a
   description, a kept path/server, no name, or a uri the name
   cannot reproduce) lost its uri/description -- the attachment
   itself. Only a mention that rebuilds the part exactly (the
   autocomplete createFilePart shape) becomes a mention now;
   the rest stay file chips. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par602: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let entry_of text files_json =
  match
    Prompt_attach.entry_of_json
      (Json.Object
         [
           ("text", Json.String text);
           ("files", files_json);
           ("agents", Json.Array []);
           ("skills", Json.Array []);
           ("pasted", Json.Array []);
           ("mode", Json.String "normal");
         ])
  with
  | Some entry -> entry
  | None -> failwith "par602: entry_of_json"

let file_json fields = Json.Array [ Json.Object fields ]

let mention start stop text =
  ( "mention",
    Json.Object
      [
        ("start", Json.Number (string_of_int start));
        ("end", Json.Number (string_of_int stop));
        ("text", Json.String text);
      ] )

let () =
  (* Inline image mentioned as "@shot.png": the data uri and
     description ride back as a chip, not a rebuilt file uri. *)
  let entry =
    entry_of "look @shot.png"
      (file_json
         [
           ("uri", Json.String "data:image/png;base64,AAA");
           ("name", Json.String "shot.png");
           ("description", Json.String "the screenshot");
           mention 5 14 "@shot.png";
         ])
  in
  check "inline @ file stays chip" (entry.mentions = []);
  check "inline @ chip keeps uri/description"
    (match entry.files with
     | [ chip ] ->
         chip.uri = "data:image/png;base64,AAA"
         && chip.description = Some "the screenshot"
         && chip.label = "@shot.png" && chip.start = 5 && chip.stop = 14
     | _ -> false);
  let written = Json.to_string (Prompt_attach.entry_to_json entry) in
  check "history rewrite keeps inline uri"
    (contains written {|"uri":"data:image/png;base64,AAA"|});
  check "history rewrite keeps description"
    (contains written {|"description":"the screenshot"|});
  check "submit payload keeps inline uri"
    (match Prompt_attach.files_json entry.files with
     | Some [ Message.Object fields ] ->
         List.assoc_opt "uri" fields
         = Some (Message.String "data:image/png;base64,AAA")
         && List.assoc_opt "description" fields
            = Some (Message.String "the screenshot")
     | _ -> false);
  (* Undo/fork restore of the same shape (codec.ts): the inline
     bytes survive append into a draft, ranges shifted. *)
  let restored =
    match
      Prompt_attach.restored_prompt_entry
        (Message.user
           ~files:
             [
               Message.Object
                 [
                   ("mime", Message.String "image/png");
                   ( "source",
                     Message.Object [ ("type", Message.String "inline") ] );
                   ("data", Message.String "AAA");
                   ("name", Message.String "shot.png");
                   ("description", Message.String "the screenshot");
                   ( "mention",
                     Message.Object
                       [
                         ("start", Message.Int 5);
                         ("end", Message.Int 14);
                         ("text", Message.String "@shot.png");
                       ] );
                 ];
             ]
           "look @shot.png")
    with
    | Some entry -> entry
    | None -> failwith "par602: restored entry"
  in
  check "restored inline @ file is chip"
    (restored.mentions = []
    &&
    match restored.files with
    | [ chip ] -> chip.uri = "data:image/png;base64,AAA"
    | _ -> false);
  let appended =
    Tui_input.append_entry (Tui_input.of_text "draft") restored
  in
  check "appended @ chip shifted, uri kept"
    (match appended.files with
     | [ chip ] ->
         chip.uri = "data:image/png;base64,AAA" && chip.start = 12
         && chip.stop = 21
     | _ -> false);
  (* https uri with no name: no invented name, uri exact. *)
  let entry =
    entry_of "see @doc.pdf"
      (file_json
         [
           ("uri", Json.String "https://example.test/doc.pdf");
           mention 4 12 "@doc.pdf";
         ])
  in
  check "https @ file stays chip, nameless"
    (entry.mentions = []
    &&
    match entry.files with
    | [ chip ] ->
        chip.uri = "https://example.test/doc.pdf" && chip.name = None
    | _ -> false);
  check "nameless chip writes no name"
    (not
       (contains
          (Json.to_string (Prompt_attach.entry_to_json entry))
          {|"name"|}));
  (* file uri carrying a description, and one whose query the
     mention name cannot reproduce: both stay chips verbatim. *)
  let entry =
    entry_of "read @a.ml"
      (file_json
         [
           ("uri", Json.String "file:///proj/a.ml");
           ("name", Json.String "a.ml");
           ("description", Json.String "entry point");
           mention 5 10 "@a.ml";
         ])
  in
  check "described file @ stays chip"
    (entry.mentions = []
    &&
    match entry.files with
    | [ chip ] -> chip.description = Some "entry point"
    | _ -> false);
  let entry =
    entry_of "read @a.ml"
      (file_json
         [
           ("uri", Json.String "file:///proj/a.ml?start=3&view=full");
           ("name", Json.String "a.ml#3");
           mention 5 10 "@a.ml";
         ])
  in
  check "unreproducible file uri stays chip"
    (entry.mentions = []
    &&
    match entry.files with
    | [ chip ] -> chip.uri = "file:///proj/a.ml?start=3&view=full"
    | _ -> false);
  (* Contrast: the autocomplete shape still becomes a mention
     and resubmits to the exact uri, line range included. *)
  let entry =
    entry_of "look @src/a.ml#5-9"
      (file_json
         [
           ("uri", Json.String "file:///proj/src/a.ml?start=5&end=9");
           ("name", Json.String "src/a.ml#5-9");
           mention 5 19 "@src/a.ml#5-9";
         ])
  in
  check "createFilePart shape stays mention" (entry.files = []);
  check "mention resubmits exact uri"
    (match Prompt_attach.mention_files_json entry.mentions with
     | [ Message.Object fields ] ->
         List.assoc_opt "uri" fields
         = Some
             (Message.String "file:///proj/src/a.ml?start=5&end=9")
         && List.assoc_opt "name" fields
            = Some (Message.String "src/a.ml#5-9")
     | _ -> false)
