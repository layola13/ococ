(* par634: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   feature-plugins/{home/footer,prompt/{footer,goal,btw}}.tsx,
   component/prompt/{index,autocomplete,metadata,move,
   draft-stash,local-attachment}.tsx/ts, component/dialog-stash.tsx,
   prompt/{attachment,codec,content,directory-completion,
   directory-recents,display,frecency,history,mention,parse,part,
   reference-completion,restore,stash,traits}.ts/tsx,
   routes/session/composer/{index,tabs,subagents-tab,shell-tab,
   jobs-tab,terminals-tab}.tsx/ts, cli-rs parity scenarios
   OT/extmark-{chips,step,mouse,wheel,wrapped-up}.pty.ts).

   Gap fixed: par630 made the single-step keys treat chips as
   the virtual extmarks they are, but vertical movement still
   landed inside a label. The original moves the cursor out of
   a label a vertical step lands in: up to its start
   (extmark-wheel: wheel steps up at column 8 until the
   [Image 1] label spans that column, cursor to the label's
   start; extmark-wrapped-up: up from the end of a mention
   wrapped over three rows moves before the mention), down to
   its forward edge. The replica left the cursor mid-label, so
   the next typed character fragmented the label and dropped
   the part. move_up_cursor/move_down_cursor (plain Up/Down
   and input.move.up/down) and Select_up/Select_down now snap a
   target strictly inside a mark to the edge in the direction
   of travel; landing exactly on an edge stays, a mentionless
   part has no mark and moves as plain text, and the goal
   column survives the snap. The editor-context subsystem and
   the composer draft media strip remain the known gaps
   recorded earlier, not new findings. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par634: " ^ name)

let step state key = fst (Tui_input.step state key)

let chip ~start () : Tui_input.file_chip =
  {
    uri = "data:image/png;base64,x";
    name = Some "a.png";
    description = None;
    path = None;
    server = None;
    label = "[Image 1]";
    start;
    stop = start + String.length "[Image 1]";
  }

let () =
  (* up from column 8 of the line below lands inside the label
     (4..13) and snaps to its start (extmark-wheel shape) *)
  let up_state =
    {
      (Tui_input.of_text "top [Image 1] end\nabcdefghij") with
      Tui_input.files = [ chip ~start:4 () ];
      cursor = 26;
    }
  in
  let state = step up_state Tui_input.Up in
  check "up into label snaps to start" (state.cursor = 4);
  check "up keeps goal column" (state.goal_col = Some 8);
  let state = step state (Tui_input.Char "X") in
  check "typing after up inserts before label"
    (state.text = "top X[Image 1] end\nabcdefghij");
  check "typing after up keeps the part"
    (match state.files with [ f ] -> f.start = 5 && f.stop = 14 | _ -> false);
  check "move-up snaps the same"
    ((step up_state Tui_input.Move_up).cursor = 4);
  let state = step up_state Tui_input.Select_up in
  check "select-up snaps to start"
    (state.cursor = 4 && state.anchor = Some 26);

  (* down from column 8 lands inside the label (15..24) and
     snaps to its end *)
  let down_state =
    {
      (Tui_input.of_text "abcdefghij\ntop [Image 1] end") with
      Tui_input.files = [ chip ~start:15 () ];
      cursor = 8;
    }
  in
  let state = step down_state Tui_input.Down in
  check "down into label snaps to end" (state.cursor = 24);
  let state = step state (Tui_input.Char "X") in
  check "typing after down inserts after label"
    (state.text = "abcdefghij\ntop [Image 1]X end");
  check "typing after down keeps the part" (List.length state.files = 1);
  check "move-down snaps the same"
    ((step down_state Tui_input.Move_down).cursor = 24);
  let state = step down_state Tui_input.Select_down in
  check "select-down snaps to end"
    (state.cursor = 24 && state.anchor = Some 8);

  (* up from the end of a mention wrapped over rows moves
     before the mention (extmark-wrapped-up) *)
  let wrapped =
    {
      (Tui_input.of_text ~width:10 "@longlonglongfile.ts ") with
      Tui_input.mentions =
        [
          {
            Tui_input.kind = Tui_input.File;
            name = "longlonglongfile.ts";
            start = 0;
            stop = 20;
            text = "@longlonglongfile.ts";
            path = None;
          };
        ];
      cursor = 20;
    }
  in
  let state = step wrapped Tui_input.Up in
  check "up from wrapped mention end goes before it" (state.cursor = 0);
  let state = step state (Tui_input.Char "X") in
  check "typing keeps wrapped mention"
    (state.text = "X@longlonglongfile.ts "
    && List.length state.mentions = 1);

  (* pasted labels are marks for vertical movement too *)
  let pasted_state =
    {
      (Tui_input.of_text "abcdefghij\nx[Pasted ~4 lines] ") with
      Tui_input.pasted =
        [
          {
            Tui_input.text = "one\ntwo\nthree\nfour";
            label = "[Pasted ~4 lines]";
            start = 12;
            stop = 29;
          };
        ];
      cursor = 8;
    }
  in
  check "down into pasted label snaps to end"
    ((step pasted_state Tui_input.Down).cursor = 29);

  (* landing exactly on an edge stays on that edge *)
  let edge_up =
    {
      (Tui_input.of_text "top [Image 1] end\nabcdefghijklmnop") with
      Tui_input.files = [ chip ~start:4 () ];
      cursor = 31;
    }
  in
  check "up onto label end stays" ((step edge_up Tui_input.Up).cursor = 13);
  let edge_down =
    {
      (Tui_input.of_text "abcdefghijklmnop\ntop [Image 1] end") with
      Tui_input.files = [ chip ~start:21 () ];
      cursor = 4;
    }
  in
  check "down onto label start stays"
    ((step edge_down Tui_input.Down).cursor = 21);

  (* a mentionless attachment has no mark: plain vertical move *)
  let mentionless =
    {
      (Tui_input.of_text "top abcdefghij end\nabcdefghij") with
      Tui_input.files = [ { (chip ~start:0 ()) with label = ""; stop = 0 } ];
      cursor = 27;
    }
  in
  check "mentionless vertical move is plain"
    ((step mentionless Tui_input.Up).cursor = 8);

  (* the goal column survives a snap: the next up continues at
     column 8, not at the snapped label start's column *)
  let three =
    {
      (Tui_input.of_text "abcdefghij\ntop [Image 1] end\nabcdefghij") with
      Tui_input.files = [ chip ~start:15 () ];
      cursor = 37;
    }
  in
  let state = step three Tui_input.Up in
  check "up snaps in three-line draft" (state.cursor = 15);
  let state = step state Tui_input.Up in
  check "next up keeps goal column" (state.cursor = 8)
