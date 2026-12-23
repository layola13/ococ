(* par638: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   feature-plugins/{home/footer,prompt/{footer,goal,btw}}.tsx,
   component/prompt/{index,autocomplete,metadata,move,
   draft-stash,local-attachment}.tsx/ts, component/dialog-stash.tsx,
   prompt/{attachment,codec,content,directory-completion,
   directory-recents,display,frecency,history,mention,parse,part,
   reference-completion,restore,stash,traits}.ts/tsx,
   routes/session/composer/{index,tabs,subagents-tab,shell-tab,
   jobs-tab,terminals-tab,context}.tsx/ts, cli-rs parity
   scenarios OT/extmark-{chips,step,mouse,wheel,wrapped-up}.pty.ts
   and parity/deviations/OT2064-extmark-mouse.md).

   Gap fixed: par630/par634 made the single-step and vertical
   keys leave a chip label whole, but the mouse still ended
   inside one. The original moves the cursor out of a label the
   mouse ends in (extmark-mouse): a click to the label's nearer
   edge (already on the press in TS), a drag to the side it came
   from, a double-click selecting the whole label with the
   cursor at its end, so the next typed character lands beside
   the label and keeps the part. The replica placed the cursor
   mid-label on press/drag/release and double-clicked the word
   fragment inside it ("1" in [Image 1]), so typing fragmented
   the label and dropped the part. Press, drag and release now
   snap through Tui_input.mouse_snap_nearer/mouse_snap_from and
   a double-click takes Tui_input.chip_span_at; a pasted label's
   press still expands it instead, while a drag ending inside
   one snaps like any other mark. The editor-context subsystem
   and the composer draft media strip remain the known gaps
   recorded earlier, not new findings. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par638: " ^ name)

let make_state () =
  let session = Session.create_new ~title:"par638" () in
  Session.add_user session "question one";
  ignore
    (Session.add_message session
       (Message.assistant_text ~agent:"build"
          ~model:
            { Message.id = "m"; providerID = "test"; variant = None }
          "hello"));
  let tui =
    Tui.create ~model:"m" ~provider:"test" ~directory:"/tmp/proj"
      ~color_enabled:false session
  in
  Tui_app.create ~width:100 ~height:30 tui

let mouse kind x y = `Mouse (kind, (x, y), [])
let step ?(now = 1000.) st ev = Tui_app.step_term_event ~now st ev

let find_word st word =
  let lines =
    Tui_app.render_lines ~color:false ~width:100 ~height:30 st
  in
  let rec go y = function
    | [] -> failwith ("word not visible: " ^ word)
    | line :: rest -> (
        let rec search i =
          if i + String.length word > String.length line then None
          else if String.sub line i (String.length word) = word then
            Some (Tui.text_width (String.sub line 0 i), y)
          else search (i + 1)
        in
        match search 0 with Some cell -> cell | None -> go (y + 1) rest)
  in
  go 0 lines

(* "a [Image 1]b": the label spans offsets 2..11 *)
let image_state () =
  let st = make_state () in
  {
    st with
    Tui_app.input =
      {
        st.Tui_app.input with
        Tui_input.text = "a [Image 1]b";
        cursor = 12;
        anchor = None;
        files =
          [
            {
              Tui_input.uri = "data:image/png;base64,x";
              name = Some "img.png";
              description = None;
              path = None;
              server = None;
              label = "[Image 1]";
              start = 2;
              stop = 11;
            };
          ];
      };
  }

let () =
  (* helper pins: outside and on an edge nothing moves; the
     double-click span includes the first cell, not the end *)
  let input = (image_state ()).Tui_app.input in
  check "snap outside label"
    (Tui_input.mouse_snap_nearer input 0 = 0
    && Tui_input.mouse_snap_nearer input 12 = 12);
  check "snap on label edges"
    (Tui_input.mouse_snap_nearer input 2 = 2
    && Tui_input.mouse_snap_nearer input 11 = 11);
  check "chip span cells"
    (Tui_input.chip_span_at input 2 = Some (2, 11)
    && Tui_input.chip_span_at input 10 = Some (2, 11)
    && Tui_input.chip_span_at input 11 = None);
  (* click in the label's left half: cursor to its start on the
     press, typing inserts before it and keeps the part *)
  let st = image_state () in
  let x, y = find_word st "[Image" in
  let st, _ = step st (mouse (`Press `Left) (x + 3) y) in
  check "click left half snaps to label start"
    (st.Tui_app.input.cursor = 2);
  let st, _ = step st (mouse `Release (x + 3) y) in
  check "click release keeps label start, no selection"
    (st.Tui_app.input.cursor = 2
    && Tui_input.selected_text st.Tui_app.input = "");
  let st, _ = step st (`Key (`ASCII 'X', [])) in
  check "typing after click inserts before label"
    (st.Tui_app.input.text = "a X[Image 1]b"
    && List.length st.Tui_app.input.files = 1);
  (* click in the right half: cursor to its end *)
  let st = image_state () in
  let x, y = find_word st "[Image" in
  let st, _ = step ~now:2000. st (mouse (`Press `Left) (x + 7) y) in
  check "click right half snaps to label end"
    (st.Tui_app.input.cursor = 11);
  let st, _ = step ~now:2000. st (mouse `Release (x + 7) y) in
  let st, _ = step ~now:2000. st (`Key (`ASCII 'Y', [])) in
  check "typing after click inserts after label"
    (st.Tui_app.input.text = "a [Image 1]Yb"
    && List.length st.Tui_app.input.files = 1);
  (* edge clicks stay: the first label cell and the cell after *)
  let st = image_state () in
  let x, y = find_word st "[Image" in
  let st, _ = step ~now:3000. st (mouse (`Press `Left) x y) in
  check "click first label cell stays at start"
    (st.Tui_app.input.cursor = 2);
  let st = image_state () in
  let x, y = find_word st "[Image" in
  let st, _ = step ~now:3000. st (mouse (`Press `Left) (x + 9) y) in
  check "click cell after label stays" (st.Tui_app.input.cursor = 11);
  (* drag from the left ending in the label's right half: the
     cursor stops at the side it came from, not the nearer edge *)
  let st = image_state () in
  let x, y = find_word st "[Image" in
  let st, _ = step ~now:4000. st (mouse (`Press `Left) (x - 2) y) in
  let st, _ = step ~now:4000. st (mouse `Drag (x + 7) y) in
  check "drag from left stops at label start"
    (st.Tui_app.input.cursor = 2
    && Tui_input.selected_text st.Tui_app.input = "a ");
  let _st, action = step ~now:4000. st (mouse `Release (x + 7) y) in
  (match action with
   | Tui_app.Copy_selection text ->
       check "drag release copies up to label" (text = "a ")
   | _ -> check "drag release copies up to label" false);
  (* drag from the right ending in the left half *)
  let st = image_state () in
  let x, y = find_word st "[Image" in
  let st, _ = step ~now:5000. st (mouse (`Press `Left) (x + 10) y) in
  let st, _ = step ~now:5000. st (mouse `Drag (x + 3) y) in
  check "drag from right stops at label end"
    (st.Tui_app.input.cursor = 11
    && Tui_input.selected_text st.Tui_app.input = "b");
  let st, _ = step ~now:5000. st (mouse `Release (x + 3) y) in
  check "drag release keeps label end" (st.Tui_app.input.cursor = 11);
  (* double-click inside selects the whole label, cursor at its
     end; Right collapses there and typing lands after it *)
  let st = image_state () in
  let x, y = find_word st "[Image" in
  let st, _ = step ~now:6000. st (mouse (`Press `Left) (x + 7) y) in
  let st, _ = step ~now:6000. st (mouse `Release (x + 7) y) in
  let st, _ = step ~now:6000.2 st (mouse (`Press `Left) (x + 7) y) in
  check "double-click selects whole label"
    (Tui_input.selected_text st.Tui_app.input = "[Image 1]"
    && st.Tui_app.input.cursor = 11);
  let st, _ = step ~now:6000.2 st (mouse `Release (x + 7) y) in
  let st, _ = step ~now:6000.2 st (`Key (`Arrow `Right, [])) in
  let st, _ = step ~now:6000.2 st (`Key (`ASCII 'Y', [])) in
  check "typing after double-click inserts after label"
    (st.Tui_app.input.text = "a [Image 1]Yb"
    && List.length st.Tui_app.input.files = 1);
  (* a mention label snaps the same: "hi @build yo", 3..9 *)
  let mention_state () =
    let st = make_state () in
    {
      st with
      Tui_app.input =
        {
          st.Tui_app.input with
          Tui_input.text = "hi @build yo";
          cursor = 12;
          anchor = None;
          mentions =
            [
              {
                Tui_input.kind = Tui_input.Agent;
                name = "build";
                start = 3;
                stop = 9;
                text = "@build";
                path = None;
              };
            ];
        };
    }
  in
  let st = mention_state () in
  let x, y = find_word st "@build" in
  let st, _ = step ~now:7000. st (mouse (`Press `Left) (x + 1) y) in
  check "mention click left half snaps to start"
    (st.Tui_app.input.cursor = 3);
  let st = mention_state () in
  let x, y = find_word st "@build" in
  let st, _ = step ~now:7000. st (mouse (`Press `Left) (x + 5) y) in
  check "mention click right half snaps to end"
    (st.Tui_app.input.cursor = 9);
  (* a drag ending inside a pasted label snaps to the side it
     came from; only its press expands it *)
  let label = "[Pasted ~2 lines]" in
  let st = make_state () in
  let st =
    {
      st with
      Tui_app.input =
        {
          st.Tui_app.input with
          Tui_input.text = "see " ^ label ^ " end";
          cursor = 0;
          anchor = None;
          pasted =
            [
              {
                Tui_input.text = "alpha\nbeta";
                label;
                start = 4;
                stop = 4 + String.length label;
              };
            ];
        };
    }
  in
  let x, y = find_word st "see" in
  let st, _ = step ~now:8000. st (mouse (`Press `Left) x y) in
  let lx, ly = find_word st "[Pasted" in
  let st, _ =
    step ~now:8000. st (mouse `Drag (lx + String.length label - 2) ly)
  in
  check "drag into pasted label stops at its start"
    (st.Tui_app.input.cursor = 4
    && Tui_input.selected_text st.Tui_app.input = "see "
    && List.length st.Tui_app.input.pasted = 1);
  print_endline "par638 ok"
