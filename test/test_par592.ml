(* par592: transcript/message/part grouping + assistant footer
   rescan vs opencode v2.6.6 (source read as text only, never
   compiled or run: routes/session/{index,message-parts,
   group-view,rows,activity-summary}.tsx/ts,
   grouping/{session,tree}.ts, packages/util/src/session-turn.ts).

   Gaps fixed:
   - SessionTurn.duration/tokensPerSecond (session-turn.ts) read
     the step's completed/streamed/firstToken stamps, its token
     counts, the streamed reasoning length, and the order of
     idle/input markers around it.  The replica's one-pass
     turn_metrics_map cache keyed a reloaded history only by
     length, first/last id, and an order-insensitive xor of
     id+created, so the same history reloaded after a step
     settled (same ids, same creation times, new stamps/tokens)
     -- or with its markers reordered -- served the stale
     duration/tok/s.  The shape digest now folds every metrics
     input in order.
   - AssistantFooter shows Locale.duration(SessionTurn.duration)
     only when that duration is truthy: an input anchor at or
     after completion makes it 0 and no duration segment shows.
     The replica fell back to completed-created whenever the
     metrics duration was None, resurrecting a segment the
     original hides.  The fallback now applies only when the
     message has no metrics entry at all.
   - group-view.tsx reasoning group icon is expanded ? "-" : "+"
     and the streaming header is "Thinking[: title]".  The
     replica rewrote the first "+ " in the expanded header line
     to "- ", corrupting a streaming title that itself contains
     "+ " ("Plan + build" read "Plan - build").  The group lines
     now take the icon from the expanded flag directly.

   The rest pins lane edges probed in this rescan. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par592: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let model : Message.model_ref = { providerID = "p"; id = "m"; variant = None }

let tokens output : Message.tokens =
  { input = 0.; output; reasoning = 0.; cache_read = 0.; cache_write = 0. }

let text_part = Message.Text { text = "done"; native = None }

let step ~id ~created ~streamed ~completed ~output =
  Message.assistant ~id ~agent:"build" ~model ~time_created:created
    ~time_streamed:streamed ~time_completed:completed ~finish:"stop"
    ~tokens:(tokens output) [ text_part ]

let metrics messages id =
  Hashtbl.find (Tui_message.turn_metrics_map messages) id

let approx name expected = function
  | Some value -> check name (Float.abs (value -. expected) < 0.001)
  | None -> check name false

(* --- metrics cache: a settled step reloads with the same ids
       and creation times but new stamps/tokens --- *)
let () =
  let user = Message.user ~id:"msg_user_par592a" ~time_created:0L "go" in
  let before =
    [
      user;
      step ~id:"msg_step_par592a" ~created:1000L ~streamed:2000L
        ~completed:2000L ~output:10.;
    ]
  in
  let duration, tps = metrics before "msg_step_par592a" in
  check "metrics before duration" (duration = Some 2000);
  approx "metrics before tps" 10. tps;
  let after =
    [
      user;
      step ~id:"msg_step_par592a" ~created:1000L ~streamed:3000L
        ~completed:4000L ~output:30.;
    ]
  in
  let duration, tps = metrics after "msg_step_par592a" in
  check "metrics after settle duration" (duration = Some 4000);
  approx "metrics after settle tps" 15. tps

(* --- metrics cache: marker order is part of the shape --- *)
let () =
  let base id time_created : Message.base =
    { id; metadata = None; time_created; extra = [] }
  in
  let user = Message.user ~id:"msg_user_par592b" ~time_created:0L "go" in
  let synthetic =
    Message.Synthetic
      {
        base = base "msg_syn_par592b" 5000L;
        text = "note";
        description = Some "note";
      }
  in
  let idle =
    Message.Idle
      { base = base "msg_idle_par592b" 6000L; outcome = "succeeded"; error = None }
  in
  let assistant =
    step ~id:"msg_step_par592b" ~created:10000L ~streamed:11000L
      ~completed:12000L ~output:10.
  in
  (* synthetic before the marker: the marker clears the anchor,
     so duration runs from the step's own creation *)
  let duration, _ =
    metrics [ user; synthetic; idle; assistant ] "msg_step_par592b"
  in
  check "synthetic before idle duration" (duration = Some 2000);
  (* the same messages with the marker first: the synthetic is
     the turn's input anchor *)
  let duration, _ =
    metrics [ user; idle; synthetic; assistant ] "msg_step_par592b"
  in
  check "synthetic after idle duration" (duration = Some 7000)

(* --- footer duration: an input anchor at/after completion
       hides the segment (SessionTurn.duration = 0) --- *)
let () =
  let render user_time assistant_id =
    Tui_message.render_messages ~color:false ~width:80
      [
        Message.user
          ~id:("msg_user_" ^ assistant_id)
          ~time_created:user_time "go";
        step ~id:assistant_id ~created:1000L ~streamed:2500L
          ~completed:3000L ~output:10.;
      ]
    |> String.concat "\n"
  in
  let late = render 5000L "msg_step_par592c" in
  check "footer late anchor keeps agent/model"
    (contains late "Build \u{00b7} p/m");
  check "footer late anchor hides duration"
    (not (contains late "2.0s"));
  let normal = render 0L "msg_step_par592d" in
  check "footer normal anchor shows duration" (contains normal "3.0s")

(* --- reasoning group: expanded streaming title keeps its
       own "+ "; completed expanded takes the "-" icon --- *)
let () =
  let reasoning ~created ~completed =
    Message.Reasoning
      {
        text = "**Plan + build**\n\nbody";
        native = None;
        time_created = created;
        time_completed = completed;
      }
  in
  let render id part =
    Tui_message.render_messages ~color:false ~animations:false ~width:80
      ~verbosity:Tui_message.Medium
      ~expanded_groups:[ id ^ ":0" ]
      [
        Message.assistant ~id ~agent:"build" ~model ~time_created:0L
          [ part ];
      ]
  in
  let streaming =
    render "msg_reason_par592a"
      (reasoning ~created:(Some 0L) ~completed:None)
    |> String.concat "\n"
  in
  check "expanded streaming title intact"
    (contains streaming "Thinking: Plan + build");
  check "expanded streaming title not rewritten"
    (not (contains streaming "Plan - build"));
  let completed_lines =
    render "msg_reason_par592b"
      (reasoning ~created:(Some 0L) ~completed:(Some 1500L))
  in
  check "expanded completed icon"
    (List.exists
       (fun line -> contains line "- Thought")
       completed_lines);
  check "expanded completed drops title from header"
    (List.exists
       (fun line -> line = "   - Thought \u{00b7} 1.5s")
       completed_lines)

(* --- pinned rescan edges --- *)
let () =
  (* activity-summary.ts counts order: command, edit, thought,
     read, tool, instruction; only finished work counts *)
  let tool id name =
    Message.Tool
      {
        id;
        name;
        executed = None;
        native = None;
        state = Message.Completed { input = []; content = []; metadata = None };
        time_created = 0L;
        time_ran = None;
        time_completed = Some 1000L;
      }
  in
  let rendered =
    Tui_message.render_messages ~color:false ~width:80
      [
        Message.assistant ~id:"msg_act_par592" ~agent:"build" ~model
          ~time_created:0L
          [
            tool "tool-shell-par592" "shell";
            tool "tool-read-par592" "read";
            Message.Reasoning
              {
                text = "thinking";
                native = None;
                time_created = Some 0L;
                time_completed = Some 1000L;
              };
            text_part;
          ];
      ]
    |> String.concat "\n"
  in
  check "activity label order"
    (contains rendered "1 command, 1 thought, 1 read");
  (* grouping/session.ts partPath: question always stands alone,
     even at low verbosity, closing the activity run *)
  let rendered =
    Tui_message.render_messages ~color:false ~width:80
      [
        Message.assistant ~id:"msg_q_par592" ~agent:"build" ~model
          ~time_created:0L
          [
            tool "tool-read2-par592" "read";
            Message.Tool
              {
                id = "tool-q-par592";
                name = "question";
                executed = None;
                native = None;
                state =
                  Message.Completed
                    {
                      input =
                        [
                          ( "questions",
                            Message.Array
                              [
                                Message.Object
                                  [ ("question", Message.String "Which?") ];
                              ] );
                        ];
                      content = [];
                      metadata = None;
                    };
                time_created = 0L;
                time_ran = None;
                time_completed = Some 1000L;
              };
          ];
      ]
    |> String.concat "\n"
  in
  check "question closes activity" (contains rendered "1 read");
  check "question stands alone" (contains rendered "Asked 1 question");
  print_endline "test_par592 ok"
