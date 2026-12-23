(* par660: turn-usage summary hover vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/tui/src/routes/session/index.tsx TurnTokenUsage).

   Gap fixed: the debug.turn_tokens summary row carries its own
   hover signal upstream -- the summary <text> fg is
   theme.text.base while the pointer is over the row and
   theme.text.muted at rest, so the "+/-" sign, the bold
   "Tokens" label and the counts take text.base, while the
   cache-bust segment keeps its warning fg (a nested span) and
   the expanded per-step table below the row never hovers.
   The replica had group-header (par652) and compaction
   divider (par656) hover only: turn-usage spans were excluded
   from the mouse hit test and the summary kept its resting
   color under the pointer.  The turn-usage disclosure key now
   rides the same hover plumbing; its key names the turn's
   first step while the row paints in the flushing message's
   chunk, so the render cache carries the hover on that chunk
   by entry, not by key owner. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par660: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let theme = Tui_theme.default
let styled fg text = Tui_theme.style ~fg text
let bold fg text = Tui_theme.style ~fg ~bold:true text
let warning = theme.Tui_theme.text_feedback_warning.base

let model : Message.model_ref =
  { providerID = "anthropic"; id = "claude"; variant = None }

let tokens ~input ~output ~cache_read : Message.tokens =
  { input; output; reasoning = 0.; cache_read; cache_write = 0. }

let step ~id ~finish ~tokens text =
  Message.assistant ~id ~agent:"build" ~model ~finish ~tokens
    ~time_created:0L ~time_completed:1000L
    [ Message.Text { text; native = None } ]

(* two steps, the second busting the first's cache, closed by
   an idle marker: the summary row paints in the idle chunk,
   its key names msg660a *)
let messages () =
  [
    Message.user ~id:"msg660u" ~time_created:0L "go";
    step ~id:"msg660a" ~finish:"tool-calls"
      ~tokens:(tokens ~input:100. ~output:10. ~cache_read:5000.) "first";
    step ~id:"msg660b" ~finish:"done660"
      ~tokens:(tokens ~input:4000. ~output:10. ~cache_read:1000.) "done";
    Message.idle "completed";
  ]

let render ?hovered_key ?(expanded_groups = []) messages =
  Tui_message.render_messages ~color:true ~width:100
    ~turn_tokens:Tui_message.Turn_tokens_on ~expanded_groups ?hovered_key
    messages
  |> String.concat "\n"

(* --- key classification / owner --- *)

let () =
  check "turn usage transcript hover key"
    (Tui_message.is_transcript_hover_key "turn-usage:msg660a");
  check "turn usage not a group header"
    (not (Tui_message.is_group_hover_key "turn-usage:msg660a"));
  check "activity still hovers"
    (Tui_message.is_transcript_hover_key "activity:msg1:0");
  check "compaction still hovers"
    (Tui_message.is_transcript_hover_key "compaction:msg1");
  check "subagent does not hover"
    (not (Tui_message.is_transcript_hover_key "subagent:ses1"));
  check "bare turn-usage prefix does not hover"
    (not (Tui_message.is_transcript_hover_key "turn-usage:"));
  (* the key names the first step, not the painting chunk *)
  check "turn usage has no key owner"
    (Tui_message.hover_owner_message "turn-usage:msg660a" = None)

(* --- summary paint: base under the pointer, warning segment
   and resting paint unchanged, cache follows both ways --- *)

let () =
  let messages = messages () in
  let resting = render messages in
  check "resting sign muted"
    (contains resting (styled theme.text_muted "+ "));
  check "resting label muted bold"
    (contains resting (bold theme.text_muted "Tokens"));
  check "resting counts muted"
    (contains resting
       (styled theme.text_muted
          ": 2 steps \u{00b7} latest: 4,010 new \u{00b7} 1,000 cached \
           (20%) \u{00b7} 5,010 total"));
  check "resting warning segment"
    (contains resting
       (styled warning " \u{00b7} ! 1 likely cache bust"));
  check "resting not base"
    (not (contains resting (bold theme.text_base "Tokens")));
  let hovered = render ~hovered_key:"turn-usage:msg660a" messages in
  check "hovered sign base"
    (contains hovered (styled theme.text_base "+ "));
  check "hovered label base bold"
    (contains hovered (bold theme.text_base "Tokens"));
  check "hovered counts base"
    (contains hovered
       (styled theme.text_base
          ": 2 steps \u{00b7} latest: 4,010 new \u{00b7} 1,000 cached \
           (20%) \u{00b7} 5,010 total"));
  check "hovered warning segment keeps warning fg"
    (contains hovered
       (styled warning " \u{00b7} ! 1 likely cache bust")
    && not
         (contains hovered
            (styled theme.text_base " \u{00b7} ! 1 likely cache bust")));
  check "hovered label not muted"
    (not (contains hovered (bold theme.text_muted "Tokens")));
  (* leaving the row restores the resting color: the cached
     idle chunk must not keep the hover paint *)
  let resting_again = render messages in
  check "resting again after hover"
    (resting_again = resting
    && not (contains resting_again (bold theme.text_base "Tokens")));
  (* another turn's key does not light this row *)
  let other = render ~hovered_key:"turn-usage:other660" messages in
  check "other key resting" (other = resting)

(* --- expanded: the summary row hovers, the table does not --- *)

let () =
  let messages = messages () in
  let expanded_groups = [ Tui_message.turn_usage_key "msg660a" ] in
  let hovered =
    render ~hovered_key:"turn-usage:msg660a" ~expanded_groups messages
  in
  check "expanded hovered sign base"
    (contains hovered (styled theme.text_base "- "));
  check "expanded hovered label base"
    (contains hovered (bold theme.text_base "Tokens"));
  (* step column pads to "tool-call" + 2 *)
  check "table row stays muted"
    (contains hovered (styled theme.text_muted "done660    ")
    && not (contains hovered (styled theme.text_base "done660    ")))

(* --- legacy history (no idle): the terminal step flushes and
   paints the row, the key still names the first step --- *)

let () =
  let messages =
    [
      Message.user ~id:"msg660u" ~time_created:0L "go";
      step ~id:"msg660a" ~finish:"tool-calls"
        ~tokens:(tokens ~input:100. ~output:10. ~cache_read:0.) "first";
      step ~id:"msg660b" ~finish:"stop"
        ~tokens:(tokens ~input:200. ~output:10. ~cache_read:0.) "done";
    ]
  in
  let resting = render messages in
  let hovered = render ~hovered_key:"turn-usage:msg660a" messages in
  check "legacy hovered label base"
    (contains hovered (bold theme.text_base "Tokens"));
  check "legacy resting again after hover" (render messages = resting)

(* --- app mouse flow: Drag over the summary row sets the
   hover, Drag away clears it, painted frame follows --- *)

let () =
  let session = Session.create_new ~title:"Alpha" () in
  Session.add_user session "go";
  List.iter
    (fun message -> ignore (Session.add_message session message))
    (List.tl (messages ()));
  let tui =
    Tui.create ~model:"m" ~provider:"test" ~directory:"/tmp/proj"
      ~color_enabled:true ~debug_turn_tokens:"on" session
  in
  let app = Tui_app.create ~width:100 ~height:40 tui in
  let lines =
    Tui_app.render_lines ~color:false ~width:100 ~height:40 app
  in
  let row =
    let rec find i = function
      | [] -> failwith "par660: turn-usage row not found"
      | line :: rest ->
          if contains line "+ Tokens:" then i else find (i + 1) rest
    in
    find 0 lines
  in
  let mouse x y = `Mouse (`Drag, (x, y), []) in
  let app, _ = Tui_app.step_term_event app (mouse 10 row) in
  check "hover key set"
    (app.transcript_hovered = Some "turn-usage:msg660a");
  let painted =
    Tui_app.render_lines ~color:true ~width:100 ~height:40 app
    |> String.concat "\n"
  in
  check "frame hovered base"
    (contains painted (bold theme.text_base "Tokens"));
  let app, _ = Tui_app.step_term_event app (mouse 10 (row + 3)) in
  check "hover cleared off row" (app.transcript_hovered = None);
  let painted =
    Tui_app.render_lines ~color:true ~width:100 ~height:40 app
    |> String.concat "\n"
  in
  check "frame resting muted"
    (not (contains painted (bold theme.text_base "Tokens")));
  print_endline "par660 ok"
