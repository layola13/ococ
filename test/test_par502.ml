(* par502: composer/home rescan vs opencode v2.6.6 (original
   read as text only, never compiled or run: TS routes/home.tsx,
   component/prompt/{index,autocomplete,metadata,move,
   draft-stash,local-attachment}.tsx/ts, prompt/{parse,display,
   content,part,mention,history,stash,attachment,codec,restore,
   traits,reference-completion,directory-completion,
   directory-recents,frecency}.ts(x),
   feature-plugins/{home,prompt}/footer.tsx; cli-rs twins
   routes/home.rs, prompt/{editor,submit,shell,paste,history,
   draft,attach,metadata,external_editor}.rs,
   prompt/autocomplete/{mod,parts,reference,cd}.rs,
   ui/prompt_input/parse.rs).

   No provable 1:1 gap found in this lane: shell entry/exit
   layers, submit/clear retention, paste folding and adjacency,
   history move, mention/slash triggers, autocomplete
   select/complete/hide/destructive, directory search/recents,
   reference matching, draft stash, attachment labels and the
   home/prompt footer thresholds all match the original text
   (par498 covered the neighbouring edges).  This test pins
   further edge semantics probed in this lane so a later change
   cannot silently drift them; zero library change. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par502: " ^ name)

let step state key = fst (Tui_input.step state key)

let option ?(aliases = []) ?(kind = Tui_input.OCommand) display value =
  Tui_input.completion_option ~aliases ~kind ~display value

let with_ac state mode index query options selected confirming =
  {
    state with
    Tui_input.autocomplete =
      Some
        {
          Tui_input.mode;
          index;
          query;
          options;
          selected;
          failed = false;
          confirming;
        };
  }

let file_chip label =
  {
    Tui_input.uri = "data:image/png;base64,AA==";
    name = Some "a.png";
    description = None;
    path = None;
    server = None;
    label;
    start = 0;
    stop = String.length label;
  }

let entry text : Tui_input.history_entry =
  { text; mode = Tui_input.Normal; pasted = []; mentions = []; files = []; raw = None }

let () =
  (* parse.ts parseSlashHead(text, /\s/): the separator is one
     JS-whitespace character (NBSP counts, U+0085 does not),
     arguments are verbatim after it, a bare "/" and "/ cmd"
     both carry an empty name, a leading space is no head *)
  check "slash head bare"
    (Tui_input.slash_head_js "/" = Some ("", ""));
  check "slash head empty name"
    (Tui_input.slash_head_js "/ cmd" = Some ("", "cmd"));
  check "slash head nbsp separator"
    (Tui_input.slash_head_js "/cd\u{00a0}/tmp  x"
    = Some ("cd", "/tmp  x"));
  check "slash head second tab is argument"
    (Tui_input.slash_head_js "/cd\t\ttmp" = Some ("cd", "\ttmp"));
  check "slash head nel is name"
    (Tui_input.slash_head_js "/cd\u{0085}x"
    = Some ("cd\u{0085}x", ""));
  check "slash head leading space"
    (Tui_input.slash_head_js " /cd x" = None);

  (* directory-completion.ts slashArgumentAutocomplete: only
     /cd opens directory completion, the argument starts after
     the one separator character, NBSP included *)
  check "cd argument index"
    (Tui_input.directory_argument_index "/cd /tmp" 4 = Some 4);
  check "cd argument nbsp"
    (Tui_input.directory_argument_index "/cd\u{00a0}/tmp" 5 = Some 5);
  check "cdx is not cd"
    (Tui_input.directory_argument_index "/cdx /tmp" 9 = None);
  check "cd without separator"
    (Tui_input.directory_argument_index "/cd" 3 = None);
  check "cd argument empty"
    (Tui_input.directory_argument_index "/cd " 4 = Some 4);

  (* display.ts triggers read only the text before the cursor:
     a mention/slash completed mid-draft still triggers, the
     same text with the cursor past a space does not *)
  check "mention mid cursor"
    (Tui_input.mention_trigger "@ab cd" 3 = Some 0);
  check "mention cursor past space"
    (Tui_input.mention_trigger "@ab cd" 6 = None);
  check "slash mid cursor"
    (Tui_input.slash_trigger "x /cmd arg" 6 = Some 2);
  check "slash cursor past space"
    (Tui_input.slash_trigger "x /cmd arg" 10 = None);

  (* autocomplete.tsx move/moveTo: selection wraps, and the
     destructive confirm disarms only when the row changes --
     moving within a one-row list keeps it armed *)
  let two =
    with_ac (Tui_input.of_text "/x") Tui_input.Command 0 "x"
      [ option "/xa" "xa"; option "/xb" "xb" ]
      1 (Some "recent-id")
  in
  let wrapped = Tui_input.autocomplete_move two 1 in
  (match wrapped.Tui_input.autocomplete with
   | Some ac ->
       check "move wraps" (ac.Tui_input.selected = 0);
       check "move disarms confirm" (ac.Tui_input.confirming = None)
   | None -> failwith "par502: move wraps");
  let one =
    with_ac (Tui_input.of_text "/x") Tui_input.Command 0 "x"
      [ option "/xa" "xa" ] 0 (Some "recent-id")
  in
  (match (Tui_input.autocomplete_move one 1).Tui_input.autocomplete with
   | Some ac ->
       check "one row stays" (ac.Tui_input.selected = 0);
       check "one row keeps confirm"
         (ac.Tui_input.confirming = Some "recent-id")
   | None -> failwith "par502: one row");
  check "move empty list"
    ((Tui_input.autocomplete_move
        (with_ac (Tui_input.of_text "/x") Tui_input.Command 0 "x" [] 0
           None)
        1)
       .Tui_input.autocomplete
     <> None);

  (* autocomplete.tsx hide(removeToken): only command mode
     deletes the typed token; either way the dismissed value
     is the text after the hide, so the popup stays closed
     until the text changes *)
  let cmd =
    with_ac (Tui_input.of_text "/cmd") Tui_input.Command 0 "cmd"
      [ option "/cmd" "cmd" ] 0 None
  in
  let hidden = Tui_input.autocomplete_hide cmd true in
  check "hide command deletes token" (hidden.Tui_input.text = "");
  check "hide command dismisses new text"
    (hidden.Tui_input.dismissed = Some "");
  let reference =
    with_ac (Tui_input.of_text "@ab") Tui_input.Reference 0 "ab"
      [ option ~kind:Tui_input.OFile "@ab.ts" "ab.ts" ]
      0 None
  in
  let hidden = Tui_input.autocomplete_hide reference true in
  check "hide reference keeps token" (hidden.Tui_input.text = "@ab");
  check "hide reference dismisses text"
    (hidden.Tui_input.dismissed = Some "@ab");
  let hidden = Tui_input.autocomplete_hide cmd false in
  check "hide without token keeps text" (hidden.Tui_input.text = "/cmd");

  (* autocomplete.tsx insertPart needsSpace: only a literal
     space after the cursor suppresses the trailing space --
     a tab or newline still gets one inserted before it *)
  let pick text cursor =
    let state = { (Tui_input.of_text text) with Tui_input.cursor } in
    let state =
      with_ac state Tui_input.Reference 0 "fi"
        [ option ~kind:Tui_input.OFile "@file.ts" "file.ts" ]
        0 None
    in
    (fst (Tui_input.autocomplete_select state)).Tui_input.text
  in
  check "mention before tab gains space"
    (pick "@fi\tmore" 3 = "@file.ts \tmore");
  check "mention before newline gains space"
    (pick "@fi\nmore" 3 = "@file.ts \nmore");
  check "mention before space gains none"
    (pick "@fi more" 3 = "@file.ts more");
  check "mention at end gains space" (pick "@fi" 3 = "@file.ts ");

  (* autocomplete.tsx insertSlash deletes (0,0)..cursor, not
     just the current line: text above the slash goes too *)
  let slashed =
    Tui_input.insert_slash (Tui_input.of_text "line1\n/mo") "model"
  in
  check "insert slash from buffer start"
    (slashed.Tui_input.text = "/model ");
  check "insert slash cursor" (slashed.Tui_input.cursor = 7);

  (* input.word.forward/backward: word, punctuation and space
     are three classes, each step lands on a class boundary *)
  let words = Tui_input.of_text "foo, bar" in
  let at cursor = { words with Tui_input.cursor } in
  check "word forward to punct"
    ((step (at 0) Tui_input.Word_forward).Tui_input.cursor = 3);
  check "word forward over punct"
    ((step (at 3) Tui_input.Word_forward).Tui_input.cursor = 4);
  check "word forward over space and word"
    ((step (at 4) Tui_input.Word_forward).Tui_input.cursor = 8);
  check "word backward to word start"
    ((step (at 8) Tui_input.Word_backward).Tui_input.cursor = 5);
  check "word backward over space and punct"
    ((step (at 5) Tui_input.Word_backward).Tui_input.cursor = 3);
  check "word backward to buffer start"
    ((step (at 3) Tui_input.Word_backward).Tui_input.cursor = 0);

  (* input.delete.line: the line and its newline go; the last
     line takes the preceding newline instead, a lone line
     leaves an empty buffer *)
  let lines = Tui_input.of_text "a\nb\nc" in
  let deleted cursor =
    step { lines with Tui_input.cursor } Tui_input.Delete_line
  in
  check "delete middle line" ((deleted 2).Tui_input.text = "a\nc");
  check "delete middle line cursor" ((deleted 2).Tui_input.cursor = 2);
  check "delete last line" ((deleted 4).Tui_input.text = "a\nb");
  check "delete last line cursor" ((deleted 4).Tui_input.cursor = 3);
  check "delete only line"
    ((step (Tui_input.of_text "abc") Tui_input.Delete_line)
       .Tui_input.text
     = "");

  (* left/right with a selection collapse to its edges rather
     than stepping one grapheme from the moving end *)
  let selected =
    {
      (Tui_input.of_text "hello") with
      Tui_input.cursor = 4;
      anchor = Some 1;
    }
  in
  let collapsed = step selected Tui_input.Left in
  check "left collapses to selection start"
    (collapsed.Tui_input.cursor = 1 && collapsed.Tui_input.anchor = None);
  let collapsed = step selected Tui_input.Right in
  check "right collapses to selection end"
    (collapsed.Tui_input.cursor = 4 && collapsed.Tui_input.anchor = None);

  (* grapheme movement/deletion: a combining sequence and a
     regional-indicator flag each move and delete as one unit *)
  let accented = Tui_input.of_text "e\u{0301}x" in
  check "left over combining sequence"
    ((step accented Tui_input.Left).Tui_input.cursor = 3);
  check "backspace deletes combining sequence"
    ((step
        { accented with Tui_input.cursor = 3 }
        Tui_input.Backspace)
       .Tui_input.text
     = "x");
  let flag = Tui_input.of_text "\u{1f1eb}\u{1f1f7}x" in
  check "left over flag"
    ((step flag Tui_input.Left).Tui_input.cursor = 8);

  (* shell layers (prompt/index.tsx + cli-rs prompt/shell.rs):
     backspace at offset 0 exits shell mode without touching
     text or selection; ctrl+c exits only on empty text and
     keeps attachments; a ! anywhere but an empty normal
     prompt is ordinary text *)
  let shell_selected =
    {
      (Tui_input.of_text "ls") with
      Tui_input.mode = Tui_input.Shell;
      cursor = 0;
      anchor = Some 2;
    }
  in
  let exited = step shell_selected Tui_input.Backspace in
  check "shell backspace exits" (exited.Tui_input.mode = Tui_input.Normal);
  check "shell backspace keeps text" (exited.Tui_input.text = "ls");
  check "shell backspace keeps selection"
    (exited.Tui_input.anchor = Some 2);
  let shell_files =
    {
      (Tui_input.create ()) with
      Tui_input.mode = Tui_input.Shell;
      files = [ file_chip "[Image 1]" ];
    }
  in
  let exited = step shell_files Tui_input.Ctrl_c in
  check "shell ctrl+c exits on empty text"
    (exited.Tui_input.mode = Tui_input.Normal);
  check "shell ctrl+c keeps files"
    (List.length exited.Tui_input.files = 1);
  let normal_files =
    { (Tui_input.create ()) with Tui_input.files = [ file_chip "[Image 1]" ] }
  in
  let kept = step normal_files Tui_input.Ctrl_c in
  check "normal ctrl+c on empty text keeps files"
    (List.length kept.Tui_input.files = 1);
  let bang =
    step
      { (Tui_input.of_text "x") with Tui_input.cursor = 0 }
      (Tui_input.Char "!")
  in
  check "bang before text inserts"
    (bang.Tui_input.text = "!x" && bang.Tui_input.mode = Tui_input.Normal);
  let bang =
    step
      { (Tui_input.create ()) with Tui_input.mode = Tui_input.Shell }
      (Tui_input.Char "!")
  in
  check "bang in shell inserts"
    (bang.Tui_input.text = "!" && bang.Tui_input.mode = Tui_input.Shell);

  (* submitInner: an open autocomplete swallows Enter whole,
     draft and popup untouched *)
  let open_ac =
    with_ac (Tui_input.of_text "hi") Tui_input.Reference 0 "hi"
      [ option ~kind:Tui_input.OFile "@hi.ts" "hi.ts" ]
      0 None
  in
  let after, action = Tui_input.submit open_ac in
  check "submit blocked by autocomplete"
    (action = Tui_input.Continue && after.Tui_input.text = "hi"
    && after.Tui_input.autocomplete <> None);

  (* clearPrompt retention reads files/agents/pasted, not the
     text alone: an attachment-only draft is kept in history *)
  let cleared =
    Tui_input.clear_prompt
      { (Tui_input.create ()) with Tui_input.files = [ file_chip "[Image 1]" ] }
  in
  check "clear keeps attachment-only draft"
    (List.length cleared.Tui_input.history = 1);
  check "clear empties files" (cleared.Tui_input.files = []);

  (* history.tsx appendPrompt/removePrompt via draft-stash:
     appending forces normal mode and records the segment;
     redo removal joins the neighbours with a blank line only
     when neither side already ends/starts with a newline *)
  let appended =
    Tui_input.append_entry
      {
        (Tui_input.of_text "draft") with
        Tui_input.mode = Tui_input.Shell;
      }
      (entry "restored")
  in
  check "append joins with blank line"
    (appended.Tui_input.text = "draft\n\nrestored");
  check "append forces normal mode"
    (appended.Tui_input.mode = Tui_input.Normal);
  check "append cursor at end"
    (appended.Tui_input.cursor = String.length appended.Tui_input.text);
  let removed = Tui_input.clear_restored appended in
  check "redo removal restores draft" (removed.Tui_input.text = "draft");
  let joined =
    Tui_input.clear_restored
      {
        (Tui_input.of_text "a\n\nmid b") with
        Tui_input.restored = [ ("mid", 3) ];
      }
  in
  check "redo removal rejoins with blank line"
    (joined.Tui_input.text = "a\n\n b");
  let joined =
    Tui_input.clear_restored
      {
        (Tui_input.of_text "a\n\nmid\nb") with
        Tui_input.restored = [ ("mid", 3) ];
      }
  in
  check "redo removal keeps existing newline"
    (joined.Tui_input.text = "a\nb");
  let empty_append =
    Tui_input.append_entry (Tui_input.of_text "draft") (entry "")
  in
  check "append empty still separates"
    (empty_append.Tui_input.text = "draft\n\n");
  check "redo removal of empty append is a no-op"
    ((Tui_input.clear_restored empty_append).Tui_input.text = "draft\n\n");

  (* usePromptHistory.move with a stale index past the oldest
     entry (history shrank under it): an empty prompt steps
     back into range instead of sticking *)
  let stale =
    {
      (Tui_input.create ~history:[ entry "old" ] ()) with
      Tui_input.history_index = -2;
    }
  in
  (match Tui_input.history_move stale 1 with
   | Some (recalled, _) ->
       check "stale index steps back" (recalled.Tui_input.text = "old")
   | None -> failwith "par502: stale index");

  (* getClipboardText: only pasted chips fully inside the
     selection expand; a partly covered label copies verbatim *)
  let chip : Tui_input.pasted =
    { text = "A\nB\nC"; label = "[Pasted ~3 lines]"; start = 0; stop = 17 }
  in
  let draft =
    {
      (Tui_input.of_text "[Pasted ~3 lines] x") with
      Tui_input.pasted = [ chip ];
    }
  in
  let selected anchor cursor =
    Tui_input.selected_text_expanded
      { draft with Tui_input.anchor = Some anchor; cursor }
  in
  check "partial chip copies verbatim" (selected 0 10 = "[Pasted ~3");
  check "whole chip expands" (selected 0 17 = "A\nB\nC");
  check "chip plus tail expands" (selected 0 19 = "A\nB\nC x");
  check "no selection copies nothing" (selected 5 5 = "");

  (* autocomplete.tsx matchedAlias: an exact alias beats a
     prefix alias, and a display already starting with the
     search suppresses the alias entirely *)
  let exit = option ~aliases:[ "quit"; "q" ] "/exit" "exit" in
  check "exact alias wins"
    (Tui_input.matched_alias "q" exit = Some "q");
  check "prefix alias"
    (Tui_input.matched_alias "qu" exit = Some "quit");
  check "display prefix suppresses alias"
    (Tui_input.matched_alias "qu"
       (option ~aliases:[ "quit" ] "/quit" "quit")
     = None);
  (* the alias row pads to the display's UTF-16 length *)
  let padded = option ~aliases:[ "quit" ] "/exit    " "exit" in
  (match Tui_input.filter_options Tui_input.Command "quit" [ padded ] with
   | [ shown ] ->
       check "alias display padded" (shown.Tui_input.display = "/quit    ")
   | _ -> failwith "par502: alias filter");

  (* directory-completion.ts: matches strip leading separators,
     dot-directories need a query, prefix match folds case;
     search keeps the typed prefix and leaf apart *)
  check "dot directory hidden without query"
    (not (Tui_input.directory_matches ".hidden" ""));
  check "dot directory shown for dot query"
    (Tui_input.directory_matches ".hidden" ".");
  check "directory match folds case"
    (Tui_input.directory_matches "Src" "s");
  check "directory match strips separators"
    (Tui_input.directory_matches "///Src" "sr");
  let search query =
    Tui_input.directory_search ~root:"/a/b" ~home:"/home/u" query
  in
  check "directory search tilde" (search "~" = ("/home/u", "~/", ""));
  check "directory search home nested"
    (let _, prefix, leaf = search "~/src/o" in
     prefix = "~/src/" && leaf = "o");
  check "directory search dotdot"
    (let _, prefix, leaf = search "../.." in
     prefix = "../../" && leaf = "");
  check "directory search absolute"
    (let _, prefix, leaf = search "/etc/pa" in
     prefix = "/etc/" && leaf = "pa");
  check "directory search trailing slash"
    (let _, prefix, leaf = search "src/" in
     prefix = "src/" && leaf = "");

  (* directoryRecentValue: home itself is ~, under home is
     ~/rel, a sibling sharing the home prefix and a path that
     resolves outside stay as stored *)
  let recent directory =
    Tui_input.directory_recent_value ~home:"/home/u" directory
  in
  check "recent home itself" (recent "/home/u" = "~");
  check "recent under home" (recent "/home/u/src" = "~/src");
  check "recent sibling prefix" (recent "/home/user" = "/home/user");
  check "recent resolves outside" (recent "/home/u/../x" = "/home/u/../x");
  check "recent root home"
    (Tui_input.directory_recent_value ~home:"/" "/etc" = "~/etc");
  print_endline "par502 ok"
