(* par386: composer/home rescan vs opencode v2.6.6
   (packages/tui/src/routes/session/index.tsx QueuedPromptDock +
   session-frame.tsx promptMuted/InteractivityProvider,
   component/prompt/index.tsx running footer, cli-rs
   routes/session/mod.rs + queued.rs):
   - the queued dock sits above the session.composer.top slot,
     not below it
   - the running footer's left status width counts marginLeft 1
     + spinner (8 cells, 3 for the animations-off "[⋯]") + gap 1
     before "esc interrupt"; the old 9-space placeholder made
     the footer row one cell too wide (five too wide with
     animations off), clipping the right cluster
   - a focused right pane (plugin/diff panel, terminal pane)
     mutes the prompt (border/text/metadata) and dims the footer
     hints, and closes an open composer; an open but unfocused
     terminal pane does neither *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par386: " ^ name)

let contains hay needle =
  let lh = String.length hay and ln = String.length needle in
  let rec go i =
    i + ln <= lh && (String.sub hay i ln = needle || go (i + 1))
  in
  ln = 0 || go 0

let index_of hay needle =
  let lh = String.length hay and ln = String.length needle in
  let rec go i =
    if i + ln > lh then -1
    else if String.sub hay i ln = needle then i
    else go (i + 1)
  in
  go 0

let make_state ?(slots = []) ?(color = false) () =
  let session = Session.create_new ~title:"Par386" () in
  Session.add_user session "first question";
  let tui =
    Tui.create ~agent:"build" ~model:"mock-1" ~provider:"mock"
      ~directory:"/tmp/proj" ~color_enabled:color session
  in
  let screens =
    { Tui_screens.default_data with plugin_slot_texts = slots }
  in
  ( session,
    Tui_app.create ~width:120 ~height:36 ~screens tui )

let screen_of state =
  Tui_app.render_lines ~width:120 ~height:36 state |> String.concat "\n"

let () =
  (* --- running footer left width --- *)
  check "interrupt visible animations"
    (Tui_message.interrupt_status_visible ~animations:true ~armed:false ()
     = "          \u{25a0} \u{505c}\u{6b62} esc");
  check "interrupt visible armed"
    (Tui_message.interrupt_status_visible ~animations:true ~armed:true ()
     = "          \u{25a0} \u{505c}\u{6b62} esc");
  check "interrupt visible animations off"
    (Tui_message.interrupt_status_visible ~animations:false ~armed:false ()
     = "     \u{25a0} \u{505c}\u{6b62} esc");
  let session = Session.create_new () in
  let tui =
    Tui.create ~directory:"/tmp/proj" ~color_enabled:false session
  in
  let left animations =
    ( Tui_message.interrupt_status_visible ~animations ~armed:false (),
      " "
      ^ Tui_message.knight_rider_line ~color:false ~animations ()
      ^ " "
      ^ Tui_message.interrupt_hint ~color:false ~armed:false () )
  in
  List.iter
    (fun animations ->
      let line =
        Tui.footer_line ~color:false ~width:80 ~left:(left animations) tui
      in
      check "running footer exactly fits"
        (Tui.text_width line = 80 && contains line "\u{25a0} \u{505c}\u{6b62} esc"
        && contains line "ctrl+p commands"))
    [ true; false ];

  (* --- queued dock above session.composer.top --- *)
  let session, state =
    make_state
      ~slots:[ ("append", "session.composer.top", "COMPOSER-TOP") ]
      ()
  in
  let entry =
    {
      Tui_app.pending_session_id = Session.id session;
      pending_id = "msg_queued";
      pending_text = "queued thing";
      pending_files = [];
      pending_mentions = [];
      pending_delivery = Tui_app.Queue;
      pending_admitted_at = 0L;
    }
  in
  let screen = screen_of { state with queued = [ entry ] } in
  check "dock shows" (contains screen "1 queued");
  check "slot shows" (contains screen "COMPOSER-TOP");
  check "dock above composer.top"
    (index_of screen "1 queued" < index_of screen "COMPOSER-TOP");

  (* --- right pane focused: prompt muted, hints dim --- *)
  let _session, state = make_state ~color:true () in
  let state =
    {
      state with
      input =
        { state.input with text = "hello"; cursor = 5 };
    }
  in
  let base = screen_of state in
  let diff_focused = screen_of { state with diff_focused = true } in
  check "diff focus mutes prompt" (diff_focused <> base);
  check "diff focus dims hints" (contains diff_focused "\027[2;");
  let plugin_focused =
    screen_of { state with plugin_panel_focused = true }
  in
  check "plugin panel focus mutes prompt" (plugin_focused <> base);
  (* open but unfocused terminal pane: prompt stays live; the
     same layout with the terminal focused mutes it *)
  let terminal_open =
    screen_of { state with terminal_active = true }
  in
  let terminal_focused =
    screen_of
      { state with terminal_active = true; terminal_focused = true }
  in
  check "terminal focus mutes prompt" (terminal_focused <> terminal_open);
  check "terminal unfocused hints not dim"
    (not (contains terminal_open "\027[2;"));

  (* --- composer closes under a focused right pane --- *)
  let open_state =
    {
      state with
      composer = { state.composer with open_ = true };
    }
  in
  check "composer visible unfocused" (Tui_app.composer_visible open_state);
  check "composer hidden diff focused"
    (not
       (Tui_app.composer_visible { open_state with diff_focused = true }));
  check "composer hidden terminal focused"
    (not
       (Tui_app.composer_visible
          {
            open_state with
            terminal_active = true;
            terminal_focused = true;
          }));
  check "composer visible terminal merely open"
    (Tui_app.composer_visible { open_state with terminal_active = true });
  (* pane.focus.right clears the open flag for good *)
  let focused, _action =
    Tui_app.dispatch_command
      { open_state with terminal_active = true }
      "pane.focus.right"
  in
  check "focus right focuses terminal" focused.terminal_focused;
  check "focus right closes composer" (not focused.composer.open_);
  (* no right pane: focus does not move, composer stays *)
  let stayed, _action =
    Tui_app.dispatch_command open_state "pane.focus.right"
  in
  check "focus right without pane keeps composer" stayed.composer.open_
