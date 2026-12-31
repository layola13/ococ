(* drag-selection frame budget: holding the mouse and dragging
   over a long transcript (user 2026-12-31: selecting a long
   compaction summary is very laggy) must stay in the
   visible-window cost class per motion event. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("check failed: " ^ name)

let contains h n =
  let lh = String.length h and ln = String.length n in
  let rec go i = i + ln <= lh && (String.sub h i ln = n || go (i + 1)) in
  ln = 0 || go 0

let model =
  { Message.id = "deepseek-v4.1-flash"; providerID = "adaptionlabs";
    variant = None }

let md_turn i =
  Printf.sprintf
    "## 第 %d 节 功能覆盖\n\n\
     | 文件 | 行数 | 说明 |\n\
     | --- | --- | --- |\n\
     | lib.rt | 1439 | glam 替身 Vec2/3/4、Quat、Mat3/4 运算符重载 |\n\
     | rayon.rt | 191 | 串行替身 collect 保序、find_map_first 取最小索引 |\n\
     | plat.rt | 183 | PoisonError、Command、audio 桩 |\n\
     | png.rt | 283 | PNG 编码器 stored deflate 已验证字节正确 |\n\n\
     ```ocaml\n\
     let render_frame state =\n\
     \  let lines = transcript_lines state in\n\
     \  List.map highlight lines\n\
     ```\n\n\
     普通段落 with `inline code` and **bold** wrapping across the \
     pane width for measurement purposes here, turn %d.\n"
    i i

let long_session turns =
  let session = Session.create_new ~title:"Select" () in
  for i = 1 to turns do
    ignore
      (Session.add_message session
         (Message.user
            (Printf.sprintf "继续第 %d 步，不要用 py，用 ocaml 更快" i)));
    ignore
      (Session.add_message session
         (Message.assistant ~agent:"build" ~model ~finish:"stop"
            ~tokens:
              { Message.input = 1000.; output = 500.; reasoning = 200.;
                cache_read = 90000.; cache_write = 100. }
            ~time_completed:1700000000000L
            [
              Message.Reasoning
                { text =
                    "思考过程：先看投影缓存，再看帧循环，"
                    ^ "reasoning text that keeps growing with the turn "
                    ^ string_of_int i;
                  native = None;
                  time_created = Some 1700000000000L;
                  time_completed = Some 1700000001000L };
              Message.Text { text = md_turn i; native = None };
            ]))
  done;
  (* a long compaction summary at the tail, the user's shape *)
  let summary =
    let buf = Buffer.create 8192 in
    Buffer.add_string buf "Objective\n";
    for i = 1 to 120 do
      Buffer.add_string buf
        (Printf.sprintf
           "- Requirement %d: preserve borrow checks, explicit \
            downgrade warnings, native/compat isolation and \
            bounded returns while repairing the compiler.\n"
           i)
    done;
    Buffer.contents buf
  in
  ignore
    (Session.add_message session
       (Message.assistant ~agent:"build" ~model ~finish:"stop"
          ~tokens:
            { Message.input = 168100.; output = 3500.; reasoning = 0.;
              cache_read = 0.; cache_write = 0. }
          ~time_completed:1700000002000L
          [ Message.Text { text = summary; native = None } ]));
  session

let mouse kind x y = `Mouse (kind, (x, y), [])

let bench_drag name state motions =
  (* press once, then step+render per motion like the wiring
     loop does (force draw per input event) *)
  let state, _ =
    Tui_app.step_term_event state (mouse (`Press `Left) 5 5)
  in
  let state = ref state in
  let step_render (x, y) =
    let next, _ = Tui_app.step_term_event !state (mouse `Drag x y) in
    state := next;
    ignore (Tui_app.render_lines ~width:200 ~height:50 !state)
  in
  List.iter step_render (List.filteri (fun i _ -> i < 5) motions);
  (* best of 3 rounds: parallel CI/build load otherwise
     dominates a 16ms budget check *)
  let per =
    List.init 3 (fun _ ->
        let t0 = Unix.gettimeofday () in
        List.iter step_render motions;
        (Unix.gettimeofday () -. t0) *. 1000.
        /. float_of_int (List.length motions))
    |> List.fold_left min max_float
  in
  Printf.printf "%s %.2f ms/motion\n%!" name per;
  (!state, per)

let () =
  let session = long_session 300 in
  let tui =
    Tui.create ~model:"deepseek-v4.1-flash" ~provider:"adaptionlabs"
      ~directory:"/tmp/proj" session
  in
  let state = Tui_app.create ~width:200 ~height:50 tui in
  ignore (Tui_app.render_lines ~width:200 ~height:50 state);
  (* drag down across the viewport and back, pointer jitter *)
  let motions =
    List.init 120 (fun i ->
        let y = 5 + (i mod 40) in
        (10 + (i * 37 mod 150), y))
  in
  let dragged, drag_ms = bench_drag "drag in viewport" state motions in
  check "selection live" (dragged.Tui_app.text_selection <> None);
  let frame =
    Tui_app.render_lines ~width:200 ~height:50 dragged
    |> String.concat "\n"
  in
  check "highlight painted" (contains frame "\027[7m");
  (* release copies exactly the selected rendered text *)
  let _st, action =
    Tui_app.step_term_event dragged (mouse `Release 60 44)
  in
  (match action with
   | Tui_app.Copy_selection text ->
       check "copy non-empty" (String.length text > 100)
   | _ -> check "release copies" false);
  (* edge autoscroll drag: pointer held below the viewport,
     selection extends while the transcript scrolls *)
  let scroll_motions = List.init 60 (fun i -> (30 + (i mod 20), 60)) in
  let scrolled, scroll_ms =
    bench_drag "drag autoscroll" state scroll_motions
  in
  check "autoscroll selection live"
    (scrolled.Tui_app.text_selection <> None);
  (* breakdown: step only vs render only with a live selection *)
  let step_only =
    let st = ref dragged in
    let t0 = Unix.gettimeofday () in
    for i = 1 to 120 do
      let next, _ =
        Tui_app.step_term_event !st (mouse `Drag (10 + (i * 37 mod 150)) (5 + (i mod 40)))
      in
      st := next
    done;
    (Unix.gettimeofday () -. t0) *. 1000. /. 120.
  in
  let render_only =
    let t0 = Unix.gettimeofday () in
    for _ = 1 to 120 do
      ignore (Tui_app.render_lines ~width:200 ~height:50 dragged)
    done;
    (Unix.gettimeofday () -. t0) *. 1000. /. 120.
  in
  let render_plain =
    let t0 = Unix.gettimeofday () in
    for _ = 1 to 120 do
      ignore (Tui_app.render_lines ~width:200 ~height:50 state)
    done;
    (Unix.gettimeofday () -. t0) *. 1000. /. 120.
  in
  let bench_render st =
    ignore (Tui_app.render_lines ~width:200 ~height:50 st);
    let t0 = Unix.gettimeofday () in
    for _ = 1 to 120 do
      ignore (Tui_app.render_lines ~width:200 ~height:50 st)
    done;
    (Unix.gettimeofday () -. t0) *. 1000. /. 120.
  in
  let with_sel =
    { state with Tui_app.text_selection = Some ((5, 5), (60, 44)) }
  in
  let dragged_no_sel =
    { dragged with Tui_app.text_selection = None }
  in
  Printf.printf
    "drag=%.2f autoscroll=%.2f step_only=%.2f render_sel=%.2f render_plain=%.2f with_sel=%.2f dragged_no_sel=%.2f ms\n%!"
    drag_ms scroll_ms step_only render_only render_plain
    (bench_render with_sel) (bench_render dragged_no_sel);
  (* copy exactness across wide/emoji cells *)
  let uni_session = Session.create_new ~title:"Uni" () in
  Session.add_user uni_session "alpha \u{4e2d}\u{6587}\u{6d4b}\u{8bd5} \u{1f9e0} memory omega";
  ignore
    (Session.add_message uni_session
       (Message.assistant_text ~agent:"build" ~model
          "delta \u{5bbd}\u{5b57}\u{7b26}\u{884c} with e\u{301} combining and \u{1f1e8}\u{1f1f3} flag end"));
  let uni_tui =
    Tui.create ~model:"deepseek-v4.1-flash" ~provider:"adaptionlabs"
      ~directory:"/tmp/proj" uni_session
  in
  let uni = Tui_app.create ~width:80 ~height:30 uni_tui in
  let uni, _ = Tui_app.step_term_event uni (mouse (`Press `Left) 2 2) in
  let uni, _ = Tui_app.step_term_event uni (mouse `Drag 60 20) in
  let _uni, action = Tui_app.step_term_event uni (mouse `Release 60 20) in
  (match action with
   | Tui_app.Copy_selection text ->
       check "copy cjk exact" (contains text "\u{4e2d}\u{6587}\u{6d4b}\u{8bd5}");
       check "copy emoji exact" (contains text "\u{1f9e0}");
       check "copy combining exact" (contains text "e\u{301}");
       check "copy flag exact" (contains text "\u{1f1e8}\u{1f1f3}")
   | _ -> check "unicode release copies" false);
  check "drag motion under 16ms" (drag_ms < 16.);
  check "autoscroll motion under 16ms" (scroll_ms < 16.);
  print_endline "test_selectperf ok"
