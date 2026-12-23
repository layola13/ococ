(* par632: transcript render-cache external inputs of a group
   that spans assistant messages vs opencode v2.6.6 (source read
   as text only, never compiled or run:
   routes/session/grouping/session.ts projectEntries +
   group-view.tsx ExplorationGroup/ActivityGroup,
   routes/session/index.tsx Subagent row).

   Gap fixed: grouping flattens entries across messages, so a
   group node renders in the chunk of its first entry's message
   while its header/children can read external inputs belonging
   to later messages in the group -- the exploration spinner
   (a later tool part with no time.completed), a subagent row's
   child cost, a permission-pending row's warning color.  The
   per-message render cache keyed those external inputs only on
   the chunk owner's own message, so the owner chunk froze the
   spinner glyph / cost / color at its first render (the par628
   settled-but-spinning case, one message over).  A chunk's
   params now carry the external digest of every distinct
   message whose entries render in that chunk; ordinary settled
   chunks still cache-hit, and the params-digest cache key
   (d03b01b5) is untouched. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par632: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let model : Message.model_ref =
  { providerID = "prov632"; id = "mod632"; variant = None }

let tool ?(time_completed = Some 2000L) id name state :
    Message.assistant_content =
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

let read_tool ?time_completed id path =
  tool ?time_completed id "read"
    (Message.Completed
       {
         input = [ ("path", Message.String path) ];
         content = [ Message.ToolText { text = "body" } ];
         metadata = None;
       })


(* no time_completed/finish: no footer entry, so the tool run
   groups across the two assistant messages *)
let assistant_open id content =
  Message.assistant ~id ~agent:"build" ~model ~time_created:1000L content

let render ?verbosity ?expanded_groups ?subagent_costs ?pending_tools
    ?(color = false) ~frame messages =
  Tui_message.render_messages ~color ~width:80 ~frame ?verbosity
    ?expanded_groups ?subagent_costs ?pending_tools messages
  |> String.concat "\n"

(* --- exploration group spanning two assistant messages: the
   second read has no time.completed, so group-view completed()
   is false and the header (in the first message's chunk) spins
   --- *)
let () =
  let messages =
    [
      Message.user ~id:"msg_user_par632a" ~time_created:0L "go";
      Message.assistant ~id:"msg_step1_par632a" ~agent:"build" ~model
        ~time_created:1000L [ read_tool "tool_632a" "a.txt" ];
      Message.assistant ~id:"msg_step2_par632a" ~agent:"build" ~model
        ~time_created:1000L
        [ read_tool ~time_completed:None "tool_632b" "b.txt" ];
    ]
  in
  let first =
    render ~verbosity:Tui_message.Medium ~frame:1 messages
  in
  check "cross-message exploration renders Exploring"
    (contains first "Exploring:");
  let miss_before = !Tui_message.dbg_miss in
  let same = render ~verbosity:Tui_message.Medium ~frame:1 messages in
  check "same frame identical" (same = first);
  check "same frame cache-hits" (!Tui_message.dbg_miss = miss_before);
  let next = render ~verbosity:Tui_message.Medium ~frame:2 messages in
  check "group spinner advances with frame" (next <> first)

(* --- subagent child cost in an expanded activity group: the
   subagent row renders in the first message's chunk, its cost
   is an external input of the second message --- *)
let () =
  let subagent =
    tool "tool_632c" "subagent"
      (Message.Completed
         {
           input =
             [
               ("description", Message.String "look around");
               ("agent", Message.String "general");
             ];
           content = [ Message.ToolText { text = "done" } ];
           metadata =
             Some [ ("sessionID", Message.String "ses_child_par632") ];
         })
  in
  let messages =
    [
      Message.user ~id:"msg_user_par632b" ~time_created:0L "go";
      assistant_open "msg_step1_par632b" [ read_tool "tool_632d" "a.txt" ];
      assistant_open "msg_step2_par632b" [ subagent ];
    ]
  in
  let expanded_groups = [ "activity:msg_step1_par632b:0" ] in
  let first =
    render ~verbosity:Tui_message.Low ~expanded_groups
      ~subagent_costs:[ ("ses_child_par632", 0.01) ]
      ~frame:1 messages
  in
  check "subagent row renders in expanded group"
    (contains first "look around");
  check "first child cost shown" (contains first "$0.01");
  let next =
    render ~verbosity:Tui_message.Low ~expanded_groups
      ~subagent_costs:[ ("ses_child_par632", 0.02) ]
      ~frame:1 messages
  in
  check "child cost tick re-renders the group chunk"
    (contains next "$0.02" && not (contains next "$0.01"))

(* --- permission-pending row partitioned below a collapsed
   activity group: its warning color is an external input of
   the second message, painted in the first message's chunk --- *)
let () =
  let generic =
    tool "tool_632e" "custom_632"
      (Message.Completed
         { input = []; content = []; metadata = None })
  in
  let messages =
    [
      Message.user ~id:"msg_user_par632c" ~time_created:0L "go";
      assistant_open "msg_step1_par632c" [ read_tool "tool_632f" "a.txt" ];
      assistant_open "msg_step2_par632c" [ generic ];
    ]
  in
  let plain =
    render ~verbosity:Tui_message.Low ~color:true
      ~pending_tools:[ ("tool_632e", false) ]
      ~frame:1 messages
  in
  check "pending row renders below the group"
    (contains plain "custom_632");
  let warned =
    render ~verbosity:Tui_message.Low ~color:true
      ~pending_tools:[ ("tool_632e", true) ]
      ~frame:1 messages
  in
  check "warning toggle re-renders the group chunk" (warned <> plain)

(* --- pin: a settled cross-message exploration group still
   cache-hits across frames (the frame input must not defeat
   the cache) --- *)
let () =
  let messages =
    [
      Message.user ~id:"msg_user_par632d" ~time_created:0L "go";
      assistant_open "msg_step1_par632d" [ read_tool "tool_632g" "a.txt" ];
      assistant_open "msg_step2_par632d" [ read_tool "tool_632h" "b.txt" ];
    ]
  in
  let first =
    render ~verbosity:Tui_message.Medium ~frame:1 messages
  in
  check "settled group renders Explored" (contains first "Explored:");
  let miss_before = !Tui_message.dbg_miss in
  let next = render ~verbosity:Tui_message.Medium ~frame:2 messages in
  check "settled group identical across frames" (next = first);
  check "settled group cache-hits across frames"
    (!Tui_message.dbg_miss = miss_before)
