(* par712: raised-panel transcript hover vs opencode v2.6.6
   (source read as text only via git show v2.6.6:<path>, never
   compiled or run: packages/tui/src/routes/session/index.tsx
   UserMessage 2819-2957, RevertMessage 2712-2785, BlockTool
   3347-3435 + ShellDisplay 3461-3619).

   Gap fixed: three raised panels deepen under the pointer
   upstream -- UserMessage's inner padded box, RevertMessage's
   panel, and ShellDisplay's BlockTool (hover armed only when
   expandable: shellID or collapsed overflow) all paint
   theme.decrease(background.raised) on hover.  The replica
   painted the resting raised surface always: the user span
   did not exist for the mouse hit test, the shell/shellmsg
   disclosure spans were excluded from hover, and the revert
   panel (not a history chunk) had no hover or click at all --
   its onMouseUp clears the staged revert upstream, here via
   the session.redo arm.  Hover rides the existing plumbing:
   the user/shellmsg keys name their message (external digest
   on that chunk only), the shell tool key names its part
   (carried by entry on the painting chunk), and the revert
   panel is the bare "revert" key no chunk claims, so a
   pointer move never re-renders the history.  The user span
   is hover-only: group_summary_rows leaves it out so a click
   still opens DialogMessage.  message_row_starts also gains
   the body's copy-icons variant, so geometry row starts match
   the painted body when the footer wraps on the icon. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par712: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let theme = Tui_theme.default
let raised = theme.Tui_theme.background_raised_base
let decreased = Tui_theme.decrease theme raised 1
let bg_pad (bg : Tui_theme.color) =
  Printf.sprintf "\027[48;2;%d;%d;%dm  " bg.r bg.g bg.b

let model : Message.model_ref =
  { providerID = "prov712"; id = "mod712"; variant = None }

let render ?hovered_key msgs =
  Tui_message.render_messages ~color:true ~width:100
    ~verbosity:Tui_message.High ?hovered_key msgs
  |> String.concat "\n"

let user1 = Message.user ~id:"msg_user712a" "hello712"
let user2 = Message.user ~id:"msg_user712b" "world712"

(* --- key classification / owner / range --- *)

let () =
  check "user hover key"
    (Tui_message.is_transcript_hover_key "user:msg_user712a");
  check "shell hover key"
    (Tui_message.is_transcript_hover_key "shell part712");
  check "shellmsg hover key"
    (Tui_message.is_transcript_hover_key "shellmsg msg712");
  check "user hover range"
    (Tui_message.is_transcript_hover_range_key "user:msg_user712a");
  check "shell hover range"
    (Tui_message.is_transcript_hover_range_key "shell part712");
  check "shellmsg hover range"
    (Tui_message.is_transcript_hover_range_key "shellmsg msg712");
  check "user owner"
    (Tui_message.hover_owner_message "user:msg_user712a"
     = Some "msg_user712a");
  check "shellmsg owner"
    (Tui_message.hover_owner_message "shellmsg msg712" = Some "msg712");
  check "shell tool owner by entry"
    (Tui_message.hover_owner_message "shell part712" = None);
  check "revert key claimed by no chunk"
    (Tui_message.hover_owner_message "revert" = None)

(* --- user panel hover + cache discipline --- *)

let () =
  let msgs = [ user1; user2 ] in
  let resting = render msgs in
  check "resting user panel raised" (contains resting (bg_pad raised));
  check "resting user panel not decreased"
    (not (contains resting (bg_pad decreased)));
  let hovered = render ~hovered_key:"user:msg_user712a" msgs in
  check "hovered user panel decreased"
    (contains hovered (bg_pad decreased));
  check "other user panel stays raised"
    (contains hovered (bg_pad raised));
  (* the cached resting chunk is not poisoned by the hover, and
     leaving the row restores it exactly *)
  check "hover does not poison cache" (render msgs = resting);
  check "hover again after resting"
    (render ~hovered_key:"user:msg_user712a" msgs = hovered);
  check "unknown user hover is resting"
    (render ~hovered_key:"user:msg_nope712" msgs = resting);
  (* span exists for the hit test, but click rows exclude it *)
  let spans =
    Tui_message.group_summary_spans ~color:false ~width:100
      ~verbosity:Tui_message.High msgs
  in
  check "user span present"
    (List.exists
       (fun (span : Tui_message.summary_span) ->
         span.span_key = "user:msg_user712a" && span.span_height > 1
         && span.span_level > 0)
       spans);
  let rows =
    Tui_message.group_summary_rows ~color:false ~width:100
      ~verbosity:Tui_message.High msgs
  in
  check "user span not a click row"
    (not (List.exists (fun (key, _) -> key = "user:msg_user712a") rows))

(* --- shell block hover (tool + shell message) --- *)

let shell_tool ?metadata () =
  Message.assistant ~id:"msg_shell712" ~agent:"build" ~model
    ~finish:"stop" ~time_created:1_000L ~time_completed:2_000L
    [
      Message.Tool
        {
          id = "part712";
          name = "shell";
          executed = None;
          native = None;
          state =
            Message.Completed
              {
                input =
                  [ ("command", Message.String "echo hi712") ];
                content = [ Message.ToolText { text = "hi712" } ];
                metadata;
              };
          time_created = 0L;
          time_ran = None;
          time_completed = Some 1L;
        };
    ]

let () =
  let expandable =
    [ shell_tool ~metadata:[ ("shellID", Message.String "sh712") ] () ]
  in
  let resting = render expandable in
  check "resting shell block raised" (contains resting (bg_pad raised));
  check "resting shell block not decreased"
    (not (contains resting (bg_pad decreased)));
  let hovered = render ~hovered_key:"shell part712" expandable in
  check "hovered shell block decreased"
    (contains hovered (bg_pad decreased));
  check "shell hover does not poison cache" (render expandable = resting);
  (* expandable gate: no shellID and no overflow, no span, so
     the app never arms this hover *)
  let spans =
    Tui_message.group_summary_spans ~color:false ~width:100
      ~verbosity:Tui_message.High [ shell_tool () ]
  in
  check "non-expandable shell has no span"
    (not
       (List.exists
          (fun (span : Tui_message.summary_span) ->
            span.span_key = "shell part712")
          spans));
  let shell_msg =
    [
      Message.shell ~id:"msg_shellmsg712" ~shellID:"sh712"
        ~command:"echo hi712" ~status:"completed" ~exit:0.
        ~output:
          { Message.output = "hi712"; cursor = 5; size = 5; truncated = false }
        ();
    ]
  in
  let resting = render shell_msg in
  let hovered = render ~hovered_key:"shellmsg msg_shellmsg712" shell_msg in
  check "hovered shell message decreased"
    (contains hovered (bg_pad decreased)
    && not (contains resting (bg_pad decreased)));
  check "shellmsg hover does not poison cache"
    (render shell_msg = resting)

(* --- revert panel hover --- *)

let () =
  let files = [ ("src/a712.ml", "modified", 3, 1) ] in
  let resting =
    Tui_message.revert_message_lines ~color:true ~width:100 ~count:2
      ~files ()
    |> String.concat "\n"
  in
  let hovered =
    Tui_message.revert_message_lines ~color:true ~width:100 ~count:2
      ~files ~hovered:true ()
    |> String.concat "\n"
  in
  check "resting revert panel raised" (contains resting (bg_pad raised));
  check "hovered revert panel decreased"
    (contains hovered (bg_pad decreased));
  check "revert hover keeps text"
    (contains hovered "2 messages reverted")
