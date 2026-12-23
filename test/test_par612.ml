(* par612: transcript render-cache time/frame inputs vs opencode
   v2.6.6 (source read as text only, never compiled or run:
   routes/session/index.tsx AssistantRetry + Subagent row,
   message-parts.tsx InlineToolRow spinner).

   Gaps fixed:
   - AssistantRetry recomputes ceil((at - now) / 1000) on a 1s
     interval, so the footer countdown is a function of wall
     time, not of the message.  The replica's message_static
     ignored [retry], so a settled-content assistant chunk with
     a pending retry entered the completed-message render cache
     and the "Retrying in Ns" line froze at its first value
     until some unrelated param changed.  A retrying assistant
     now bypasses the cache like a running tool.
   - A completed subagent tool whose child session is still
     running renders a spinner (frame-dependent glyph).  The
     chunk's external digest carried the running flag but not
     the frame, so the cached chunk froze the spinner.  The
     digest now carries the frame while a child runs (and
     animations are on); the d03b01b5 params-digest cache key
     is untouched. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par612: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let model : Message.model_ref =
  { providerID = "prov612"; id = "mod612"; variant = None }

let render ?frame ?subagent_running messages =
  Tui_message.render_messages ~color:false ~width:80 ?frame
    ?subagent_running messages
  |> String.concat "\n"

(* --- retry countdown bypasses the completed-message cache --- *)
let () =
  let error : Message.error =
    {
      type_ = "provider.rate-limit";
      message = "slow down";
      status = Some 429;
      retryAfterMs = Some 60_000;
      response_body = None;
    }
  in
  let retry : Message.assistant_retry =
    {
      attempt = 2;
      at = Int64.add (Message.now_ms ()) 60_000L;
      error;
    }
  in
  let messages =
    [
      Message.user ~id:"msg_user_par612a" ~time_created:0L "go";
      Message.assistant ~id:"msg_step_par612a" ~agent:"build" ~model
        ~time_created:1000L ~retry
        [ Message.Text { text = "partial"; native = None } ];
    ]
  in
  let dynamic_before = !Tui_message.dbg_dynamic in
  let first = render messages in
  check "retry countdown renders" (contains first "Retrying in");
  check "retry chunk is dynamic on first render"
    (!Tui_message.dbg_dynamic > dynamic_before);
  let dynamic_after_first = !Tui_message.dbg_dynamic in
  let second = render messages in
  check "retry countdown still renders" (contains second "Retrying in");
  check "retry chunk re-renders instead of cache-hitting"
    (!Tui_message.dbg_dynamic > dynamic_after_first)

(* --- settled assistant without retry still caches --- *)
let () =
  let messages =
    [
      Message.user ~id:"msg_user_par612b" ~time_created:0L "go";
      Message.assistant ~id:"msg_step_par612b" ~agent:"build" ~model
        ~time_created:1000L ~time_completed:3000L ~finish:"stop"
        [ Message.Text { text = "done"; native = None } ];
    ]
  in
  ignore (render messages);
  let dynamic_before = !Tui_message.dbg_dynamic in
  let miss_before = !Tui_message.dbg_miss in
  let again = render messages in
  check "settled chunk renders" (contains again "done");
  check "settled chunk stays static"
    (!Tui_message.dbg_dynamic = dynamic_before);
  check "settled chunk cache-hits" (!Tui_message.dbg_miss = miss_before)

(* --- running subagent spinner frame is an external input --- *)
let () =
  let tool =
    Message.Tool
      {
        id = "tool_par612";
        name = "task";
        executed = None;
        native = None;
        state =
          Message.Completed
            {
              input =
                [
                  ("description", Message.String "probe");
                  ("agent", Message.String "general");
                ];
              content = [];
              metadata =
                Some [ ("sessionID", Message.String "ses_child_par612") ];
            };
        time_created = 0L;
        time_ran = None;
        time_completed = Some 2000L;
      }
  in
  let messages =
    [
      Message.user ~id:"msg_user_par612c" ~time_created:0L "go";
      Message.assistant ~id:"msg_step_par612c" ~agent:"build" ~model
        ~time_created:1000L ~time_completed:3000L ~finish:"stop" [ tool ];
    ]
  in
  let running = [ "ses_child_par612" ] in
  ignore (render ~frame:0 ~subagent_running:running messages);
  let miss_before = !Tui_message.dbg_miss in
  ignore (render ~frame:0 ~subagent_running:running messages);
  check "same frame cache-hits" (!Tui_message.dbg_miss = miss_before);
  ignore (render ~frame:1 ~subagent_running:running messages);
  check "next frame re-renders the spinner chunk"
    (!Tui_message.dbg_miss > miss_before);
  (* child finished: frame no longer matters *)
  ignore (render ~frame:2 ~subagent_running:[] messages);
  let miss_before = !Tui_message.dbg_miss in
  ignore (render ~frame:3 ~subagent_running:[] messages);
  check "finished subagent ignores frame"
    (!Tui_message.dbg_miss = miss_before)

let () = print_endline "par612 ok"
