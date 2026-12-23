(* par589: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   routes/session/{sidebar,form}.tsx, feature-plugins/sidebar/*,
   feature-plugins/system/diff-viewer-file-tree-utils.ts,
   util/{diff,form}.ts, mini/{prompt,session,variant,verbosity,
   scrollback}.shared.ts + prompt.editor.ts + turn-summary.ts +
   session-data.ts, mini/footer.view.tsx queued undo,
   mini/footer.prompt.tsx restore).

   Gap fixed: mini queued-prompt undo (ctrl+u in the pending
   panel) appended the queued text after the draft but kept the
   queued mentions at their old ranges and dropped the queued
   file attachments entirely.  promptAppend shifts the following
   prompt's part ranges by the draft-plus-blank-line offset and
   keeps every part; restore also clears the mode, so an empty
   shell draft (the only shell shape the undo guard lets
   through) comes back as a normal prompt. *)

open Ocaml_opencode_lib
module L = Mini_live

let check name cond = if not cond then failwith ("par589: " ^ name)

let mention ~start ~stop text : Tui_input.mention =
  { kind = Tui_input.File; name = "a.ts"; start; stop; text; path = None }

let chip ~start ~stop label : Tui_input.file_chip =
  {
    uri = "data:image/png;base64,xx";
    name = None;
    description = None;
    path = None;
    server = None;
    label;
    start;
    stop;
  }

let queued : Mini_service.queued_prompt =
  {
    message_id = "msg_par589";
    text = "@a.ts [Image 1]";
    delivery = Mini_service.Queue;
    admitted_at = 0L;
    files = [ chip ~start:6 ~stop:15 "[Image 1]" ];
    mentions = [ mention ~start:0 ~stop:5 "@a.ts" ];
  }

let undo ~input ~mode ~mentions ~attachments =
  let session = Session.create "ses_par589" in
  let state = L.create session in
  let state =
    {
      state with
      L.mini =
        { state.L.mini with Mini.input; mode; attachments };
      mentions;
      pending = [ queued ];
    }
  in
  let state = L.open_panel state L.Panel_queued in
  L.step_key state Mini.Ctrl_u

(* --- non-empty draft: queued parts shift by draft + blank line --- *)

let () =
  (* draft is two codepoints, so the offset is 2 + 2 *)
  let draft_mention = mention ~start:0 ~stop:2 "ab" in
  let draft_chip = chip ~start:3 ~stop:12 "[Image 9]" in
  let state, action =
    undo ~input:"\230\151\165\230\156\172" ~mode:Mini.Normal
      ~mentions:[ draft_mention ] ~attachments:[ draft_chip ]
  in
  check "action queued" (action = L.Queued Mini_service.Queue);
  check "input appended"
    (state.L.mini.Mini.input
     = "\230\151\165\230\156\172\n\n@a.ts [Image 1]");
  check "pending drained" (state.L.pending = []);
  check "panel closed" (state.L.panel = None);
  check "cursor at end"
    (state.L.mini.Mini.cursor
     = List.length (Mini.codepoints state.L.mini.Mini.input));
  (match state.L.mentions with
   | [ draft; restored ] ->
       check "draft mention unshifted" (draft = draft_mention);
       check "queued mention shifted"
         (restored.start = 4 && restored.stop = 9 && restored.text = "@a.ts")
   | _ -> check "mention count" false);
  match state.L.mini.Mini.attachments with
  | [ draft; restored ] ->
      check "draft chip unshifted" (draft = draft_chip);
      check "queued chip restored and shifted"
        (restored.start = 10 && restored.stop = 19
         && restored.label = "[Image 1]")
  | _ -> check "attachment count" false

(* --- empty draft: no separator, no shift, parts still restored --- *)

let () =
  let state, _ =
    undo ~input:"" ~mode:Mini.Normal ~mentions:[] ~attachments:[]
  in
  check "empty input is queued text"
    (state.L.mini.Mini.input = "@a.ts [Image 1]");
  (match state.L.mentions with
   | [ restored ] ->
       check "empty mention unshifted" (restored.start = 0 && restored.stop = 5)
   | _ -> check "empty mention count" false);
  match state.L.mini.Mini.attachments with
  | [ restored ] ->
      check "empty chip unshifted" (restored.start = 6 && restored.stop = 15)
  | _ -> check "empty attachment count" false

(* --- empty shell draft restores as normal (promptAppend drops mode) --- *)

let () =
  let state, _ = undo ~input:"" ~mode:Mini.Shell ~mentions:[] ~attachments:[] in
  check "shell cleared" (state.L.mini.Mini.mode = Mini.Normal);
  check "shell input restored"
    (state.L.mini.Mini.input = "@a.ts [Image 1]")

(* --- non-empty shell draft still blocked, nothing restored --- *)

let () =
  let state, action =
    undo ~input:"ls" ~mode:Mini.Shell ~mentions:[] ~attachments:[]
  in
  check "shell blocked status"
    (action = L.Status Mini_service.undo_queued_shell_status);
  check "shell draft kept" (state.L.mini.Mini.input = "ls");
  check "shell mode kept" (state.L.mini.Mini.mode = Mini.Shell);
  check "shell pending kept" (List.length state.L.pending = 1)
