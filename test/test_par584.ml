(* par584: transcript/message rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   routes/session/{group-view.tsx,rows.ts,activity-summary.ts},
   grouping/session.ts).

   Gap fixed: a permission-blocked tool was the only sibling
   after a nested reasoning/exploration subgroup inside an
   expanded low-verbosity activity group, yet the subgroup
   rendered completed ("Thought" / "Explored").  group-view.tsx
   Children completes a nested group only when the parent is
   completed, a later sibling is a group, or a later sibling
   entry is not permission-pending
   (slice(index + 1).some(next => next.type === "group" ||
   !isPending(next.entry, pending))), or (reasoning) every
   thought carries a completion stamp.  The replica's
   build_nodes treated any following entry as closing, with no
   knowledge of the pending set.  build_nodes now takes the
   pending tool ids and, below the top level only (top-level
   completion is projectEntries, where pending does not exempt),
   a pending entry does not close the previous subgroup.  The
   projection cache keys on the pending ids too, since node
   completion now depends on them. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par584: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let tool id name input =
  Message.Tool
    {
      id;
      name;
      executed = None;
      native = None;
      state = Message.Completed { input; content = []; metadata = None };
      time_created = 0L;
      time_ran = None;
      time_completed = None;
    }

let shell id = tool id "shell" [ ("command", Message.String "ls") ]

let read =
  tool "tool-read" "read" [ ("filePath", Message.String "a.txt") ]

let reasoning ?time_completed () =
  Message.Reasoning
    {
      text = "**Planning**\n\nbody";
      native = None;
      time_created = Some 1000L;
      time_completed;
    }

let text = Message.Text { text = "done"; native = None }

let assistant content =
  Message.assistant ~id:"msg_par584" ~agent:"build"
    ~model:{ Message.id = "m1"; providerID = "p1"; variant = None }
    ~time_created:0L content

let render ?(pending_tools = []) content =
  Tui_message.render_messages ~color:false ~width:80 ~frame:1
    ~expanded_groups:[ "activity:msg_par584:0" ] ~pending_tools
    [ assistant content ]
  |> String.concat "\n"

let () =
  (* activity [reasoning, shell(pending)]: the blocked shell is
     the only later sibling, so the reasoning subgroup is still
     live *)
  let rendered =
    render ~pending_tools:[ ("tool-shell", true) ]
      [ reasoning (); shell "tool-shell" ]
  in
  check "pending sibling keeps nested reasoning thinking"
    (contains rendered "Thinking: Planning");
  check "pending sibling does not complete reasoning"
    (not (contains rendered "Thought"));

  (* control: without the permission block the shell entry
     closes the subgroup *)
  let rendered = render [ reasoning (); shell "tool-shell" ] in
  check "plain sibling completes nested reasoning"
    (contains rendered "Thought: Planning"
    && not (contains rendered "Thinking"));

  (* two blocked tools after the subgroup: still live *)
  let rendered =
    render
      ~pending_tools:[ ("tool-shell", true); ("tool-shell2", true) ]
      [ reasoning (); shell "tool-shell"; shell "tool-shell2" ]
  in
  check "two pending siblings keep reasoning thinking"
    (contains rendered "Thinking: Planning"
    && not (contains rendered "Thought"));

  (* a non-pending entry after the blocked one closes it
     (some later sibling is not pending) *)
  let rendered =
    render ~pending_tools:[ ("tool-shell", true) ]
      [ reasoning (); shell "tool-shell"; shell "tool-shell2" ]
  in
  check "later plain sibling completes reasoning past pending"
    (contains rendered "Thought: Planning"
    && not (contains rendered "Thinking"));

  (* following text closes the whole activity group, so the
     subgroup completes through the parent even with the
     blocked tool between *)
  let rendered =
    render ~pending_tools:[ ("tool-shell", true) ]
      [ reasoning (); shell "tool-shell"; text ]
  in
  check "parent completion overrides pending sibling"
    (contains rendered "Thought: Planning"
    && not (contains rendered "Thinking"));

  (* a stamped thought is completed regardless of the blocked
     sibling (reasoningCompleted) *)
  let rendered =
    render ~pending_tools:[ ("tool-shell", true) ]
      [ reasoning ~time_completed:2000L (); shell "tool-shell" ]
  in
  check "stamped reasoning completes despite pending sibling"
    (contains rendered "Thought: Planning"
    && not (contains rendered "Thinking"));

  (* exploration subgroup: activity [read, shell(pending)] with
     no completion stamp on the read stays Exploring *)
  let rendered =
    render ~pending_tools:[ ("tool-shell", true) ]
      [ read; shell "tool-shell" ]
  in
  check "pending sibling keeps nested exploration exploring"
    (contains rendered "Exploring: 1 read");
  check "pending sibling does not complete exploration"
    (not (contains rendered "Explored"));

  (* control: unblocked shell closes the exploration subgroup *)
  let rendered = render [ read; shell "tool-shell" ] in
  check "plain sibling completes nested exploration"
    (contains rendered "Explored: 1 read"
    && not (contains rendered "Exploring"));

  print_endline "test_par584 ok"
