(* par694: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run:
   component/prompt/draft-stash.ts appendToSessionPrompt,
   prompt/history.tsx appendPrompt/removePrompt,
   prompt/restore.ts + codec.ts, routes/session/
   {dialog-fork,dialog-message}.tsx, routes/home.tsx).

   Gap fixed: an empty-text restored prompt was dropped whole.
   appendPrompt merges files/agents/skills/pasted whatever the
   following text is (leaving the blank separator behind a
   draft), dialog-message appends any restored user prompt,
   and dialog-fork's route prompt sets the fork composer
   whenever its text is defined, empty included.  The replica
   gated fork_settled, revert_settled and the off-tab
   appendToSessionPrompt on entry.text <> "", so reverting or
   forking at a file-only prompt (empty text, mentionless
   files) lost the attachments, kept the separator out, and
   left a restored tab draft in the fork composer.  Only the
   no-prompt arms (full-session fork, non-user revert) stay
   untouched.  The editor-context subsystem, the ses_ mention
   click, the composer draft media strip and mini
   submitting/inspector remain the known gaps recorded
   earlier, not new findings. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par694: " ^ name)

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

let empty_entry : Tui_input.history_entry =
  {
    text = "";
    mode = Tui_input.Normal;
    pasted = [];
    mentions = [];
    files = [ file_chip ];
  }

let make_state session =
  let tui =
    Tui.create ~agent:"build" ~model:"m0" ~provider:"p0"
      ~directory:"/tmp/proj" ~color_enabled:false session
  in
  Tui_app.create ~width:80 ~height:24 tui

let with_draft state text mode =
  {
    state with
    Tui_app.input =
      {
        state.Tui_app.input with
        Tui_input.text;
        cursor = String.length text;
        mode;
      };
  }

let () =
  (* --- prompt/history.tsx appendPrompt/removePrompt: the
     empty following text still merges parts and leaves the
     separator; redo's removePrompt is a no-op on it --- *)
  let draft =
    {
      (Tui_input.of_text "hi") with
      Tui_input.mode = Tui_input.Shell;
    }
  in
  let appended = Tui_input.append_entry draft empty_entry in
  check "append empty leaves separator" (appended.text = "hi\n\n");
  check "append empty merges files"
    (List.length appended.files = 1
    && (List.hd appended.files).uri = file_chip.uri);
  check "append empty normal mode, cursor end"
    (appended.mode = Tui_input.Normal && appended.cursor = 4);
  let cleared = Tui_input.clear_restored appended in
  check "redo leaves empty append alone"
    (cleared.text = "hi\n\n" && List.length cleared.files = 1);
  let appended = Tui_input.append_entry (Tui_input.of_text "") empty_entry in
  check "append empty into empty"
    (appended.text = "" && List.length appended.files = 1
    && appended.cursor = 0);
  check "append_prompt empty arms"
    (Tui_feature.append_prompt "hi" "" = "hi\n\n"
    && Tui_feature.append_prompt "" "" = ""
    && Tui_feature.append_prompt "" "x" = "x")

let () =
  (* --- dialog-message revert settle: entry and text-only
     arms both append an empty restored prompt; the
     no-prompt arm leaves draft and mode alone --- *)
  let session = Session.create_new ~title:"par694" () in
  let state = with_draft (make_state session) "hi" Tui_input.Shell in
  let state =
    Tui_app.revert_settled state ~restored_entry:empty_entry
      ~restored_prompt:(Some "")
  in
  check "revert empty entry separator"
    (state.Tui_app.input.Tui_input.text = "hi\n\n");
  check "revert empty entry files"
    (List.length state.Tui_app.input.Tui_input.files = 1);
  check "revert empty entry normal mode"
    (state.Tui_app.input.Tui_input.mode = Tui_input.Normal);
  let state = with_draft (make_state session) "hi" Tui_input.Shell in
  let state = Tui_app.revert_settled state ~restored_prompt:(Some "") in
  check "revert empty text separator"
    (state.Tui_app.input.Tui_input.text = "hi\n\n"
    && state.Tui_app.input.Tui_input.mode = Tui_input.Normal
    && state.Tui_app.input.Tui_input.cursor = 4);
  let state = with_draft (make_state session) "hi" Tui_input.Shell in
  let state = Tui_app.revert_settled state ~restored_prompt:None in
  check "revert no prompt untouched"
    (state.Tui_app.input.Tui_input.text = "hi"
    && state.Tui_app.input.Tui_input.mode = Tui_input.Shell)

let () =
  (* --- dialog-fork: an empty-text prompt sets the fork
     composer (replacing a restored tab draft); a
     full-session fork carries no prompt and keeps it --- *)
  let session = Session.create_new ~title:"par694" () in
  let forked = Session.create_new ~title:"par694 fork" () in
  let state =
    {
      (make_state session) with
      Tui_app.tab_drafts =
        [ (Session.id forked, Tui_input.of_text "stashed draft") ];
    }
  in
  let state =
    Tui_app.fork_settled state forked ~restored_entry:empty_entry
      ~restored_prompt:(Some "")
  in
  check "fork empty entry replaces draft"
    (state.Tui_app.input.Tui_input.text = ""
    && List.length state.Tui_app.input.Tui_input.files = 1);
  let state =
    {
      (make_state session) with
      Tui_app.tab_drafts =
        [ (Session.id forked, Tui_input.of_text "stashed draft") ];
    }
  in
  let state = Tui_app.fork_settled state forked ~restored_prompt:(Some "") in
  check "fork empty text replaces draft"
    (state.Tui_app.input.Tui_input.text = "");
  let state =
    {
      (make_state session) with
      Tui_app.tab_drafts =
        [ (Session.id forked, Tui_input.of_text "stashed draft") ];
    }
  in
  let state = Tui_app.fork_settled state forked ~restored_prompt:None in
  check "fork full session keeps draft"
    (state.Tui_app.input.Tui_input.text = "stashed draft")

let () =
  (* --- draft-stash.ts appendToSessionPrompt off-tab: the
     empty restored prompt appends to the stashed draft, and
     saveDraft keeps it even with no draft text at all --- *)
  let session = Session.create_new ~title:"par694" () in
  ignore
    (Session.add_message session
       (Message.user ~id:"msg_par694_empty"
          ~files:
            [
              Message.Object
                [
                  ("uri", Message.String "data:image/png;base64,eA==");
                  ("name", Message.String "x.png");
                ];
            ]
          ""));
  let other = Session.create_new ~title:"par694 other" () in
  let state =
    {
      (make_state other) with
      Tui_app.interrupt_revert =
        Some (Session.id session, "msg_par694_empty", false);
      tab_drafts = [ (Session.id session, Tui_input.of_text "typed") ];
    }
  in
  let state = Tui_app.apply_interrupt_revert state session in
  check "off-tab empty append separator and files"
    (match List.assoc_opt (Session.id session) state.Tui_app.tab_drafts with
     | Some draft ->
         draft.Tui_input.text = "typed\n\n"
         && List.length draft.Tui_input.files = 1
     | None -> false);
  let session = Session.create_new ~title:"par694" () in
  ignore
    (Session.add_message session
       (Message.user ~id:"msg_par694_empty2"
          ~files:
            [
              Message.Object
                [
                  ("uri", Message.String "data:image/png;base64,eA==");
                  ("name", Message.String "x.png");
                ];
            ]
          ""));
  let state =
    {
      (make_state other) with
      Tui_app.interrupt_revert =
        Some (Session.id session, "msg_par694_empty2", false);
    }
  in
  let state = Tui_app.apply_interrupt_revert state session in
  check "off-tab empty append saved without draft"
    (match List.assoc_opt (Session.id session) state.Tui_app.tab_drafts with
     | Some draft ->
         draft.Tui_input.text = "" && List.length draft.Tui_input.files = 1
     | None -> false);
  check "off-tab empty append leaves composer alone"
    (state.Tui_app.input.Tui_input.text = "")

let () = print_endline "test_par694 ok"
