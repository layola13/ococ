(* par616: transcript/message rescan vs opencode v2.6.6 (source
   read as text only, never compiled or run:
   routes/session/{index.tsx,message-parts.tsx,group-view.tsx,
   activity-summary.ts,rows.ts,find.ts,gallery.ts,anchors.ts,
   message-navigation.ts,mount-budget.ts,history.ts},
   grouping/{session,tree}.ts, util/{tool-display,
   collapse-tool-output,locale}.ts, component/media/{model,
   strip}.ts/tsx, component/usage.tsx, core session/transfer.ts).

   No provable new 1:1 gap found in this lane: assistant footer
   and retry, switch/notice/skill/compaction/shell/user rows,
   reasoning and exploration/activity grouping, tool displays
   (generic/shell/read/glob/grep/web/subagent/execute/edit/
   patch/todo/question/skill/diagnostics), turn-token usage,
   find parts/pattern, gallery/media collection, export
   transcript and sanitize were rechecked item by item and
   matched (the ses_ mention click layer and the turn-usage Hit
   column remain the known settled items, not new findings).
   This test pins edge semantics probed in this lane that
   earlier lines did not pin; zero library change. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par616: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let model : Message.model_ref =
  { providerID = "prov616"; id = "mod616"; variant = None }

let tool ?(state = Message.Completed { input = []; content = []; metadata = None })
    id name =
  Message.Tool
    {
      id;
      name;
      executed = None;
      native = None;
      state;
      time_created = 0L;
      time_ran = None;
      time_completed = Some 2000L;
    }

let assistant ?time_completed content =
  Message.assistant ~id:"msg_par616" ~agent:"build" ~model
    ~time_created:0L ?time_completed content

let render ?verbosity content =
  Tui_message.render_messages ~color:false ~width:80 ~frame:1 ?verbosity
    [ assistant content ]
  |> String.concat "\n"

let execute_state status calls =
  let metadata =
    [
      ( "toolCalls",
        Message.Array
          (List.map
             (fun (name, call_status) ->
               Message.Object
                 [
                   ("tool", Message.String name);
                   ("status", Message.String call_status);
                 ])
             calls) );
    ]
  in
  match status with
  | `Streaming -> Message.Streaming { input = "{\"code\":\"x\"}" }
  | `Running ->
      Message.Running { input = []; metadata; data = None }
  | `Completed ->
      Message.Completed { input = []; content = []; metadata = Some metadata }
  | `Error ->
      Message.Error
        {
          input = [];
          error =
            {
              Message.type_ = "tool-error";
              message = "boom";
              status = None;
              retryAfterMs = None;
              response_body = None;
            };
          content = None;
          metadata = Some metadata;
        }

(* --- activity-summary.ts: execute counts finished nested calls,
   except while streaming, when its metadata is not read at all --- *)
let () =
  (* streaming: nested calls in metadata are ignored, so the
     label is the busy label, not a count *)
  let rendered =
    render
      [
        tool
          ~state:(execute_state `Streaming [ ("read", "completed") ])
          "tool-exec" "execute";
      ]
  in
  check "streaming execute busy label"
    (contains rendered "Preparing code");
  check "streaming execute counts no nested call"
    (not (contains rendered "1 read"));

  (* running: finished nested calls count (read separately),
     running and unknown-status calls do not, and the count
     label replaces the busy label while still active *)
  let rendered =
    render
      [
        tool
          ~state:
            (execute_state `Running
               [
                 ("read", "completed");
                 ("grep", "error");
                 ("shell", "running");
                 ("glob", "queued");
               ])
          "tool-exec" "execute";
      ]
  in
  check "running execute counts finished nested calls"
    (contains rendered "1 read, 1 tool");
  check "running execute count hides busy label"
    (not (contains rendered "Running code"));

  (* completed with only running nested calls: no finished call
     to count, so the execute counts as itself *)
  let rendered =
    render
      [
        tool
          ~state:(execute_state `Completed [ ("read", "running") ])
          "tool-exec" "execute";
      ]
  in
  check "completed execute with no finished call counts itself"
    (contains rendered "1 tool" && not (contains rendered "1 read"));

  (* errored execute: an interrupted nested read still counts,
     and the execute does not also count itself *)
  let rendered =
    render
      [
        tool
          ~state:(execute_state `Error [ ("read", "interrupted") ])
          "tool-exec" "execute";
      ]
  in
  check "errored execute counts interrupted nested read"
    (contains rendered "1 read" && not (contains rendered "1 tool"))

(* --- activity-summary.ts busyLabel: canonical names map to
   command/code, other canonical names stand as the noun;
   streaming prepares, running runs --- *)
let () =
  let rendered =
    render
      [
        tool ~state:(Message.Streaming { input = "" }) "tool-bash" "bash";
      ]
  in
  check "streaming bash prepares a command"
    (contains rendered "Preparing command");
  let rendered =
    render
      [
        tool
          ~state:
            (Message.Running { input = []; metadata = []; data = None })
          "tool-task" "task";
      ]
  in
  check "running task runs a subagent"
    (contains rendered "Running subagent");
  let rendered =
    render
      [
        tool
          ~state:
            (Message.Running { input = []; metadata = []; data = None })
          "tool-patch" "apply_patch";
      ]
  in
  check "running apply_patch runs a patch"
    (contains rendered "Running patch")

(* --- group-view.tsx exploration label: counts by display name
   in first-seen order, search/fetch take -es, read takes -s --- *)
let () =
  let rendered =
    render ~verbosity:Tui_message.Medium
      [
        tool "tool-r1" "read";
        tool "tool-r2" "read";
        tool "tool-g1" "grep";
        tool "tool-g2" "glob";
        tool "tool-w1" "websearch";
        tool "tool-w2" "webfetch";
        Message.Text { text = "done"; native = None };
      ]
  in
  check "exploration label order and plurals"
    (contains rendered "Explored: 2 reads, 3 searches, 1 fetch")

(* --- group-view.tsx reasoning latest title: a streaming
   untitled thought keeps the previous title; a completed
   untitled thought clears it --- *)
let () =
  let reasoning text time_completed =
    Message.Reasoning
      {
        text;
        native = None;
        time_created = Some 1000L;
        time_completed;
      }
  in
  let rendered =
    render ~verbosity:Tui_message.Medium
      [
        reasoning "**Planning**\n\nbody" (Some 2000L);
        reasoning "still going" None;
      ]
  in
  check "streaming untitled thought keeps latest title"
    (contains rendered "Thinking: Planning");
  let rendered =
    render ~verbosity:Tui_message.Medium
      [
        reasoning "**Planning**\n\nbody" (Some 2000L);
        reasoning "wrapped up" (Some 3000L);
        Message.Text { text = "done"; native = None };
      ]
  in
  check "completed untitled thought clears latest title"
    (contains rendered "Thought" && not (contains rendered "Planning"));
  check "reasoning group counts steps"
    (contains rendered "2 steps")

(* --- find.ts findPattern/findRanges: giu folding (Sigma
   variants fold together, dotted capital I matches only
   itself), non-overlapping occurrences --- *)
let () =
  let ranges text query =
    Tui_find.ranges text (Tui_find.pattern query)
  in
  check "sigma query matches final sigma"
    (List.length (ranges "\xcf\x82" "\xce\xa3") = 1);
  check "dotted capital I matches itself"
    (List.length (ranges "\xc4\xb0" "\xc4\xb0") = 1);
  check "dotted capital I does not match i plus dot above"
    (ranges "i\xcc\x87" "\xc4\xb0" = []);
  check "occurrences do not overlap"
    (ranges "aaa" "aa" = [ (0, 2) ]);
  check "whitespace-only query is no pattern"
    (Tui_find.pattern " \xc2\xa0 " = None)

(* --- media/strip.tsx stripTiles: the +N more reserve grows
   with the digit count of the total, so the hundredth item
   can push a tile out at the same width --- *)
let () =
  let image =
    Tui_screens.media_make ~id:"img" ~kind:Tui_screens.Media_image
      ~mime:"image/png" "data:image/png;base64,AA"
  in
  check "99 items keep three tiles at width 37"
    (Tui_screens.media_strip_tiles (List.init 99 (fun _ -> image))
       ~width:37 ~height:4
    = [ 8; 8; 8 ]);
  check "100 items keep two tiles at width 37"
    (Tui_screens.media_strip_tiles (List.init 100 (fun _ -> image))
       ~width:37 ~height:4
    = [ 8; 8 ])

(* --- media/model.ts viewerMedia: an item whose file is not in
   the gallery opens at index 0, no item opens at the last
   unique entry --- *)
let () =
  let item id uri =
    Tui_screens.media_make ~id ~kind:Tui_screens.Media_image
      ~mime:"image/png" uri
  in
  let a = item "a" "file:///tmp/a616.png" in
  let b = item "b" "file:///tmp/b616.png" in
  let missing = item "missing" "file:///tmp/missing616.png" in
  let _items, index =
    Tui_screens.media_viewer_items ~item:missing [ a; b ]
  in
  check "viewer missing item opens first" (index = 0);
  let _items, index = Tui_screens.media_viewer_items [ a; b; a ] in
  check "viewer no item opens last unique" (index = 1)
