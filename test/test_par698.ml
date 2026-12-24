(* par698: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run:
   component/prompt/{index.tsx,draft-stash.ts},
   routes/home.tsx; recent test_par686/690/694.ml checked first).

   Gap fixed: visiting a tab whose stashed draft has empty text
   kept the entry. Prompt onMount runs takeDraft(sessionID)
   unconditionally and only applies the saved prompt when its
   text is non-empty, so an empty-text entry -- an off-tab
   appendToSessionPrompt of a file-only prompt, or a redo
   clearRestoredSessionPrompt that left only chips -- is
   discarded by the visit. The replica's switch_session only
   consumed a draft it restored, so the stale chips survived
   the visit and a later off-tab append merged onto them,
   resurrecting attachments the original had dropped. A
   same-session navigation remounts nothing and consumes
   nothing. The editor-context subsystem, the ses_ mention
   click, the composer draft media strip and mini
   submitting/inspector remain the known gaps recorded
   earlier, not new findings. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par698: " ^ name)

let file_chip : Tui_input.file_chip =
  {
    uri = "data:image/png;base64,eA==";
    name = Some "x.png";
    description = None;
    path = None;
    server = None;
    label = "";
    start = 0;
    stop = 0;
  }

let empty_draft =
  { (Tui_input.of_text "") with Tui_input.files = [ file_chip ] }

let make_state session =
  let tui =
    Tui.create ~agent:"build" ~model:"m0" ~provider:"p0"
      ~directory:"/tmp/proj" ~color_enabled:false session
  in
  Tui_app.create ~width:80 ~height:24 tui

let () =
  (* --- onMount takeDraft: an empty-text entry is consumed
     even though nothing is restored from it --- *)
  let target = Session.create_new ~title:"par698 target" () in
  let other = Session.create_new ~title:"par698 other" () in
  let state =
    {
      (make_state other) with
      Tui_app.tab_drafts = [ (Session.id target, empty_draft) ];
    }
  in
  let state = Tui_app.switch_session state target in
  check "empty draft not restored"
    (state.Tui_app.input.Tui_input.text = ""
    && state.Tui_app.input.Tui_input.files = []);
  check "empty draft consumed by visit"
    (List.assoc_opt (Session.id target) state.Tui_app.tab_drafts = None);
  (* leaving again and appending off-tab starts from no draft:
     the stale chip does not come back beside the new one *)
  ignore
    (Session.add_message target
       (Message.user ~id:"msg_par698_empty"
          ~files:
            [
              Message.Object
                [
                  ("uri", Message.String "data:image/png;base64,eQ==");
                  ("name", Message.String "y.png");
                ];
            ]
          ""));
  let state = Tui_app.switch_session state other in
  let state =
    {
      state with
      Tui_app.interrupt_revert =
        Some (Session.id target, "msg_par698_empty", false);
    }
  in
  let state = Tui_app.apply_interrupt_revert state target in
  check "off-tab append after visit has only the new chip"
    (match List.assoc_opt (Session.id target) state.Tui_app.tab_drafts with
     | Some draft ->
         draft.Tui_input.text = ""
         && List.length draft.Tui_input.files = 1
         && (List.hd draft.Tui_input.files).name = Some "y.png"
     | None -> false)

let () =
  (* --- a non-empty draft still restores and is consumed;
     a same-session switch remounts nothing and keeps both
     the live composer and any entry --- *)
  let target = Session.create_new ~title:"par698 target" () in
  let other = Session.create_new ~title:"par698 other" () in
  let state =
    {
      (make_state other) with
      Tui_app.tab_drafts =
        [ (Session.id target, Tui_input.of_text "typed draft") ];
    }
  in
  let state = Tui_app.switch_session state target in
  check "non-empty draft restored and consumed"
    (state.Tui_app.input.Tui_input.text = "typed draft"
    && List.assoc_opt (Session.id target) state.Tui_app.tab_drafts = None);
  let state =
    {
      state with
      Tui_app.tab_drafts = [ (Session.id target, empty_draft) ];
    }
  in
  let state = Tui_app.switch_session state target in
  check "same-session switch keeps composer and entry"
    (state.Tui_app.input.Tui_input.text = "typed draft"
    && List.assoc_opt (Session.id target) state.Tui_app.tab_drafts <> None)

let () =
  (* --- dialog-fork full-session: navigating to the fork
     mounts its composer, so its empty-text entry is
     consumed there too --- *)
  let session = Session.create_new ~title:"par698" () in
  let forked = Session.create_new ~title:"par698 fork" () in
  let state =
    {
      (make_state session) with
      Tui_app.tab_drafts = [ (Session.id forked, empty_draft) ];
    }
  in
  let state = Tui_app.fork_settled state forked ~restored_prompt:None in
  check "fork visit consumes empty draft"
    (state.Tui_app.input.Tui_input.text = ""
    && state.Tui_app.input.Tui_input.files = []
    && List.assoc_opt (Session.id forked) state.Tui_app.tab_drafts = None)

let () = print_endline "test_par698 ok"
