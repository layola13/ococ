(* par630: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   feature-plugins/{home/footer,prompt/{footer,goal,btw}}.tsx,
   component/prompt/{index,autocomplete,metadata,move,
   draft-stash,local-attachment}.tsx/ts, component/dialog-stash.tsx,
   component/dialog-skill.tsx, prompt/{attachment,codec,content,
   directory-completion,directory-recents,display,frecency,
   history,mention,parse,part,reference-completion,restore,
   stash,traits}.ts/tsx, routes/session/composer/{index,tabs,
   subagents-tab,shell-tab,jobs-tab,terminals-tab,context}.tsx/ts,
   cli-rs parity scenarios OT/extmark-{chips,step,mouse}.pty.ts).

   Gap fixed: chips are virtual extmarks (component/prompt/
   index.tsx restoreExtmarksFromPrompt marks every part whose
   mention text is non-empty; pasteAttachment/pasteText and
   autocomplete insertPart create the same marks), and the
   textarea steps over a virtual extmark as one unit -- Left
   from a label's end lands on its start, Right from its start
   on its end, and Backspace at its end / Delete at its start
   remove the whole label, joined labels one at a time
   (extmark-chips). The replica stepped grapheme by grapheme
   into the label, and Backspace/Delete shaved one character
   off it, dropping the part but leaving the fragment text.
   Tui_input.step now consults the chip ranges for the
   single-step keys (Left/Right and their select forms,
   Backspace, Delete, ctrl+d); word movement/deletion stays
   non-atomic, as ctrl+w leaving a label fragment shows
   (prompt-paste.test.tsx), and a mentionless or empty-text
   part, which has no mark, steps as plain text. The
   editor-context subsystem and the composer draft media strip
   remain the known gaps recorded earlier, not new findings. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par630: " ^ name)

let step state key = fst (Tui_input.step state key)

let chip ?(label = "[Image 1]") ~start () : Tui_input.file_chip =
  {
    uri = "data:image/png;base64,x";
    name = Some "a.png";
    description = None;
    path = None;
    server = None;
    label;
    start;
    stop = start + String.length label;
  }

let () =
  (* "a [Image 1] b": label at 2..11 *)
  let base =
    {
      (Tui_input.of_text "a [Image 1] b") with
      Tui_input.files = [ chip ~start:2 () ];
      cursor = 13;
    }
  in
  let at cursor = { base with Tui_input.cursor } in
  check "left over plain text" ((step (at 13) Tui_input.Left).cursor = 12);
  check "left from label end skips label"
    ((step (at 11) Tui_input.Left).cursor = 2);
  check "left from label start steps plain"
    ((step (at 2) Tui_input.Left).cursor = 1);
  check "right from label start skips label"
    ((step (at 2) Tui_input.Right).cursor = 11);
  check "right from label end steps plain"
    ((step (at 11) Tui_input.Right).cursor = 12);
  check "select-left extends over label"
    (let state = step (at 11) Tui_input.Select_left in
     state.cursor = 2 && state.anchor = Some 11);
  check "select-right extends over label"
    (let state = step (at 2) Tui_input.Select_right in
     state.cursor = 11 && state.anchor = Some 2);
  (* backspace at the label end removes the whole label and part *)
  let state = step (at 11) Tui_input.Backspace in
  check "backspace removes whole label" (state.text = "a  b");
  check "backspace drops the part" (state.files = []);
  check "backspace cursor at label start" (state.cursor = 2);
  (* undo restores label and part together *)
  let state = step state Tui_input.Undo in
  check "undo restores label" (state.text = "a [Image 1] b");
  check "undo restores part" (List.length state.files = 1);
  (* delete / ctrl+d at the label start remove the whole label *)
  let state = step (at 2) Tui_input.Delete in
  check "delete removes whole label" (state.text = "a  b" && state.files = []);
  let state = step (at 2) Tui_input.Ctrl_d in
  check "ctrl+d removes whole label" (state.text = "a  b" && state.files = []);
  (* backspace after the trailing space is a plain step *)
  let state = step (at 12) Tui_input.Backspace in
  check "backspace over space keeps label"
    (state.text = "a [Image 1]b" && List.length state.files = 1);

  (* joined labels step and delete one at a time (extmark-chips) *)
  let joined =
    {
      (Tui_input.of_text "a [Image 1][Image 1] ") with
      Tui_input.files = [ chip ~start:2 (); chip ~start:11 () ];
      cursor = 20;
    }
  in
  let at cursor = { joined with Tui_input.cursor } in
  check "left from joint skips first label"
    ((step (at 11) Tui_input.Left).cursor = 2);
  check "right from joint skips second label"
    ((step (at 11) Tui_input.Right).cursor = 20);
  let state = step (at 11) Tui_input.Delete in
  check "delete at joint removes second label"
    (state.text = "a [Image 1] " && List.length state.files = 1);
  let state = step (at 11) Tui_input.Backspace in
  check "backspace at joint removes first label"
    (state.text = "a [Image 1] " && List.length state.files = 1);
  check "surviving label shifts"
    (match state.files with
     | [ f ] -> f.start = 2 && f.stop = 11
     | _ -> false);

  (* pasted and mention chips are marks too *)
  let pasted_state =
    {
      (Tui_input.of_text "x[Pasted ~4 lines] ") with
      Tui_input.pasted =
        [
          {
            Tui_input.text = "one\ntwo\nthree\nfour";
            label = "[Pasted ~4 lines]";
            start = 1;
            stop = 18;
          };
        ];
      cursor = 19;
    }
  in
  check "left skips pasted label"
    ((step { pasted_state with cursor = 18 } Tui_input.Left).cursor = 1);
  let state = step { pasted_state with cursor = 18 } Tui_input.Backspace in
  check "backspace removes pasted label"
    (state.text = "x " && state.pasted = []);
  let mention_state =
    {
      (Tui_input.of_text "see @explore ") with
      Tui_input.mentions =
        [
          {
            Tui_input.kind = Tui_input.Agent;
            name = "explore";
            start = 4;
            stop = 12;
            text = "@explore";
            path = None;
          };
        ];
      cursor = 12;
    }
  in
  check "left skips agent mention"
    ((step mention_state Tui_input.Left).cursor = 4);
  check "right skips agent mention"
    ((step { mention_state with cursor = 4 } Tui_input.Right).cursor = 12);

  (* a mentionless attachment has no mark: plain grapheme steps *)
  let mentionless =
    {
      (Tui_input.of_text "ab") with
      Tui_input.files = [ { (chip ~start:0 ()) with label = ""; stop = 0 } ];
      cursor = 2;
    }
  in
  check "mentionless steps plain"
    ((step mentionless Tui_input.Left).cursor = 1);
  (* word deletion is not atomic: ctrl+w eats into the label
     instead of removing it whole (the exact fragment boundary
     is the editor's word semantics, not the mark's) *)
  let state = step pasted_state Tui_input.Backspace in
  let state = step state Tui_input.Delete_word_backward in
  check "word delete fragments label"
    (String.length state.text > 2 && state.text <> "x[Pasted ~4 lines]")
