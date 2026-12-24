(* par714: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   feature-plugins/home/footer.tsx,
   feature-plugins/prompt/footer.tsx,
   component/prompt/{index,autocomplete,metadata,move}.tsx,
   prompt/{directory-completion,history,stash,frecency}.ts,
   routes/session/composer/{index,tabs,subagents-tab,shell-tab,
   jobs-tab,terminals-tab}.tsx/ts, util/session.ts
   jobLabel/jobProgress, context/args.tsx).

   No provable new 1:1 gap found in this lane: home
   placeholders/logo/update/footer thresholds, prompt
   submit/queue/shell/clear/exit gates, paste folding,
   history/stash/frecency caps, autocomplete triggers and
   directory completion, metadata shedding, composer tab
   registration/order/hints/scroll, and the startup
   --prompt take/auto-submit arms were rechecked item by
   item against par702/706/710 and matched (editor-context,
   ses_ mention click, composer draft media strip, mini
   submitting/inspector and tui.prompt.append remain the
   known gaps recorded earlier, not new findings).  This
   test pins edge semantics probed in this lane that earlier
   lines did not pin; zero library change. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par714: " ^ name)

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

let composer ?(tab = Tui_sidebar.Subagents) ?(entries = [])
    ?(registered =
      [
        Tui_sidebar.Subagents;
        Tui_sidebar.Shell;
        Tui_sidebar.Jobs;
        Tui_sidebar.Terminals;
      ]) ?(hint_shortcuts = []) () =
  Tui_sidebar.create_composer ~open_:true ~registered ~default_tab:tab
    ~entries ~hint_shortcuts ~color_enabled:false ()

(* --- composer tab hints: shortcuts resolve through the
       keybinds and read "" when unbound (jobs-tab.tsx /
       shell-tab.tsx / subagents-tab.tsx
       shortcuts.get(id) ?? ""); the subagents filter toggle
       keeps its hardcoded ctrl+a bind --- *)

let () =
  let unbound =
    [
      ("composer.subagent.interrupt", "");
      ("composer.shell.select", "");
      ("composer.shell.kill", "");
      ("composer.script.cancel", "");
    ]
  in
  check "hints subagents interrupt unbound"
    (Tui_sidebar.composer_hints
       (composer
          ~entries:[ (Tui_sidebar.Subagents, [ "Explore: work" ]) ]
          ~hint_shortcuts:unbound ())
     = [ ("interrupt", ""); ("show inactive", "ctrl+a") ]);
  check "hints shell unbound"
    (Tui_sidebar.composer_hints
       (composer ~tab:Tui_sidebar.Shell
          ~entries:[ (Tui_sidebar.Shell, [ "ls" ]) ]
          ~hint_shortcuts:unbound ())
     = [ ("output", ""); ("kill", "") ]);
  check "hints jobs unbound"
    (Tui_sidebar.composer_hints
       (composer ~tab:Tui_sidebar.Jobs
          ~entries:[ (Tui_sidebar.Jobs, [ "script" ]) ]
          ~hint_shortcuts:unbound ())
     = [ ("cancel", "") ])

(* --- util/session.ts jobProgress: a defined progress share
       wins even at 0; an empty message is not nullish, so it
       beats the phase (the row then hides the empty text);
       a negative total drives the share below zero and the
       clamp reads 0% --- *)

let () =
  let progress fields =
    Tui_app.job_progress_label (Some (Json.Object fields))
  in
  let num name value = (name, Json.Number value) in
  check "progress zero share defined"
    (progress
       [
         num "progress" "0";
         num "total" "4";
         ("message", Json.String "Rendering");
       ]
     = Some "0%");
  check "progress empty message beats phase"
    (progress
       [ ("message", Json.String ""); ("phase", Json.String "queued") ]
     = Some "");
  check "progress negative total clamps"
    (progress [ num "progress" "1"; num "total" "-4" ] = Some "0%")

(* --- composer/index.tsx: the header is the single tab's
       label and the footer carries no tabs hint while only
       one tab is registered; a second tab adds the labels
       row and the tabs left/right hint --- *)

let () =
  let render c =
    String.concat "\n" (Tui_sidebar.render_composer ~width:44 c)
  in
  let single =
    render
      (composer ~tab:Tui_sidebar.Shell
         ~registered:[ Tui_sidebar.Shell ]
         ~entries:[ (Tui_sidebar.Shell, [ "ls -la" ]) ]
         ())
  in
  check "composer single tab header" (contains single "Shell");
  check "composer single tab esc" (contains single "esc");
  check "composer single tab hints"
    (contains single "output" && contains single "kill");
  check "composer single tab no tabs hint"
    (not (contains single "tabs"));
  let multi =
    render
      (composer ~tab:Tui_sidebar.Shell
         ~registered:[ Tui_sidebar.Subagents; Tui_sidebar.Shell ]
         ~entries:[ (Tui_sidebar.Shell, [ "ls -la" ]) ]
         ())
  in
  check "composer multi tab labels"
    (contains multi "Subagents" && contains multi "Shell");
  check "composer multi tab tabs hint" (contains multi "tabs")

(* --- composer tab key layers: ctrl+d on an empty list is a
       no-op on every tab (the interrupt/cancel/kill commands
       find no selected entry), and down on an empty list
       neither wraps nor closes --- *)

let () =
  List.iter
    (fun tab ->
      let c = composer ~tab () in
      let c', action = Tui_sidebar.step_composer c Tui_sidebar.Ctrl_d in
      check "composer ctrl+d empty noop"
        (action = Tui_sidebar.Composer_continue && c'.Tui_sidebar.open_);
      let c', action = Tui_sidebar.step_composer c Tui_sidebar.Down in
      check "composer down empty noop"
        (action = Tui_sidebar.Composer_continue && c'.Tui_sidebar.open_
        && c'.Tui_sidebar.selected = 0))
    [
      Tui_sidebar.Subagents;
      Tui_sidebar.Shell;
      Tui_sidebar.Jobs;
      Tui_sidebar.Terminals;
    ]

let () = print_endline "par714 ok"
