(* par538: composer/home rescan vs opencode v2.6.6 (original
   read as text only, never compiled or run: TS routes/home.tsx,
   component/prompt/{index,autocomplete,metadata,move,
   draft-stash,local-attachment}, prompt/{parse,display,content,
   part,mention,history,stash,attachment,codec,restore,traits,
   reference-completion,directory-completion,directory-recents,
   frecency}, feature-plugins/{home,prompt}/footer.tsx).

   Gap fixed: prompt/history.tsx removePrompt does not shift a
   surviving range by a plain delta.  Its move() runs each
   offset through promptOffsetIndex (display.ts: the last
   grapheme boundary at most the offset, so a stale offset past
   the text clamps to its end and a negative one to 0) and
   measures text.slice(0, start + joiner.length + oldIndex -
   end), where a negative slice end counts back from the new
   text's end.  An empty range exactly at the removal start --
   the separator's first byte, e.g. an empty-text mention a
   history entry carried at the end of the draft an undo then
   appended to -- escapes the overlap drop and lands inside
   the new text; the port delta-shifted it to a negative
   offset.  A stale range past the text likewise clamped to
   the new end in the original and stayed past it in the
   port. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par538: " ^ name)

let mention name start stop text : Tui_input.mention =
  { kind = Tui_input.Agent; name; start; stop; text; path = None }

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

let pasted label start stop : Tui_input.pasted =
  { text = "expanded"; label; start; stop }

let () =
  (* reachable: parsePromptInfo keeps an empty-text mention at
     the end of the draft text as written *)
  let json =
    match
      Json.parse
        {|{"text":"ab","pasted":[],"agents":[{"name":"reviewer","mention":{"start":2,"end":2,"text":""}}],"files":[]}|}
    with
    | Ok json -> json
    | Error _ -> failwith "par538: fixture parse"
  in
  let loaded =
    match Prompt_attach.entry_of_json json with
    | Some entry -> entry
    | None -> failwith "par538: entry_of_json"
  in
  check "empty mention at draft end loads"
    (match loaded.mentions with
     | [ m ] -> m.start = 2 && m.stop = 2 && m.text = ""
     | _ -> false);

  (* undo appends the restored prompt after that draft, redo
     takes it back: the empty mention at the separator start
     lands at 0 (slice(0, 2 + 0 + (2 - 20)) of "ab"), not -16 *)
  let draft =
    {
      (Tui_input.of_text "ab") with
      Tui_input.mentions = [ mention "reviewer" 2 2 "" ];
      files = [ chip "" 2 2 ];
      pasted = [ pasted "" 2 2 ];
    }
  in
  let restored : Tui_input.history_entry =
    {
      text = "longrestoredtext";
      mode = Normal;
      pasted = [];
      mentions = [];
      files = [];
      raw = None;
    }
  in
  let appended = Tui_input.append_entry draft restored in
  check "append text" (appended.text = "ab\n\nlongrestoredtext");
  let removed = Tui_input.clear_restored appended in
  check "redo text" (removed.text = "ab");
  check "empty mention at separator start lands at 0"
    (match removed.mentions with
     | [ m ] -> m.start = 0 && m.stop = 0
     | _ -> false);
  check "empty file mention at separator start lands at 0"
    (match removed.files with
     | [ f ] -> f.start = 0 && f.stop = 0
     | _ -> false);
  check "empty pasted source at separator start lands at 0"
    (match removed.pasted with
     | [ p ] -> p.start = 0 && p.stop = 0
     | _ -> false);

  (* typed after the restored segment: joiner "\n\n", new text
     "ab\n\nxyz" (7), slice(0, 2 + 2 + (2 - 11)) = slice(0, -5)
     keeps 2, so the empty range stays at the separator start *)
  let state =
    {
      (Tui_input.of_text "ab\n\nSEGMENTxyz") with
      Tui_input.mentions = [ mention "edge" 2 2 "" ];
    }
  in
  let removed = Tui_input.remove_restored_at state "SEGMENT" 4 in
  check "remove with suffix text" (removed.text = "ab\n\nxyz");
  check "empty mention at separator start with suffix"
    (match removed.mentions with
     | [ m ] -> m.start = 2 && m.stop = 2
     | _ -> false);

  (* no separator: an empty range at the segment start itself
     escapes the drop the same way; slice(0, 2 + 2 + (2 - 9))
     of "ab\n\nxyz" keeps 4 *)
  let state =
    {
      (Tui_input.of_text "abSEGMENTxyz") with
      Tui_input.mentions = [ mention "edge" 2 2 "" ];
    }
  in
  let removed = Tui_input.remove_restored_at state "SEGMENT" 2 in
  check "remove without separator text" (removed.text = "ab\n\nxyz");
  check "empty mention at segment start without separator"
    (match removed.mentions with
     | [ m ] -> m.start = 4 && m.stop = 4
     | _ -> false);

  (* stale ranges past the text clamp through promptOffsetIndex
     to the new text's end; an end past the text clamps while
     its start shifts normally *)
  let state =
    {
      (Tui_input.of_text "ab\n\nSEG tail") with
      Tui_input.mentions =
        [ mention "stale" 100 110 "@stale"; mention "tail" 8 100 "@tail" ];
      files = [ chip "[Image 1]" 100 100 ];
      pasted = [ pasted "[Pasted ~3 lines]" 100 120 ];
    }
  in
  let removed = Tui_input.remove_restored_at state "SEG" 4 in
  check "stale remove text" (removed.text = "ab\n\n tail");
  check "stale mention clamps to new end, tail end clamps"
    (match removed.mentions with
     | [ stale; tail ] ->
         stale.start = 9 && stale.stop = 9 && tail.start = 5
         && tail.stop = 9
     | _ -> false);
  check "stale file chip clamps to new end"
    (match removed.files with
     | [ f ] -> f.start = 9 && f.stop = 9
     | _ -> false);
  check "stale pasted source clamps to new end"
    (match removed.pasted with
     | [ p ] -> p.start = 9 && p.stop = 9
     | _ -> false);

  (* a negative end on a surviving range: promptOffsetIndex
     reads it as 0, slice(0, 2 + 2 + (0 - 7)) of "ab\n\n tail"
     keeps 6 *)
  let state =
    {
      (Tui_input.of_text "ab\n\nSEG tail") with
      Tui_input.mentions = [ mention "inverted" 8 (-3) "@x" ];
    }
  in
  let removed = Tui_input.remove_restored_at state "SEG" 4 in
  check "negative end moves through slice"
    (match removed.mentions with
     | [ m ] -> m.start = 5 && m.stop = 6
     | _ -> false);

  (* an offset inside a grapheme snaps to its boundary before
     shifting: the emoji sits at bytes 8..12, the mention start
     inside it lands on the emoji's new start *)
  let state =
    {
      (Tui_input.of_text "ab\n\nSEG \u{1f600}x") with
      Tui_input.mentions = [ mention "emoji" 10 12 "@x" ];
    }
  in
  let removed = Tui_input.remove_restored_at state "SEG" 4 in
  check "grapheme remove text" (removed.text = "ab\n\n \u{1f600}x");
  check "offset inside grapheme snaps to boundary"
    (match removed.mentions with
     | [ m ] -> m.start = 5 && m.stop = 9
     | _ -> false);

  (* neighbours unchanged: before stays, inside drops, later
     on a boundary shifts by the delta, absent stays *)
  let state =
    {
      (Tui_input.of_text "ab\n\nSEG tail") with
      Tui_input.mentions =
        [
          mention "absent" 0 0 "";
          mention "before" 0 2 "@ab";
          mention "inside" 4 7 "@SEG";
          mention "later" 8 12 "@tai";
        ];
    }
  in
  let removed = Tui_input.remove_restored_at state "SEG" 4 in
  check "neighbour ranges unchanged"
    (match removed.mentions with
     | [ absent; before; later ] ->
         absent.start = 0 && before.start = 0 && before.stop = 2
         && later.start = 5 && later.stop = 9
     | _ -> false);
  print_endline "par538 ok"
