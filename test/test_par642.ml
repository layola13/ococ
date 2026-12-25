(* par642: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   feature-plugins/{home/footer,prompt/{footer,goal,btw}}.tsx,
   component/prompt/{index,autocomplete,metadata,move,
   draft-stash,local-attachment}.tsx/ts, component/dialog-stash.tsx,
   prompt/{attachment,codec,content,directory-completion,
   directory-recents,display,frecency,history,mention,parse,part,
   reference-completion,restore,stash,traits}.ts/tsx,
   routes/session/composer/{index,tabs,subagents-tab,shell-tab,
   scripts-tab,terminals-tab}.tsx/ts, cli-rs prompt/{shell,
   history,draft,external_editor,paste,submit,autocomplete/
   {parts,cd}}.rs and parity deviations O89-paste-over-selection,
   O89-stash-save-toast, O89-slash-after-interrupt).

   No provable new 1:1 gap found in this lane: shell-mode entry
   and exit keys, submit/queue/exit-word gates, blank-Enter
   steering, clear-prompt retention, paste folding and repeat
   expansion, attachment labels, autocomplete triggers/options/
   select/expand/destructive, directory and reference completion,
   history/stash/draft restore, metadata shedding, footer hints
   and location, composer tabs and the btw/goal dialogs were
   rechecked item by item and matched (the editor-context
   subsystem and the composer draft media strip remain the known
   gaps recorded earlier, not new findings).  This test pins edge
   semantics probed in this lane; zero library change. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par642: " ^ name)

let step state key = Tui_input.step state key

let entry text : Tui_input.history_entry =
  { text; mode = Tui_input.Normal; pasted = []; mentions = []; files = []; raw = None }

let mention kind name : Tui_input.mention =
  {
    kind;
    name;
    start = 0;
    stop = String.length name + 1;
    text = "@" ^ name;
    path = None;
  }

let () =
  (* component/prompt/index.tsx shell layers (cli-rs shell.rs):
     "!" enters only from an empty normal prompt; escape always
     exits, ctrl+c only from an empty shell prompt (otherwise it
     is prompt.clear), backspace only at cursor 0 -- and exits
     even with text after the cursor, keeping it. *)
  let state, _ = step (Tui_input.create ()) (Tui_input.Char "!") in
  check "bang enters shell" (state.mode = Tui_input.Shell && state.text = "");
  let state, _ = step (Tui_input.of_text "x") (Tui_input.Char "!") in
  check "bang in text is text" (state.mode = Tui_input.Normal && state.text = "x!");
  let shell_text =
    { (Tui_input.of_text "ls -la") with mode = Tui_input.Shell; cursor = 0 }
  in
  let state, _ = step shell_text Tui_input.Backspace in
  check "backspace at 0 exits shell keeping text"
    (state.mode = Tui_input.Normal && state.text = "ls -la");
  let state, _ = step { shell_text with cursor = 6 } Tui_input.Backspace in
  check "backspace past 0 deletes in shell"
    (state.mode = Tui_input.Shell && state.text = "ls -l");
  let state, _ = step shell_text Tui_input.Ctrl_c in
  check "ctrl+c in non-empty shell clears, stays shell"
    (state.mode = Tui_input.Shell && state.text = "");
  let state, _ =
    step { (Tui_input.create ()) with mode = Tui_input.Shell } Tui_input.Ctrl_c
  in
  check "ctrl+c in empty shell exits" (state.mode = Tui_input.Normal);
  let state, _ = step shell_text Tui_input.Escape in
  check "escape exits shell keeping text"
    (state.mode = Tui_input.Normal && state.text = "ls -la");

  (* submitInner exit words: trimmed exit/quit/:q exit even in
     shell mode; anything longer submits as typed. *)
  List.iter
    (fun text ->
      let _, action =
        step
          { (Tui_input.of_text text) with mode = Tui_input.Shell }
          Tui_input.Enter
      in
      check ("exit word " ^ text) (action = Tui_input.Exit))
    [ "exit"; " quit "; ":q" ];
  let _, action =
    step { (Tui_input.of_text "exit now") with mode = Tui_input.Shell } Tui_input.Enter
  in
  check "exit now submits" (match action with Tui_input.Submit _ -> true | _ -> false);

  (* prompt/history.tsx usePromptHistory.move: an edited recalled
     entry blocks further movement, an emptied one does not; the
     live draft returns at index 0; both ends stop. *)
  let history = [ entry "first"; entry "second" ] in
  let base = { (Tui_input.of_text "draft") with history } in
  (match Tui_input.history_move base (-1) with
   | Some (recalled, state) ->
       check "history -1 is newest" (recalled.text = "second");
       check "draft saved" (match state.draft with Some d -> d.text = "draft" | None -> false);
       let edited = { state with text = "second!" } in
       check "edited entry blocks move" (Tui_input.history_move edited (-1) = None);
       check "edited entry blocks return" (Tui_input.history_move edited 1 = None);
       let emptied = { state with text = "" } in
       check "emptied entry may move"
         (match Tui_input.history_move emptied (-1) with
          | Some (older, _) -> older.text = "first"
          | None -> false);
       let showing = { state with text = "second" } in
       (match Tui_input.history_move showing 1 with
        | Some (draft, state) ->
            check "return restores draft" (draft.text = "draft" && state.draft = None)
        | None -> check "return restores draft" false)
   | None -> check "history -1" false);
  check "history past draft stops" (Tui_input.history_move base 1 = None);
  let oldest = { base with history_index = -2; text = "first" } in
  check "history past oldest stops" (Tui_input.history_move oldest (-1) = None);

  (* history append: an exact duplicate of the last entry is not
     recorded again, and the list keeps the newest 50. *)
  let state = Tui_input.append_history base (entry "second") in
  check "duplicate append skipped" (List.length state.history = 2);
  let state =
    List.fold_left
      (fun state i -> Tui_input.append_history state (entry (string_of_int i)))
      (Tui_input.create ()) (List.init 55 (fun i -> i))
  in
  check "history capped at 50" (List.length state.history = 50);
  check "history cap keeps newest"
    ((List.hd state.history).text = "5"
    && (List.nth state.history 49).text = "54");

  (* clearPrompt retention: 20 trimmed chars, pasted, files or
     agents retain; 19 chars or a skill-only mention do not. *)
  let cleared text extra =
    let state = extra (Tui_input.of_text text) in
    (Tui_input.clear_prompt state).history
  in
  check "19 chars not retained"
    (cleared (String.make 19 'a') (fun s -> s) = []);
  check "20 chars retained"
    (List.length (cleared (String.make 20 'a') (fun s -> s)) = 1);
  check "padding does not count"
    (cleared ("  " ^ String.make 19 'a' ^ "  ") (fun s -> s) = []);
  check "skill-only not retained"
    (cleared "@skill" (fun s ->
         { s with mentions = [ mention Tui_input.Skill "skill" ] })
     = []);
  check "agent retained"
    (List.length
       (cleared "@general" (fun s ->
            { s with mentions = [ mention Tui_input.Agent "general" ] }))
     = 1);
  check "pasted retained"
    (List.length
       (cleared "[Pasted ~3 lines]" (fun s ->
            {
              s with
              pasted =
                [ { Tui_input.text = "a\nb\nc"; label = "[Pasted ~3 lines]"; start = 0; stop = 17 } ];
            }))
     = 1);

  (* prompt/directory-completion.ts directoryAutocompleteMatches:
     dot-directories hide until the leaf is non-empty, the prefix
     match is case-insensitive, leading slashes shed. *)
  check "dot dir hidden on empty leaf"
    (not (Tui_input.directory_matches ".git" ""));
  check "dot dir shown once typed" (Tui_input.directory_matches ".git" ".g");
  check "directory prefix case-insensitive"
    (Tui_input.directory_matches "Documents" "doc");
  check "directory prefix is not substring"
    (not (Tui_input.directory_matches "Documents" "cum"));
  check "leading slashes shed" (Tui_input.directory_matches "//etc" "et");

  (* reference-completion.ts mentionSearchBase: a complete
     #start(-end)? suffix and one bare trailing # strip, a lone
     # stays. *)
  check "search base plain" (Tui_input.mention_search_base "src/a.ts" = "src/a.ts");
  check "search base range" (Tui_input.mention_search_base "a.ts#7-9" = "a.ts");
  check "search base open range" (Tui_input.mention_search_base "a.ts#7-" = "a.ts");
  check "search base bare hash" (Tui_input.mention_search_base "a.ts#" = "a.ts");
  check "search base lone hash" (Tui_input.mention_search_base "#" = "#");
  check "search base double hash" (Tui_input.mention_search_base "a#7#" = "a#7");

  (* directoryRecentValue: home is ~, under home ~/rel, outside
     stays absolute; root home keeps the leading slash. *)
  check "recent home" (Tui_input.directory_recent_value ~home:"/home/u" "/home/u" = "~");
  check "recent under home"
    (Tui_input.directory_recent_value ~home:"/home/u" "/home/u/src" = "~/src");
  check "recent outside"
    (Tui_input.directory_recent_value ~home:"/home/u" "/etc" = "/etc");
  check "recent sibling prefix is outside"
    (Tui_input.directory_recent_value ~home:"/home/u" "/home/u2" = "/home/u2");
  check "recent root home"
    (Tui_input.directory_recent_value ~home:"/" "/etc" = "~/etc");

  (* component/dialog-stash.tsx getRelativeTime tiers and
     getStashPreview first line. *)
  let rel age_ms =
    Tui_screens.stash_relative_time ~now_ms:1_000_000_000.
      ~datetime:(fun _ -> "DATE") (1_000_000_000. -. age_ms)
  in
  check "stash just now" (rel 59_000. = "just now");
  check "stash future is just now" (rel (-60_000.) = "just now");
  check "stash minutes" (rel 60_000. = "1m ago" && rel 3_540_000. = "59m ago");
  check "stash hours" (rel 3_600_000. = "1h ago" && rel 82_800_000. = "23h ago");
  check "stash days" (rel 86_400_000. = "1d ago" && rel 518_400_000. = "6d ago");
  check "stash week falls back" (rel 604_800_000. = "DATE");
  check "stash preview first line"
    (Tui_screens.stash_preview "  hello world  \nsecond" = "hello world");
  check "stash preview empty first line"
    (Tui_screens.stash_preview "\nsecond" = "");

  (* autocomplete.tsx moveSelection wrap: past either end jumps
     to the opposite end, a stale selection past a shrunk list
     goes to row 0 either way, and moving disarms confirming. *)
  let option value =
    Tui_input.completion_option ~kind:Tui_input.OCommand
      ~display:("/" ^ value) value
  in
  let popup selected =
    {
      (Tui_input.of_text "/x") with
      autocomplete =
        Some
          {
            Tui_input.mode = Tui_input.Command;
            index = 0;
            query = "x";
            options = [ option "a"; option "b"; option "c" ];
            selected;
            failed = false;
            confirming = Some "armed";
          };
    }
  in
  let selected_of state =
    match state.Tui_input.autocomplete with
    | Some ac -> (ac.selected, ac.confirming)
    | None -> (-1, None)
  in
  check "autocomplete down wraps"
    (selected_of (Tui_input.autocomplete_move (popup 2) 1) = (0, None));
  check "autocomplete up wraps"
    (selected_of (Tui_input.autocomplete_move (popup 0) (-1)) = (2, None));
  check "autocomplete stale down to 0"
    (selected_of (Tui_input.autocomplete_move (popup 9) 1) = (0, None));
  check "autocomplete stale up to 0"
    (selected_of (Tui_input.autocomplete_move (popup 9) (-1)) = (0, None));
  check "autocomplete empty stays"
    (let state =
       {
         (popup 0) with
         autocomplete =
           Some
             {
               Tui_input.mode = Tui_input.Command;
               index = 0;
               query = "x";
               options = [];
               selected = 0;
               failed = false;
               confirming = None;
             };
       }
     in
     selected_of (Tui_input.autocomplete_move state 1) = (0, None));

  (* component/prompt/metadata.tsx: under terminal width 44 the
     agent and provider drop, the model stays. *)
  let session = Session.create_new ~title:"par642" () in
  let tui =
    Tui.create ~agent:"build" ~model:"m" ~provider:"p"
      ~model_label:"Model" ~provider_label:"Provider" session
  in
  check "metadata wide keeps agent and provider"
    (Tui.metadata_visible ~width:80 ~terminal_width:80 tui
     = "Build \xc2\xb7 Model Provider");
  check "metadata narrow drops agent and provider"
    (Tui.metadata_visible ~width:80 ~terminal_width:43 tui = "Model");

  print_endline "par642 ok"
