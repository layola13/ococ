(* par688: transcript/message rendering rescan vs opencode
   v2.6.6 (source read as text only, never compiled or run:
   packages/tui/src/routes/session/{index,group-view,
   message-parts,rows}.tsx/.ts, grouping/session.ts,
   util/{tool-display,locale}.ts).

   Gap fixed: group-view.tsx InstructionsGroup renders only
   its header row -- the disclosure toggle flips state but no
   children ever mount, unlike exploration/reasoning/activity.
   The replica rendered the synthetic instruction rows under
   an expanded instructions header. The remaining probes pin
   edges no earlier par test names directly. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par688: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let model : Message.model_ref =
  { providerID = "prov688"; id = "mod688"; variant = None }

let assistant ?(id = "a688") ?finish content =
  Message.assistant ~id ~agent:"build" ~model ?finish ~time_created:1_000L
    ~time_completed:2_000L content

let render ?(width = 80) ?verbosity ?expanded_groups messages =
  Tui_message.render_messages ~color:false ~width ?verbosity ?expanded_groups
    messages
  |> String.concat "\n"

let tool ?(id = "tool688") ?metadata name state =
  ignore metadata;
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

let completed ?metadata ?(content = []) input =
  Message.Completed { input; content; metadata }

(* --- group-view.tsx InstructionsGroup: header only, even
   expanded; the distinct-file count is a Set over every
   string path, the empty string included. --- *)
let () =
  let instruction paths description =
    Message.synthetic
      ~metadata:
        [
          ( "instruction",
            Message.Object
              [
                ( "paths",
                  Message.Array
                    (List.map (fun p -> Message.String p) paths) );
              ] );
        ]
      ~description "loaded688"
  in
  let msg =
    instruction [ "/proj/AGENTS.md"; "/proj/AGENTS.md"; "" ]
      "Instructions loaded 688"
  in
  let collapsed = render ~verbosity:Tui_message.Medium [ msg ] in
  check "instructions distinct paths empty counts"
    (contains collapsed "Instructions: 2 files"
    && not (contains collapsed "Instructions loaded 688"));
  let expanded =
    render ~verbosity:Tui_message.Medium
      ~expanded_groups:[ "instructions:" ^ Message.id msg ] [ msg ]
  in
  check "instructions expanded header only"
    (contains expanded "Instructions: 2 files"
    && not (contains expanded "Instructions loaded 688"))

(* --- index.tsx SessionNoticeMessageV2 actor: an empty agent
   string is not nullish, so titlecase("") stays empty and
   the heading keeps both spaces. --- *)
let () =
  let notice =
    Message.synthetic
      ~metadata:
        [
          ("source", Message.String "subagent");
          ("state", Message.String "completed");
          ("agent", Message.String "");
        ]
      ~description:"did688" "ignored"
  in
  check "notice empty agent actor"
    (contains (render [ notice ]) "↳  finished · did688")

(* --- index.tsx Subagent/Skill complete gates are the raw
   strings: an empty description/name is falsy, so a settled
   row still shows its pending spinner label, and the skill
   metadata name "" beats the input id (?? only). --- *)
let () =
  let subagent =
    assistant ~finish:"stop"
      [
        tool "subagent"
          (completed [ ("description", Message.String "") ]);
      ]
  in
  let out = render ~verbosity:Tui_message.High [ subagent ] in
  check "subagent empty description pending"
    (contains out "Delegating…" && not (contains out "General Subagent"));
  let skill =
    assistant ~finish:"stop"
      [
        tool "skill"
          (completed
             ~metadata:[ ("name", Message.String "") ]
             [ ("id", Message.String "skill688") ]);
      ]
  in
  let out = render ~verbosity:Tui_message.High [ skill ] in
  check "skill empty metadata name pending"
    (contains out "Loading skill…" && not (contains out "skill688"))

(* --- index.tsx Question: metadata.answers [] is truthy, so
   the Questions block mounts and every question reads
   "(no answer)"; TodoWrite: a completed empty list is
   "Cleared todos", an error never reaches the block. --- *)
let () =
  let question =
    assistant ~finish:"stop"
      [
        tool "question"
          (completed
             ~metadata:[ ("answers", Message.Array []) ]
             [
               ( "questions",
                 Message.Array
                   [
                     Message.Object
                       [ ("question", Message.String "Which688?") ];
                   ] );
             ]);
      ]
  in
  let out = render ~verbosity:Tui_message.High [ question ] in
  check "question empty answers block"
    (contains out "# Questions" && contains out "Which688?"
    && contains out "(no answer)");
  let cleared =
    assistant ~finish:"stop"
      [ tool "todowrite" (completed [ ("todos", Message.Array []) ]) ]
  in
  check "todo completed empty cleared"
    (contains
       (render ~verbosity:Tui_message.High [ cleared ])
       "Cleared todos");
  let failed =
    assistant ~finish:"stop"
      [
        tool "todowrite"
          (Message.Error
             {
               input =
                 [
                   ( "todos",
                     Message.Array
                       [
                         Message.Object
                           [
                             ("content", Message.String "task688");
                             ("status", Message.String "pending");
                           ];
                       ] );
                 ];
               error =
                 {
                   Message.type_ = "unknown";
                   message = "boom688";
                   status = None;
                   retryAfterMs = None;
                   response_body = None;
                 };
               content = None;
               metadata = None;
             });
      ]
  in
  let out = render ~verbosity:Tui_message.High [ failed ] in
  check "todo error failed label no block"
    (contains out "Todo update failed" && not (contains out "# Todos"))

(* --- grouping/session.ts partPath lowercases the tool name
   while tool-display.ts toolDisplay/canonicalToolName do
   not: "Read"/"Grep" group as exploration but count as
   generics, "Question" stands alone as a generic row, and
   in low verbosity a "Read" counts as a tool, not a read. --- *)
let () =
  let exploration =
    assistant ~finish:"stop"
      [
        tool ~id:"r688" "Read"
          (completed [ ("path", Message.String "a688") ]);
        tool ~id:"g688" "Grep"
          (completed [ ("pattern", Message.String "p688") ]);
        Message.Text { text = "done688"; native = None };
      ]
  in
  check "exploration uppercase names count generic"
    (contains
       (render ~verbosity:Tui_message.Medium [ exploration ])
       "Explored: 2 generics");
  check "activity uppercase read counts tool"
    (contains
       (render ~verbosity:Tui_message.Low [ exploration ])
       "2 tools");
  let question =
    assistant ~finish:"stop"
      [
        tool "Question"
          (completed
             [
               ( "questions",
                 Message.Array
                   [
                     Message.Object
                       [ ("question", Message.String "Which688?") ];
                   ] );
             ]);
      ]
  in
  let out = render ~verbosity:Tui_message.Low [ question ] in
  check "uppercase question generic standalone"
    (contains out "✓ Question" && not (contains out "Asked 1 question"))

let () = print_endline "par688 ok"
