(* par702: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run:
   routes/home.tsx, component/logo.tsx,
   component/prompt/{index,autocomplete,metadata}.tsx,
   routes/session/composer/{index,tabs,subagents-tab,shell-tab,
   scripts-tab,terminals-tab}.tsx/ts,
   feature-plugins/{home,prompt}/footer.tsx;
   recent test_par686/690/694/698.ml checked first).

   No provable new 1:1 gap found in this pass (the
   editor-context subsystem, the ses_ mention click, the
   composer draft media strip and mini submitting/inspector
   remain the known gaps recorded earlier, not new findings).
   These probes pin edge semantics rechecked item by item
   against the original in this lane: composer tab
   registration order and stale-active switching, per-tab
   up/down/ctrl+a/return/ctrl+d arms, hints and empty rows,
   busy-tab priority, logo responsive forms, metadata
   candidate shedding, shell-mode entry/exit arms,
   clear-prompt retention, exit words, paste folding and
   history recall refusal.  Zero library change. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par702: " ^ name)

(* --- routes/session/composer/tabs.ts + index.tsx --- *)

let composer ?(tab = Tui_sidebar.Subagents)
    ?(registered =
      [
        Tui_sidebar.Subagents;
        Tui_sidebar.Shell;
        Tui_sidebar.Jobs;
        Tui_sidebar.Terminals;
      ])
    ?(entries = []) ?(selected = 0) ?(subagents_active = true)
    ?subagent_all () =
  let c =
    Tui_sidebar.create_composer ~open_:true ~registered ~entries
      ~subagents_active ?subagent_all ()
  in
  { c with Tui_sidebar.active_tab = tab; selected }

let entries tab count =
  [ (tab, List.init count (fun i -> Printf.sprintf "entry-%d" i)) ]

let () =
  (* tabs.ts list(): canonical rank order whatever order the
     tab components registered in; pick() falls back to the
     first registered tab when the requested one is absent *)
  let c =
    Tui_sidebar.create_composer ~open_:true
      ~registered:
        [ Tui_sidebar.Terminals; Tui_sidebar.Jobs; Tui_sidebar.Shell ]
      ~default_tab:Tui_sidebar.Subagents ()
  in
  check "composer canonical order"
    (c.Tui_sidebar.registered
    = [ Tui_sidebar.Shell; Tui_sidebar.Jobs; Tui_sidebar.Terminals ]);
  check "composer pick falls back to first"
    (c.Tui_sidebar.active_tab = Tui_sidebar.Shell);
  let c =
    Tui_sidebar.create_composer ~open_:true ~registered:[]
      ~default_tab:Tui_sidebar.Jobs ()
  in
  check "composer no tabs defaults subagents"
    (c.Tui_sidebar.active_tab = Tui_sidebar.Subagents
    && c.Tui_sidebar.registered = []);
  (* index.tsx switchTab: wraps both ways, a single tab never
     switches (and never marks chosen), and a stale active tab
     (findIndex -1) steps left to the second-to-last tab and
     right to the first *)
  let c, _ = Tui_sidebar.step_composer (composer ()) Tui_sidebar.Left in
  check "composer left wraps to terminals"
    (c.Tui_sidebar.active_tab = Tui_sidebar.Terminals
    && c.Tui_sidebar.chosen);
  let c, _ =
    Tui_sidebar.step_composer
      (composer ~tab:Tui_sidebar.Terminals ())
      Tui_sidebar.Right
  in
  check "composer right wraps to subagents"
    (c.Tui_sidebar.active_tab = Tui_sidebar.Subagents);
  let single =
    composer ~registered:[ Tui_sidebar.Shell ] ~tab:Tui_sidebar.Shell ()
  in
  let c, action = Tui_sidebar.step_composer single Tui_sidebar.Left in
  check "composer single tab no switch"
    (c.Tui_sidebar.active_tab = Tui_sidebar.Shell
    && not c.Tui_sidebar.chosen
    && action = Tui_sidebar.Composer_continue);
  let stale =
    composer
      ~registered:
        [ Tui_sidebar.Subagents; Tui_sidebar.Shell; Tui_sidebar.Jobs ]
      ~tab:Tui_sidebar.Terminals ()
  in
  let c, _ = Tui_sidebar.step_composer stale Tui_sidebar.Left in
  check "composer stale active left second-to-last"
    (c.Tui_sidebar.active_tab = Tui_sidebar.Shell);
  let c, _ = Tui_sidebar.step_composer stale Tui_sidebar.Right in
  check "composer stale active right first"
    (c.Tui_sidebar.active_tab = Tui_sidebar.Subagents);
  (* tabs.ts busyTab: subagents first, then scripts, then
     shell, else subagents *)
  let busy = Tui_sidebar.busy_tab ~images:0 ~videos:0 in
  check "busy subagents wins"
    (busy ~scripts:2 ~subagents:1 ~shells:2 = Tui_sidebar.Subagents);
  check "busy scripts over shell"
    (busy ~scripts:1 ~subagents:0 ~shells:2 = Tui_sidebar.Jobs);
  check "busy shell"
    (busy ~scripts:0 ~subagents:0 ~shells:1 = Tui_sidebar.Shell);
  check "busy idle subagents"
    (busy ~scripts:0 ~subagents:0 ~shells:0 = Tui_sidebar.Subagents)

let () =
  (* terminals-tab.tsx: rows are the terminals plus the
     "+ New terminal" row; selection may be undefined (-1).
     Down from undefined lands on the first row, up from
     undefined or the first row wraps to the new-terminal row,
     down from it wraps back to the first. *)
  let term selected =
    composer ~tab:Tui_sidebar.Terminals
      ~entries:(entries Tui_sidebar.Terminals 3)
      ~selected ()
  in
  let c, _ = Tui_sidebar.step_composer (term (-1)) Tui_sidebar.Down in
  check "terminals down from none" (c.Tui_sidebar.selected = 0);
  let c, _ = Tui_sidebar.step_composer (term (-1)) Tui_sidebar.Up in
  check "terminals up from none to new row" (c.Tui_sidebar.selected = 2);
  let c, _ = Tui_sidebar.step_composer (term 0) Tui_sidebar.Up in
  check "terminals up wraps" (c.Tui_sidebar.selected = 2);
  let c, _ = Tui_sidebar.step_composer (term 2) Tui_sidebar.Down in
  check "terminals down wraps" (c.Tui_sidebar.selected = 0);
  (* return with no selection is a no-op (select() returns
     before closing) *)
  let c, action =
    Tui_sidebar.step_composer (term (-1)) Tui_sidebar.Return
  in
  check "terminals return no selection"
    (c.Tui_sidebar.open_ && action = Tui_sidebar.Composer_continue);
  (* shell/scripts/subagents tabs: up at the top closes the
     picker (even with no entries), down wraps modulo the
     list and is a no-op when empty *)
  let shell selected count =
    composer ~tab:Tui_sidebar.Shell
      ~entries:(entries Tui_sidebar.Shell count)
      ~selected ()
  in
  let c, action =
    Tui_sidebar.step_composer (shell 0 2) Tui_sidebar.Up
  in
  check "shell up at top closes"
    ((not c.Tui_sidebar.open_) && action = Tui_sidebar.Close_composer);
  let c, _ = Tui_sidebar.step_composer (shell 1 2) Tui_sidebar.Down in
  check "shell down wraps" (c.Tui_sidebar.selected = 0);
  let c, action =
    Tui_sidebar.step_composer (shell 0 0) Tui_sidebar.Down
  in
  check "shell down empty noop"
    (c.Tui_sidebar.open_ && c.Tui_sidebar.selected = 0
    && action = Tui_sidebar.Composer_continue);
  let c, action =
    Tui_sidebar.step_composer (shell 0 0) Tui_sidebar.Up
  in
  check "shell up empty closes"
    ((not c.Tui_sidebar.open_) && action = Tui_sidebar.Close_composer);
  (* ctrl+d with no entry is a no-op; on an entry it is the
     tab's interrupt/kill/cancel *)
  let _, action =
    Tui_sidebar.step_composer (shell 0 0) Tui_sidebar.Ctrl_d
  in
  check "shell ctrl+d empty noop"
    (action = Tui_sidebar.Composer_continue);
  let _, action =
    Tui_sidebar.step_composer (shell 1 2) Tui_sidebar.Ctrl_d
  in
  check "shell ctrl+d entry"
    (action = Tui_sidebar.Interrupt_entry (Tui_sidebar.Shell, 1));
  (* subagents-tab.tsx ctrl+a flips the active filter and
     resets selection/scroll; on any other tab it does
     nothing *)
  let all =
    [
      ("ses_a", "A", "", true);
      ("ses_b", "B", "", false);
      ("ses_c", "C", "", true);
    ]
  in
  let c =
    composer ~subagent_all:all ~selected:1 ()
  in
  check "subagents active filter entries"
    (Tui_sidebar.composer_entries c = [ "A"; "C" ]);
  let c, _ = Tui_sidebar.step_composer c Tui_sidebar.Ctrl_a in
  check "subagents ctrl+a flips filter"
    ((not c.Tui_sidebar.subagents_active)
    && c.Tui_sidebar.selected = 0 && c.Tui_sidebar.scroll = 0
    && Tui_sidebar.composer_entries c = [ "B" ]);
  let c, _ =
    Tui_sidebar.step_composer
      (composer ~tab:Tui_sidebar.Shell
         ~entries:(entries Tui_sidebar.Shell 2)
         ~selected:1 ())
      Tui_sidebar.Ctrl_a
  in
  check "shell ctrl+a noop"
    (c.Tui_sidebar.subagents_active && c.Tui_sidebar.selected = 1)

let () =
  (* per-tab footer hints and empty rows: subagents always
     offers the filter toggle, interrupt only under the
     active filter with entries; shell output/kill and
     scripts cancel only with a selected entry; terminals
     has no hints.  Jobs/terminals invent no empty label. *)
  let hints c = List.map fst (Tui_sidebar.composer_hints c) in
  check "hints subagents active"
    (hints
       (composer ~entries:(entries Tui_sidebar.Subagents 1) ())
    = [ "interrupt"; "show inactive" ]);
  check "hints subagents inactive"
    (hints
       (composer ~subagents_active:false
          ~entries:(entries Tui_sidebar.Subagents 1)
          ())
    = [ "show active" ]);
  check "hints subagents empty"
    (hints (composer ()) = [ "show inactive" ]);
  check "hints shell"
    (hints
       (composer ~tab:Tui_sidebar.Shell
          ~entries:(entries Tui_sidebar.Shell 1)
          ())
    = [ "output"; "kill" ]);
  check "hints shell empty"
    (hints (composer ~tab:Tui_sidebar.Shell ()) = []);
  check "hints jobs"
    (hints
       (composer ~tab:Tui_sidebar.Jobs
          ~entries:(entries Tui_sidebar.Jobs 1)
          ())
    = [ "cancel" ]);
  check "hints terminals"
    (hints
       (composer ~tab:Tui_sidebar.Terminals
          ~entries:(entries Tui_sidebar.Terminals 1)
          ())
    = []);
  check "empty subagents active"
    (Tui_sidebar.composer_empty_text (composer ())
    = " No active subagents");
  check "empty subagents inactive"
    (Tui_sidebar.composer_empty_text
       (composer ~subagents_active:false ())
    = " No inactive subagents");
  check "empty shell"
    (Tui_sidebar.composer_empty_text
       (composer ~tab:Tui_sidebar.Shell ())
    = " No shell commands");
  check "empty jobs none"
    (Tui_sidebar.composer_empty_text (composer ~tab:Tui_sidebar.Jobs ())
    = "");
  check "empty terminals none"
    (Tui_sidebar.composer_empty_text
       (composer ~tab:Tui_sidebar.Terminals ())
    = "")

(* --- routes/home.tsx + component/logo.tsx --- *)

let session = Session.create_new ~title:"par702" ()

let () =
  (* logo.tsx responsive forms: height < 12 no logo, width
     < 22 the go mark (3 rows), width < 44 stacked (3 + 4
     rows), otherwise side by side (4 rows); logoWidth is
     the box the update notification centers under *)
  check "logo width hidden" (Tui.logo_width ~width:80 ~height:11 = 0);
  check "logo width go" (Tui.logo_width ~width:21 ~height:12 = 4);
  check "logo width stacked" (Tui.logo_width ~width:22 ~height:12 = 19);
  check "logo width stacked top"
    (Tui.logo_width ~width:43 ~height:12 = 19);
  check "logo width full" (Tui.logo_width ~width:44 ~height:12 = 39);
  let tui = Tui.create ~color_enabled:false session in
  let rows width height =
    List.length (Tui.logo_block ~width ~height tui)
  in
  check "logo rows hidden" (rows 80 11 = 0);
  check "logo rows go" (rows 21 12 = 3);
  check "logo rows stacked" (rows 43 12 = 7);
  check "logo rows full" (rows 44 12 = 4);
  (* home.tsx placeholders: normal/shell examples rotate by
     the placeholder index; placeholderText truncates to
     min(75, width - 4) - 5 at width >= 44 and trimEnds *)
  let tui = { tui with Tui.placeholder_index = 0 } in
  check "placeholder normal"
    (Tui.placeholder_text tui
    = "Ask anything\u{2026} \"Fix a TODO in the codebase\"");
  let tui =
    { tui with Tui.mode = Tui.Shell; placeholder_index = 1 }
  in
  check "placeholder shell"
    (Tui.placeholder_text tui = "Run a command\u{2026} \"git status\"");
  let tui = { tui with Tui.mode = Tui.Normal; placeholder_index = 0 } in
  check "placeholder visible width 44"
    (Tui.text_width (Tui.placeholder_visible ~terminal_width:44 tui)
    <= 35)

(* --- component/prompt/metadata.tsx --- *)

let () =
  let state =
    Tui.create ~agent:"build" ~model:"m" ~provider:"p"
      ~model_label:"Model" ~provider_label:"Prov" ~variant:"high"
      ~auto:true ~color_enabled:false session
  in
  let visible width terminal_width =
    Tui.metadata_visible ~width ~terminal_width state
  in
  check "metadata full"
    (visible 80 80 = "Build auto \u{00b7} Model Prov \u{00b7} high");
  (* candidates shed auto first, then the provider *)
  check "metadata sheds auto"
    (visible 29 80 = "Build \u{00b7} Model Prov \u{00b7} high");
  check "metadata sheds provider"
    (visible 24 80 = "Build \u{00b7} Model \u{00b7} high");
  (* under terminal width 44 agent and provider drop; auto
     stays and no separator precedes the model *)
  check "metadata narrow"
    (visible 80 43 = "auto Model \u{00b7} high");
  (* shell mode shows only the Shell label; with no agent
     resolved the whole row is blank *)
  let shell = { state with Tui.mode = Tui.Shell } in
  check "metadata shell"
    (Tui.metadata_visible ~width:80 ~terminal_width:80 shell = "Shell");
  let no_agent = { state with Tui.agent = "" } in
  check "metadata no agent blank"
    (Tui.metadata_visible ~width:80 ~terminal_width:80 no_agent = "")

(* --- component/prompt/index.tsx shell/clear/submit arms --- *)

let step state key = fst (Tui_input.step state key)

let () =
  (* a ! typed into an empty normal prompt enters shell mode;
     after other text it is ordinary input *)
  let s = step (Tui_input.create ()) (Tui_input.Char "!") in
  check "bang enters shell"
    (s.Tui_input.mode = Tui_input.Shell && s.Tui_input.text = "");
  let s =
    step (Tui_input.of_text "say hi") (Tui_input.Char "!")
  in
  check "bang after text inserts"
    (s.Tui_input.mode = Tui_input.Normal
    && s.Tui_input.text = "say hi!");
  (* escape and backspace at offset 0 exit shell mode, the
     latter even with text present; ctrl+c exits only an
     empty shell prompt, otherwise it clears and stays *)
  let shell_text =
    { (Tui_input.of_text "ls") with Tui_input.mode = Tui_input.Shell }
  in
  let s = step shell_text Tui_input.Escape in
  check "escape exits shell" (s.Tui_input.mode = Tui_input.Normal);
  let s =
    step { shell_text with Tui_input.cursor = 0 } Tui_input.Backspace
  in
  check "backspace at 0 exits shell"
    (s.Tui_input.mode = Tui_input.Normal && s.Tui_input.text = "ls");
  let s =
    step
      { (Tui_input.create ()) with Tui_input.mode = Tui_input.Shell }
      Tui_input.Ctrl_c
  in
  check "ctrl+c empty shell exits"
    (s.Tui_input.mode = Tui_input.Normal);
  let s = step shell_text Tui_input.Ctrl_c in
  check "ctrl+c shell text clears stays shell"
    (s.Tui_input.mode = Tui_input.Shell && s.Tui_input.text = "");
  (* clearPrompt retention: >= 20 trimmed chars, pasted,
     files or agents keep the draft in history; a skill-only
     mention does not *)
  let mention kind name =
    {
      Tui_input.kind;
      name;
      start = 0;
      stop = String.length name + 1;
      text = "@" ^ name;
      path = None;
    }
  in
  let cleared state = Tui_input.clear_prompt state in
  let s = cleared (Tui_input.of_text "short") in
  check "clear short not retained" (s.Tui_input.history = []);
  let s = cleared (Tui_input.of_text "12345678901234567890") in
  check "clear 20 retained" (List.length s.Tui_input.history = 1);
  let s =
    cleared
      {
        (Tui_input.of_text "@skill") with
        Tui_input.mentions = [ mention Tui_input.Skill "skill" ];
      }
  in
  check "clear skill-only not retained" (s.Tui_input.history = []);
  let s =
    cleared
      {
        (Tui_input.of_text "@agent") with
        Tui_input.mentions = [ mention Tui_input.Agent "agent" ];
      }
  in
  check "clear agent retained" (List.length s.Tui_input.history = 1);
  (* exit words submit as exit even in shell mode and record
     no history; surrounding whitespace is trimmed first *)
  List.iter
    (fun text ->
      let state =
        { (Tui_input.of_text text) with Tui_input.mode = Tui_input.Shell }
      in
      let s, action = Tui_input.step state Tui_input.Enter in
      check ("exit word " ^ text)
        (action = Tui_input.Exit && s.Tui_input.history = []))
    [ "exit"; " quit "; ":q" ]

(* --- paste folding + history recall --- *)

let () =
  (* pasteInputText: >= 3 lines or > 150 chars folds to a
     [Pasted ~N lines] chip storing the trimmed text, unless
     config prompt.paste is "full"; a small paste inserts the
     untrimmed normalized text *)
  let s = Tui_input.paste (Tui_input.create ()) "  hello  " in
  check "paste small untrimmed" (s.Tui_input.text = "  hello  ");
  let s = Tui_input.paste (Tui_input.create ()) "a\nb\nc" in
  check "paste 3 lines folds"
    (s.Tui_input.text = "[Pasted ~3 lines] "
    && List.length s.Tui_input.pasted = 1
    && (List.hd s.Tui_input.pasted).Tui_input.text = "a\nb\nc");
  let long = String.make 151 'x' in
  let s = Tui_input.paste (Tui_input.create ()) long in
  check "paste 151 folds"
    (s.Tui_input.text = "[Pasted ~1 lines] ");
  let s =
    Tui_input.paste (Tui_input.create ()) (String.make 150 'x')
  in
  check "paste 150 inline" (s.Tui_input.pasted = []);
  let s =
    Tui_input.paste
      (Tui_input.create ~paste_full:true ())
      "a\nb\nc"
  in
  check "paste full inline" (s.Tui_input.text = "a\nb\nc");
  (* pasting the same folded text again beside its chip
     expands it in place, leaving the trailing space *)
  let s = Tui_input.paste (Tui_input.create ()) "a\nb\nc" in
  let s = Tui_input.paste s "a\nb\nc" in
  check "paste again expands"
    (s.Tui_input.text = "a\nb\nc " && s.Tui_input.pasted = []);
  (* usePromptHistory.move: the live draft is saved on the
     first step back and restored on the way down; editing
     the shown entry refuses movement either way; bounds
     refuse *)
  let entry text =
    {
      Tui_input.text;
      mode = Tui_input.Normal;
      pasted = [];
      mentions = [];
      files = [];
      raw = None;
    }
  in
  let s =
    {
      (Tui_input.of_text "draft") with
      Tui_input.history = [ entry "older"; entry "newer" ];
    }
  in
  let s = step s Tui_input.Up in
  (* cursor was at the end, so the first up only moves it *)
  check "history up first moves cursor"
    (s.Tui_input.text = "draft" && s.Tui_input.cursor = 0);
  let s = step s Tui_input.Up in
  check "history up recalls newer"
    (s.Tui_input.text = "newer" && s.Tui_input.cursor = 0);
  let s = step s Tui_input.Up in
  check "history up recalls older" (s.Tui_input.text = "older");
  let s2 = step s Tui_input.Up in
  check "history up bound refuses" (s2.Tui_input.text = "older");
  let edited = { s with Tui_input.text = "older!" } in
  let s2 =
    step { edited with Tui_input.cursor = 0 } Tui_input.Up
  in
  check "history edited refuses up" (s2.Tui_input.text = "older!");
  let s = step { s with Tui_input.cursor = 5 } Tui_input.Down in
  check "history down recalls newer" (s.Tui_input.text = "newer");
  let s = step s Tui_input.Down in
  check "history down restores draft" (s.Tui_input.text = "draft");
  let s2 = step s Tui_input.Down in
  check "history down bound refuses" (s2.Tui_input.text = "draft")
