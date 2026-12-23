(* par606: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   feature-plugins/home/footer.tsx,
   feature-plugins/prompt/{footer,goal}.tsx,
   context/{args,local,prompt,update-notification}.tsx,
   component/prompt/{index,autocomplete,metadata,move,
   draft-stash}.tsx/ts, prompt/{attachment,codec,content,
   display,history,mention,parse,restore,traits}.ts/tsx,
   routes/session/composer/{index,tabs,subagents-tab,shell-tab,
   scripts-tab,terminals-tab}.tsx/ts, routes/session/index.tsx
   QueuedPromptDock/BackgroundToolHint/composerVisible).

   No provable new 1:1 gap found in this lane: home layout /
   placeholders / update notification / footer visibility and
   clicks, prompt metadata shedding, placeholder truncation,
   submit/queue/exit gates, slash-head parsing, autocomplete
   triggers and row layout, attachment labels and paste chips,
   history/stash/draft restore, composer tab order, busy-tab
   priority, hints, mouse targets and queued dock were
   rechecked item by item and matched (the editor-context
   subsystem and the composer draft media strip remain the
   known gaps recorded earlier, not new findings; TS/Rust
   divergences in clear-retention counting, whitespace sets
   and home-footer bottom padding follow the shipped TS
   surface).  This test pins edge semantics probed in this
   lane that earlier lines did not pin; zero library change. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par606: " ^ name)

let entries tab count =
  [ (tab, List.init count (fun i -> Printf.sprintf "entry-%d" i)) ]

let composer ?(tab = Tui_sidebar.Subagents) ?(count = 10) () =
  Tui_sidebar.create_composer ~open_:true
    ~registered:
      [
        Tui_sidebar.Subagents;
        Tui_sidebar.Shell;
        Tui_sidebar.Jobs;
        Tui_sidebar.Terminals;
      ]
    ~default_tab:tab ~entries:(entries tab count) ()

(* --- composer scroll following, per tab component:
       subagents-tab.tsx moveTo(next, center=true) scrolls to
       max(0, index - floor(viewport/2)) with the 5-row
       scrollbox; shell-tab.tsx/scripts-tab.tsx only scroll
       when the target leaves the viewport, then center it;
       terminals-tab.tsx has no scroll effect at all, so its
       selection can walk off the window.  All clamp the
       offset to count - 5. --- *)

let () =
  let sub = composer ~tab:Tui_sidebar.Subagents () in
  let scroll c selected = (Tui_sidebar.composer_move c selected).scroll in
  check "subagents center top" (scroll sub 0 = 0 && scroll sub 2 = 0);
  check "subagents center middle" (scroll sub 3 = 1 && scroll sub 6 = 4);
  check "subagents center clamped" (scroll sub 7 = 5 && scroll sub 9 = 5);
  let shell = composer ~tab:Tui_sidebar.Shell () in
  check "shell inside viewport keeps scroll" (scroll shell 4 = 0);
  check "shell leaving viewport centers" (scroll shell 5 = 3);
  let shell = { shell with Tui_sidebar.scroll = 3 } in
  check "shell visible row keeps scroll" (scroll shell 7 = 3);
  check "shell below viewport centers clamped" (scroll shell 8 = 5);
  let shell = { shell with Tui_sidebar.scroll = 5 } in
  check "shell above viewport centers" (scroll shell 4 = 2);
  let jobs = composer ~tab:Tui_sidebar.Jobs () in
  check "jobs inside viewport keeps scroll" (scroll jobs 4 = 0);
  check "jobs leaving viewport centers" (scroll jobs 9 = 5);
  let terminals = composer ~tab:Tui_sidebar.Terminals () in
  check "terminals selection walks off window" (scroll terminals 9 = 0);
  let terminals = { terminals with Tui_sidebar.scroll = 99 } in
  check "terminals scroll only clamped" (scroll terminals 0 = 5)

(* --- tab components clamp a shrunk selection
       (selected >= length -> max(0, length - 1)); the
       terminals selection may stay undefined (-1) --- *)

let () =
  let shell = composer ~tab:Tui_sidebar.Shell ~count:3 () in
  let clamped =
    Tui_sidebar.composer_clamp
      { shell with Tui_sidebar.selected = 9; scroll = 9 }
  in
  check "clamp shrunk selection" (clamped.selected = 2);
  check "clamp shrunk scroll" (clamped.scroll = 0);
  let terminals = composer ~tab:Tui_sidebar.Terminals ~count:2 () in
  let clamped =
    Tui_sidebar.composer_clamp { terminals with Tui_sidebar.selected = -1 }
  in
  check "terminals undefined selection kept" (clamped.selected = -1)

(* --- composer/index.tsx switchTab: each tab component owns
       its selection store, kept while switching tabs inside
       one opening; subagents ctrl+a is bound only while the
       subagents tab is active (its layer is enabled by
       composer.active("subagents")) --- *)

let () =
  let shell =
    Tui_sidebar.create_composer ~open_:true
      ~registered:
        [
          Tui_sidebar.Subagents;
          Tui_sidebar.Shell;
          Tui_sidebar.Jobs;
          Tui_sidebar.Terminals;
        ]
      ~default_tab:Tui_sidebar.Shell
      ~entries:
        (entries Tui_sidebar.Shell 10 @ entries Tui_sidebar.Jobs 3)
      ()
  in
  let shell = { shell with Tui_sidebar.selected = 2; scroll = 1 } in
  let jobs, _ = Tui_sidebar.step_composer shell Tui_sidebar.Right in
  check "switch lands on jobs" (jobs.active_tab = Tui_sidebar.Jobs);
  check "jobs starts at its own top" (jobs.selected = 0 && jobs.scroll = 0);
  let back, _ = Tui_sidebar.step_composer jobs Tui_sidebar.Left in
  check "switch back restores shell row"
    (back.active_tab = Tui_sidebar.Shell && back.selected = 2
   && back.scroll = 1);
  let same, action = Tui_sidebar.step_composer shell Tui_sidebar.Ctrl_a in
  check "ctrl+a inert off subagents"
    (same.subagents_active = shell.subagents_active
   && action = Tui_sidebar.Composer_continue)

(* --- context/update-notification.tsx notify/dismiss: no
       updater means no notifications at all; a client notice
       replaces a server one (the reverse never does); an
       installed notice arms the epilogue even when that
       version was already dismissed; dismiss history keeps
       only the last 100 entries --- *)

let () =
  let notice kind version source remote : Tui_screens.update_notice =
    {
      notice_kind = kind;
      notice_version = version;
      notice_source = source;
      notice_remote = remote;
    }
  in
  let empty = Tui_screens.update_notification_empty in
  check "no updater no notification"
    ((Tui_screens.update_notify ~has_updater:false empty
        (notice `Available "2.7.0" `Client false))
       .notification
     = None);
  let server =
    Tui_screens.update_notify ~has_updater:true empty
      (notice `Available "2.7.0" `Server true)
  in
  let client =
    Tui_screens.update_notify ~has_updater:true server
      (notice `Available "2.7.1" `Client false)
  in
  check "client notice replaces server"
    (match client.notification with
     | Some current ->
         current.notice_source = `Client
         && current.notice_version = "2.7.1"
     | None -> false);
  let dismissed =
    {
      empty with
      Tui_screens.versions = [ "client:2.7.0" ];
    }
  in
  let installed =
    Tui_screens.update_notify ~has_updater:true dismissed
      (notice `Installed "2.7.0" `Client false)
  in
  check "dismissed installed still arms epilogue"
    (installed.notification = None
   && installed.epilogue_version = Some "2.7.0");
  let full =
    {
      empty with
      Tui_screens.notification =
        Some (notice `Available "9.9.9" `Client false);
      versions = List.init 100 (fun i -> Printf.sprintf "client:0.0.%d" i);
    }
  in
  let dismissed = Tui_screens.update_dismiss full in
  check "dismiss history capped at 100"
    (List.length dismissed.versions = 100
   && List.hd dismissed.versions = "client:0.0.1"
   && List.nth dismissed.versions 99 = "client:9.9.9")
