(* par594: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   feature-plugins/home/footer.tsx, component/prompt/{index,
   autocomplete,metadata,move,draft-stash,local-attachment},
   prompt/{attachment,codec,content,directory-completion,
   directory-recents,display,frecency,history,mention,parse,
   part,reference-completion,restore,stash,traits}, app.tsx
   session route).

   Gap fixed: navigating onto the session already shown cleared
   the composer.  app.tsx renders the session route inside a
   keyed Show on sessionID, so a same-session navigation (tab
   click on the current tab, picking the current session in the
   list, a /cd that lands back on the same session) does not
   remount the Prompt: no onCleanup saveDraft, no onMount
   takeDraft, and the mounted composer keeps its text, mode,
   cursor/selection, chips, undo stack and history position.
   switch_session instead stashed the draft under the session
   and handed back a fresh composer, so the typed-but-unsent
   text vanished from view (only a later switch away and back
   restored it, in normal mode with the textarea state reset).
   Cross-session stash/restore is pinned unchanged below. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par594: " ^ name)

let make_state () =
  let session = Session.create_new ~title:"Par594" () in
  Session.add_user session "first question";
  let tui =
    Tui.create ~agent:"build" ~model:"m0" ~provider:"p0"
      ~directory:"/tmp/proj" ~color_enabled:false session
  in
  (session, Tui_app.create ~width:120 ~height:36 tui)

let entry text : Tui_input.history_entry =
  { text; mode = Tui_input.Normal; pasted = []; mentions = []; files = []; raw = None }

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

let mention : Tui_input.mention =
  {
    kind = Tui_input.Agent;
    name = "plan";
    start = 10;
    stop = 15;
    text = "@plan";
    path = None;
  }

(* A composer mid-edit: shell mode, selection anchor, chips, an
   undo snapshot, a history position with its saved draft, and a
   dismissed autocomplete value. *)
let busy_input =
  {
    (Tui_input.of_text "[Image 1] @plan ls -la") with
    Tui_input.cursor = 17;
    anchor = Some 15;
    mode = Tui_input.Shell;
    files = [ chip ];
    mentions = [ mention ];
    pasted =
      [ { Tui_input.text = "big paste"; label = "[Pasted ~3 lines]";
          start = 0; stop = 9 } ];
    history = [ entry "older prompt" ];
    history_index = -1;
    draft = Some (entry "draft in progress");
    undo =
      [ { Tui_input.snap_text = "before"; snap_cursor = 6;
          snap_pasted = []; snap_mentions = []; snap_files = [] } ];
    dismissed = Some "/cd";
    goal_col = Some 4;
    restored = [ ("restored segment", 10) ];
  }

(* --- same session: the mounted composer survives verbatim --- *)

let () =
  let session, state = make_state () in
  let other_draft = Tui_input.of_text "other tab draft" in
  let state =
    Tui_app.sync_input
      {
        state with
        Tui_app.input = busy_input;
        tab_drafts = [ ("ses_other", other_draft) ];
      }
  in
  let state = Tui_app.switch_session state session in
  check "same-session text kept"
    (state.Tui_app.input.Tui_input.text = busy_input.Tui_input.text);
  check "same-session cursor and anchor kept"
    (state.Tui_app.input.Tui_input.cursor = 17
    && state.Tui_app.input.Tui_input.anchor = Some 15);
  check "same-session shell mode kept"
    (state.Tui_app.input.Tui_input.mode = Tui_input.Shell);
  check "same-session chips kept"
    (state.Tui_app.input.Tui_input.files = [ chip ]
    && state.Tui_app.input.Tui_input.mentions = [ mention ]
    && List.length state.Tui_app.input.Tui_input.pasted = 1);
  check "same-session undo/history position kept"
    (List.length state.Tui_app.input.Tui_input.undo = 1
    && state.Tui_app.input.Tui_input.history_index = -1
    && state.Tui_app.input.Tui_input.draft = Some (entry "draft in progress"));
  check "same-session dismissed/goal/restored kept"
    (state.Tui_app.input.Tui_input.dismissed = Some "/cd"
    && state.Tui_app.input.Tui_input.goal_col = Some 4
    && state.Tui_app.input.Tui_input.restored
       = [ ("restored segment", 10) ]);
  check "same-session tab drafts untouched"
    (state.Tui_app.tab_drafts = [ ("ses_other", other_draft) ]);
  check "same-session tui input mirrors composer"
    ((Tui_app.tui state).Tui.input = busy_input.Tui_input.text)

(* --- same session with an empty composer: no unmount, so an
       older stash entry for this session is not dropped either
       (onCleanup's empty-composer drop only runs on unmount) --- *)

let () =
  let session, state = make_state () in
  let stashed = Tui_input.of_text "stashed earlier" in
  let state =
    {
      state with
      Tui_app.tab_drafts = [ (Session.id session, stashed) ];
    }
  in
  let state = Tui_app.switch_session state session in
  check "empty same-session composer stays empty"
    (state.Tui_app.input.Tui_input.text = "");
  check "empty same-session keeps older stash entry"
    (state.Tui_app.tab_drafts = [ (Session.id session, stashed) ])

(* --- cross-session: stash on leave (normal mode, textarea state
       reset), takeDraft restore on return, then same-session
       navigation keeps the restored composer --- *)

let () =
  let session, state = make_state () in
  let other = Session.create_new ~title:"Par594 other" () in
  Session.add_user other "other question";
  let state = { state with Tui_app.input = busy_input } in
  let state = Tui_app.switch_session state other in
  check "leaving stashes the draft, target composer fresh"
    (state.Tui_app.input.Tui_input.text = ""
    && match List.assoc_opt (Session.id session) state.Tui_app.tab_drafts with
       | Some draft ->
           draft.Tui_input.text = busy_input.Tui_input.text
           && draft.Tui_input.mode = Tui_input.Normal
           && draft.Tui_input.anchor = None
           && draft.Tui_input.undo = []
           && draft.Tui_input.history_index = 0
       | None -> false);
  let state = Tui_app.switch_session state session in
  check "returning restores the stashed draft"
    (state.Tui_app.input.Tui_input.text = busy_input.Tui_input.text
    && state.Tui_app.input.Tui_input.cursor = 17
    && state.Tui_app.input.Tui_input.mode = Tui_input.Normal);
  check "restore consumes the stash entry"
    (List.assoc_opt (Session.id session) state.Tui_app.tab_drafts = None);
  let state = Tui_app.switch_session state session in
  check "same-session after restore keeps the composer"
    (state.Tui_app.input.Tui_input.text = busy_input.Tui_input.text
    && state.Tui_app.input.Tui_input.cursor = 17)
