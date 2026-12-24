(* Ghost duplicate (user screenshot 2026-12-24): the same
   assistant text rendered twice, separated by "+ 1 command" /
   "+ 1 thought" activity rows, then disappearing on its own.

   Root cause: an intermediate tool step settles into
   Session.history (cli stream_turn_depth needs_continuation)
   while the surface fold (Turn.state) still holds that step;
   the fold only reset on the NEXT step's Step_start, which was
   emitted lazily with the next provider event.  Between the
   settle and the next step's first token (TTFT -- slow network
   widens it) the transcript painted history @ live, i.e. the
   settled step plus the same step again as the live tail.
   The history copy groups its reasoning into the preceding
   activity summary; the live copy renders single-message, so
   the duplicate block reads "+ 1 thought / text / + 1 command"
   exactly as in the screenshot.

   Fix: cli emits Step_start at the step boundary (the original
   creates the next step's assistant message at step start), so
   the fold resets as the settled step lands in history; the
   same for length/empty-stop continuations and fresh-assistant
   retries.  Tui_live additionally suppresses a terminal live
   tail whose parts already settled into the last history
   assistant (tool ids are the identity), closing the race
   frame between add_message and the boundary event landing. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("ghostfix: " ^ name)

let count_occurrences haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i acc =
    if i + n > h then acc
    else if String.sub haystack i n = needle then go (i + n) (acc + 1)
    else go (i + 1) acc
  in
  go 0 0

let model : Message.model_ref =
  { providerID = "provghost"; id = "modghost"; variant = None }

let text_a = "GHOSTTEXT plan settled, reading the doc first"

let settled_content =
  [
    Message.Reasoning
      {
        text = "**Planning ghost**\n\nbody";
        native = None;
        time_created = Some 1000L;
        time_completed = Some 2000L;
      };
    Message.Text { text = text_a; native = None };
    Message.Tool
      {
        id = "call_ghost1";
        name = "bash";
        executed = None;
        native = None;
        state =
          Message.Completed
            {
              input = [ ("command", Message.String "cat doc") ];
              content = [ Message.ToolText { text = "doc body" } ];
              metadata = None;
            };
        time_created = 2000L;
        time_ran = Some 2000L;
        time_completed = Some 2500L;
      };
  ]

let feed state events =
  List.fold_left Tui_live.on_turn_event state events

let step_events =
  [
    Turn.Step_start { index = 1 };
    Turn.Reasoning_delta
      { id = "r1"; text = "**Planning ghost**\n\nbody"; native = None };
    Turn.Reasoning_end { id = "r1"; text = None; native = None };
    Turn.Text_delta { id = "t1"; text = text_a; native = None };
    Turn.Text_end { id = "t1"; text = None; native = None };
    Turn.Tool_call
      {
        id = "call_ghost1";
        name = "bash";
        namespace = None;
        input =
          Message.Object [ ("command", Message.String "cat doc") ];
        providerExecuted = None;
        native = None;
      };
    Turn.Step_finish
      {
        index = 1;
        finish =
          { Turn.reason = Turn.Tool_calls; detail = None; raw = None };
        usage = None;
        native = None;
      };
    Turn.Tool_result
      {
        id = "call_ghost1";
        name = "bash";
        namespace = None;
        result = Message.String "doc body";
        providerExecuted = None;
        native = None;
        metadata = None;
      };
  ]

let make () =
  let session = Session.create_new ~title:"ghostfix" () in
  Session.add_user session "go ghost";
  let tui =
    Tui.create ~model:"modghost" ~provider:"provghost"
      ~directory:"/tmp/projghost" session
  in
  let live = (Tui_app.create ~width:100 ~height:40 tui).Tui_app.live in
  (session, Tui_live.begin_turn live "go ghost")

let body live =
  Tui_live.transcript_body_window ~color:false ~width:80 ~height:30
    ~offset:None live
  |> String.concat "\n"

(* While the tool runs (step not yet settled into history) the
   live tail is the only copy and must paint. *)
let () =
  let _session, live = make () in
  let live = feed live step_events in
  check "live-only step paints once"
    (count_occurrences (body live) "GHOSTTEXT" = 1)

(* The ghost window: cli settled the step into history, the
   fold still holds it, next step has produced nothing yet.
   The transcript must show the step once, not history+live. *)
let () =
  let session, live = make () in
  let live = feed live step_events in
  ignore
    (Session.add_message session
       (Message.assistant ~id:"msg_step_ghost" ~agent:"build" ~model
          ~time_created:1000L ~time_completed:3000L
          ~finish:"tool-calls" settled_content));
  let painted = body live in
  check "settled step not duplicated by live tail"
    (count_occurrences painted "GHOSTTEXT" = 1);
  check "command row not duplicated"
    (count_occurrences painted "+ 1 command" = 1);
  (* geometry agrees with the painted body *)
  let total =
    Tui_live.transcript_total ~color:false ~width:80 ~height:30 live
  in
  let lines =
    Tui_live.transcript_lines ~color:false ~width:80 ~height:30 live
  in
  check "total matches lines" (total = List.length lines);
  check "lines path not duplicated"
    (count_occurrences (String.concat "\n" lines) "GHOSTTEXT" = 1)

(* Boundary Step_start resets the fold: the next step streams
   fresh content and the settled step stays single. *)
let () =
  let session, live = make () in
  let live = feed live step_events in
  ignore
    (Session.add_message session
       (Message.assistant ~id:"msg_step_ghost" ~agent:"build" ~model
          ~time_created:1000L ~time_completed:3000L
          ~finish:"tool-calls" settled_content));
  let live =
    feed live
      [
        Turn.Step_start { index = 2 };
        Turn.Text_delta
          { id = "t2"; text = "NEXTSTEP fresh text"; native = None };
      ]
  in
  let painted = body live in
  check "settled step single after boundary"
    (count_occurrences painted "GHOSTTEXT" = 1);
  check "next step paints" (count_occurrences painted "NEXTSTEP" = 1)

(* A final step whose text repeats the previous step verbatim
   but carries a new tool call is not the settled step: it must
   paint (tool ids differ). *)
let () =
  let session, live = make () in
  ignore
    (Session.add_message session
       (Message.assistant ~id:"msg_step_ghost" ~agent:"build" ~model
          ~time_created:1000L ~time_completed:3000L
          ~finish:"tool-calls" settled_content));
  let live =
    feed live
      [
        Turn.Step_start { index = 2 };
        Turn.Text_delta { id = "t2"; text = text_a; native = None };
        Turn.Tool_call
          {
            id = "call_ghost2";
            name = "bash";
            namespace = None;
            input =
              Message.Object [ ("command", Message.String "cat doc2") ];
            providerExecuted = None;
            native = None;
          };
        Turn.Step_finish
          {
            index = 2;
            finish =
              { Turn.reason = Turn.Tool_calls; detail = None; raw = None };
            usage = None;
            native = None;
          };
      ]
  in
  check "verbatim repeat with new tool paints twice"
    (count_occurrences (body live) "GHOSTTEXT" = 2)

let () = print_endline "test_ghostfix ok"
