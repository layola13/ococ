(* par659: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/worktrees.rs and its
   TS twin packages/tui/src/component/dialog-workspaces.tsx).

   Gap fixed: the Worktrees dialog never locked. The original
   locks the select while the list (or project) is loading,
   while a worktree is being removed, and in the load-error
   view -- ui/select.rs locked means no move, submit, filter
   or footer action. The error view itself (no filter row, no
   footer actions) shows only when a failed read left nothing
   to display; a failed refresh keeps the previous list, its
   filter and its actions, unlocked. The replica built every
   state unlocked, hid the filter on any failure, and always
   showed the actions, so e.g. ctrl+a/ctrl+r/ctrl+m/ctrl+d and
   Enter all ran during loading/removal. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par659: " ^ name)

let roots : Worktree.directory_entry list =
  [
    { directory = "/repo"; strategy = None };
    { directory = "/repo-wt"; strategy = Some "git" };
  ]

let dialog ?(load = Tui_screens.Workspaces_loaded) ?(roots = roots)
    ?(removing = None) () =
  Tui_screens.workspaces_dialog ~color_enabled:false ~load ~roots
    ~current_directory:(Some "/repo") ~sessions:[] ~project_id:"p"
    ~home:"/home/u" ~to_delete:None ~removing ()

let actions =
  [
    ("new", "ctrl+a");
    ("refresh", "ctrl+r");
    ("move", "ctrl+m");
    ("delete", "ctrl+d");
  ]

let () =
  (* loaded: unlocked, filter row and actions present *)
  let loaded = dialog () in
  check "loaded unlocked" (not loaded.Tui_dialog.locked);
  check "loaded filter" loaded.Tui_dialog.render_filter;
  check "loaded actions" (loaded.Tui_dialog.footer_actions = actions);
  check "loaded secondary" (loaded.Tui_dialog.footer_secondary = 2);
  (* loading with a list on screen: locked, but the filter row
     and the footer actions stay (they just do not run) *)
  let loading = dialog ~load:Tui_screens.Workspaces_loading () in
  check "loading locked" loading.Tui_dialog.locked;
  check "loading filter" loading.Tui_dialog.render_filter;
  check "loading actions" (loading.Tui_dialog.footer_actions = actions);
  (* locked select: no move, no submit, no filter; esc closes *)
  let stepped, action = Tui_dialog.step loading Tui_dialog.Down in
  check "locked no move" (stepped.Tui_dialog.selected = 0);
  check "locked move continues" (action = Tui_dialog.Continue);
  let _stepped, action = Tui_dialog.step loading Tui_dialog.Enter in
  check "locked enter inert" (action = Tui_dialog.Continue);
  let stepped, _ = Tui_dialog.step loading (Tui_dialog.Char "w") in
  check "locked no filter" (stepped.Tui_dialog.filter = "");
  let _stepped, action = Tui_dialog.step loading Tui_dialog.Escape in
  check "locked esc closes" (action = Tui_dialog.Close);
  (* removing a worktree locks the same way *)
  let removing = dialog ~removing:(Some "/repo-wt") () in
  check "removing locked" removing.Tui_dialog.locked;
  check "removing filter" removing.Tui_dialog.render_filter;
  check "removing actions" (removing.Tui_dialog.footer_actions = actions);
  (* failed read with nothing to display: the locked error
     view -- no filter row, no footer actions at all *)
  let failed =
    dialog ~load:(Tui_screens.Workspaces_failed "boom") ~roots:[] ()
  in
  check "failed empty locked" failed.Tui_dialog.locked;
  check "failed empty no filter" (not failed.Tui_dialog.render_filter);
  check "failed empty no actions" (failed.Tui_dialog.footer_actions = []);
  check "failed empty no secondary" (failed.Tui_dialog.footer_secondary = 0);
  check "failed empty message"
    (Tui_dialog.empty_message failed
     = "Could not load worktrees\nboom\n\
        Close and reopen Worktrees to try again.");
  (* failed refresh with a list on screen: the list, filter
     and actions stay, unlocked *)
  let failed_kept =
    dialog ~load:(Tui_screens.Workspaces_failed "boom") ()
  in
  check "failed kept unlocked" (not failed_kept.Tui_dialog.locked);
  check "failed kept filter" failed_kept.Tui_dialog.render_filter;
  check "failed kept actions"
    (failed_kept.Tui_dialog.footer_actions = actions);
  check "failed kept rows" (List.length failed_kept.Tui_dialog.options = 2)

let () = print_endline "par659 ok"
