(* par640: transcript render-cache frame input for a reasoning
   group that still spins on a settled assistant vs opencode
   v2.6.6 (source read as text only, never compiled or run:
   routes/session/group-view.tsx reasoning group,
   grouping/session.ts projectEntries).

   Gap fixed: with thinking hidden, the reasoning group spins
   while not completed, and build_nodes completes it only when
   a later row closes it or every thought carries
   time.completed.  A settled assistant (message
   time.completed set, no terminal footer or other row after
   the group) whose reasoning part has no time.completed
   therefore keeps the Thinking spinner, but message_static
   treated the chunk as settled (reasoning time.completed or
   message time.completed), and external_digest's spin_part
   only covered tool parts, so the per-message render cache
   froze the spinner glyph at its first frame (the par628
   settled-tool case, one row over).  The chunk params of an
   assistant carrying a non-empty reasoning part without
   time.completed now carry the frame while animations are on
   and thinking is hidden; ordinary settled reasoning still
   cache-hits across frames. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par640: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let model : Message.model_ref =
  { providerID = "prov640"; id = "mod640"; variant = None }

let reasoning time_completed : Message.assistant_content =
  Message.Reasoning
    {
      text = "**Planning**\n\nbody";
      native = None;
      time_created = Some 1000L;
      time_completed;
    }

(* Settled (message time.completed set) but no finish, so no
   terminal footer row closes the reasoning group at the tail. *)
let assistant id content =
  Message.assistant ~id ~agent:"build" ~model ~time_created:1000L
    ~time_completed:3000L content

let render ?animations ~frame messages =
  Tui_message.render_messages ~color:false ~width:80 ~frame ?animations
    ~verbosity:Tui_message.Medium messages
  |> String.concat "\n"

(* --- settled assistant, reasoning without time.completed at
   the tail: group completed=false, Thinking spinner stays --- *)
let () =
  let messages =
    [
      Message.user ~id:"msg_user_par640a" ~time_created:0L "go";
      assistant "msg_step_par640a" [ reasoning None ];
    ]
  in
  let first = render ~frame:1 messages in
  check "reasoning group renders Thinking spinner"
    (contains first "Thinking");
  let miss_before = !Tui_message.dbg_miss in
  let same = render ~frame:1 messages in
  check "same frame identical" (same = first);
  check "same frame cache-hits" (!Tui_message.dbg_miss = miss_before);
  let next = render ~frame:2 messages in
  check "spinner advances with frame" (next <> first)

(* --- pin: reasoning with time.completed is ordinary settled
   history and still cache-hits across frames --- *)
let () =
  let messages =
    [
      Message.user ~id:"msg_user_par640b" ~time_created:0L "go";
      assistant "msg_step_par640b" [ reasoning (Some 2000L) ];
    ]
  in
  let first = render ~frame:1 messages in
  check "completed reasoning renders Thought"
    (contains first "Thought" && not (contains first "Thinking"));
  let miss_before = !Tui_message.dbg_miss in
  let next = render ~frame:2 messages in
  check "settled reasoning identical across frames" (next = first);
  check "settled reasoning cache-hit across frames"
    (!Tui_message.dbg_miss = miss_before)

(* --- pin: animations off carries no frame input, so even the
   spinning shape cache-hits across frames --- *)
let () =
  let messages =
    [
      Message.user ~id:"msg_user_par640c" ~time_created:0L "go";
      assistant "msg_step_par640c" [ reasoning None ];
    ]
  in
  let first = render ~animations:false ~frame:1 messages in
  let miss_before = !Tui_message.dbg_miss in
  let next = render ~animations:false ~frame:2 messages in
  check "animations off identical across frames" (next = first);
  check "animations off cache-hit across frames"
    (!Tui_message.dbg_miss = miss_before)
