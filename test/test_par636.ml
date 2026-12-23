(* par636: transcript timeline-anchor geometry vs opencode
   v2.6.6 (source read as text only, never compiled or run:
   routes/session/anchors.ts createTimelineAnchors,
   routes/session/index.tsx InlineTool + Subagent).

   Gap fixed: the original anchors read live node geometry
   (anchor.node.y / height), so they always reflect the rows
   currently mounted.  InlineTool shows a tool part's expanded
   error only while it is not running (!props.running &&
   status === "error"), and a subagent row is running while its
   child session runs: a failed call whose error the reader
   expanded, whose child then resumed (a continuation) and
   stopped again, regains its error line(s) the moment the
   child stops -- with the parent message itself unchanged.  The replica's timeline_anchors
   single-entry cache keyed its height inputs (width, verbosity,
   grouping, thinking, markdown, expanded, fold, diff, find
   found, directory, turn tokens, pending tools, terminal
   width) but not subagent_running -- the input the sibling
   group_summary_spans cache already carries for exactly this
   suppression -- so after the child stopped, anchors kept the
   suppressed height and every later anchor row sat one error
   line too high until some unrelated key input changed.  The
   running set now rides in the anchor cache key too. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par636: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let model : Message.model_ref =
  { providerID = "prov636"; id = "mod636"; variant = None }

let child = "ses_child_par636"

let failed_subagent : Message.assistant_content =
  Message.Tool
    {
      id = "tool_636";
      name = "subagent";
      executed = None;
      native = None;
      state =
        Message.Error
          {
            input =
              [
                ("description", Message.String "probe the thing");
                ("agent", Message.String "general");
              ];
            error =
              {
                Message.type_ = "unknown";
                message = "child blew up par636";
                status = None;
                retryAfterMs = None;
                response_body = None;
              };
            content = None;
            metadata = Some [ ("sessionID", Message.String child) ];
          };
      time_created = 1000L;
      time_ran = None;
      time_completed = Some 2000L;
    }

let messages =
  [
    Message.assistant ~id:"msg_636a" ~agent:"build" ~model
      ~time_created:1000L [ failed_subagent ];
    Message.assistant ~id:"msg_636b" ~agent:"build" ~model
      ~time_created:3000L
      [ Message.Text { text = "aftermath par636"; native = None } ];
  ]

let render subagent_running =
  Tui_message.render_messages ~color:false
    ~verbosity:Tui_message.Medium
    ~expanded_groups:[ "error tool_636" ] ~subagent_running ~width:80
    messages
  |> String.concat "\n"

let anchors subagent_running =
  Tui_message.timeline_anchors ~color:false
    ~verbosity:Tui_message.Medium
    ~expanded_groups:[ "error tool_636" ] ~subagent_running ~width:80
    messages

let anchor_of anchors message_id part_id =
  List.find_opt
    (fun (anchor : Tui_message.timeline_anchor) ->
      anchor.anchor_target
      = Tui_message.Anchor_part { message_id; part_id })
    anchors

let () =
  (* paint: the error is suppressed while the child runs and
     shown once it stops, on the same parent message *)
  check "error suppressed while child runs"
    (not (contains (render [ child ]) "child blew up par636"));
  check "error shown after child stops"
    (contains (render []) "child blew up par636");
  (* anchors over the physically identical history list: the
     child stopping must grow the subagent anchor and push the
     following message's anchor down by the error line *)
  let running = anchors [ child ] in
  let stopped = anchors [] in
  let tool_running = anchor_of running "msg_636a" "tool_636" in
  let tool_stopped = anchor_of stopped "msg_636a" "tool_636" in
  let next_running = anchor_of running "msg_636b" "text:0" in
  let next_stopped = anchor_of stopped "msg_636b" "text:0" in
  (match (tool_running, tool_stopped, next_running, next_stopped) with
   | Some tr, Some ts, Some nr, Some ns ->
       check "subagent anchor grows when child stops"
         (ts.anchor_height > tr.anchor_height);
       check "following anchor pushed down by the error line"
         (ns.anchor_row - nr.anchor_row
          = ts.anchor_height - tr.anchor_height)
   | _ -> check "anchors present" false);
  (* and back: a child running again (continuation) shrinks it *)
  let running_again = anchors [ child ] in
  (match
     ( anchor_of running_again "msg_636a" "tool_636",
       anchor_of running_again "msg_636b" "text:0",
       tool_running,
       next_running )
   with
   | Some tr, Some nr, Some tr0, Some nr0 ->
       check "anchors shrink back while child runs again"
         (tr.anchor_height = tr0.anchor_height
          && nr.anchor_row = nr0.anchor_row)
   | _ -> check "anchors present again" false);
  print_endline "par636 ok"
