(* par628: transcript render-cache frame input for settled tools
   that still spin vs opencode v2.6.6 (source read as text only,
   never compiled or run: routes/session/message-parts.tsx
   InlineToolRow, routes/session/index.tsx InlineTool/GenericTool
   and the read/glob/grep/webfetch/websearch/write/subagent/
   question/skill rows, routes/session/group-view.tsx exploration
   group).

   Gap fixed: InlineToolRow shows the pending spinner whenever
   neither [complete] nor [failed] holds, and the exploration
   group spins while not completed (group not closed and some
   tool part has no time.completed).  A settled tool can satisfy
   both: a permission-denied generic tool (error, but denied, so
   not failed, and complete = status === "completed" is false),
   a completed read/glob/... whose headline input is empty, or a
   completed exploration tool with no time.completed at the
   transcript tail.  The replica rendered those spinners but
   message_static treated the chunk as settled, so the
   per-message render cache froze the spinner glyph at its first
   frame (the par612 subagent-child case, one row over).  The
   chunk params of an assistant carrying such a tool now carry
   the frame while animations are on; ordinary settled chunks
   still cache-hit, and the params-digest cache key (d03b01b5)
   is untouched. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par628: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let model : Message.model_ref =
  { providerID = "prov628"; id = "mod628"; variant = None }

let tool ?(time_completed = Some 2000L) id name state : Message.assistant_content =
  Message.Tool
    {
      id;
      name;
      executed = None;
      native = None;
      state;
      time_created = 1000L;
      time_ran = None;
      time_completed;
    }

let assistant id content =
  Message.assistant ~id ~agent:"build" ~model ~time_created:1000L
    ~time_completed:3000L ~finish:"stop" content

let render ?verbosity ~frame messages =
  Tui_message.render_messages ~color:false ~width:80 ~frame ?verbosity
    messages
  |> String.concat "\n"

(* A frame-dependent chunk re-renders when the frame advances and
   cache-hits within the same frame. *)
let check_spins name ?verbosity messages =
  let first = render ?verbosity ~frame:1 messages in
  let miss_before = !Tui_message.dbg_miss in
  let same = render ?verbosity ~frame:1 messages in
  check (name ^ ": same frame identical") (same = first);
  check (name ^ ": same frame cache-hits")
    (!Tui_message.dbg_miss = miss_before);
  let next = render ?verbosity ~frame:2 messages in
  check (name ^ ": spinner advances with frame") (next <> first)

(* --- denied generic tool: error but not failed, complete false,
   so InlineToolRow keeps the pending spinner --- *)
let () =
  let denied =
    tool "tool_628a" "custom_628"
      (Message.Error
         {
           input = [];
           error =
             {
               type_ = "permission";
               message = "user dismissed the permission request";
               status = None;
               retryAfterMs = None;
               response_body = None;
             };
           content = None;
           metadata = None;
         })
  in
  let messages =
    [
      Message.user ~id:"msg_user_par628a" ~time_created:0L "go";
      assistant "msg_step_par628a" [ denied ];
    ]
  in
  let first =
    render ~verbosity:Tui_message.High ~frame:1 messages
  in
  check "denied generic renders its pending label"
    (contains first "custom_628");
  check_spins "denied generic" ~verbosity:Tui_message.High messages

(* --- completed exploration tool without time.completed at the
   tail: group-view completed() is false, Exploring spins --- *)
let () =
  let read =
    tool ~time_completed:None "tool_628b" "read"
      (Message.Completed
         {
           input = [ ("path", Message.String "a.txt") ];
           content = [ Message.ToolText { text = "body" } ];
           metadata = None;
         })
  in
  let messages =
    [
      Message.user ~id:"msg_user_par628b" ~time_created:0L "go";
      (* no time_completed/finish on the message either: the
         exploration group is the transcript tail, not closed by
         a footer *)
      Message.assistant ~id:"msg_step_par628b" ~agent:"build" ~model
        ~time_created:1000L [ read ];
    ]
  in
  let first =
    render ~verbosity:Tui_message.Medium ~frame:1 messages
  in
  check "exploration group renders Exploring"
    (contains first "Exploring:");
  check_spins "exploration without time.completed"
    ~verbosity:Tui_message.Medium messages

(* --- settled tool with an empty headline input: complete is
   falsy, so the pending spinner stays --- *)
let () =
  let glob =
    tool "tool_628c" "glob"
      (Message.Completed
         { input = [ ("pattern", Message.String "") ]; content = []; metadata = None })
  in
  let messages =
    [
      Message.user ~id:"msg_user_par628c" ~time_created:0L "go";
      assistant "msg_step_par628c" [ glob ];
    ]
  in
  let first =
    render ~verbosity:Tui_message.High ~frame:1 messages
  in
  check "empty-pattern glob renders pending label"
    (contains first "Finding files");
  check_spins "empty-pattern glob" ~verbosity:Tui_message.High
    messages

(* --- pins: ordinary settled tools still cache-hit across
   frames (the frame input must not defeat the cache), including
   a failed generic tool and a denied tool whose complete input
   is present --- *)
let () =
  let settled =
    [
      tool "tool_628d" "read"
        (Message.Completed
           {
             input = [ ("path", Message.String "a.txt") ];
             content = [ Message.ToolText { text = "body" } ];
             metadata = None;
           });
      tool "tool_628e" "custom_628"
        (Message.Error
           {
             input = [];
             error =
               {
                 type_ = "tool";
                 message = "boom";
                 status = None;
                 retryAfterMs = None;
                 response_body = None;
               };
             content = None;
             metadata = None;
           });
    ]
  in
  let messages =
    [
      Message.user ~id:"msg_user_par628d" ~time_created:0L "go";
      assistant "msg_step_par628d" settled;
    ]
  in
  let first =
    render ~verbosity:Tui_message.Medium ~frame:1 messages
  in
  let miss_before = !Tui_message.dbg_miss in
  let next =
    render ~verbosity:Tui_message.Medium ~frame:2 messages
  in
  check "settled tools identical across frames" (next = first);
  check "settled tools cache-hit across frames"
    (!Tui_message.dbg_miss = miss_before)
