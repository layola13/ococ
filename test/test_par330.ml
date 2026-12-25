(* par330: composer/home scan vs opencode v2.6.6
   (prompt/history.tsx, prompt/stash.tsx, prompt/restore.ts,
   prompt/codec.ts, prompt/history.tsx appendPrompt/removePrompt,
   component/prompt/draft-stash.ts):
   - history/stash entries serialize in the composer shape
     (emptyPrompt field order text/files/agents/skills/pasted,
     empty arrays kept, mode explicit incl. "normal"); the
     original dedups by JSON.stringify, so the old omitted/
     reordered shape appended duplicates across terminals
   - undo/revert/fork restore the whole prompt: projected file
     parts (source uri / inline data), agent and skill mentions
     ride back as chips, appended after the draft with ranges
     shifted; text alone lost every attachment on resubmit
   - redo (removePrompt) removes only the restored segment,
     leaving text typed after it and its chips; an edited
     segment is left alone *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par330: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let empty_entry text : Tui_input.history_entry =
  { text; mode = Normal; pasted = []; mentions = []; files = []; raw = None }

let () =
  (* --- entry serialization shape --- *)
  let written =
    Json.to_string (Prompt_attach.entry_to_json (empty_entry "hi"))
  in
  check "canonical empty entry"
    (written
     = {|{"text":"hi","files":[],"agents":[],"skills":[],"pasted":[],"mode":"normal"}|});
  let shell =
    Json.to_string
      (Prompt_attach.entry_to_json
         { (empty_entry "ls") with mode = Tui_input.Shell })
  in
  check "shell mode explicit" (contains shell {|"mode":"shell"|});
  let with_parts : Tui_input.history_entry =
    {
      text = "look @src/a.ml [Image 1] @reviewer";
      mode = Normal;
      pasted = [];
      mentions =
        [
          {
            kind = File;
            name = "src/a.ml";
            start = 5;
            stop = 14;
            text = "@src/a.ml";
            path = None;
          };
          {
            kind = Agent;
            name = "reviewer";
            start = 25;
            stop = 34;
            text = "@reviewer";
            path = None;
          };
        ];
      files =
        [
          {
            uri = "data:image/png;base64,AAA";
            name = Some "clipboard";
            description = None;
            path = Some "/tmp/shot.png";
            server = None;
            label = "[Image 1]";
            start = 15;
            stop = 24;
          };
        ];
      raw = None;
    }
  in
  let written = Json.to_string (Prompt_attach.entry_to_json with_parts) in
  check "mention file uri,name,mention order"
    (contains written
       {|{"uri":"file:///src/a.ml","name":"src/a.ml","mention":{"start":5,"end":14,"text":"@src/a.ml"}}|}
     || contains written {|"name":"src/a.ml","mention"|});
  check "chip uri,name,path,mention order"
    (contains written
       {|{"uri":"data:image/png;base64,AAA","name":"clipboard","path":"/tmp/shot.png","mention":{"start":15,"end":24,"text":"[Image 1]"}}|});
  check "files before pasted"
    (let files_at =
       let rec go i =
         if i + 7 > String.length written then -1
         else if String.sub written i 7 = {|"files"|} then i
         else go (i + 1)
       in
       go 0
     in
     files_at >= 0
     && contains
          (String.sub written files_at (String.length written - files_at))
          {|"pasted":[]|});

  (* --- restored prompt entry (codec.ts projectedPromptInput) --- *)
  let message =
    Message.user ~files:
      [
        Message.Object
          [
            ("mime", Message.String "text/plain");
            ( "source",
              Message.Object
                [
                  ("type", Message.String "uri");
                  ("uri", Message.String "file:///proj/src/a.ml");
                ] );
            ("name", Message.String "src/a.ml");
            ( "mention",
              Message.Object
                [
                  ("start", Message.Int 5);
                  ("end", Message.Int 14);
                  ("text", Message.String "@src/a.ml");
                ] );
          ];
        Message.Object
          [
            ("mime", Message.String "image/png");
            ( "source",
              Message.Object [ ("type", Message.String "inline") ] );
            ("data", Message.String "AAA");
            ("name", Message.String "clipboard");
            ( "mention",
              Message.Object
                [
                  ("start", Message.Int 15);
                  ("end", Message.Int 24);
                  ("text", Message.String "[Image 1]");
                ] );
          ];
      ]
      ~agents:
        [
          Message.Object
            [
              ("name", Message.String "reviewer");
              ( "mention",
                Message.Object
                  [
                    ("start", Message.Int 25);
                    ("end", Message.Int 34);
                    ("text", Message.String "@reviewer");
                  ] );
            ];
        ]
      ~skills:
        [ Message.Object [ ("id", Message.String "deploy") ] ]
      "look @src/a.ml [Image 1] @reviewer"
  in
  let entry =
    match Prompt_attach.restored_prompt_entry message with
    | Some entry -> entry
    | None -> failwith "par330: restored entry"
  in
  check "restored text" (entry.text = "look @src/a.ml [Image 1] @reviewer");
  check "restored file mention"
    (List.exists
       (fun (m : Tui_input.mention) ->
         m.kind = File && m.name = "src/a.ml" && m.start = 5 && m.stop = 14)
       entry.mentions);
  check "restored agent mention"
    (List.exists
       (fun (m : Tui_input.mention) ->
         m.kind = Agent && m.name = "reviewer" && m.start = 25)
       entry.mentions);
  check "restored mentionless skill"
    (List.exists
       (fun (m : Tui_input.mention) ->
         m.kind = Skill && m.name = "deploy" && m.text = "")
       entry.mentions);
  check "restored inline image chip"
    (match entry.files with
     | [ chip ] ->
         chip.uri = "data:image/png;base64,AAA"
         && chip.label = "[Image 1]" && chip.start = 15 && chip.stop = 24
     | _ -> false);
  check "non-user restores nothing"
    (Prompt_attach.restored_prompt_entry (Message.system "x") = None);

  (* --- append_entry: draft kept, chips shifted, normal mode --- *)
  let draft =
    {
      (Tui_input.of_text "draft") with
      mode = Tui_input.Shell;
    }
  in
  let appended = Tui_input.append_entry draft entry in
  check "appended text"
    (appended.text = "draft\n\nlook @src/a.ml [Image 1] @reviewer");
  check "appended mode normal" (appended.mode = Tui_input.Normal);
  check "appended cursor end"
    (appended.cursor = String.length appended.text);
  check "appended chip shifted"
    (match appended.files with
     | [ chip ] -> chip.start = 7 + 15 && chip.stop = 7 + 24
     | _ -> false);
  check "appended mention shifted"
    (List.exists
       (fun (m : Tui_input.mention) -> m.name = "src/a.ml" && m.start = 12)
       appended.mentions);
  let fresh = Tui_input.append_entry (Tui_input.create ()) entry in
  check "append to empty draft unshifted"
    (fresh.text = entry.text
     && (match fresh.files with [ chip ] -> chip.start = 15 | _ -> false));

  (* --- remove_restored: redo leaves typed-after text/chips --- *)
  let typed =
    { appended with text = appended.text ^ " and more"; cursor = 0 }
  in
  let removed = Tui_input.remove_restored typed entry in
  (* removePrompt joiner: prefix and suffix rejoin with a blank
     line unless either side already ends/starts with one *)
  check "redo keeps draft and typed-after"
    (removed.text = "draft\n\n and more");
  check "redo drops restored chips" (removed.files = []);
  check "redo drops restored mentions"
    (not
       (List.exists
          (fun (m : Tui_input.mention) -> m.name = "src/a.ml")
          removed.mentions));
  check "redo keeps mentionless skill"
    (List.exists
       (fun (m : Tui_input.mention) -> m.kind = Skill)
       removed.mentions);
  let edited =
    { appended with text = "draft\n\nlook @src/a.ml [Image 1] @other" }
  in
  check "redo edited segment left alone"
    ((Tui_input.remove_restored edited entry).text = edited.text);
  let only = Tui_input.remove_restored fresh entry in
  check "redo sole restored clears" (only.text = "" && only.files = []);

  print_endline "test_par330 ok"
