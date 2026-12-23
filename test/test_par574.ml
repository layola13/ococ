(* par574: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   component/prompt/{index,autocomplete,metadata,move,
   draft-stash,local-attachment}.tsx/ts, prompt/{attachment,
   codec,content,display,directory-completion,
   directory-recents,frecency,history,mention,parse,part,
   reference-completion,restore,stash,traits}.ts/tsx,
   feature-plugins/{home,prompt}/footer.tsx,
   feature-plugins/prompt/{btw,goal}.tsx,
   routes/session/composer/{index,tabs,subagents-tab,shell-tab,
   jobs-tab,terminals-tab}.tsx/ts, ui/select-controller.ts,
   editor.ts; Rust cli-rs read only as a cross-check, TS wins
   where they diverge).

   Gap fixed: autocomplete move wrapped by modulo, but the
   original's moveSelection wrap (ui/select-controller.ts:5-12,
   called from autocomplete.tsx move) jumps to the opposite end
   past either end -- a stale selection past a list that shrank
   under the same search (async results landing) goes to row 0
   in both directions, and a negative selection moving up goes
   to the last row. Dialog-select's move already did this;
   autocomplete_move now matches. The rest pins edge semantics
   probed in this lane that par562/par566/par570 did not pin. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par574: " ^ name)

(* --- autocomplete.tsx move + ui/select-controller.ts
       moveSelection wrap: not modulo --- *)

let () =
  let opt v = Tui_input.completion_option ~kind:Tui_input.OFile ~display:v v in
  let with_selected selected =
    let ac =
      { Tui_input.mode = Tui_input.Reference; index = 0; query = "";
        options = [ opt "a"; opt "b"; opt "c" ]; selected;
        failed = false; confirming = None }
    in
    { (Tui_input.of_text "@") with autocomplete = Some ac }
  in
  let moved selected direction =
    match (Tui_input.autocomplete_move (with_selected selected) direction)
            .Tui_input.autocomplete with
    | Some ac -> ac.Tui_input.selected
    | None -> -99
  in
  check "stale selected down to first" (moved 9 1 = 0);
  check "stale selected up to first" (moved 9 (-1) = 0);
  check "negative selected up to last" (moved (-1) (-1) = 2);
  check "negative selected down to first" (moved (-1) 1 = 0);
  check "last down wraps" (moved 2 1 = 0);
  check "first up wraps" (moved 0 (-1) = 2);
  check "middle down steps" (moved 1 1 = 2)

(* --- component/prompt/index.tsx pasteInputText: fold at
       >= 3 lines or trimmed length > 150 (JS length), label
       keeps the line count even for one long line; the
       un-folded paste inserts the normalized text verbatim,
       surrounding whitespace included --- *)

let () =
  let a150 = String.make 150 'a' in
  let a151 = String.make 151 'a' in
  let s = Tui_input.paste (Tui_input.create ()) a150 in
  check "paste 150 not folded" (s.Tui_input.text = a150 && s.pasted = []);
  let s = Tui_input.paste (Tui_input.create ()) a151 in
  check "paste 151 folded one line"
    (s.Tui_input.text = "[Pasted ~1 lines] ");
  let s = Tui_input.paste (Tui_input.create ()) ("  " ^ a150 ^ "  ") in
  check "paste trimmed length gates, verbatim insert"
    (s.Tui_input.text = "  " ^ a150 ^ "  " && s.pasted = []);
  let s = Tui_input.paste (Tui_input.create ()) "l1\nl2" in
  check "paste two lines not folded" (s.Tui_input.text = "l1\nl2");
  let s =
    Tui_input.paste (Tui_input.create ~paste_full:true ()) "l1\nl2\nl3"
  in
  check "paste full config never folds"
    (s.Tui_input.text = "l1\nl2\nl3" && s.pasted = [])

(* --- component/prompt/index.tsx submitInner exit words:
       trimmed exact exit/quit/:q only, case-sensitive --- *)

let () =
  let action text = snd (Tui_input.submit (Tui_input.of_text text)) in
  check "exit trimmed" (action "  exit  " = Tui_input.Exit);
  check "quit word" (action "quit" = Tui_input.Exit);
  check "colon q" (action ":q" = Tui_input.Exit);
  check "Exit capital submits"
    (match action "Exit" with Tui_input.Submit _ -> true | _ -> false);
  check "quit with argument submits"
    (match action "quit now" with Tui_input.Submit _ -> true | _ -> false);
  check "blank submit continues" (action "   " = Tui_input.Continue)

(* --- component/prompt/index.tsx shell mode layers: "!" enters
       only from an empty normal prompt; in shell it types.
       Backspace at offset 0 exits keeping the text; ctrl+c
       clears a non-empty shell draft and stays in shell
       (prompt.clear), exits shell only when empty --- *)

let () =
  let step state key = fst (Tui_input.step state key) in
  let s = step (Tui_input.of_text "") (Tui_input.Char "!") in
  check "bang enters shell empty"
    (s.Tui_input.mode = Tui_input.Shell && s.text = "");
  let s = step s (Tui_input.Char "!") in
  check "bang in shell types"
    (s.Tui_input.mode = Tui_input.Shell && s.text = "!");
  let s =
    { (Tui_input.of_text "ls") with
      Tui_input.mode = Tui_input.Shell; cursor = 0 }
  in
  let s = step s Tui_input.Backspace in
  check "backspace at zero exits shell keeping text"
    (s.Tui_input.mode = Tui_input.Normal && s.text = "ls");
  let s = { (Tui_input.of_text "ls") with Tui_input.mode = Tui_input.Shell } in
  let s = step s Tui_input.Ctrl_c in
  check "ctrl+c clears shell draft staying shell"
    (s.Tui_input.mode = Tui_input.Shell && s.text = "");
  let s = step s Tui_input.Ctrl_c in
  check "ctrl+c empty shell exits" (s.Tui_input.mode = Tui_input.Normal)

(* --- component/prompt/index.tsx clearPrompt retention:
       trimmed JS length >= 20, so ten astral characters
       (20 UTF-16 units) retain and nine plus one ASCII
       (19 units) do not --- *)

let () =
  let astral = "\240\159\153\130" in
  let repeat n = String.concat "" (List.init n (fun _ -> astral)) in
  let kept text =
    List.length (Tui_input.clear_prompt (Tui_input.of_text text)).history
  in
  check "clear ten astral retained" (kept (repeat 10) = 1);
  check "clear nine astral plus ascii dropped"
    (kept (repeat 9 ^ "a") = 0);
  check "clear trimmed twenty retained"
    (kept ("  " ^ String.make 20 'x' ^ "  ") = 1);
  check "clear trimmed nineteen dropped"
    (kept ("  " ^ String.make 19 'x' ^ "  ") = 0)
