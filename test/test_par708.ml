(* par708: transcript braille-spinner cadence and the
   geometry/body render-cache frame input vs opencode v2.6.6
   (source read as text only via git show v2.6.6:<path>, never
   compiled or run: packages/tui/src/component/spinner.tsx --
   <spinner frames={SPINNER_FRAMES} interval={80}>, and
   spinner-frames.ts).

   Gap fixed: the app tick is 40ms (the knight-rider interval),
   so braille spinners must render frame/2 for the original's
   80ms cadence -- transcript_lines/transcript_total did, but
   transcript_body_window (the painted session body, live tail
   included) passed the raw tick, spinning every transcript
   spinner at twice the original speed.  It also alternated
   the chunk-cache params against the geometry call in the
   same frame: a settled-but-spinning chunk (par628/par640)
   carries the frame in its external digest under the same
   cache key, so total (frame/2) and body (frame) evicted each
   other's entry and re-rendered that chunk twice per frame.
   The body window, the stuck-header re-render and the app
   layer's row-geometry queries now pass the same frame/2 (and
   the stuck header the same hovered/copied inputs) as the
   geometry call. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par708: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let model : Message.model_ref =
  { providerID = "prov708"; id = "mod708"; variant = None }

(* Settled assistant whose reasoning part has no
   time.completed and no closing row: the reasoning group
   keeps its Thinking spinner (par640 shape), so the chunk is
   static-cached with the frame in its params. *)
let make_live () =
  let session = Session.create_new ~title:"par708" () in
  Session.add_user session "go708";
  ignore
    (Session.add_message session
       (Message.assistant ~id:"msg_step_par708" ~agent:"build" ~model
          ~time_created:1000L ~time_completed:3000L
          [
            Message.Reasoning
              {
                text = "**Planning708**\n\nbody";
                native = None;
                time_created = Some 1000L;
                time_completed = None;
              };
          ]));
  let tui =
    Tui.create ~model:"mod708" ~provider:"prov708"
      ~directory:"/tmp/proj708" ~session_verbosity:"medium" session
  in
  (Tui_app.create ~width:100 ~height:40 tui).Tui_app.live

let body_at live frame =
  let live = { live with Tui_live.frame } in
  Tui_live.transcript_body_window ~color:false ~width:80 ~height:20
    ~offset:None live
  |> String.concat "\n"

let () =
  let live = make_live () in
  let at0 = body_at live 0 in
  check "body renders Thinking spinner" (contains at0 "Thinking");
  check "tick 0 glyph is frame 0"
    (contains at0 (Tui_message.spinner_frame 0));
  (* 80ms cadence on a 40ms tick: ticks 0 and 1 share a glyph,
     tick 2 advances one frame, tick 3 holds it *)
  let at1 = body_at live 1 in
  check "tick 1 holds tick 0 glyph (80ms cadence)" (at1 = at0);
  let at2 = body_at live 2 in
  check "tick 2 advances one spinner frame"
    (at2 <> at0 && contains at2 (Tui_message.spinner_frame 1));
  let at3 = body_at live 3 in
  check "tick 3 holds tick 2 glyph" (at3 = at2);
  (* the full-lines path and the painted body agree per tick *)
  let live3 = { live with Tui_live.frame = 3 } in
  let full =
    Tui_live.transcript_lines ~color:false ~width:80 ~height:20 live3
    |> String.concat "\n"
  in
  check "transcript_lines and body share the glyph"
    (contains full (Tui_message.spinner_frame 1)
    && not (contains full (Tui_message.spinner_frame 3)))

(* Geometry (transcript_total) and body in one frame must not
   alternate the spinning chunk's cache entry: after warmup,
   alternating the two calls at one tick is all cache hits. *)
let () =
  let live = { (make_live ()) with Tui_live.frame = 4 } in
  let total () =
    ignore
      (Tui_live.transcript_total ~color:false ~width:80 ~height:20 live)
  in
  let body () =
    ignore
      (Tui_live.transcript_body_window ~color:false ~width:80 ~height:20
         ~offset:None live)
  in
  total ();
  body ();
  let miss_before = !Tui_message.dbg_miss in
  for _ = 1 to 4 do
    total ();
    body ()
  done;
  check "geometry/body alternation cache-hits"
    (!Tui_message.dbg_miss = miss_before)

let () = print_endline "test_par708 ok"

(* Black waterfall regression: pending_lines (steer queue,
   compaction divider, navigation slack) must not shrink the
   visible history slice. Long history, sticky bottom, pending
   taller than the body: the last pending row and history rows
   above it must both paint, no blank pad rows. *)
let () =
  let session = Session.create_new ~title:"par708pending" () in
  for i = 1 to 60 do
    Session.add_user session (Printf.sprintf "histline%02d" i)
  done;
  let tui =
    Tui.create ~model:"mod708" ~provider:"prov708"
      ~directory:"/tmp/proj708" ~session_verbosity:"medium" session
  in
  let live = (Tui_app.create ~width:100 ~height:40 tui).Tui_app.live in
  let pending =
    List.init 25 (fun i -> Printf.sprintf "pendingrow%02d" i)
  in
  let rows =
    Tui_live.transcript_body_window ~color:false ~width:80 ~height:20
      ~offset:None ~pending_lines:pending live
  in
  check "pending body height" (List.length rows = 20);
  let joined = String.concat "\n" rows in
  check "pending tail paints" (contains joined "pendingrow24");
  check "pending head of window paints" (contains joined "pendingrow05");
  let blanks =
    List.length
      (List.filter (fun r -> String.trim r = "") rows)
  in
  check "no blank pad rows under pending" (blanks = 0);
  (* small pending: history tail still paints above it *)
  let rows2 =
    Tui_live.transcript_body_window ~color:false ~width:80 ~height:20
      ~offset:None ~pending_lines:[ "queuedrowA"; "queuedrowB" ] live
  in
  let joined2 = String.concat "\n" rows2 in
  check "queued rows paint" (contains joined2 "queuedrowB");
  check "history paints above queued"
    (contains joined2 "histline60");
