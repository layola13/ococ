open Ocaml_opencode_lib

let assert_true name cond =
  if not cond then failwith ("assert failed: " ^ name)

let model =
  { Message.id = "muse-ember-1.1-free"; providerID = "opencode";
    variant = None }

(* Long session: [n] completed assistant messages with markdown,
   measure steady-state frame time (image_of_state, the exact
   per-tick cost) after warmup. *)
let frame_ms n =
  let session = Session.create_new () in
  for i = 1 to n do
    ignore
      (Session.add_message session
         (Message.assistant_text ~agent:"build" ~model
            (Printf.sprintf
               "## Reply %d 功能覆盖\n\n- **CLI**: root TUI run/mini/acp \
                流式输出 `auth/login/mcp` 补全，shell 命令分析与 \
                compaction、formatter、goal 状态机、worktree。\n\
                - **Core**: 路径/配置发现、JSONC、Session.Info、\
                SQLite 持久化与迁移。\n\n普通段落 with `inline code` \
                and **bold** text wrapping across the terminal width \
                for measurement purposes here in this reply.\n"
               i)))
  done;
  let tui =
    Tui.create ~agent:"build" ~model:"muse-ember-1.1-free"
      ~provider:"opencode" ~directory:"/tmp/proj" session
  in
  let state = Tui_app.create ~width:120 ~height:40 tui in
  (* warmup: first frames populate caches *)
  for _ = 1 to 3 do
    ignore (Tui_app.image_of_state state)
  done;
  Gc.full_major ();
  let heap_before = (Gc.stat ()).Gc.heap_words in
  (* min of batches: steady-state frame cost, resistant to
     parallel-load scheduling noise in full-suite runs *)
  let batch () =
    let frames = 10 in
    let t0 = Unix.gettimeofday () in
    for _ = 1 to frames do
      ignore (Tui_app.image_of_state state)
    done;
    (Unix.gettimeofday () -. t0) *. 1000. /. float_of_int frames
  in
  let per_frame = min (batch ()) (min (batch ()) (batch ())) in
  let heap_after = (Gc.stat ()).Gc.heap_words in
  Printf.printf
    "messages=%d frame=%.2f ms heap_delta=%d words\n%!" n per_frame
    (heap_after - heap_before);
  per_frame

let () =
  let f100 = frame_ms 100 in
  let f1000 = frame_ms 1000 in
  let f5000 = frame_ms 5000 in
  (* steady state must stay inside the 80ms ticker / 60fps budget
     and not cliff as history grows past cache bounds *)
  assert_true "100 msgs frame < 16ms" (f100 < 16.);
  assert_true "1000 msgs frame < 16ms" (f1000 < 16.);
  assert_true "5000 msgs frame < 16ms" (f5000 < 16.);
  (* windowed rendering must equal slicing the full transcript *)
  let msgs =
    List.init 50 (fun i ->
        Message.assistant_text ~agent:"build" ~model
          (Printf.sprintf "reply %d\nsecond line %d" i i))
  in
  let full = Tui_message.render_messages ~width:80 msgs in
  List.iter
    (fun offset ->
      let total, used, window =
        Tui_message.render_messages_window ~width:80 ~height:17
          ~offset msgs
      in
      assert_true "window total" (total = List.length full);
      let expected =
        full
        |> List.filteri (fun i _ -> i >= used && i < used + 17)
      in
      assert_true "window equals slice" (window = expected))
    [ None; Some 0; Some 1; Some 37; Some 100000 ];
  (* Alternating render params (one path passing ~directory,
     one not) must not evict each other's cache entries: the
     0.1.191 regression re-rendered the whole history every
     frame this way. Two variants may each miss once; later
     rounds must hit. *)
  let alt_msgs =
    List.init 50 (fun i ->
        Message.assistant_text ~agent:"build" ~model
          (Printf.sprintf "alt reply %d\nsecond line %d" i i))
  in
  let miss_before = !Tui_message.dbg_miss in
  let with_dir = ref [] and without_dir = ref [] in
  for _ = 1 to 3 do
    with_dir :=
      Tui_message.render_messages ~width:80 ~directory:"/tmp/proj" alt_msgs;
    without_dir := Tui_message.render_messages ~width:80 alt_msgs
  done;
  assert_true "alternating params lines stable" (!with_dir = !without_dir);
  assert_true "alternating params cache hits"
    (!Tui_message.dbg_miss - miss_before <= 100);
  (* Home-frame alloc guards (komodo SA keys_steady ~2x 0.1.187):
     string_width over styled lines and keybind normalize run
     per escape / per bound() call every frame; both must stay
     near allocation-free on the common path. *)
  let styled =
    String.concat ""
      (List.init 40 (fun i ->
           Printf.sprintf "\027[38;2;%d;%d;%dmblock\027[0m " i i i))
  in
  assert_true "styled width" (Tui.text_width styled = 40 * 6);
  Gc.full_major ();
  let w0 = (Gc.stat ()).Gc.minor_words in
  for _ = 1 to 100 do
    ignore (Tui.text_width styled)
  done;
  let per_width = ((Gc.stat ()).Gc.minor_words -. w0) /. 100. in
  assert_true "string_width alloc" (per_width < 200.);
  Gc.full_major ();
  let w0 = (Gc.stat ()).Gc.minor_words in
  for _ = 1 to 1000 do
    ignore (Tui_keybind.normalize_key "ctrl+p");
    ignore (Tui_keybind.key_equal "ctrl+p" "x")
  done;
  let per_norm = ((Gc.stat ()).Gc.minor_words -. w0) /. 1000. in
  assert_true "normalize alloc" (per_norm < 20.);
  print_endline "test_fps2 ok"
