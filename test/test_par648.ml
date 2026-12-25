(* par648: transcript/message rendering rescan vs opencode
   v2.6.6 (source read as text only, never compiled or run:
   packages/tui/src/routes/session/{index,message-parts,
   group-view,activity-summary,find,rows}.tsx/.ts,
   grouping/session.ts, util/{tool-display,locale,model}.ts,
   packages/util/src/{session-turn,duration}.ts,
   packages/core/src/session/transfer.ts).

   No provable gap found in this pass; the checks below pin
   the verified behavior at the seams most likely to drift:
   reasoning-group header composition, low-verbosity activity
   counts (execute nested calls, redacted thoughts, distinct
   instruction files), exploration labels for case-variant
   tool names, footer width gates, compaction divider
   usage/provider/cancelled, find part selection, and the
   markdown export transcript's settled/tool-state rules. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par648: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let model : Message.model_ref =
  { providerID = "prov648"; id = "mod648"; variant = None }

let reasoning ?created ?completed text =
  Message.Reasoning
    { text; native = None; time_created = created; time_completed = completed }

let tool ?(id = "tool648") name state =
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

let completed ?metadata input =
  Message.Completed { input; content = []; metadata }

let assistant ?finish ?time_completed content =
  Message.assistant ~id:"msg648" ~agent:"build" ~model ?finish
    ~time_created:1_000L ?time_completed content

let render ?verbosity ?terminal_width ?(width = 80) messages =
  Tui_message.render_messages ~color:false ?verbosity ?terminal_width
    ~width messages
  |> String.concat "\n"

(* --- group-view.tsx reasoning group: completed header is
   "Thought[: latest title] · N steps · duration"; the title
   is the last thought's summary title, duration sums the
   per-part created->completed spans, and a redacted-only
   thought is not a step. --- *)
let () =
  let msg =
    assistant ~finish:"stop" ~time_completed:9_000L
      [
        reasoning ~created:1_000L ~completed:2_500L
          "**First plan**\n\nbody";
        reasoning ~created:3_000L ~completed:3_500L "[REDACTED]";
        reasoning ~created:4_000L ~completed:6_000L
          "**Second plan**\n\nmore";
        Message.Text { text = "answer"; native = None };
      ]
  in
  let out = render ~verbosity:Tui_message.Medium [ msg ] in
  check "reasoning group header"
    (contains out "+ Thought: Second plan · 2 steps · 3.5s");
  check "redacted thought body hidden" (not (contains out "REDACTED"));
  (* a completed untitled last thought clears the title *)
  let msg2 =
    assistant ~finish:"stop" ~time_completed:9_000L
      [
        reasoning ~created:1_000L ~completed:2_000L "**Titled**\n\nbody";
        reasoning ~created:2_000L ~completed:3_000L "plain thought";
        Message.Text { text = "answer"; native = None };
      ]
  in
  let out2 = render ~verbosity:Tui_message.Medium [ msg2 ] in
  check "untitled last thought clears title"
    (contains out2 "+ Thought · 2 steps · 2.0s"
    && not (contains out2 "Titled"))

(* --- activity-summary.ts (low verbosity): finished work
   counts by canonical name, execute counts its finished
   nested calls (running ones excluded, read nested counts
   as read), redacted reasoning is not a thought, and
   instruction loads count distinct files. --- *)
let () =
  let execute =
    tool ~id:"exec648" "execute"
      (completed
         ~metadata:
           [
             ( "toolCalls",
               Message.Array
                 [
                   Message.Object
                     [
                       ("tool", Message.String "read");
                       ("status", Message.String "completed");
                     ];
                   Message.Object
                     [
                       ("tool", Message.String "grep");
                       ("status", Message.String "error");
                     ];
                   Message.Object
                     [
                       ("tool", Message.String "read");
                       ("status", Message.String "running");
                     ];
                 ] );
           ]
         [])
  in
  let instruction path =
    Message.synthetic
      ~metadata:
        [
          ( "instruction",
            Message.Object
              [ ("paths", Message.Array [ Message.String path ]) ] );
        ]
      ~description:"Instructions loaded" "loaded"
  in
  let msg =
    assistant ~finish:"stop" ~time_completed:9_000L
      [
        reasoning ~created:1_000L ~completed:2_000L "thinking";
        reasoning ~created:2_000L ~completed:3_000L "[REDACTED]";
        tool ~id:"bash648" "bash" (completed []);
        tool ~id:"edit648" "edit" (completed []);
        execute;
        Message.Text { text = "done"; native = None };
      ]
  in
  let out =
    render
      [ instruction "/proj/AGENTS.md"; instruction "/proj/AGENTS.md"; msg ]
  in
  check "activity summary counts"
    (contains out
       "+ 1 command, 1 edit, 1 thought, 1 read, 1 tool, 1 instruction")

(* --- group-view.tsx exploration label: grouping matches the
   raw name case-insensitively (partPath toLowerCase) but the
   label goes through toolDisplay/canonicalToolName, so a
   capitalised "Read" groups yet labels as generic; search
   and fetch pluralise with -es. --- *)
let () =
  let msg =
    assistant ~finish:"stop" ~time_completed:9_000L
      [
        tool ~id:"r648" "Read" (completed []);
        tool ~id:"g648" "grep" (completed []);
        tool ~id:"g649" "glob" (completed []);
        tool ~id:"w648" "webfetch" (completed []);
        tool ~id:"w649" "webfetch" (completed []);
        Message.Text { text = "done"; native = None };
      ]
  in
  let out = render ~verbosity:Tui_message.Medium [ msg ] in
  check "exploration label"
    (contains out "Explored: 1 generic, 2 searches, 2 fetches")

(* --- index.tsx AssistantFooter width gates: the model shows
   at terminal width >= 28, the duration below 28 or at
   >= 36 (never in [28, 36)). --- *)
let () =
  let user = Message.user ~id:"user648" ~time_created:1_000L "hi" in
  let msg =
    assistant ~finish:"stop" ~time_completed:3_500L
      [ Message.Text { text = "answer"; native = None } ]
  in
  let at w = render ~terminal_width:w ~width:80 [ user; msg ] in
  check "footer narrow: duration, no model"
    (contains (at 27) "Build · 2.5s"
    && not (contains (at 27) "prov648/mod648"));
  check "footer 28: model, no duration"
    (contains (at 28) "Build · prov648/mod648"
    && not (contains (at 28) "2.5s"));
  check "footer 35: model, no duration"
    (contains (at 35) "Build · prov648/mod648"
    && not (contains (at 35) "2.5s"));
  check "footer 36: model and duration"
    (contains (at 36) "Build · prov648/mod648 · 2.5s")

(* --- index.tsx CompactionMessage divider: usage is
   (input+cache read+write) in / (output+reasoning) out,
   a native-messages completion reads "Provider compaction",
   and a cancelled failure shows no error body. --- *)
let () =
  let tokens : Message.tokens =
    {
      input = 1000.;
      output = 200.;
      reasoning = 50.;
      cache_read = 500.;
      cache_write = 25.;
    }
  in
  let completed_msg =
    Message.Compaction
      {
        base =
          {
            Message.id = "comp648";
            metadata = None;
            time_created = 1_000L;
            extra = [];
          };
        reason = "auto";
        status =
          Message.Compaction_completed
            {
              model = None;
              credentialID = None;
              native_messages = Some [];
              native_extra = [];
              summary = "summary text";
              cost = None;
              tokens = Some tokens;
            };
      }
  in
  let out = render [ completed_msg ] in
  check "provider compaction divider with usage"
    (contains out "Provider compaction · 1.5K in · 250 out");
  let cancelled =
    Message.Compaction
      {
        base =
          {
            Message.id = "comp649";
            metadata = None;
            time_created = 1_000L;
            extra = [];
          };
        reason = "auto";
        status =
          Message.Compaction_failed
            {
              error =
                {
                  Message.type_ = "aborted";
                  message = "secret abort detail";
                  status = None;
                  retryAfterMs = None;
                  response_body = None;
                };
              cost = None;
              tokens = Some tokens;
            };
      }
  in
  let out2 = render [ cancelled ] in
  check "cancelled compaction divider"
    (contains out2 "Compaction · cancelled · 1.5K in · 250 out"
    && not (contains out2 "secret abort detail"))

(* --- find.ts findParts: prompts, assistant text and
   compaction summaries only -- not reasoning or tool output;
   a running compaction's partial summary is searchable, a
   cancelled failure's error is not, and text part ids count
   text ordinals only. --- *)
let () =
  let compaction id status =
    Message.Compaction
      {
        base = { Message.id = id; metadata = None; time_created = 0L; extra = [] };
        reason = "auto";
        status;
      }
  in
  let messages =
    [
      Message.user ~id:"u648" "findme prompt";
      assistant
        [
          reasoning "findme reasoning";
          tool "grep"
            (Message.Completed
               {
                 input = [];
                 content = [ Message.ToolText { text = "findme tool" } ];
                 metadata = None;
               });
          Message.Text { text = "  findme answer  "; native = None };
        ];
      compaction "c648"
        (Message.Compaction_running { summary = "findme partial" });
      compaction "c649"
        (Message.Compaction_failed
           {
             error =
               {
                 Message.type_ = "aborted";
                 message = "findme aborted";
                 status = None;
                 retryAfterMs = None;
                 response_body = None;
               };
             cost = None;
             tokens = None;
           });
    ]
  in
  let parts = Tui_find.parts_of_messages messages in
  let ids =
    List.map (fun (p : Tui_find.part) -> p.message_id ^ ":" ^ p.part_id) parts
  in
  check "find parts selection"
    (ids = [ "u648:message"; "msg648:text:0"; "c648:message" ]);
  check "find counts"
    (List.length (Tui_find.matches messages " FINDME ") = 3)

(* --- index.tsx formatSessionTranscript over the settled
   export set: unsettled assistant/shell/compaction drop,
   tool output is the error message / "" while streaming /
   display content otherwise, thinking and tools toggle. --- *)
let () =
  let session = Session.create_new () in
  let settled =
    assistant ~finish:"stop" ~time_completed:9_000L
      [
        reasoning "secret thoughts";
        tool ~id:"t1" "grep"
          (Message.Completed
             {
               input = [ ("pattern", Message.String "x") ];
               content =
                 [
                   Message.ToolText { text = "hit" };
                   Message.ToolFile
                     {
                       uri = "file:///tmp/a.png";
                       name = None;
                       mime = "image/png";
                     };
                 ];
               metadata = None;
             });
        tool ~id:"t2" "shell"
          (Message.Error
             {
               input = [ ("command", Message.String "false") ];
               content = None;
               metadata = None;
               error =
                 {
                   Message.type_ = "unknown";
                   message = "boom";
                   status = None;
                   retryAfterMs = None;
                   response_body = None;
                 };
             });
        Message.Text { text = "final answer"; native = None };
      ]
  in
  let unsettled =
    assistant [ Message.Text { text = "still streaming"; native = None } ]
  in
  let shell =
    Message.shell ~id:"sh648" ~shellID:"sh1" ~command:"ls"
      ~status:"completed"
      ~output:
        {
          Message.output = "file.txt";
          truncated = false;
          cursor = 0;
          size = 8;
        }
      ()
  in
  let text =
    Session_cmd.format_session_transcript session
      [ Message.user ~id:"u648" "question"; shell; settled; unsettled ]
  in
  check "export user and shell"
    (contains text "## User\n\nquestion"
    && contains text "## Shell\n\n```\n$ ls\nfile.txt\n```");
  check "export thinking and tools"
    (contains text "_Thinking:_\n\nsecret thoughts"
    && contains text "**Tool: grep**"
    && contains text "hit\nfile:///tmp/a.png"
    && contains text "**Tool: shell**"
    && contains text "\n\nboom");
  check "export drops unsettled" (not (contains text "still streaming"));
  let bare =
    Session_cmd.format_session_transcript ~thinking:false ~tools:false
      session [ settled ]
  in
  check "export toggles"
    (contains bare "final answer"
    && not (contains bare "secret thoughts")
    && not (contains bare "**Tool:"))

(* --- markdown table grid: a ragged body row pads to the
   header width and extra cells drop (GFM table shape as
   OpenTUI's grid tableOptions render it). --- *)
let () =
  let lines =
    Tui_message.markdown_lines ~color:false ~width:40
      "| A | B |\n|---|---|\n| 1 |\n| 1 | 2 | 3 |"
  in
  check "table ragged rows"
    (List.length lines = 7
    && contains (String.concat "\n" lines) "│ 1"
    && not (contains (String.concat "\n" lines) "3"))

let () = print_endline "test_par648 ok"
