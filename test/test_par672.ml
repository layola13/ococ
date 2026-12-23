(* par672: InlineTool onClick row hover vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/tui/src/routes/session/index.tsx InlineTool
   lines 3253-3322, GenericTool 3184-3234, Subagent
   3758-3799, Execute 3892-3944).

   Gap fixed: InlineTool's fg() reads an explicit color prop,
   then the permission warning, then failed, then
   hover && props.onClick (text.base), else text.muted;
   onMouseOver sets hover only when clickable (onClick or
   failed).  GenericTool passes onClick only when expandable
   (input entries or trimmed/stripped output), Subagent and
   Execute always pass it.  The replica had group-header
   (par652), compaction (par656), turn-usage (par660), notice
   (par664) and execute-call (par668) hover only: the generic
   "details <part>", subagent "subagent:<child>" and execute
   "execute-dialog:<part>" spans were excluded from the mouse
   hit test and those rows kept text.muted under the pointer.
   They now ride the same hover plumbing; the keys name a tool
   part / child session, not the painting message, so the
   render cache carries the hover on the painting chunk by
   entry like turn-usage / execute-call.  The hover box is the
   whole row span (a wrapped label still hovers), as the
   onMouseOver sits on the row's box upstream. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par672: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let theme = Tui_theme.default
let styled fg text = Tui_theme.style ~fg text
let error_fg = theme.Tui_theme.text_feedback_error.base
let warning_fg = theme.Tui_theme.text_feedback_warning.base

let model : Message.model_ref =
  { providerID = "prov672"; id = "mod672"; variant = None }

let tool ?(id = "part672") ~name state =
  Message.Tool
    {
      id;
      name;
      executed = None;
      native = None;
      state;
      time_created = 0L;
      time_ran = None;
      time_completed = Some 1L;
    }

let completed ?(input = []) ?(output = "") ?metadata () =
  Message.Completed
    {
      input;
      content =
        (if output = "" then [] else [ Message.ToolText { text = output } ]);
      metadata;
    }

let errored ?(input = []) ?metadata message =
  Message.Error
    {
      input;
      error =
        {
          Message.type_ = "Error";
          message;
          status = None;
          retryAfterMs = None;
          response_body = None;
        };
      content = None;
      metadata;
    }

let assistant ?(id = "msg672") content =
  Message.assistant ~id ~agent:"build" ~model ~finish:"stop"
    ~time_created:1_000L ~time_completed:2_000L content

let render ?hovered_key ?pending_tools ?subagent_running ?(width = 100)
    msgs =
  Tui_message.render_messages ~color:true ~width
    ~verbosity:Tui_message.High ?hovered_key ?pending_tools
    ?subagent_running msgs
  |> String.concat "\n"

let span_keys msgs =
  Tui_message.group_summary_spans ~color:false ~width:100
    ~verbosity:Tui_message.High msgs
  |> List.map (fun (span : Tui_message.summary_span) -> span.span_key)

(* --- key classification / owner / range --- *)

let () =
  check "details hover key"
    (Tui_message.is_transcript_hover_key "details part672");
  check "execute-dialog hover key"
    (Tui_message.is_transcript_hover_key "execute-dialog:part672");
  check "subagent hover key"
    (Tui_message.is_transcript_hover_key "subagent:child672");
  check "error toggle does not hover"
    (not (Tui_message.is_transcript_hover_key "error part672"));
  check "shell toggle does not hover"
    (not (Tui_message.is_transcript_hover_key "shell part672"));
  check "bare details prefix does not hover"
    (not (Tui_message.is_transcript_hover_key "details "));
  check "bare execute-dialog prefix does not hover"
    (not (Tui_message.is_transcript_hover_key "execute-dialog:"));
  check "bare subagent prefix does not hover"
    (not (Tui_message.is_transcript_hover_key "subagent:"));
  check "details key has no owner message"
    (Tui_message.hover_owner_message "details part672" = None);
  check "execute-dialog key has no owner message"
    (Tui_message.hover_owner_message "execute-dialog:part672" = None);
  check "subagent key has no owner message"
    (Tui_message.hover_owner_message "subagent:child672" = None);
  check "inline rows hover over their whole span"
    (Tui_message.is_transcript_hover_range_key "details part672"
    && Tui_message.is_transcript_hover_range_key "subagent:child672"
    && Tui_message.is_transcript_hover_range_key
         "execute-dialog:part672");
  check "group header hovers on its line only"
    (not
       (Tui_message.is_transcript_hover_range_key "activity:msg672:0"))

(* --- GenericTool: expandable row hovers, resting paint
   unchanged, cache follows both ways --- *)

let generic_msgs =
  [
    assistant
      [
        tool ~name:"mcp_lookup"
          (completed ~input:[ ("query", Message.String "hover") ] ());
      ];
  ]

let () =
  check "expandable generic span"
    (List.mem "details part672" (span_keys generic_msgs));
  let resting = render generic_msgs in
  check "generic resting muted"
    (contains resting (styled theme.text_muted "mcp_lookup [query=hover]"));
  let hovered = render ~hovered_key:"details part672" generic_msgs in
  check "generic hovered base"
    (contains hovered (styled theme.text_base "mcp_lookup [query=hover]")
    && not
         (contains hovered
            (styled theme.text_muted "mcp_lookup [query=hover]")));
  check "generic resting again after hover (cache)"
    (render generic_msgs = resting);
  check "other part key resting"
    (render ~hovered_key:"details other672" generic_msgs = resting);
  (* output alone also makes it expandable / clickable *)
  let by_output =
    [
      assistant
        [ tool ~name:"mcp_lookup" (completed ~output:"found it" ()) ];
    ]
  in
  check "output-only generic span"
    (List.mem "details part672" (span_keys by_output));
  check "output-only generic hovered base"
    (contains
       (render ~hovered_key:"details part672" by_output)
       (styled theme.text_base "mcp_lookup"));
  (* neither input nor output: no onClick, never hovers *)
  let bare = [ assistant [ tool ~name:"mcp_lookup" (completed ()) ] ] in
  check "bare generic has no details span"
    (not (List.mem "details part672" (span_keys bare)));
  check "bare generic forced key resting"
    (render ~hovered_key:"details part672" bare = render bare);
  (* failed outranks hover; its span is the error toggle *)
  let failed =
    [
      assistant
        [
          tool ~name:"mcp_lookup"
            (errored ~input:[ ("query", Message.String "hover") ]
               "boom672");
        ];
    ]
  in
  check "failed generic span is error toggle"
    (List.mem "error part672" (span_keys failed)
    && not (List.mem "details part672" (span_keys failed)));
  let hovered = render ~hovered_key:"details part672" failed in
  check "failed generic keeps error fg"
    (contains hovered (styled error_fg "mcp_lookup [query=hover]")
    && not
         (contains hovered
            (styled theme.text_base "mcp_lookup [query=hover]")));
  (* denied is not failed: hover still lights, struck through *)
  let denied =
    [
      assistant
        [
          tool ~name:"mcp_lookup"
            (errored ~input:[ ("query", Message.String "hover") ]
               "rejected permission");
        ];
    ]
  in
  (* the denied row is neither complete nor failed, so
     InlineToolRow shows the pending label (the tool name) *)
  check "denied generic hovered base"
    (contains
       (render ~hovered_key:"details part672" denied)
       (styled theme.text_base "⠋ mcp_lookup"));
  (* permission warning outranks hover *)
  let pending = [ ("part672", true) ] in
  let hovered =
    render ~hovered_key:"details part672" ~pending_tools:pending
      generic_msgs
  in
  check "permission generic keeps warning fg"
    (contains hovered (styled warning_fg "mcp_lookup [query=hover]")
    && not
         (contains hovered
            (styled theme.text_base "mcp_lookup [query=hover]")))

(* --- Subagent: always onClick; the child span is the gate,
   a shown failure / permission outrank hover, a running
   child's hidden error does not --- *)

let subagent_msgs ?(state = None) () =
  let state =
    match state with
    | Some state -> state
    | None ->
        completed
          ~input:[ ("description", Message.String "scan the tree") ]
          ~metadata:[ ("sessionID", Message.String "child672") ]
          ()
  in
  [ assistant [ tool ~name:"subagent" state ] ]

let () =
  let msgs = subagent_msgs () in
  check "subagent span names child"
    (List.mem "subagent:child672" (span_keys msgs));
  let resting = render msgs in
  check "subagent resting muted"
    (contains resting
       (styled theme.text_muted "General Subagent — scan the tree"));
  let hovered = render ~hovered_key:"subagent:child672" msgs in
  check "subagent hovered base"
    (contains hovered
       (styled theme.text_base "General Subagent — scan the tree")
    && not
         (contains hovered
            (styled theme.text_muted "General Subagent — scan the tree")));
  check "subagent resting again after hover (cache)"
    (render msgs = resting);
  check "other child key resting"
    (render ~hovered_key:"subagent:other672" msgs = resting);
  let hovered =
    render ~hovered_key:"subagent:child672"
      ~pending_tools:[ ("part672", true) ] msgs
  in
  check "permission subagent keeps warning fg"
    (contains hovered
       (styled warning_fg "General Subagent — scan the tree")
    && not
         (contains hovered
            (styled theme.text_base "General Subagent — scan the tree")));
  (* failed, child not running: error shown, error fg wins *)
  let failed =
    subagent_msgs
      ~state:
        (Some
           (errored
              ~input:[ ("description", Message.String "scan the tree") ]
              ~metadata:[ ("sessionID", Message.String "child672") ]
              "child blew up"))
      ()
  in
  let hovered = render ~hovered_key:"subagent:child672" failed in
  check "failed subagent keeps error fg"
    (contains hovered
       (styled error_fg "General Subagent — scan the tree")
    && not
         (contains hovered
            (styled theme.text_base "General Subagent — scan the tree")));
  (* failed but the child still runs: error hidden, hover lights *)
  let hovered =
    render ~hovered_key:"subagent:child672"
      ~subagent_running:[ "child672" ] failed
  in
  (* spinner row: the glyph rides inside the styled label *)
  check "running-child subagent hovered base"
    (contains hovered
       (styled theme.text_base
          "⠋ General Subagent — scan the tree"))

(* --- Execute: always onClick (openDetails); its explicit
   error color prop outranks permission and hover --- *)

let execute_msgs ?metadata () =
  [
    assistant
      [ tool ~name:"execute" (completed ?metadata ()) ];
  ]

let () =
  let msgs = execute_msgs () in
  check "execute dialog span"
    (List.mem "execute-dialog:part672" (span_keys msgs));
  let resting = render msgs in
  check "execute resting muted"
    (contains resting (styled theme.text_muted "execute"));
  let hovered = render ~hovered_key:"execute-dialog:part672" msgs in
  check "execute hovered base"
    (contains hovered (styled theme.text_base "execute")
    && not (contains hovered (styled theme.text_muted "execute")));
  check "execute resting again after hover (cache)"
    (render msgs = resting);
  let hovered =
    render ~hovered_key:"execute-dialog:part672"
      ~pending_tools:[ ("part672", true) ] msgs
  in
  check "permission execute keeps warning fg"
    (contains hovered (styled warning_fg "execute")
    && not (contains hovered (styled theme.text_base "execute")));
  let failed =
    execute_msgs ~metadata:[ ("error", Message.Bool true) ] ()
  in
  let hovered = render ~hovered_key:"execute-dialog:part672" failed in
  check "runtime-error execute keeps error fg"
    (contains hovered (styled error_fg "execute")
    && not (contains hovered (styled theme.text_base "execute")))

(* --- app mouse flow: Drag over a wrapped generic row (its
   second line) sets the hover, Drag away clears it, the
   painted frame follows, and a click still expands details --- *)

let () =
  let session = Session.create_new ~title:"Alpha" () in
  Session.add_user session "go";
  ignore
    (Session.add_message session
       (assistant
          [
            tool ~name:"mcp_lookup"
              (completed
                 ~input:
                   [
                     ( "query",
                       Message.String
                         "a very long query that wraps the row" );
                   ]
                 ());
          ]));
  let tui =
    Tui.create ~model:"m" ~provider:"test" ~directory:"/tmp/proj"
      ~color_enabled:true ~session_verbosity:"high" session
  in
  let app = Tui_app.create ~width:40 ~height:40 tui in
  let lines = Tui_app.render_lines ~color:false ~width:40 ~height:40 app in
  let row =
    let rec find i = function
      | [] -> failwith "par672: generic row not found"
      | line :: rest ->
          if contains line "mcp_lookup" then i else find (i + 1) rest
    in
    find 0 lines
  in
  let mouse x y = `Mouse (`Drag, (x, y), []) in
  (* second wrapped line of the row: still inside its hover box *)
  let app, _ = Tui_app.step_term_event app (mouse 10 (row + 1)) in
  check "hover key set from wrapped line"
    (app.transcript_hovered = Some "details part672");
  let painted =
    Tui_app.render_lines ~color:true ~width:40 ~height:40 app
    |> String.concat "\n"
  in
  (* the wrapped first segment starts with the tool name,
     styled whole: check the base fg code rides it *)
  let base_code =
    let styled_x = styled theme.text_base "x" in
    String.sub styled_x 0
      (String.length styled_x - String.length "x\027[0m")
  in
  check "frame hovered base"
    (contains painted (base_code ^ "mcp_lookup"));
  let app, _ = Tui_app.step_term_event app (mouse 10 (row + 5)) in
  check "hover cleared off row" (app.transcript_hovered = None);
  let painted =
    Tui_app.render_lines ~color:true ~width:40 ~height:40 app
    |> String.concat "\n"
  in
  check "frame resting muted"
    (not (contains painted (base_code ^ "mcp_lookup")));
  let app, _ =
    Tui_app.step_term_event app (`Mouse (`Press `Left, (10, row), []))
  in
  let app, _ =
    Tui_app.step_term_event app (`Mouse (`Release, (10, row), []))
  in
  let painted =
    Tui_app.render_lines ~color:false ~width:40 ~height:40 app
    |> String.concat "\n"
  in
  check "click expands details" (contains painted "query:");
  print_endline "par672 ok"
