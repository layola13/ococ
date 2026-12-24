(* par716: braille-spinner cadence on the remaining raw-tick
   surfaces + transcript geometry/body render-cache params vs
   opencode v2.6.6 (source read as text only via git show
   v2.6.6:<path>, never compiled or run:
   packages/tui/src/component/spinner.tsx -- <spinner
   frames={SPINNER_FRAMES} interval={80}>, spinner-frames.ts,
   component/session-tabs.tsx TAB_SPINNERS dots interval 80).

   Gaps fixed: the app tick is 40ms (knight-rider interval), so
   braille spinners render tick/2 for the original's 80ms
   cadence (par708 fixed the transcript body).  Four surfaces
   still fed the raw tick and spun at twice the original
   speed: the session-tab dots (vertical rail and horizontal
   strip), the prompt-footer live pill, the automations detail
   spinner, and the pixel dialog's running gutter / empty
   spinner (the line dialog already used a wall-clock 80ms
   frame; the pixel path now uses the same expression, so the
   two dialog renderers agree and animate while idle).

   Also: message_row_starts (the row-geometry query) could not
   carry the hovered key, and its app caller passed neither
   hovered nor copied.  The hover digest rides the hovered
   chunk's params under the painted body's cache key, so each
   geometry query evicted that chunk's entry and the body
   re-rendered it -- every frame the pointer rested on a
   raised panel (par712 hover).  message_row_starts and
   assistant_footer_rows now take ?hovered_key (and the footer
   query ?copied_id), and both app callers pass the same
   hovered/copied inputs as the painted body. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par716: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let model : Message.model_ref =
  { providerID = "prov716"; id = "mod716"; variant = None }

(* --- geometry/body cache alternation under hover + copied --- *)

let () =
  let user = Message.user ~id:"msg_user716" "hello716" in
  let assistant =
    Message.assistant ~id:"msg_asst716" ~agent:"build" ~model
      ~finish:"stop" ~time_created:1_000L ~time_completed:2_000L
      [ Message.Text { text = "answer716"; native = None } ]
  in
  let msgs = [ user; assistant ] in
  let body () =
    ignore
      (Tui_message.render_messages ~color:true ~width:100
         ~verbosity:Tui_message.High ~copy_icons:true
         ~hovered_key:"user:msg_user716" ~copied_id:"msg_asst716"
         msgs)
  in
  let geometry () =
    ignore
      (Tui_message.message_row_starts ~color:true ~width:100
         ~verbosity:Tui_message.High ~copy_icons:true
         ~hovered_key:"user:msg_user716" ~copied_id:"msg_asst716"
         msgs)
  in
  body ();
  geometry ();
  let miss_before = !Tui_message.dbg_miss in
  for _ = 1 to 4 do
    geometry ();
    body ()
  done;
  check "hovered/copied geometry/body alternation cache-hits"
    (!Tui_message.dbg_miss = miss_before);
  (* the geometry answer itself is unchanged by the hover *)
  let starts hovered =
    Tui_message.message_row_starts ~color:true ~width:100
      ~verbosity:Tui_message.High ~copy_icons:true ?hovered_key:hovered
      msgs
  in
  check "row starts hover-invariant"
    (starts (Some "user:msg_user716") = starts None)

(* --- tab renderer frame units (caller feeds tick/2) --- *)

let () =
  let tabs =
    Tui_sidebar.create_tabs ~color_enabled:false
      [
        Tui_sidebar.make_tab ~title:"Alpha716" ~busy:true "ses_a716";
        Tui_sidebar.make_tab ~title:"Beta716" "ses_b716";
      ]
      "ses_b716"
  in
  let rail frame =
    Tui_sidebar.render_tabs ~color:false ~frame ~width:42 ~height:12
      tabs
    |> String.concat "\n"
  in
  check "rail busy tab frame 0 glyph" (contains (rail 0) "⠋");
  check "rail busy tab frame 1 glyph" (contains (rail 1) "⠙");
  check "rail busy tab frame 2 glyph" (contains (rail 2) "⠹");
  let strip frame =
    Tui_sidebar.render_tabs_horizontal ~color:false ~frame ~width:80
      tabs
  in
  check "strip busy tab frame 0 glyph" (contains (strip 0) "⠋");
  check "strip busy tab frame 1 glyph" (contains (strip 1) "⠙");
  check "tab animations off holds first frame"
    (contains
       (Tui_sidebar.render_tabs ~color:false ~frame:3
          ~animations:false ~width:42 ~height:12 tabs
       |> String.concat "\n")
       "⠋")

(* --- app-level tab cadence: ticks 0/1 share, tick 2 advances --- *)

let () =
  let session = Session.create_new ~title:"par716" () in
  Session.add_user session "go716";
  let tui =
    Tui.create ~model:"mod716" ~provider:"prov716"
      ~directory:"/tmp/proj716" session
  in
  let state = Tui_app.create ~width:140 ~height:40 tui in
  let tabs =
    Tui_sidebar.create_tabs ~color_enabled:false
      [ Tui_sidebar.make_tab ~title:"Alpha716" session.Session.id ]
      session.Session.id
  in
  let render tick =
    let live =
      { state.Tui_app.live with Tui_live.frame = tick; phase = Running }
    in
    Tui_app.render_lines ~color:false ~width:140 ~height:40
      { state with Tui_app.live; tabs }
    |> String.concat "\n"
  in
  let at0 = render 0 and at1 = render 1 and at2 = render 2 in
  check "app tab tick 0 glyph" (contains at0 "⠋");
  check "app tab tick 1 holds tick 0 glyph (80ms cadence)"
    (contains at1 "⠋" && not (contains at1 "⠙"));
  check "app tab tick 2 advances one spinner frame"
    (contains at2 "⠙")

let () = print_endline "test_par716 ok"
