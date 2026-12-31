(* splitview frame budget: two long sessions side by side (the
   user 2026-12-31 screenshot shape -- hundreds of turns with
   markdown tables/code/reasoning per pane) must stay in the
   visible-window cost class, not rebuild both histories'
   projections per frame. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("check failed: " ^ name)

let plugin_dir =
  let root = Filename.temp_file "splitperf" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  Unix.putenv "HOME" root;
  let repo =
    let rec go dir depth =
      if
        Sys.file_exists (Filename.concat dir "lib/plugin_sdk.ml")
        && Sys.file_exists (Filename.concat dir "dune-project")
      then dir
      else if depth = 0 then failwith "repo root not found"
      else go (Filename.dirname dir) (depth - 1)
    in
    go (Sys.getcwd ()) 8
  in
  let plugin_src = Filename.concat repo "plugins/cxu" in
  let plugin_dir = Filename.concat root "cxu" in
  Unix.mkdir plugin_dir 0o755;
  let command =
    Printf.sprintf
      "cp %s %s %s/*.ml %s && cd %s && ocamlopt -thread -o %s \
       unix.cmxa threads.cmxa str.cmxa json.ml plugin_sdk.ml \
       cxu_console.ml cxu_common.ml cxu_share_common.ml cxu_git_common.ml \
       explorer_common.ml cxu_theme_common.ml \
       cxu_lang_common.ml split_common.ml cxu_panels.ml %s"
      (Filename.quote (Filename.concat repo "lib/json.ml"))
      (Filename.quote (Filename.concat repo "lib/plugin_sdk.ml"))
      (Filename.quote plugin_src)
      (Filename.quote plugin_dir) (Filename.quote plugin_dir)
      (Filename.quote (Filename.concat plugin_dir "frontend"))
      (Filename.quote "frontend.ml")
  in
  check "compile frontend" (Sys.command command = 0);
  plugin_dir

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

let long_session title turns =
  let session = Session.create_new ~title () in
  for i = 1 to turns do
    ignore
      (Session.add_message session
         (Message.user
            (Printf.sprintf "继续第 %d 步，不要用 py，用 ocaml 更快" i)));
    ignore
      (Session.add_message session
         (Message.assistant ~agent:"build" ~model
            ~finish:"stop"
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
  session

let bench name frames f =
  f ();
  let t0 = Unix.gettimeofday () in
  for _ = 1 to frames do
    f ()
  done;
  let per = (Unix.gettimeofday () -. t0) *. 1000. /. float_of_int frames in
  Printf.printf "%s %.2f ms/frame\n%!" name per;
  per

let () =
  let turns = 300 in
  let session_a = long_session "Alpha" turns in
  let session_b = long_session "Beta" turns in
  let tui =
    Tui.create ~model:"deepseek-v4.1-flash" ~provider:"adaptionlabs"
      ~directory:"/tmp/proj" session_a
  in
  let state = Tui_app.create ~width:200 ~height:50 tui in
  (* single pane, full width *)
  let single =
    bench "single 200x50" 30 (fun () ->
        ignore (Tui_app.render_lines ~width:200 ~height:50 state))
  in
  (* split: live A left, other B right, plugin renderer composes *)
  let pane : Tui_app.split_pane =
    {
      split_dir = Tui_app.Split_right;
      other_id = Session.id session_b;
      other_title = "Beta";
      other_lines = [];
      other_session = Some session_b;
      other_running = false;
      other_status = None;
      other_frame = 0;
      other_refreshed_at = 0.;
      other_reloaded_at = 0.;
      ratio = 50;
      scroll = 0;
      renderer_path = Some (Filename.concat plugin_dir "frontend");
      maximized = false;
    }
  in
  let split_state = { state with Tui_app.split = Some pane } in
  let lines = Tui_app.render_lines ~width:200 ~height:50 split_state in
  check "split frame height" (List.length lines = 50);
  let split =
    bench "split 200x50" 30 (fun () ->
        ignore (Tui_app.render_lines ~width:200 ~height:50 split_state))
  in
  (* typing in the live pane while split: input echo frame *)
  let typed =
    { split_state with
      Tui_app.input =
        { split_state.Tui_app.input with
          Tui_input.text = "hello 分拆"; cursor = 11 } }
  in
  let echo =
    bench "split typing" 30 (fun () ->
        ignore (Tui_app.render_lines ~width:200 ~height:50 typed))
  in
  (* other pane scrolled up *)
  let scrolled =
    { split_state with
      Tui_app.split = Some { pane with Tui_app.scroll = 40 } }
  in
  let scroll_ms =
    bench "split scrolled" 30 (fun () ->
        ignore (Tui_app.render_lines ~width:200 ~height:50 scrolled))
  in
  (* both panes paint their own session; geometry changes and
     focus swap keep a full frame *)
  let frame = String.concat "\n" lines in
  let contains needle =
    let n = String.length needle and h = String.length frame in
    let rec go i =
      i + n <= h && (String.sub frame i n = needle || go (i + 1))
    in
    go 0
  in
  check "main pane paints" (contains "Alpha" || contains "第 300 节");
  check "other pane paints" (contains "Beta" || contains "第 300 节");
  let resized =
    Tui_app.render_lines ~width:160 ~height:40 split_state
  in
  check "resize frame height" (List.length resized = 40);
  let ratio_state =
    { split_state with
      Tui_app.split = Some { pane with Tui_app.ratio = 30 } }
  in
  check "ratio frame height"
    (List.length (Tui_app.render_lines ~width:200 ~height:50 ratio_state)
     = 50);
  let layout_request value =
    Json.Object
      [
        ("split", Json.String value);
        ( "frontendRenderer",
          Json.String (Filename.concat plugin_dir "frontend") );
      ]
  in
  let swapped, _ =
    Tui_app.apply_layout_request split_state (layout_request "focus")
  in
  check "focus swap frame height"
    (List.length (Tui_app.render_lines ~width:200 ~height:50 swapped)
     = 50);
  (* other session running: main-pane typing frames inside one
     80ms spinner bucket reuse the other pane *)
  let running_state =
    { split_state with
      Tui_app.split =
        Some
          { pane with
            Tui_app.other_running = true;
            other_status = Some "Working\u{2026} 3s";
            other_frame = 42 } }
  in
  ignore (Tui_app.render_lines ~width:200 ~height:50 running_state);
  let running_typed =
    { running_state with Tui_app.input = typed.Tui_app.input }
  in
  let running_ms =
    bench "split other-running typing" 30 (fun () ->
        ignore
          (Tui_app.render_lines ~width:200 ~height:50 running_typed))
  in
  Printf.printf
    "single=%.2f split=%.2f echo=%.2f scroll=%.2f running=%.2f ms\n%!"
    single split echo scroll_ms running_ms;
  check "split frame under 16ms" (split < 16.);
  check "split typing under 16ms" (echo < 16.);
  check "split scroll under 16ms" (scroll_ms < 16.);
  print_endline "test_splitperf ok"
