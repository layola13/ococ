(* par534: composer/home rescan vs opencode v2.6.6 (original
   read as text only, never compiled or run: TS routes/home.tsx,
   component/prompt/{index,autocomplete,metadata,move,
   draft-stash,local-attachment}, prompt/{parse,display,content,
   part,mention,history,stash,attachment,codec,restore,traits,
   reference-completion,directory-completion,directory-recents,
   frecency}, feature-plugins/{home,prompt}/footer.tsx).

   Gaps fixed:
   - prompt/history.tsx appendPrompt/removePrompt shift or drop
     every present mention, empty text included; only a part
     with no mention stays put.  A history/stash/projected entry
     can carry mention {start,end,text:""}, which the port kept
     unshifted on append and kept whole on redo removal even
     when it sat inside the removed segment.  Absent is the
     empty text at (0,0) in this model and still stays.
   - component/prompt/local-attachment.ts keptVideoExtension
     slices six UTF-16 units, not six bytes: an astral character
     inside them counts two, so the letters a byte slice kept
     after it were already cut in the original. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par534: " ^ name)

let mention kind name start stop text : Tui_input.mention =
  { kind; name; start; stop; text; path = None }

let chip label start stop : Tui_input.file_chip =
  {
    uri = "data:image/png;base64,AAA";
    name = Some "a.png";
    description = None;
    path = None;
    server = None;
    label;
    start;
    stop;
  }

let entry ?(mentions = []) ?(files = []) text : Tui_input.history_entry =
  { text; mode = Normal; pasted = []; mentions; files; raw = None }

let () =
  (* the empty-text range is reachable: parsePromptInfo keeps a
     mention as written, text "" included *)
  let json =
    match
      Json.parse
        {|{"text":"hi there","pasted":[],"agents":[{"name":"reviewer","mention":{"start":3,"end":3,"text":""}}],"files":[{"uri":"data:image/png;base64,AAA","mention":{"start":4,"end":4,"text":""}}]}|}
    with
    | Ok json -> json
    | Error _ -> failwith "par534: fixture parse"
  in
  let loaded =
    match Prompt_attach.entry_of_json json with
    | Some entry -> entry
    | None -> failwith "par534: entry_of_json"
  in
  check "empty mention range loads"
    (match (loaded.mentions, loaded.files) with
     | [ m ], [ f ] ->
         m.text = "" && m.start = 3 && m.stop = 3 && f.label = ""
         && f.start = 4 && f.stop = 4
     | _ -> false);

  (* appendPrompt: the restored entry's present empty-text
     mentions shift by the separator offset; an absent mention
     (empty text at 0,0) and the draft's own chips stay *)
  let restored =
    entry
      ~mentions:
        [
          mention Tui_input.Agent "reviewer" 3 3 "";
          mention Tui_input.Skill "deploy" 0 0 "";
        ]
      ~files:[ chip "" 4 4; chip "" 0 0 ]
      "back"
  in
  let draft =
    {
      (Tui_input.of_text "hi") with
      Tui_input.mentions = [ mention Tui_input.Agent "own" 1 1 "" ];
    }
  in
  let appended = Tui_input.append_entry draft restored in
  check "append text" (appended.text = "hi\n\nback");
  check "append shifts empty mention, absent stays"
    (match appended.mentions with
     | [ own; shifted; absent ] ->
         own.start = 1 && shifted.start = 7 && shifted.stop = 7
         && absent.start = 0 && absent.stop = 0
     | _ -> false);
  check "append shifts empty file mention, absent stays"
    (match appended.files with
     | [ shifted; absent ] ->
         shifted.start = 8 && shifted.stop = 8 && absent.start = 0
         && absent.stop = 0
     | _ -> false);

  (* removePrompt: an empty-text mention inside the removed
     segment drops with it, a later one shifts left, one before
     it and an absent one stay *)
  let state =
    {
      (Tui_input.of_text "x\n\nSEG tail") with
      Tui_input.mentions =
        [
          mention Tui_input.Agent "before" 0 0 "";
          mention Tui_input.Agent "inside" 4 4 "";
          mention Tui_input.Agent "later" 8 8 "";
        ];
      files = [ chip "" 5 5; chip "" 9 9 ];
    }
  in
  (* "before" above is the absent shape; give the before case a
     present range in the second state below *)
  let removed = Tui_input.remove_restored_at state "SEG" 3 in
  check "remove text" (removed.text = "x\n\n tail");
  check "remove drops inside empty mention, shifts later"
    (match removed.mentions with
     | [ absent; later ] ->
         absent.name = "before" && absent.start = 0
         && later.name = "later" && later.start = 5 && later.stop = 5
     | _ -> false);
  check "remove drops inside empty file mention, shifts later"
    (match removed.files with
     | [ later ] -> later.start = 6 && later.stop = 6
     | _ -> false);
  let state =
    {
      (Tui_input.of_text "ab\n\nSEG") with
      Tui_input.mentions = [ mention Tui_input.Agent "before" 1 2 "" ];
    }
  in
  let removed = Tui_input.remove_restored_at state "SEG" 4 in
  check "remove keeps empty mention before segment"
    (removed.text = "ab"
    &&
    match removed.mentions with
    | [ m ] -> m.start = 1 && m.stop = 2
    | _ -> false);
  (* an absent mention survives a segment at the very start,
     where a present (0,0) range would shift negative *)
  let state =
    {
      (Tui_input.of_text "SEG x") with
      Tui_input.mentions = [ mention Tui_input.Agent "absent" 0 0 "" ];
      files = [ chip "" 0 0 ];
    }
  in
  let removed = Tui_input.remove_restored_at state "SEG" 0 in
  check "remove at start keeps absent parts"
    (removed.text = " x" && List.length removed.mentions = 1
    && List.length removed.files = 1);

  (* keptVideoExtension: slice(6) counts UTF-16 units *)
  check "kept ext astral inside slice"
    (Prompt_attach.kept_extension "vid\u{1f600}eo/x-1" = ".ox-1");
  check "kept ext astral straddling slice"
    (Prompt_attach.kept_extension "abcde\u{1f600}x" = ".x");
  check "kept ext astral subtype stripped"
    (Prompt_attach.kept_extension "video/\u{1f600}x" = ".x");
  check "kept ext neighbours unchanged"
    (Prompt_attach.kept_extension "video/quicktime" = ".mov"
    && Prompt_attach.kept_extension "image/heic" = ".heic"
    && Prompt_attach.kept_extension "heic" = ".");
  print_endline "par534 ok"
