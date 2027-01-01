(* cherry 2.7 #6 TUI small items vs opencode v2.7.0 (read as
   text only): /side alias for /btw (#76909), model.dialog.usage
   keybind deprecated to none, usage moved to /usage (#69819),
   /usage dialog "Search limits" (#75671), Revert (keep files)
   in dialog-message (#76246), Claude Agent setup step with
   `claude auth login` guidance (#76361); bugfix self-checks:
   full/half page scroll (#69374), stash title by first nonblank
   line (#67988), stale pending prompt not busy (#73288). *)

open Ocaml_opencode_lib

let check name cond =
  if not cond then failwith ("cherry27-tui6: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let make_state ?(width = 100) ?(height = 36) () =
  let session = Session.create_new ~title:"Tui6" () in
  let tui =
    Tui.create ~agent:"build" ~model:"m0" ~provider:"p0"
      ~directory:"/tmp/proj" ~color_enabled:false session
  in
  (session, Tui_app.create ~width ~height tui)

let render state =
  Tui_notty.render_to_string ~width:100 ~height:36
    (Tui_app.image_of_state state)

let () =
  (* --- /side = /btw alias --- *)
  let side = Tui_slash.resolve "side" in
  check "side resolves" (side <> None);
  let side = Option.get side in
  check "side is session.aside" (side.Tui_slash.id = "session.aside");
  check "side takes arguments" side.Tui_slash.arguments;
  let btw = Option.get (Tui_slash.resolve "btw") in
  check "btw aliases carry side" (List.mem "side" btw.Tui_slash.aliases);
  let options = Tui_slash.completion_options () in
  let btw_opt =
    List.find
      (fun (o : Tui_input.completion_option) -> o.value = "btw")
      options
  in
  check "completion alias side" (List.mem "side" btw_opt.aliases);

  (* /side <question> runs the btw flow; bare /side opens the
     prompt dialog, exactly like /btw *)
  let session, state = make_state () in
  Session.add_user session "hello";
  let _state, action = Tui_app.submit_prompt state "/side why?" in
  check "side submits btw" (action = Tui_app.Command "btw:why?");
  let state, _action = Tui_app.submit_prompt state "/side" in
  check "bare side opens btw prompt"
    (match state.Tui_app.panel with
     | Some (Tui_app.Btw_prompt, _) -> true
     | _ -> false);

  (* --- /usage replaces ctrl+u: stale keybind unbound by
     default, still configurable --- *)
  let def =
    List.find
      (fun (d : Tui_keybind.definition) ->
        d.name = "model.dialog.usage")
      Tui_keybind.definitions
  in
  check "usage keybind default none" (def.default = "none");
  check "usage keybind deprecated wording"
    (def.description = "Deprecated: usage moved to /usage");
  let bindings = Tui_keybind.resolve (Json.Object []) in
  check "usage keybind unbound by default"
    (Tui_keybind.keys_for bindings "model.dialog.usage" = []);
  let custom =
    Tui_keybind.resolve
      (Json.Object
         [
           ( "keybinds",
             Json.Object
               [ ("model.dialog.usage", Json.String "ctrl+u") ] );
         ])
  in
  check "usage keybind still configurable"
    (Tui_keybind.keys_for custom "model.dialog.usage" = [ "ctrl+u" ]);
  check "usage slash exists"
    ((Option.get (Tui_slash.resolve "usage")).Tui_slash.id
     = "usage.show");
  let _session, state = make_state () in
  let state, _ =
    Tui_app.step_term_event state (`Key (`ASCII '/', []))
  in
  check "slash echoes after btw esc"
    (state.Tui_app.input.Tui_input.text = "/");
  let state, _ = Tui_app.submit_prompt state "/usage" in
  check "usage slash opens panel"
    (match state.Tui_app.panel with
     | Some (Tui_app.Usage, _) -> true
     | _ -> false);
  check "usage panel renders title" (contains (render state) "Usage");
  let usage_dialog =
    Tui_dialogs.usage_dialog ~description:"" []
  in
  check "usage dialog search limits"
    (usage_dialog.Tui_dialog.title_placeholder = "Search limits");

  (* --- stash title: first nonblank line --- *)
  check "stash skips blank lines"
    (Tui_screens.stash_preview "\n\n  hello world  \nsecond"
     = "hello world");
  check "stash all blank is empty"
    (Tui_screens.stash_preview "\n  \n\t\n" = "");
  check "stash plain first line unchanged"
    (Tui_screens.stash_preview "first\nsecond" = "first");

  (* --- page scroll: full page / half page --- *)
  let session, state = make_state ~width:80 ~height:24 () in
  for i = 1 to 60 do
    Session.add_user session (Printf.sprintf "message %02d" i)
  done;
  let _total, view, max_offset, _offset =
    Tui_app.transcript_metrics state
  in
  check "scroll fixture tall" (max_offset > view);
  let state, _ = Tui_app.dispatch_command state "session.page.up" in
  check "page up moves full view"
    (state.Tui_app.transcript_offset = Some (max_offset - view));
  let state, _ =
    Tui_app.dispatch_command state "session.half.page.down"
  in
  check "half page down moves view/2"
    (state.Tui_app.transcript_offset
     = Some (max_offset - view + max 1 (view / 2)));
  let state, _ =
    Tui_app.dispatch_command state "session.half.page.up"
  in
  check "half page up moves view/2"
    (state.Tui_app.transcript_offset = Some (max_offset - view));
  let state, _ = Tui_app.dispatch_command state "session.page.down" in
  check "page down re-sticks at bottom"
    (state.Tui_app.transcript_offset = None);

  (* --- Revert (keep files) --- *)
  let session, state = make_state () in
  Session.add_user session "revert me";
  let user = List.hd (Session.history session) in
  let state =
    Tui_app.open_dialog
      { state with Tui_app.message_target = Some (Message.id user) }
      Tui_app.Message_actions
  in
  let shown = render state in
  check "message actions show keep files"
    (contains shown "Revert (keep files)");
  check "keep files description" (contains shown "undo messages only");
  let _state, action =
    Tui_app.select_dialog state Tui_app.Message_actions
      "session.revert.keep-files"
  in
  check "keep files dispatches"
    (action
     = Tui_app.Command ("session.revert-keep-files:" ^ Message.id user));
  (* a staged file revert blocks keep-files with the upstream
     warning instead of silently restoring files *)
  session.Session.revert <-
    Some
      {
        Session.messageID = Message.id user;
        partID = None;
        snapshot = Some "snap";
        files =
          Some
            [
              Json.Object
                [ ("file", Json.String "a.txt") ];
            ];
      };
  let state =
    Tui_app.open_dialog
      { state with Tui_app.message_target = Some (Message.id user) }
      Tui_app.Message_actions
  in
  check "pending file revert description"
    (contains (render state) "file revert pending");
  let state, action =
    Tui_app.select_dialog state Tui_app.Message_actions
      "session.revert.keep-files"
  in
  check "pending keep files does not dispatch"
    (action = Tui_app.Continue);
  check "pending keep files warns"
    (state.Tui_app.toast
     = Some
         "Replacing the pending revert would restore files. Send a \
          message or run /redo first.");

  (* --- stale busy: pending admitted before latest idle does
     not keep the tab busy; admitted after idle does --- *)
  let session, state = make_state () in
  session.Session.time_idle <- Some 2000L;
  let pending admitted =
    {
      Tui_app.pending_session_id = Session.id session;
      pending_id = "p1";
      pending_text = "left behind";
      pending_files = [];
      pending_mentions = [];
      pending_delivery = Tui_app.Queue;
      pending_admitted_at = admitted;
    }
  in
  let tab : Tui_sidebar.tab =
    {
      session_id = Session.id session;
      title = None;
      detail = "";
      unread = None;
      busy = false;
      attention = None;
      draft = false;
    }
  in
  let stale = { state with Tui_app.queued = [ pending 1000L ] } in
  check "stale pending not busy"
    (not (Tui_app.tab_status_of stale tab).Tui_sidebar.busy);
  let fresh = { state with Tui_app.queued = [ pending 3000L ] } in
  check "fresh pending busy"
    (Tui_app.tab_status_of fresh tab).Tui_sidebar.busy;

  (* --- /connect claude auth login guidance --- *)
  let claude =
    Connect.integration ~id:"claude-agent" ~name:"Claude Agent"
      ~methods:
        [
          Auth_login.External_method
            {
              id = "claude-login";
              label = "Claude Code login (claude auth login)";
              form = None;
            };
        ]
      ~connections:[] ()
  in
  let anthropic =
    Connect.integration ~id:"anthropic" ~name:"Anthropic"
      ~methods:
        [
          Auth_login.Key_method
            { label = Some "API key"; form = None };
        ]
      ~connections:[] ()
  in
  let _session, state = make_state () in
  let state = Tui_app.set_integrations state [ anthropic; claude ] in
  let state, _action =
    Tui_app.open_connect_integration state "anthropic"
  in
  (* method list first (Claude Agent external leads, key last);
     picking it opens the setup step, no connect yet *)
  check "claude method listed first"
    (contains (render state) "Claude Code login");
  let state, action =
    Tui_app.step_term_event state (`Key (`ASCII 'M', [ `Ctrl ]))
  in
  check "claude setup does not connect yet" (action = Tui_app.Continue);
  let shown = render state in
  check "claude setup title" (contains shown "Connect Claude Agent");
  check "claude setup guidance"
    (contains shown "Install Claude Code and sign in first");
  check "claude setup command" (contains shown "claude auth login");
  check "claude setup copy action" (contains shown "copy command");
  check "claude setup connect action" (contains shown "connect");
  (* c copies the sign-in command *)
  let _state, action =
    Tui_app.step_term_event state (`Key (`ASCII 'c', []))
  in
  check "claude setup c copies command"
    (action = Tui_app.Connect_oauth_copy "claude auth login");
  (* enter starts the check/connect *)
  let state, action =
    Tui_app.step_term_event state (`Key (`ASCII 'M', [ `Ctrl ]))
  in
  check "claude setup enter connects"
    (match action with
     | Tui_app.Connect_method_selected ("claude-agent", _) -> true
     | _ -> false);
  check "claude setup checking shown"
    (contains (render state) "Checking Claude Code");
  (* esc closes without connecting *)
  let _session, state = make_state () in
  let state = Tui_app.set_integrations state [ anthropic; claude ] in
  let state, _ = Tui_app.open_connect_integration state "anthropic" in
  let state, _ =
    Tui_app.step_term_event state (`Key (`ASCII 'M', [ `Ctrl ]))
  in
  let state, action =
    Tui_app.step_term_event state (`Key (`Escape, []))
  in
  check "claude setup esc closes"
    (action = Tui_app.Continue && state.Tui_app.connect_view = None);
  (* an existing claude account with a status problem goes to
     the setup step (check again), never opens the status url *)
  let account : Connect.account =
    {
      member_id = "claude-agent";
      credential_id = "cred1";
      label = "Claude Agent";
      identity = None;
      status =
        Some
          {
            Auth_models.message = "Claude Code is not installed";
            url = Some "https://example.com/install";
          };
      active = true;
    }
  in
  check "claude account status reconnects"
    (Connect.account_select account
     = Connect.Reconnect "claude-agent");

  (* after the btw answer dialog closes with esc, the composer
     still accepts slash commands *)
  let session, state = make_state () in
  Session.add_user session "hello";
  let state = Tui_app.open_btw state ~question:"why" ~answer:"because" in
  let state, _ = Tui_app.step_term_event state (`Key (`Escape, [])) in
  let state, _ =
    Tui_app.step_term_event state (`Key (`ASCII '/', []))
  in
  check "slash echoes after btw esc"
    (state.Tui_app.input.Tui_input.text = "/");
  let state, _ = Tui_app.submit_prompt state "/usage" in
  check "composer alive after btw esc"
    (match state.Tui_app.panel with
     | Some (Tui_app.Usage, _) -> true
     | _ -> false);

  print_endline "test_cherry27_tui6 ok"
