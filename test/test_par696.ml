(* par696: transcript render-cache params completeness for the
   summary-span / timeline-anchor caches vs opencode v2.6.6
   (source read as text only via git show v2.6.6:<path>, never
   compiled or run: routes/session/index.tsx AssistantFooter +
   Subagent, anchors.ts, group-view.tsx).

   Gap fixed: group_summary_spans and timeline_anchors cache
   their row offsets per (messages, key), but the key omitted
   height inputs the app passes them -- tps, the model catalog
   names, and subagent costs.  AssistantFooter word-wraps
   (paddingLeft 3 <text>: "Build - <model> - <duration> -
   <tps> tok/s"), the limit notice and model-switched row wrap
   on the catalog name, and the Subagent InlineToolRow wraps
   on its model/cost suffix, so at a narrow content width a
   catalog landing, a tps toggle, or a child cost ticking up
   grows a chunk by a row while the cached spans/anchors kept
   the old offsets (sticky header / click / jump targets one
   row off) until an unrelated key part changed.  The main
   per-message cache already carries these as external inputs
   (par608/par632); the span/anchor keys now do too.  The
   footer copy icon (user-requested addition, always on in
   the app body render) likewise wraps the footer, so the
   span/anchor/row projections take copy_icons like the body
   render instead of silently rendering without it. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par696: " ^ name)

let model : Message.model_ref =
  { providerID = "p696"; id = "m696"; variant = None }

(* A settled assistant step (footer entry) followed by a
   reasoning group: the group's span/anchor row is the probe
   for the first chunk's height.  Content width 24 on an
   80-wide terminal, so the footer shows model (and duration
   / tps when present) but wraps at 21 cells. *)
let messages_with first =
  [
    first;
    Message.assistant ~id:"msg_think_par696" ~agent:"build" ~model
      ~time_created:2000L ~time_completed:2000L ~finish:"stop"
      [
        Message.Reasoning
          {
            text = "thinking696";
            native = None;
            time_created = Some 2000L;
            time_completed = Some 2000L;
          };
      ];
  ]

let span_offset ?tps ?model_names ?subagent_costs ?copy_icons messages =
  Tui_message.group_summary_spans ~color:false ~width:24
    ~terminal_width:80 ~verbosity:Tui_message.Medium ?tps ?model_names
    ?subagent_costs ?copy_icons messages
  |> List.find_opt (fun (span : Tui_message.summary_span) ->
         span.span_level = 0)
  |> Option.map (fun (span : Tui_message.summary_span) -> span.span_offset)

let anchor_row ?tps ?model_names ?subagent_costs ?copy_icons messages =
  Tui_message.timeline_anchors ~color:false ~width:24 ~terminal_width:80
    ~verbosity:Tui_message.Medium ?tps ?model_names ?subagent_costs
    ?copy_icons messages
  |> List.find_opt (fun (anchor : Tui_message.timeline_anchor) ->
         anchor.anchor_message_id = "msg_think_par696")
  |> Option.map (fun (anchor : Tui_message.timeline_anchor) ->
         anchor.anchor_row)

let step ?tokens ?time_streamed id content =
  Message.assistant ~id ~agent:"build" ~model ~time_created:1000L
    ~time_completed:1000L ~finish:"stop" ?tokens ?time_streamed content

let text_step id = step id [ Message.Text { text = "done696"; native = None } ]

(* --- catalog name landing grows the footer by a wrapped row --- *)
let () =
  let messages = messages_with (text_step "msg_step_par696a") in
  let before_span = span_offset messages in
  let before_anchor = anchor_row messages in
  let names = [ ("p696", "m696", "Long Catalog Name 696") ] in
  let after_span = span_offset ~model_names:names messages in
  let after_anchor = anchor_row ~model_names:names messages in
  check "catalog span present" (before_span <> None && after_span <> None);
  check "catalog name shifts span by wrapped footer row"
    (after_span = Option.map (fun n -> n + 1) before_span);
  check "catalog name shifts anchor by wrapped footer row"
    (after_anchor = Option.map (fun n -> n + 1) before_anchor);
  (* and back: dropping the catalog restores the old offsets *)
  check "catalog removal restores span" (span_offset messages = before_span);
  check "catalog removal restores anchor"
    (anchor_row messages = before_anchor)

(* --- tps toggle grows the footer by a wrapped row --- *)
let () =
  let tokens : Message.tokens =
    {
      input = 10.;
      output = 100.;
      reasoning = 0.;
      cache_read = 0.;
      cache_write = 0.;
    }
  in
  let messages =
    messages_with
      (step ~tokens ~time_streamed:2000L "msg_step_par696b"
         [ Message.Text { text = "done696"; native = None } ])
  in
  let off_span = span_offset ~tps:false messages in
  let off_anchor = anchor_row ~tps:false messages in
  let on_span = span_offset ~tps:true messages in
  let on_anchor = anchor_row ~tps:true messages in
  check "tps span present" (off_span <> None && on_span <> None);
  check "tps shifts span by wrapped footer row"
    (on_span = Option.map (fun n -> n + 1) off_span);
  check "tps shifts anchor by wrapped footer row"
    (on_anchor = Option.map (fun n -> n + 1) off_anchor)

(* --- subagent cost ticking up grows its row by a wrap --- *)
let () =
  let tool : Message.assistant_content =
    Message.Tool
      {
        id = "call_par696";
        name = "task";
        executed = None;
        native = None;
        state =
          Message.Completed
            {
              input =
                [
                  ("description", Message.String "probe696");
                  ("agent", Message.String "general");
                ];
              content = [ Message.ToolText { text = "ok" } ];
              metadata =
                Some [ ("sessionID", Message.String "ses_child_par696") ];
            };
        time_created = 1000L;
        time_ran = None;
        time_completed = Some 1000L;
      }
  in
  let messages = messages_with (step "msg_step_par696c" [ tool ]) in
  let before_span = span_offset ~subagent_costs:[] messages in
  let before_anchor = anchor_row ~subagent_costs:[] messages in
  let costs = [ ("ses_child_par696", 1234.5) ] in
  let after_span = span_offset ~subagent_costs:costs messages in
  let after_anchor = anchor_row ~subagent_costs:costs messages in
  check "cost span present" (before_span <> None && after_span <> None);
  check "subagent cost shifts span by wrapped row"
    (after_span = Option.map (fun n -> n + 1) before_span);
  check "subagent cost shifts anchor by wrapped row"
    (after_anchor = Option.map (fun n -> n + 1) before_anchor)

(* --- copy icon grows the footer by a wrapped row --- *)
let () =
  let messages = messages_with (text_step "msg_step_par696d") in
  let before_span = span_offset ~copy_icons:false messages in
  let before_anchor = anchor_row ~copy_icons:false messages in
  let after_span = span_offset ~copy_icons:true messages in
  let after_anchor = anchor_row ~copy_icons:true messages in
  check "copy span present" (before_span <> None && after_span <> None);
  check "copy icon shifts span by wrapped footer row"
    (after_span = Option.map (fun n -> n + 1) before_span);
  check "copy icon shifts anchor by wrapped footer row"
    (after_anchor = Option.map (fun n -> n + 1) before_anchor)

(* --- pin: unchanged params keep hitting the caches --- *)
let () =
  let messages = messages_with (text_step "msg_step_par696e") in
  let names = [ ("p696", "m696", "Long Catalog Name 696") ] in
  let first = span_offset ~model_names:names ~copy_icons:true messages in
  let second = span_offset ~model_names:names ~copy_icons:true messages in
  check "same params same span" (first = second);
  let first = anchor_row ~model_names:names ~copy_icons:true messages in
  let second = anchor_row ~model_names:names ~copy_icons:true messages in
  check "same params same anchor" (first = second)
