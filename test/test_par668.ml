(* par668: execute call row hover vs opencode v2.6.6 (source
   read as text only, never compiled or run:
   packages/tui/src/routes/session/index.tsx ExecuteCallView,
   lines 3825-3870).

   Gap fixed: an expandable execute call row carries its own
   hover signal upstream -- onMouseOver sets it only when the
   call input is non-empty, and color() reads error, then
   hover (text.base), then expanded/interrupted
   (decrease(text.muted)), else text.muted, over the whole
   box including the expanded input details.  The replica had
   group-header (par652), compaction divider (par656),
   turn-usage (par660) and subagent notice (par664) hover
   only: the call row's "execute <part> <index>" disclosure
   span was excluded from the mouse hit test and the summary
   kept its resting color under the pointer.  The disclosure
   key now rides the same hover plumbing; it names the tool
   part, not its message, so the render cache carries the
   hover on the painting chunk by entry like turn-usage. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par668: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let theme = Tui_theme.default
let styled fg text = Tui_theme.style ~fg text
let error_fg = theme.Tui_theme.text_feedback_error.base
let decreased = Tui_theme.decrease theme theme.Tui_theme.text_muted 1

let model : Message.model_ref =
  { providerID = "prov668"; id = "mod668"; variant = None }

let call ?(input = [ ("path", Message.String "src/main.ml") ]) tool status =
  Message.Object
    [
      ("tool", Message.String tool);
      ("status", Message.String status);
      ("input", Message.Object input);
    ]

let execute ?(id = "exec668") calls =
  Message.Tool
    {
      id;
      name = "execute";
      executed = None;
      native = None;
      state =
        Message.Completed
          {
            input = [];
            content = [];
            metadata =
              Some [ ("toolCalls", Message.Array calls) ];
          };
      time_created = 0L;
      time_ran = None;
      time_completed = Some 1L;
    }

let assistant content =
  Message.assistant ~id:"msg668" ~agent:"build" ~model ~finish:"stop"
    ~time_created:1_000L ~time_completed:2_000L content

let messages calls = [ assistant [ execute calls ] ]

let render ?hovered_key ?expanded_groups msgs =
  Tui_message.render_messages ~color:true ~width:100
    ~verbosity:Tui_message.High ?hovered_key ?expanded_groups msgs
  |> String.concat "\n"

let span_keys msgs =
  Tui_message.group_summary_spans ~color:false ~width:100
    ~verbosity:Tui_message.High msgs
  |> List.map (fun (span : Tui_message.summary_span) -> span.span_key)

(* --- key classification / owner --- *)

let () =
  check "execute call transcript hover key"
    (Tui_message.is_transcript_hover_key "execute exec668 0");
  check "execute call not a group header"
    (not (Tui_message.is_group_hover_key "execute exec668 0"));
  (* par672: the execute row itself is an InlineTool with
     onClick, so its dialog key hovers (the call rows below
     still do not light from it, checked further down) *)
  check "execute dialog key hovers"
    (Tui_message.is_transcript_hover_key "execute-dialog:exec668");
  check "error toggle does not hover"
    (not (Tui_message.is_transcript_hover_key "error exec668"));
  (* par672: GenericTool's details row is an InlineTool with
     onClick when expandable, so its key hovers *)
  check "details toggle hovers"
    (Tui_message.is_transcript_hover_key "details exec668");
  check "shell toggle does not hover"
    (not (Tui_message.is_transcript_hover_key "shell exec668"));
  check "bare execute prefix does not hover"
    (not (Tui_message.is_transcript_hover_key "execute "));
  check "execute without index does not hover"
    (not (Tui_message.is_transcript_hover_key "execute exec668"));
  check "execute non-numeric index does not hover"
    (not (Tui_message.is_transcript_hover_key "execute exec668 x"));
  check "execute key has no owner message"
    (Tui_message.hover_owner_message "execute exec668 0" = None);
  check "notice still hovers"
    (Tui_message.is_transcript_hover_key "notice:msg1")

(* --- span gate: only an expandable call (input non-empty) --- *)

let () =
  check "expandable call span keys by part and index"
    (List.mem "execute exec668 0"
       (span_keys (messages [ call "read" "completed" ])));
  check "empty input, no call span"
    (not
       (List.mem "execute exec668 0"
          (span_keys
             (messages [ call ~input:[] "read" "completed" ]))))

(* --- summary paint: base under the pointer, resting paint
   unchanged, cache follows both ways, siblings untouched --- *)

let () =
  let msgs =
    messages
      [
        call "read" "completed";
        call ~input:[ ("pattern", Message.String "hover") ] "grep"
          "completed";
      ]
  in
  let resting = render msgs in
  check "resting summary muted"
    (contains resting
       (styled theme.text_muted "› read [path=src/main.ml]"));
  check "resting not base"
    (not
       (contains resting
          (styled theme.text_base "› read [path=src/main.ml]")));
  let hovered = render ~hovered_key:"execute exec668 0" msgs in
  check "hovered summary base"
    (contains hovered
       (styled theme.text_base "› read [path=src/main.ml]"));
  check "hovered summary not muted"
    (not
       (contains hovered
          (styled theme.text_muted "› read [path=src/main.ml]")));
  check "sibling call stays muted"
    (contains hovered (styled theme.text_muted "› grep [pattern=hover]")
    && not
         (contains hovered
            (styled theme.text_base "› grep [pattern=hover]")));
  (* leaving the row restores the resting color: the cached
     chunk must not keep the hover paint *)
  let resting_again = render msgs in
  check "resting again after hover"
    (resting_again = resting
    && not
         (contains resting_again
            (styled theme.text_base "› read [path=src/main.ml]")));
  (* another part's key does not light this row *)
  let other = render ~hovered_key:"execute other668 0" msgs in
  check "other part key resting" (other = resting);
  (* the execute row's dialog key lights that row (par672),
     not the call summary below it *)
  let dialog = render ~hovered_key:"execute-dialog:exec668" msgs in
  check "dialog key leaves call summary muted"
    (contains dialog
       (styled theme.text_muted "› read [path=src/main.ml]")
    && contains dialog (styled theme.text_base "execute"))

(* --- error outranks hover; expanded/interrupted decrease
   yields to it; a non-expandable call never hovers even if
   the key is forced --- *)

let () =
  let failed = messages [ call "read" "error" ] in
  let hovered = render ~hovered_key:"execute exec668 0" failed in
  check "error summary keeps error fg under pointer"
    (contains hovered
       (styled error_fg "✗ read [path=src/main.ml]")
    && not
         (contains hovered
            (styled theme.text_base "✗ read [path=src/main.ml]")));
  let interrupted = messages [ call "read" "interrupted" ] in
  let resting = render interrupted in
  check "interrupted resting decreased"
    (contains resting
       (styled decreased "› read [path=src/main.ml]"));
  let hovered = render ~hovered_key:"execute exec668 0" interrupted in
  check "interrupted hover base"
    (contains hovered
       (styled theme.text_base "› read [path=src/main.ml]"));
  let expanded =
    render ~expanded_groups:[ "execute exec668 0" ]
      (messages [ call "read" "completed" ])
  in
  check "expanded resting decreased"
    (contains expanded (styled decreased "› read"));
  let hovered =
    render ~expanded_groups:[ "execute exec668 0" ]
      ~hovered_key:"execute exec668 0"
      (messages [ call "read" "completed" ])
  in
  check "expanded hover base, details stay muted"
    (contains hovered (styled theme.text_base "› read")
    && contains hovered (styled theme.text_muted "path: "));
  let orphan = messages [ call ~input:[] "read" "completed" ] in
  let forced = render ~hovered_key:"execute exec668 0" orphan in
  check "empty input never hovers"
    (contains forced (styled theme.text_muted "› read")
    && not (contains forced (styled theme.text_base "› read")))

(* --- app mouse flow: Drag over the call row sets the hover,
   Drag away clears it, painted frame follows, and a click
   still expands the call input --- *)

let () =
  let session = Session.create_new ~title:"Alpha" () in
  Session.add_user session "go";
  ignore
    (Session.add_message session
       (assistant [ execute [ call "read" "completed" ] ]));
  let tui =
    Tui.create ~model:"m" ~provider:"test" ~directory:"/tmp/proj"
      ~color_enabled:true ~session_verbosity:"high" session
  in
  let app = Tui_app.create ~width:100 ~height:40 tui in
  let lines =
    Tui_app.render_lines ~color:false ~width:100 ~height:40 app
  in
  let row =
    let rec find i = function
      | [] -> failwith "par668: call row not found"
      | line :: rest ->
          if contains line "› read [path=" then i else find (i + 1) rest
    in
    find 0 lines
  in
  let mouse x y = `Mouse (`Drag, (x, y), []) in
  let app, _ = Tui_app.step_term_event app (mouse 10 row) in
  check "hover key set"
    (app.transcript_hovered = Some "execute exec668 0");
  let painted =
    Tui_app.render_lines ~color:true ~width:100 ~height:40 app
    |> String.concat "\n"
  in
  check "frame hovered base"
    (contains painted
       (styled theme.text_base "› read [path=src/main.ml]"));
  let app, _ = Tui_app.step_term_event app (mouse 10 (row + 3)) in
  check "hover cleared off row" (app.transcript_hovered = None);
  let painted =
    Tui_app.render_lines ~color:true ~width:100 ~height:40 app
    |> String.concat "\n"
  in
  check "frame resting muted"
    (not
       (contains painted
          (styled theme.text_base "› read [path=src/main.ml]")));
  let app, _ =
    Tui_app.step_term_event app (`Mouse (`Press `Left, (10, row), []))
  in
  let app, _ =
    Tui_app.step_term_event app (`Mouse (`Release, (10, row), []))
  in
  let painted =
    Tui_app.render_lines ~color:false ~width:100 ~height:40 app
    |> String.concat "\n"
  in
  check "click expands call input" (contains painted "path: src/main.ml");
  print_endline "par668 ok"
