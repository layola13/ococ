open Ocaml_opencode_lib

let contains h n =
  let lh = String.length h and ln = String.length n in
  let rec go i = i + ln <= lh && (String.sub h i ln = n || go (i + 1)) in
  ln = 0 || go 0

let state () =
  let session = Session.create_new ~title:"Copy" () in
  Session.add_user session "question one";
  ignore
    (Session.add_message session
       (Message.assistant_text ~finish:"stop" ~agent:"build"
          ~model:
            { Message.id = "m"; providerID = "test"; variant = None }
          "first answer body"));
  Session.add_user session "question two";
  ignore
    (Session.add_message session
       (Message.assistant_text ~finish:"stop" ~agent:"build"
          ~model:
            { Message.id = "m"; providerID = "test"; variant = None }
          "second answer body\nwith two lines"));
  let tui =
    Tui.create ~model:"m" ~provider:"test" ~directory:"/tmp/proj"
      ~color_enabled:false session
  in
  Tui_app.create ~width:80 ~height:30 tui

let mouse kind x y = `Mouse (kind, (x, y), [])

(* locate the [nth] copy glyph cell in the plain render *)
let glyph_cell st nth =
  let lines = Tui_app.render_lines ~color:false ~width:80 ~height:30 st in
  let glyph = "\u{29c9}" in
  let found = ref [] in
  List.iteri
    (fun y line ->
      let n = String.length line and m = String.length glyph in
      let rec search i =
        if i + m <= n then begin
          if String.sub line i m = glyph then
            found := (Tui.text_width (String.sub line 0 i), y) :: !found;
          search (i + 1)
        end
      in
      search 0)
    lines;
  List.nth (List.rev !found) nth

let click st (x, y) =
  let st, _ = Tui_app.step_term_event st (mouse (`Press `Left) x y) in
  Tui_app.step_term_event st (mouse `Release x y)

let () =
  let st = state () in
  let plain =
    Tui_app.render_lines ~color:false ~width:80 ~height:30 st
    |> String.concat "\n"
  in
  (* one glyph per assistant answer, at the footer end *)
  assert (contains plain "Build");
  let first = glyph_cell st 0 and second = glyph_cell st 1 in
  (* click second answer: copies its full text, glyph checks *)
  let st, action = click st second in
  (match action with
   | Tui_app.Copy_selection text ->
       assert (text = "second answer body\nwith two lines")
   | _ -> assert false);
  assert (st.Tui_app.copy_icon_copied <> None);
  let plain =
    Tui_app.render_lines ~color:false ~width:80 ~height:30 st
    |> String.concat "\n"
  in
  assert (contains plain "\u{2713}");
  (* check flips back after the window *)
  let st = Tui_app.tick ~now:(Unix.gettimeofday () +. 10.0) st in
  assert (st.Tui_app.copy_icon_copied = None);
  let plain =
    Tui_app.render_lines ~color:false ~width:80 ~height:30 st
    |> String.concat "\n"
  in
  assert (not (contains plain "\u{2713}"));
  (* click first answer copies only that message *)
  let _st, action = click st first in
  (match action with
   | Tui_app.Copy_selection text -> assert (text = "first answer body")
   | _ -> assert false);
  (* drag selection still works and does not trigger the glyph *)
  let st = state () in
  let x, y = glyph_cell st 1 in
  let st, _ = Tui_app.step_term_event st (mouse (`Press `Left) x y) in
  let st, _ = Tui_app.step_term_event st (mouse `Drag (x - 20) (y - 3)) in
  let _st, action =
    Tui_app.step_term_event st (mouse `Release (x - 20) (y - 3))
  in
  (match action with
   | Tui_app.Copy_selection text ->
       assert (not (text = "second answer body\nwith two lines"))
   | _ -> ());
  (* compaction summary carries the same copy glyph at its end
     (user 2026-12-31): click copies the summary whole and the
     glyph checks, exactly like an assistant answer *)
  let summary = "## Objective\n- keep going\n- ship it" in
  let compaction_state ?(fold = false) ?(verbosity = "low") () =
    let session = Session.create_new ~title:"Copy" () in
    Session.add_user session "question one";
    ignore
      (Session.add_message session
         (Message.Compaction
            {
              base = Message.base ();
              reason = "auto";
              status =
                Message.Compaction_completed
                  {
                    model = None;
                    credentialID = None;
                    native_messages = None;
                    native_extra = [];
                    summary;
                    cost = None;
                    tokens = None;
                  };
            }));
    let tui =
      Tui.create ~model:"m" ~provider:"test" ~directory:"/tmp/proj"
        ~color_enabled:false ~compaction_fold:fold
        ~session_verbosity:verbosity session
    in
    Tui_app.create ~width:80 ~height:30 tui
  in
  let st = compaction_state () in
  let plain =
    Tui_app.render_lines ~color:false ~width:80 ~height:30 st
    |> String.concat "\n"
  in
  assert (contains plain "Compaction");
  assert (contains plain "keep going");
  let cell = glyph_cell st 0 in
  let st, action = click st cell in
  (match action with
   | Tui_app.Copy_selection text -> assert (text = summary)
   | _ -> assert false);
  assert (st.Tui_app.copy_icon_copied <> None);
  let plain =
    Tui_app.render_lines ~color:false ~width:80 ~height:30 st
    |> String.concat "\n"
  in
  assert (contains plain "\u{2713}");
  (* folded summary shows no body and no glyph; expanded
     (high verbosity) shows both *)
  let st = compaction_state ~fold:true () in
  let plain =
    Tui_app.render_lines ~color:false ~width:80 ~height:30 st
    |> String.concat "\n"
  in
  assert (contains plain "Compaction");
  assert (not (contains plain "keep going"));
  assert (not (contains plain "\u{29c9}"));
  let st = compaction_state ~fold:true ~verbosity:"high" () in
  let plain =
    Tui_app.render_lines ~color:false ~width:80 ~height:30 st
    |> String.concat "\n"
  in
  assert (contains plain "keep going");
  assert (contains plain "\u{29c9}");
  print_endline "test_copyic ok"
