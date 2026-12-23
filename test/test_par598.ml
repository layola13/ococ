(* par598: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   app.tsx session.new, config/new-session-location.ts,
   component/prompt/{index,autocomplete,metadata,move,
   draft-stash,local-attachment}, prompt/{attachment,codec,
   content,directory-completion,directory-recents,display,
   frecency,history,mention,parse,part,reference-completion,
   restore,stash,traits}, feature-plugins/{home,prompt}).

   Gap fixed: session.new while already on home ate the typed
   draft. app.tsx session.new navigates to the home route, and
   routes/home.tsx notes navigating Home to Home reconciles the
   route's location object in place -- the Home component and its
   Prompt stay mounted, so no onCleanup saveDraft / onMount
   takeDraft runs and the composer keeps its text, mode, cursor,
   chips and undo stack, with no extra draft tab. The replica
   always minted a fresh draft session and switch_session stashed
   the draft under the old id, leaving an empty composer (the text
   only came back by clicking the old draft tab, in normal mode).
   Its [current] location is also undefined on the home route, so
   newSessionLocation lands on the launch directory even under
   session.new_location "inherit" (a /cd away from launch is
   reset); the replica kept the cd'd directory under inherit.
   session.new from a session is pinned unchanged below. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par598: " ^ name)

let screens =
  {
    Tui_screens.default_data with
    launch_directory = "/tmp";
    session_new_location = "inherit";
  }

let chip : Tui_input.file_chip =
  {
    uri = "data:image/png;base64,AAAA";
    name = Some "clipboard";
    description = None;
    path = None;
    server = None;
    label = "[Image 1]";
    start = 0;
    stop = 9;
  }

let busy_input =
  {
    (Tui_input.of_text "[Image 1] ls -la") with
    Tui_input.cursor = 13;
    anchor = Some 10;
    mode = Tui_input.Shell;
    files = [ chip ];
    undo =
      [
        {
          Tui_input.snap_text = "before";
          snap_cursor = 6;
          snap_pasted = [];
          snap_mentions = [];
          snap_files = [];
        };
      ];
  }

let make_home () =
  let session =
    Session.create_new
      ~location:{ Session.directory = "/usr"; workspaceID = None }
      ()
  in
  let tui =
    {
      (Tui.create ~agent:"build" ~model:"m0" ~provider:"p0"
         ~directory:"/usr" ~color_enabled:false session)
      with
      Tui.placeholder_index = 2;
    }
  in
  ( session,
    Tui_app.create ~width:120 ~height:36 ~screens tui )

(* --- session.new on home: mounted composer survives verbatim,
       location resets to launch even under inherit --- *)

let () =
  let session, state = make_home () in
  let other_draft = Tui_input.of_text "other tab draft" in
  let state =
    Tui_app.sync_input
      {
        state with
        Tui_app.input = busy_input;
        tab_drafts = [ ("ses_other", other_draft) ];
      }
  in
  let tabs_before = state.Tui_app.tabs in
  let state, _ = Tui_app.dispatch_command state "session.new" in
  check "home-new keeps the same draft session"
    (Session.id (Tui_app.tui state).Tui.session = Session.id session);
  check "home-new keeps composer text/cursor/anchor"
    (state.Tui_app.input.Tui_input.text = busy_input.Tui_input.text
    && state.Tui_app.input.Tui_input.cursor = 13
    && state.Tui_app.input.Tui_input.anchor = Some 10);
  check "home-new keeps shell mode, chips and undo"
    (state.Tui_app.input.Tui_input.mode = Tui_input.Shell
    && state.Tui_app.input.Tui_input.files = [ chip ]
    && List.length state.Tui_app.input.Tui_input.undo = 1);
  check "home-new adds no draft tab and stashes nothing"
    (state.Tui_app.tabs = tabs_before
    && state.Tui_app.tab_drafts = [ ("ses_other", other_draft) ]);
  check "home-new keeps the placeholder pick"
    ((Tui_app.tui state).Tui.placeholder_index = 2);
  check "home-new location resets to launch under inherit"
    (session.Session.location.directory = "/tmp"
    && (Tui_app.tui state).Tui.directory = "/tmp"
    && state.Tui_app.screens.Tui_screens.workspace_current_directory
       = Some "/tmp");
  (* a second session.new on home is the same no-remount *)
  let state, _ = Tui_app.dispatch_command state "session.new" in
  check "second home-new still keeps the composer"
    (Session.id (Tui_app.tui state).Tui.session = Session.id session
    && state.Tui_app.input.Tui_input.text = busy_input.Tui_input.text
    && state.Tui_app.input.Tui_input.mode = Tui_input.Shell)

(* --- session.new from a session: fresh home draft, outgoing
       draft stashed, inherit keeps the session location --- *)

let () =
  let session =
    Session.create_new ~title:"Par598"
      ~location:{ Session.directory = "/usr"; workspaceID = None }
      ()
  in
  Session.add_user session "first question";
  let tui =
    Tui.create ~agent:"build" ~model:"m0" ~provider:"p0"
      ~directory:"/usr" ~color_enabled:false session
  in
  let state = Tui_app.create ~width:120 ~height:36 ~screens tui in
  let state = { state with Tui_app.input = busy_input } in
  let state, _ = Tui_app.dispatch_command state "session.new" in
  let fresh = (Tui_app.tui state).Tui.session in
  check "session-new mints a fresh home session"
    (Session.id fresh <> Session.id session
    && Session.history fresh = []);
  check "session-new composer starts empty, draft stashed"
    (state.Tui_app.input.Tui_input.text = ""
    && match List.assoc_opt (Session.id session) state.Tui_app.tab_drafts with
       | Some draft ->
           draft.Tui_input.text = busy_input.Tui_input.text
           && draft.Tui_input.mode = Tui_input.Normal
       | None -> false);
  check "session-new inherit keeps the session location"
    (fresh.Session.location.directory = "/usr"
    && (Tui_app.tui state).Tui.directory = "/usr")
