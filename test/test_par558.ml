(* par558: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   component/prompt/{index,autocomplete,metadata,move,
   draft-stash,local-attachment}.tsx/ts, prompt/{attachment,
   codec,content,display,directory-completion,
   directory-recents,frecency,history,mention,parse,part,
   reference-completion,restore,stash,traits}.ts/tsx,
   feature-plugins/{home,prompt}/footer.tsx,
   feature-plugins/prompt/{btw,goal}.tsx).

   No provable 1:1 gap found in this lane: submit/exit-word/
   queue gates, paste chip thresholds, insertPart dedup,
   history move, clearPrompt retention, directory/reference
   completion, home/prompt footer layout and metadata shedding
   were rechecked item by item and matched (the
   promptMentionsToCells cell-vs-byte adaptation settled in
   par474 and the shell-mode empty-agent metadata row probed
   unreachable in par546 left as they stand).  This test pins
   edge semantics probed in this lane that earlier lines did
   not pin; zero library change. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par558: " ^ name)

(* --- prompt/traits.ts computePromptTraits: shell captures
       nothing and reports SHELL even with autocomplete visible;
       normal captures tab alone, or escape/navigate/submit/tab
       while the popup is up --- *)

let () =
  check "traits shell"
    (Tui_util.prompt_traits ~mode:"shell" ~autocomplete_visible:true
     = (None, Some "SHELL"));
  check "traits normal hidden"
    (Tui_util.prompt_traits ~mode:"normal" ~autocomplete_visible:false
     = (Some [ "tab" ], None));
  check "traits normal visible"
    (Tui_util.prompt_traits ~mode:"normal" ~autocomplete_visible:true
     = (Some [ "escape"; "navigate"; "submit"; "tab" ], None))

(* --- prompt/parse.ts parseSlashHead: the default separator is
       space/tab/newline only, so a CR stays in the name; "/"
       alone and "/<tab>" have an empty name; end counts UTF-16
       units --- *)

let () =
  check "slash head lone" (Tui_util.parse_slash_head "/" = Some ("", "", 1));
  check "slash head tab"
    (Tui_util.parse_slash_head "/\ta" = Some ("", "a", 1));
  check "slash head cr in name"
    (Tui_util.parse_slash_head "/a\rb" = Some ("a\rb", "", 4));
  check "slash head astral end"
    (Tui_util.parse_slash_head "/\u{1f600} x"
     = Some ("\u{1f600}", "x", 3));
  check "slash head not slash" (Tui_util.parse_slash_head "a/b" = None)

(* --- prompt/display.ts triggers: mentionTriggerIndex reads
       only the last "@", so an invalid last trigger hides the
       popup even when an earlier one was valid;
       slashTriggerIndex walks back over slashes glued to a
       word, then a whitespace or inner slash in the surviving
       query kills it --- *)

let () =
  check "mention last invalid"
    (Tui_input.mention_trigger "@a b@c" 6 = None);
  check "mention after space"
    (Tui_input.mention_trigger "x @ab" 5 = Some 2);
  check "mention glued" (Tui_input.mention_trigger "a@b" 3 = None);
  check "slash inner" (Tui_input.slash_trigger "/ab/cd" 6 = None);
  check "slash after space then inner"
    (Tui_input.slash_trigger "/a b/c" 6 = None);
  check "slash after space" (Tui_input.slash_trigger "x /cd" 5 = Some 2)

(* --- directory-completion.ts directoryAutocompleteMatches:
       dot-directories hide only on an empty leaf query, the
       prefix match is case-insensitive, and leading
       slashes/backslashes shed before matching --- *)

let () =
  check "dir dot hidden" (not (Tui_input.directory_matches ".git" ""));
  check "dir dot typed" (Tui_input.directory_matches ".git" ".g");
  check "dir case" (Tui_input.directory_matches "GitHub" "git");
  check "dir not substring"
    (not (Tui_input.directory_matches ".git" "GIT"));
  check "dir backslash shed" (Tui_input.directory_matches "\\git" "g");
  check "dir only backslashes" (Tui_input.directory_matches "\\\\" "")

(* --- autocomplete.tsx createFilePart line range: directories
       never take the suffix; an end before the start (or the
       bare "#7-") prints the open range, "#0-" is the single
       line 0, and an equal end collapses --- *)

let () =
  let file =
    Tui_input.completion_option ~kind:Tui_input.OFile ~display:"@a.ml"
      "a.ml"
  in
  let dir =
    Tui_input.completion_option ~kind:Tui_input.OFile ~is_directory:true
      ~display:"@src/" "src/"
  in
  let values query =
    List.map
      (fun (o : Tui_input.completion_option) -> o.value)
      (Tui_input.with_line_range query [ file; dir ])
  in
  check "range open" (values "a#7-" = [ "a.ml#7-"; "src/" ]);
  check "range end before start" (values "a#7-3" = [ "a.ml#7-"; "src/" ]);
  check "range equal end" (values "a#7-7" = [ "a.ml#7"; "src/" ]);
  check "range zero open" (values "a#0-" = [ "a.ml#0"; "src/" ]);
  check "range none" (values "a" = [ "a.ml"; "src/" ])

(* --- prompt/history.tsx usePromptHistory.move: an edited
       recalled entry refuses further movement, an emptied one
       does not, and stepping back to 0 restores the draft
       saved on the way in --- *)

let entry text : Tui_input.history_entry =
  { text; mode = Normal; pasted = []; mentions = []; files = []; raw = None }

let () =
  let base =
    {
      (Tui_input.of_text "draft") with
      history = [ entry "one"; entry "two" ];
    }
  in
  (match Tui_input.history_move base (-1) with
   | Some (recalled, state) ->
       check "history newest" (recalled.text = "two");
       check "history draft saved"
         (Option.map (fun (e : Tui_input.history_entry) -> e.text) state.draft
          = Some "draft")
   | None -> check "history newest" false);
  let at_newest =
    {
      base with
      text = "two";
      cursor = 3;
      history_index = -1;
      draft = Some (entry "draft");
    }
  in
  check "history edited blocks"
    (Tui_input.history_move { at_newest with text = "two!" } (-1) = None);
  (match Tui_input.history_move { at_newest with text = "" } (-1) with
   | Some (older, _) -> check "history emptied moves" (older.text = "one")
   | None -> check "history emptied moves" false);
  (match Tui_input.history_move at_newest 1 with
   | Some (restored, state) ->
       check "history draft restored"
         (restored.text = "draft" && state.history_index = 0
         && state.draft = None)
   | None -> check "history draft restored" false);
  check "history past oldest"
    (Tui_input.history_move
       { at_newest with text = "one"; history_index = -2 }
       (-1)
     = None)

(* --- component/prompt/index.tsx clearPrompt: a skill-only
       mention does not retain the draft in history, an agent
       mention does --- *)

let () =
  let mention kind name : Tui_input.mention =
    {
      kind;
      name;
      start = 0;
      stop = String.length name + 1;
      text = "@" ^ name;
      path = None;
    }
  in
  let skill_only =
    {
      (Tui_input.of_text "@skill") with
      mentions = [ mention Tui_input.Skill "skill" ];
    }
  in
  check "clear skill only drops"
    ((Tui_input.clear_prompt skill_only).history = []);
  let agent =
    {
      (Tui_input.of_text "@agent") with
      mentions = [ mention Tui_input.Agent "agent" ];
    }
  in
  check "clear agent retains"
    (List.length (Tui_input.clear_prompt agent).history = 1)

(* --- autocomplete.tsx expandDirectory: a reference directory
       ending in a backslash swaps it for "/", and a directory
       value is trimEnd-ed before the separator is appended --- *)

let () =
  let ac mode index options : Tui_input.autocomplete =
    { mode; index; query = ""; options; selected = 0; failed = false;
      confirming = None }
  in
  let reference =
    {
      (Tui_input.of_text "@dir") with
      autocomplete =
        Some
          (ac Tui_input.Reference 0
             [
               Tui_input.completion_option ~kind:Tui_input.OFile
                 ~is_directory:true ~display:"@dir\\" "dir\\";
             ]);
    }
  in
  let expanded, _ = Tui_input.autocomplete_complete reference in
  check "expand reference backslash" (expanded.text = "@dir/");
  let directory =
    {
      (Tui_input.of_text "~/foo") with
      autocomplete =
        Some
          (ac Tui_input.Directory 0
             [
               Tui_input.completion_option ~kind:Tui_input.OFile
                 ~is_directory:true ~display:"~/foo  " "~/foo  ";
             ]);
    }
  in
  let expanded, _ = Tui_input.autocomplete_complete directory in
  check "expand directory trimEnd" (expanded.text = "~/foo/")

(* --- feature-plugins/prompt/footer.tsx promptFooterLayout:
       extras shed from the end (subagent breakdown before
       cache %) to keep the shortcuts, and only then do the
       shortcuts go --- *)

let () =
  let core = [ "10K (5%)" ] in
  let extras = [ "90% cache"; "$1.00 sub" ] in
  let shortcuts = [ "ctrl+p commands" ] in
  check "footer sheds extras for shortcuts"
    (Tui_util.prompt_footer_layout ~width:60 ~core ~extras ~shortcuts
     = (core, true));
  check "footer sheds shortcuts last"
    (Tui_util.prompt_footer_layout ~width:40 ~core ~extras ~shortcuts
     = (core @ [ "90% cache" ], false));
  check "footer shortcuts only"
    (Tui_util.prompt_footer_layout ~width:40 ~core:[]
       ~extras:[ "a very long cache label here" ] ~shortcuts
     = ([], true))

(* --- component/prompt/metadata.tsx promptMetadataLayout:
       candidates shed auto first, then the provider; the
       truncated model keeps a 9-cell floor; under terminal
       width 44 agent and provider drop but auto stays --- *)

let () =
  let tui =
    Tui.create ~agent:"build" ~model:"m" ~provider:"p" ~auto:true
      ~color_enabled:false (Session.create_new ())
  in
  let text width terminal_width =
    Tui.metadata_layout_text
      (Tui.metadata_layout ~width ~terminal_width tui)
  in
  check "metadata full" (text 16 80 = "Build auto \u{00b7} m p");
  check "metadata sheds auto" (text 15 80 = "Build \u{00b7} m p");
  check "metadata sheds provider" (text 10 80 = "Build \u{00b7} m");
  check "metadata truncate floor" (text 8 80 = "Build \u{00b7} m");
  check "metadata narrow terminal" (text 40 43 = "auto m")
