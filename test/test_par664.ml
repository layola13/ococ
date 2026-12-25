(* par664: subagent completion notice hover vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/tui/src/routes/session/index.tsx
   SessionNoticeMessageV2, lines 2487-2555).

   Gap fixed: the completion notice carries its own hover
   signal upstream -- onMouseOver sets it only with a childID
   to navigate to, and color() reads error, then cancelled,
   then hover (text.base), else text.feedback.info.base, so
   the "↳ Explore finished" heading takes text.base under
   the pointer while the muted " · <description>" suffix
   never hovers, and an error/cancelled notice keeps its
   feedback color under the pointer.  The replica had
   group-header (par652), compaction divider (par656) and
   turn-usage (par660) hover only: the notice span shared the
   subagent tool row's "subagent:<child>" navigation key,
   which the mouse hit test excludes, so the heading kept
   its resting color under the pointer.  The notice span now
   keys by its own message ("notice:<message id>", click
   resolves childID from metadata), so the tool row for the
   same child does not light the notice, nor the notice it;
   the render cache carries the hover on the notice chunk
   through hover_owner_message like the compaction divider. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par664: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let theme = Tui_theme.default
let styled fg text = Tui_theme.style ~fg text
let info = theme.Tui_theme.text_feedback_info.base
let error_fg = theme.Tui_theme.text_feedback_error.base
let warning = theme.Tui_theme.text_feedback_warning.base

let str k v = (k, Message.String v)

let notice ~id ?(state = "completed") ?(source = "subagent")
    ?(child = Some "ses_child664") description =
  let metadata =
    [ str "source" source; str "state" state; str "agent" "explore" ]
    @ (match child with
       | Some child -> [ str "childID" child ]
       | None -> [])
  in
  Message.Synthetic
    {
      base =
        { Message.id; metadata = Some metadata; time_created = 0L; extra = [] };
      text = description;
      description = Some description;
    }

let render ?hovered_key messages =
  Tui_message.render_messages ~color:true ~width:100 ?hovered_key
    messages
  |> String.concat "\n"

let span_keys messages =
  Tui_message.group_summary_spans ~color:false ~width:100 messages
  |> List.map (fun (span : Tui_message.summary_span) -> span.span_key)

(* --- key classification / owner --- *)

let () =
  check "notice transcript hover key"
    (Tui_message.is_transcript_hover_key "notice:msg664n");
  check "notice not a group header"
    (not (Tui_message.is_group_hover_key "notice:msg664n"));
  (* par672: the subagent tool row is an InlineTool with
     onClick, so its span hovers too -- under its own key,
     which still does not light the notice (checked below) *)
  check "subagent tool span hovers (par672)"
    (Tui_message.is_transcript_hover_key "subagent:ses_child664");
  check "bare notice prefix does not hover"
    (not (Tui_message.is_transcript_hover_key "notice:"));
  check "notice owner is the notice message"
    (Tui_message.hover_owner_message "notice:msg664n"
     = Some "msg664n");
  check "compaction still hovers"
    (Tui_message.is_transcript_hover_key "compaction:msg1")

(* --- span gate: only a subagent notice with a childID --- *)

let () =
  let done_notice = notice ~id:"msg664n" "mapped the tree" in
  check "notice span keys by message"
    (List.mem "notice:msg664n" (span_keys [ done_notice ]));
  check "notice span is not the child navigation key"
    (not (List.mem "subagent:ses_child664" (span_keys [ done_notice ])));
  check "no childID, no span"
    (span_keys [ notice ~id:"msg664x" ~child:None "done" ] = []);
  check "empty childID, no span"
    (span_keys [ notice ~id:"msg664y" ~child:(Some "") "done" ] = []);
  check "shell notice, no span"
    (span_keys
       [ notice ~id:"msg664s" ~source:"shell" "ls -la" ]
     = [])

(* --- heading paint: base under the pointer, suffix muted,
   resting paint unchanged, cache follows both ways --- *)

let () =
  let messages =
    [
      Message.user ~id:"msg664u" ~time_created:0L "go";
      notice ~id:"msg664n" "mapped the tree";
    ]
  in
  let resting = render messages in
  check "resting heading info"
    (contains resting (styled info "↳ Explore finished"));
  check "resting suffix muted"
    (contains resting
       (styled theme.text_muted " · mapped the tree"));
  check "resting not base"
    (not (contains resting (styled theme.text_base "↳ Explore finished")));
  let hovered = render ~hovered_key:"notice:msg664n" messages in
  check "hovered heading base"
    (contains hovered (styled theme.text_base "↳ Explore finished"));
  check "hovered heading not info"
    (not (contains hovered (styled info "↳ Explore finished")));
  check "hovered suffix stays muted"
    (contains hovered
       (styled theme.text_muted " · mapped the tree")
    && not
         (contains hovered
            (styled theme.text_base " · mapped the tree")));
  (* leaving the row restores the resting color: the cached
     notice chunk must not keep the hover paint *)
  let resting_again = render messages in
  check "resting again after hover"
    (resting_again = resting
    && not
         (contains resting_again
            (styled theme.text_base "↳ Explore finished")));
  (* another notice's key does not light this row *)
  let other = render ~hovered_key:"notice:other664" messages in
  check "other key resting" (other = resting);
  (* the subagent tool row's navigation key does not light it *)
  let tool_key = render ~hovered_key:"subagent:ses_child664" messages in
  check "tool row key resting" (tool_key = resting)

(* --- error / cancelled outrank the hover; a notice without
   a childID never hovers even if the key is forced --- *)

let () =
  let failed =
    [ notice ~id:"msg664e" ~state:"error" "blew up" ]
  in
  let hovered = render ~hovered_key:"notice:msg664e" failed in
  check "error heading keeps error fg under pointer"
    (contains hovered (styled error_fg "! Explore failed")
    && not (contains hovered (styled theme.text_base "! Explore failed")));
  let cancelled =
    [ notice ~id:"msg664c" ~state:"cancelled" "stopped" ]
  in
  let hovered = render ~hovered_key:"notice:msg664c" cancelled in
  check "cancelled heading keeps warning fg under pointer"
    (contains hovered (styled warning "! Explore cancelled")
    && not
         (contains hovered
            (styled theme.text_base "! Explore cancelled")));
  let orphan = [ notice ~id:"msg664o" ~child:None "done" ] in
  let forced = render ~hovered_key:"notice:msg664o" orphan in
  check "no childID never hovers"
    (contains forced (styled info "↳ Explore finished")
    && not (contains forced (styled theme.text_base "↳ Explore finished")));
  let shell = [ notice ~id:"msg664s" ~source:"shell" "ls -la" ] in
  let forced = render ~hovered_key:"notice:msg664s" shell in
  check "shell notice never hovers"
    (not (contains forced (styled theme.text_base "↳ Shell finished")))

(* --- app mouse flow: Drag over the notice row sets the
   hover, Drag away clears it, painted frame follows, and a
   click still navigates to the child session --- *)

let () =
  let session = Session.create_new ~title:"Alpha" () in
  Session.add_user session "go";
  ignore
    (Session.add_message session
       (notice ~id:"msg664n" "mapped the tree"));
  let tui =
    Tui.create ~model:"m" ~provider:"test" ~directory:"/tmp/proj"
      ~color_enabled:true session
  in
  let app = Tui_app.create ~width:100 ~height:40 tui in
  let lines =
    Tui_app.render_lines ~color:false ~width:100 ~height:40 app
  in
  let row =
    let rec find i = function
      | [] -> failwith "par664: notice row not found"
      | line :: rest ->
          if contains line "Explore finished" then i
          else find (i + 1) rest
    in
    find 0 lines
  in
  let mouse x y = `Mouse (`Drag, (x, y), []) in
  let app, _ = Tui_app.step_term_event app (mouse 10 row) in
  check "hover key set" (app.transcript_hovered = Some "notice:msg664n");
  let painted =
    Tui_app.render_lines ~color:true ~width:100 ~height:40 app
    |> String.concat "\n"
  in
  check "frame hovered base"
    (contains painted (styled theme.text_base "↳ Explore finished"));
  let app, _ = Tui_app.step_term_event app (mouse 10 (row + 3)) in
  check "hover cleared off row" (app.transcript_hovered = None);
  let painted =
    Tui_app.render_lines ~color:true ~width:100 ~height:40 app
    |> String.concat "\n"
  in
  check "frame resting info"
    (not (contains painted (styled theme.text_base "↳ Explore finished")));
  let app, _ =
    Tui_app.step_term_event app (`Mouse (`Press `Left, (10, row), []))
  in
  let _, action =
    Tui_app.step_term_event app (`Mouse (`Release, (10, row), []))
  in
  check "click navigates to child"
    (action = Tui_app.Activate_session "ses_child664");
  print_endline "par664 ok"
