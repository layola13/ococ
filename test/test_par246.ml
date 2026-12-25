open Ocaml_opencode_lib

(* par246: composer/editor input ops vs upstream v2.6.6
   (config/keybind.ts input.* defaults, context/keymap.tsx
   TextareaBindings order, component/prompt/index.tsx history /
   paste / clear / shell layers, prompt/history.tsx). No kill/yank
   exists upstream: ctrl+k/ctrl+u/ctrl+w are plain deletes. *)

let failures = ref 0

let check name cond =
  if not cond then begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let step s k = fst (Tui_input.step s k)
let at text cursor = { (Tui_input.of_text text) with Tui_input.cursor }

let () =
  (* undo/redo: per-edit snapshots, redo cleared by a new edit *)
  let s = Tui_input.create () in
  let s = step s (Tui_input.Char "a") in
  let s = step s (Tui_input.Char "b") in
  let s = step s Tui_input.Undo in
  check "undo one edit" (s.text = "a" && s.cursor = 1);
  let s = step s Tui_input.Undo in
  check "undo to empty" (s.text = "");
  let s = step s Tui_input.Undo in
  check "undo exhausted is no-op" (s.text = "");
  let s = step s Tui_input.Redo in
  check "redo" (s.text = "a");
  let s = step s (Tui_input.Char "z") in
  let s = step s Tui_input.Redo in
  check "new edit clears redo" (s.text = "az");
  (* empty paste/insert must not push an undo snapshot or clear redo *)
  let s = step (step (Tui_input.create ()) (Tui_input.Char "a")) (Tui_input.Char "b") in
  let s = step s Tui_input.Undo in
  let s = step s (Tui_input.Paste "") in
  let s = step s Tui_input.Redo in
  check "empty paste keeps redo" (s.text = "ab");
  (* resetComposer (submit/clear) is input.clear(): undo cannot
     resurrect the submitted prompt *)
  let s = step (Tui_input.of_text "hello prompt") Tui_input.Enter in
  check "submit clears" (s.text = "");
  let s = step s Tui_input.Undo in
  check "undo after submit stays empty" (s.text = "");
  let s = Tui_input.clear_prompt (Tui_input.of_text "short") in
  let s = step s Tui_input.Undo in
  check "undo after clear stays empty" (s.text = "");
  (* history recall and editor result are input.setText: undo reset *)
  let entry : Tui_input.history_entry =
    { text = "old"; mode = Normal; pasted = []; mentions = []; files = []; raw = None }
  in
  let s = Tui_input.create ~history:[ entry ] () in
  let s = step s (Tui_input.Char "x") in
  let s = step s Tui_input.Buffer_home in
  let s = step s Tui_input.Up in
  check "history recall" (s.text = "old" && s.cursor = 0);
  let s = step s Tui_input.Undo in
  check "undo after history recall is no-op" (s.text = "old");
  let s = step (Tui_input.of_text "draft") (Tui_input.Char "x") in
  let s = Tui_input.apply_editor_result s (Some "edited") in
  let s = step s Tui_input.Undo in
  check "undo after editor result is no-op" (s.text = "edited");
  (* word move/delete: spaces then word/punct run *)
  let s = step (at "foo  bar.baz" 0) Tui_input.Word_forward in
  check "word forward" (s.cursor = 3);
  let s = step s Tui_input.Word_forward in
  check "word forward skips spaces" (s.cursor = 8);
  let s = step s Tui_input.Word_forward in
  check "word forward punct run" (s.cursor = 9);
  let s = step (at "foo  bar" 8) Tui_input.Word_backward in
  check "word backward" (s.cursor = 5);
  let s = step (at "foo  " 5) Tui_input.Delete_word_backward in
  check "delete word backward eats spaces+word" (s.text = "" && s.cursor = 0);
  let s = step (at "foo  bar" 3) Tui_input.Delete_word_forward in
  check "delete word forward eats spaces+word" (s.text = "foo");
  let s = step (at "foo" 0) Tui_input.Delete_word_backward in
  check "delete word backward at start no-op" (s.text = "foo" && s.undo = []);
  (* line home/end, kill to line start/end (no yank upstream) *)
  let s = step (at "one\ntwo three\nfour" 8) Tui_input.Line_home in
  check "line home" (s.cursor = 4);
  let s = step s Tui_input.Line_end in
  check "line end" (s.cursor = 13);
  let s = step (at "one\ntwo" 3) Tui_input.Delete_to_line_end in
  check "ctrl+k at eol does not join lines" (s.text = "one\ntwo" && s.undo = []);
  let s = step (at "one\ntwo" 4) Tui_input.Delete_to_line_start in
  check "ctrl+u at bol does not join lines" (s.text = "one\ntwo" && s.undo = []);
  let s = step (at "one\ntwo" 5) Tui_input.Delete_line in
  check "delete last line eats preceding newline" (s.text = "one");
  let s = step (at "one\ntwo" 1) Tui_input.Delete_line in
  check "delete first line eats trailing newline" (s.text = "two" && s.cursor = 0);
  (* selection: delete ops delete the selection only *)
  let sel text anchor cursor =
    { (at text cursor) with Tui_input.anchor = Some anchor }
  in
  let s = step (sel "hello world" 0 5) Tui_input.Delete_word_forward in
  check "delete word forward with selection" (s.text = " world" && s.cursor = 0);
  let s = step (sel "hello world" 11 6) Tui_input.Delete_word_backward in
  check "delete word backward with selection" (s.text = "hello " && s.cursor = 6);
  let s = step (sel "one\ntwo" 0 3) Tui_input.Delete_line in
  check "delete line with selection" (s.text = "\ntwo");
  let s = step (sel "hello" 1 4) Tui_input.Delete_to_line_end in
  check "ctrl+k with selection" (s.text = "ho");
  let s = step (sel "hello" 1 4) Tui_input.Delete_to_line_start in
  check "ctrl+u with selection" (s.text = "ho");
  (* selection collapse / extend *)
  let s = step (sel "abcdef" 2 5) Tui_input.Left in
  check "left collapses to selection start" (s.cursor = 2 && s.anchor = None);
  let s = step (sel "abcdef" 5 2) Tui_input.Right in
  check "right collapses to selection end" (s.cursor = 5 && s.anchor = None);
  let s = step (at "foo bar" 0) Tui_input.Select_word_forward in
  check "select word forward" (Tui_input.selected_text s = "foo");
  let s = step s Tui_input.Select_word_forward in
  check "select word forward extends" (Tui_input.selected_text s = "foo bar");
  let s = step (at "one\ntwo" 5) Tui_input.Select_line_home in
  check "select line home" (Tui_input.selected_text s = "t");
  let s = step (at "abcdef" 6) Tui_input.Select_all in
  let s = step s Tui_input.Backspace in
  check "backspace deletes selection" (s.text = "");
  (* paste fold/expand: expand is a single undo step *)
  let big = "l1\nl2\nl3" in
  let s = step (Tui_input.create ()) (Tui_input.Paste big) in
  check "paste folds at 3 lines" (s.text = "[Pasted ~3 lines] ");
  let s = step s (Tui_input.Paste big) in
  check "re-paste expands chip" (s.text = big ^ " " && s.pasted = []);
  let s = step s Tui_input.Undo in
  check "one undo restores folded chip"
    (s.text = "[Pasted ~3 lines] " && List.length s.pasted = 1);
  let s = step (Tui_input.create ()) (Tui_input.Paste (String.make 150 'x')) in
  check "150 chars does not fold" (s.pasted = []);
  let s = step (Tui_input.create ()) (Tui_input.Paste "a\nb") in
  check "2 lines does not fold" (s.text = "a\nb" && s.pasted = []);
  (* history up/down cursor rules *)
  let h1 : Tui_input.history_entry =
    { text = "first"; mode = Normal; pasted = []; mentions = []; files = []; raw = None }
  in
  let h2 = { h1 with Tui_input.text = "second" } in
  let s = Tui_input.create ~history:[ h1; h2 ] () in
  let s = { s with Tui_input.text = "draft"; cursor = 5 } in
  let s = step s Tui_input.Up in
  check "up not at offset 0 moves to 0, no recall"
    (s.text = "draft" && s.cursor = 0);
  let s = step s Tui_input.Up in
  check "up at 0 recalls newest" (s.text = "second" && s.cursor = 0);
  let s = step s Tui_input.Up in
  check "up recalls older" (s.text = "first");
  let s = step s Tui_input.Up in
  check "up at oldest stays" (s.text = "first");
  let s = { s with Tui_input.cursor = String.length s.text } in
  let s = step s Tui_input.Down in
  check "down at end recalls newer, cursor end"
    (s.text = "second" && s.cursor = 6);
  let s = step s Tui_input.Down in
  check "down restores draft" (s.text = "draft");
  (* shell mode backspace at offset 0 exits even with a selection
     (prompt/index.tsx shell layer is enabled on offset alone) *)
  let s = { (sel "ls" 2 0) with Tui_input.mode = Tui_input.Shell } in
  let s = step s Tui_input.Backspace in
  check "shell backspace at 0 exits, text kept"
    (s.mode = Tui_input.Normal && s.text = "ls");
  if !failures > 0 then begin
    Printf.printf "test_par246: %d failures\n%!" !failures;
    exit 1
  end;
  print_endline "test_par246 ok"
