(* par576: transcript/message/tool rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   routes/session/{rows.ts,grouping/session.ts,group-view.tsx,
   activity-summary.ts,message-parts.tsx,index.tsx},
   util/{tool-display,collapse-tool-output}.ts).

   Gap fixed: a running compaction closed the transcript group
   before it.  rows.ts reduceSessionRows marks pending rows
   (running compactions and admitted inputs) closesPrevious:
   false, and grouping/session.ts projectEntries only completes
   a group when the next row is a group or closesPrevious is not
   false -- so a still-thinking activity/reasoning group keeps
   its "Thinking..." label and an exploration group without
   completion stamps stays "Exploring" while compaction runs,
   and the pending rows are moved after every closing row.  The
   replica completed a group whenever any row followed it, so
   the running compaction alone flipped it to "1 thought" /
   "Thought" / "Explored".  build_nodes now treats a running
   compaction entry as not closing the previous group (a later
   closing row still does, matching the pending-row move). *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par576: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let model : Message.model_ref =
  { providerID = "p"; id = "m"; variant = None }

let assistant ?time_completed content =
  Message.assistant ~id:"m1" ~agent:"build" ~model ~time_created:0L
    ?time_completed content

let reasoning ?time_completed text : Message.assistant_content =
  Message.Reasoning
    { text; native = None; time_created = Some 0L; time_completed }

let read_tool : Message.assistant_content =
  Message.Tool
    {
      id = "t1";
      name = "read";
      executed = None;
      native = None;
      state =
        Message.Completed
          {
            input = [ ("path", Message.String "a.txt") ];
            content = [];
            metadata = Some [];
          };
      time_created = 0L;
      time_ran = None;
      (* no completion stamp: group-view.tsx exploration
         completed falls back to the row's completed flag *)
      time_completed = None;
    }

let compaction status =
  Message.Compaction
    { base = Message.base ~id:"c1" ~time_created:0L (); reason = "manual"; status }

let running_compaction =
  compaction (Message.Compaction_running { summary = "" })

let completed_compaction =
  compaction
    (Message.Compaction_completed
       {
         model = None;
         credentialID = None;
         native_messages = None;
         native_extra = [];
         summary = "done";
         cost = None;
         tokens = None;
       })

let render ?(verbosity = Tui_message.Medium) messages =
  Tui_message.render_messages ~color:false ~animations:false ~verbosity
    ~thinking:Tui_message.Hide ~width:80 messages
  |> String.concat "\n"

let thinking = assistant [ reasoning "pondering" ]

(* Low verbosity: the activity summary stays busy while only a
   running compaction follows the unfinished thought. *)
let () =
  let text =
    render ~verbosity:Tui_message.Low [ thinking; running_compaction ]
  in
  check "activity running compaction keeps thinking"
    (contains text "Thinking\u{2026}" && not (contains text "1 thought"));
  check "activity running compaction row shown"
    (contains text "Compaction");
  let text =
    render ~verbosity:Tui_message.Low [ thinking; completed_compaction ]
  in
  check "activity completed compaction closes"
    (contains text "1 thought" && not (contains text "Thinking\u{2026}"));
  (* pending rows move after closing rows: a user message after
     the running compaction still closes the group *)
  let text =
    render ~verbosity:Tui_message.Low
      [ thinking; running_compaction; Message.user ~id:"u1" "next" ]
  in
  check "activity later user closes past running compaction"
    (contains text "1 thought");
  let text =
    render ~verbosity:Tui_message.Low
      [ thinking; running_compaction; running_compaction ]
  in
  check "activity two running compactions keep thinking"
    (contains text "Thinking\u{2026}" && not (contains text "1 thought"));
  (* a thought with its own completion stamp counts finished
     even though the group is not closed (isActive) *)
  let text =
    render ~verbosity:Tui_message.Low
      [
        assistant [ reasoning ~time_completed:5L "pondering" ];
        running_compaction;
      ]
  in
  check "activity stamped thought counts"
    (contains text "1 thought" && not (contains text "Thinking\u{2026}"))

(* Medium verbosity: reasoning and exploration group headers. *)
let () =
  let text = render [ thinking; running_compaction ] in
  check "reasoning running compaction keeps thinking"
    (contains text "Thinking" && not (contains text "Thought"));
  let text = render [ thinking; completed_compaction ] in
  check "reasoning completed compaction closes" (contains text "Thought");
  let text = render [ assistant [ read_tool ]; running_compaction ] in
  check "exploration running compaction keeps exploring"
    (contains text "Exploring: 1 read"
    && not (contains text "Explored: 1 read"));
  let text = render [ assistant [ read_tool ]; completed_compaction ] in
  check "exploration completed compaction closes"
    (contains text "Explored: 1 read");
  (* a following assistant text row is a closing row too *)
  let text =
    render
      [
        thinking;
        running_compaction;
        assistant [ Message.Text { text = "answer"; native = None } ];
      ]
  in
  check "reasoning later text closes past running compaction"
    (contains text "Thought" && contains text "answer")
