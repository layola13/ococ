(* par652: transcript group-header hover vs opencode v2.6.6
   (source read as text only, never compiled or run:
   routes/session/group-view.tsx GroupContent / ActivityGroup /
   InstructionsGroup, routes/session/message-parts.tsx
   InlineToolRow).

   Gap fixed: every group header carries its own hover signal
   upstream -- exploration, activity and instructions headers
   take theme.text.base under the pointer instead of
   text.muted, and a completed reasoning header takes the full
   warning color instead of warning at 0.6 alpha (hover ||
   expanded).  The replica had no transcript hover at all:
   headers kept their resting color under the pointer.  The
   hovered disclosure key now rides from the app's mouse-move
   hit test (the header row of the summary spans) through the
   render context, and only the chunk painting that header
   carries it in its render-cache params, so a pointer move
   re-renders one chunk, not the history -- and leaving the
   row restores the resting color instead of sticking. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par652: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let model : Message.model_ref =
  { providerID = "prov652"; id = "mod652"; variant = None }

let reasoning ?created ?completed text =
  Message.Reasoning
    { text; native = None; time_created = created; time_completed = completed }

let tool ?(id = "tool652") name input =
  Message.Tool
    {
      id;
      name;
      executed = None;
      native = None;
      state = Message.Completed { input; content = []; metadata = None };
      time_created = 0L;
      time_ran = None;
      time_completed = Some 1L;
    }

let assistant ?(id = "msg652") content =
  Message.assistant ~id ~agent:"build" ~model ~finish:"stop"
    ~time_created:1_000L ~time_completed:9_000L content

let render ?verbosity ?hovered_key messages =
  Tui_message.render_messages ~color:true ?verbosity ?hovered_key ~width:80
    messages
  |> String.concat "\n"

let styled fg text = Tui_theme.style ~fg text

let theme = Tui_theme.default

(* --- key classification / owner --- *)

let () =
  check "activity key" (Tui_message.is_group_hover_key "activity:msg1:0");
  check "exploration key"
    (Tui_message.is_group_hover_key "exploration:msg1:2");
  check "instructions key"
    (Tui_message.is_group_hover_key "instructions:msg1");
  check "nested reasoning key"
    (Tui_message.is_group_hover_key "reasoning:msg1:0");
  check "bare reasoning key" (Tui_message.is_group_hover_key "msg1:0");
  check "compaction not group"
    (not (Tui_message.is_group_hover_key "compaction:msg1"));
  check "turn usage not group"
    (not (Tui_message.is_group_hover_key "turn-usage:msg1"));
  check "subagent not group"
    (not (Tui_message.is_group_hover_key "subagent:ses1"));
  check "tool error not group"
    (not (Tui_message.is_group_hover_key "error tool1"));
  check "shellmsg not group"
    (not (Tui_message.is_group_hover_key "shellmsg msg1"));
  check "owner activity"
    (Tui_message.hover_owner_message "activity:msg1:0" = Some "msg1");
  check "owner instructions"
    (Tui_message.hover_owner_message "instructions:msg1" = Some "msg1");
  check "owner bare"
    (Tui_message.hover_owner_message "msg1:3" = Some "msg1")

(* --- exploration header (medium): muted -> text.base --- *)

let exploration_msg =
  assistant
    [
      tool ~id:"read652" "read" [ ("path", Message.String "/tmp/x") ];
      Message.Text { text = "done"; native = None };
    ]

let () =
  let resting =
    render ~verbosity:Tui_message.Medium [ exploration_msg ]
  in
  check "exploration resting muted"
    (contains resting (styled theme.text_muted "Explored: 1 read"));
  let hovered =
    render ~verbosity:Tui_message.Medium
      ~hovered_key:"exploration:msg652:0" [ exploration_msg ]
  in
  check "exploration hovered base"
    (contains hovered (styled theme.text_base "Explored: 1 read"));
  check "exploration hovered not muted"
    (not (contains hovered (styled theme.text_muted "Explored: 1 read")));
  (* leaving the row restores the resting color (cache flip) *)
  let resting2 =
    render ~verbosity:Tui_message.Medium [ exploration_msg ]
  in
  check "exploration unhover restores" (resting2 = resting);
  (* a different group's key does not recolor this header *)
  let other =
    render ~verbosity:Tui_message.Medium
      ~hovered_key:"exploration:msgOther:0" [ exploration_msg ]
  in
  check "other key no recolor" (other = resting)

(* --- activity header (low): muted -> text.base --- *)

let () =
  let resting = render [ exploration_msg ] in
  check "activity resting muted"
    (contains resting (styled theme.text_muted "1 read"));
  let hovered =
    render ~hovered_key:"activity:msg652:0" [ exploration_msg ]
  in
  check "activity hovered base"
    (contains hovered (styled theme.text_base "1 read"))

(* --- reasoning header (medium): warning 0.6 -> full warning --- *)

let () =
  let msg =
    assistant
      [
        reasoning ~created:1_000L ~completed:2_000L "**Plan**\n\nbody";
        Message.Text { text = "answer"; native = None };
      ]
  in
  let warning = theme.text_feedback_warning.base in
  let tinted = Tui_theme.tint theme.background_base warning 0.6 in
  let resting = render ~verbosity:Tui_message.Medium [ msg ] in
  check "reasoning resting tinted"
    (contains resting (styled tinted "+ Thought: Plan \u{00b7} 1.0s"));
  let hovered =
    render ~verbosity:Tui_message.Medium ~hovered_key:"msg652:0" [ msg ]
  in
  check "reasoning hovered full warning"
    (contains hovered (styled warning "+ Thought: Plan \u{00b7} 1.0s"))

(* --- instructions header (medium): muted -> text.base --- *)

let () =
  let instruction =
    Message.synthetic
      ~metadata:
        [
          ( "instruction",
            Message.Object
              [
                ( "paths",
                  Message.Array [ Message.String "/proj/AGENTS.md" ] );
              ] );
        ]
      ~description:"Instructions loaded" "loaded"
  in
  let key = "instructions:" ^ Message.id instruction in
  let resting =
    render ~verbosity:Tui_message.Medium [ instruction ]
  in
  check "instructions resting muted"
    (contains resting (styled theme.text_muted "Instructions: 1 file"));
  let hovered =
    render ~verbosity:Tui_message.Medium ~hovered_key:key [ instruction ]
  in
  check "instructions hovered base"
    (contains hovered (styled theme.text_base "Instructions: 1 file"))

(* --- app mouse flow: Drag over the header row sets the hover,
   Drag away clears it, and the painted frame follows --- *)

let () =
  let session = Session.create_new ~title:"Alpha" () in
  Session.add_user session "hi";
  ignore (Session.add_message session exploration_msg);
  let tui =
    Tui.create ~model:"m" ~provider:"test" ~directory:"/tmp/proj"
      ~color_enabled:true session
  in
  let app = Tui_app.create ~width:80 ~height:40 tui in
  let lines =
    Tui_app.render_lines ~color:false ~width:80 ~height:40 app
  in
  let row =
    let rec find i = function
      | [] -> failwith "par652: activity header row not found"
      | line :: rest -> if contains line "1 read" then i else find (i + 1) rest
    in
    find 0 lines
  in
  let mouse x y = `Mouse (`Drag, (x, y), []) in
  let app, _ = Tui_app.step_term_event app (mouse 10 row) in
  check "hover key set" (app.transcript_hovered = Some "activity:msg652:0");
  let painted =
    Tui_app.render_lines ~color:true ~width:80 ~height:40 app
    |> String.concat "\n"
  in
  check "frame hovered base"
    (contains painted (styled theme.text_base "1 read"));
  let app, _ = Tui_app.step_term_event app (mouse 10 (row + 3)) in
  check "hover cleared off row" (app.transcript_hovered = None);
  let painted =
    Tui_app.render_lines ~color:true ~width:80 ~height:40 app
    |> String.concat "\n"
  in
  check "frame resting muted"
    (contains painted (styled theme.text_muted "1 read"));
  print_endline "par652 ok"
