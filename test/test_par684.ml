(* par684: transcript/message rendering rescan vs opencode
   v2.6.6 (source read as text only, never compiled or run:
   packages/tui/src/routes/session/{index,message-parts,
   group-view,activity-summary,rows,find}.tsx/.ts,
   context/thinking.ts, util/{tool-display,
   collapse-tool-output}.ts, core session/transfer.ts).

   No provable gap found in this pass beyond par676/par680:
   the footer width bands, activity/exploration folding,
   compaction divider, notice rows, sanitize, transcript
   export, copy text, reasoning summary, turn-usage table
   and markdown blocks all matched. These probes pin edges
   no earlier par test names directly. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par684: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let model : Message.model_ref =
  { providerID = "prov684"; id = "mod684"; variant = None }

let err type_ message : Message.error =
  { type_; message; status = None; retryAfterMs = None; response_body = None }

let text_part text = Message.Text { text; native = None }

let reasoning_part ?time_created ?time_completed text =
  Message.Reasoning { text; native = None; time_created; time_completed }

let assistant ?id ?finish ?error ?tokens ?time_completed content =
  Message.assistant ?id ~agent:"build" ~model ?finish ?error ?tokens
    ~time_created:1_000L ?time_completed content

let render ?(width = 80) ?terminal_width ?verbosity ?grouping messages =
  Tui_message.render_messages ~color:false ~width ?terminal_width ?verbosity
    ?grouping messages
  |> String.concat "\n"

let tool ?(id = "tool684") ?(time_completed = Some 1L) name state =
  Message.Tool
    {
      id;
      name;
      executed = None;
      native = None;
      state;
      time_created = 0L;
      time_ran = None;
      time_completed;
    }

let completed ?metadata ?(content = []) input =
  Message.Completed { input; content; metadata }

let running ?(metadata = []) input =
  Message.Running { input; metadata; data = None }

(* --- index.tsx AssistantFooter: the model segment gates on
   terminal width >= 28, the duration shows below 28 or from
   36 up, so the [28, 36) band shows the model alone. The
   gate reads the terminal width, not the content column. --- *)
let () =
  let messages =
    [
      Message.user ~id:"u684" ~time_created:1_000L "hi";
      assistant ~id:"a684" ~finish:"stop" ~time_completed:3_000L
        [ text_part "done" ];
    ]
  in
  let at terminal_width =
    render ~width:80 ~terminal_width messages
  in
  check "footer narrow terminal duration without model"
    (contains (at 27) "Build · 2.0s"
    && not (contains (at 27) "prov684/mod684"));
  check "footer band 28 model without duration"
    (contains (at 28) "Build · prov684/mod684"
    && not (contains (at 28) "2.0s"));
  check "footer band 35 model without duration"
    (contains (at 35) "Build · prov684/mod684"
    && not (contains (at 35) "2.0s"));
  check "footer 36 model and duration"
    (contains (at 36) "Build · prov684/mod684 · 2.0s")

(* --- activity-summary.ts: a finished execute counts its
   finished nested calls (read as read, anything else as a
   tool, running/invalid calls dropped), not itself; with no
   finished nested call a finished execute counts as a tool.
   Until something finishes the label is the first running
   item's busy label, canonical names included. --- *)
let () =
  let call tool status =
    Message.Object
      [ ("tool", Message.String tool); ("status", Message.String status) ]
  in
  let execute metadata state =
    tool ~id:"exec684" "execute"
      (match state with
       | `Completed -> completed ~metadata []
       | `Running -> running ~metadata [])
  in
  let nested =
    [
      ( "toolCalls",
        Message.Array
          [
            call "read" "completed";
            call "bash" "completed";
            call "read" "running";
            call "grep" "bogus";
            Message.String "junk";
          ] );
    ]
  in
  let out =
    render ~verbosity:Tui_message.Low
      [
        assistant ~id:"act684" ~finish:"stop" ~time_completed:2_000L
          [ execute nested `Completed; text_part "x" ];
      ]
  in
  check "activity execute nested counts"
    (contains out "1 read, 1 tool" && not (contains out "command"));
  let out =
    render ~verbosity:Tui_message.Low
      [
        assistant ~id:"act684b" ~finish:"stop" ~time_completed:2_000L
          [
            execute
              [ ("toolCalls", Message.Array [ call "read" "running" ]) ]
              `Completed;
            text_part "x";
          ];
      ]
  in
  check "activity execute no finished nested counts itself"
    (contains out "1 tool");
  let busy name state =
    render ~verbosity:Tui_message.Low
      [ assistant ~id:"busy684" [ tool ~id:"busy-tool684" name state ] ]
  in
  check "activity busy shell is command"
    (contains (busy "bash" (running [])) "Running command…");
  check "activity busy streaming execute is preparing code"
    (contains
       (busy "execute" (Message.Streaming { input = "{}" }))
       "Preparing code…");
  check "activity busy generic names itself"
    (contains (busy "mystery" (running [])) "Running mystery…")

(* --- group-view.tsx exploration label: still Exploring
   at the transcript tail while a grouped tool has no
   completion stamp, Explored
   once every tool completed; counts keep insertion order
   and search/fetch pluralize with -es. --- *)
let () =
  let parts completed =
    [
      tool ~id:"e1" "webfetch" (completed []);
      tool ~id:"e2" "grep" (completed []);
      tool ~id:"e3" "grep" (completed []);
      text_part "x";
    ]
  in
  let done_out =
    render ~verbosity:Tui_message.Medium
      [
        assistant ~id:"exp684" ~finish:"stop" ~time_completed:2_000L
          (parts (fun input -> completed input));
      ]
  in
  check "exploration explored insertion order"
    (contains done_out "Explored: 1 fetch, 2 searches");
  let live =
    [
      tool ~id:"e1" "webfetch" (completed []);
      tool ~id:"e2" ~time_completed:None "grep" (running []);
    ]
  in
  let live_out =
    render ~verbosity:Tui_message.Medium
      [ assistant ~id:"exp684b" live ]
  in
  check "exploration exploring while a tool runs"
    (contains live_out "Exploring: 1 fetch, 1 search"
    && not (contains live_out "Explored:"))

(* --- index.tsx CompactionMessage: a native-messages
   completion is a Provider compaction even with an empty
   message list; usage shows for failed/cancelled too, and
   only the input+output sum gates it, so a negative input
   beside a larger output still prints. --- *)
let () =
  let tokens input output : Message.tokens =
    {
      input;
      output;
      reasoning = 0.;
      cache_read = 0.;
      cache_write = 0.;
    }
  in
  let compaction status =
    Message.Compaction
      {
        base = { Message.id = "comp684"; metadata = None; time_created = 0L; extra = [] };
        reason = "auto";
        status;
      }
  in
  let completed_status ?native_messages ?tokens summary =
    Message.Compaction_completed
      {
        model = None;
        credentialID = None;
        native_messages;
        native_extra = [];
        summary;
        cost = None;
        tokens;
      }
  in
  check "compaction provider label empty native"
    (contains
       (render
          [
            compaction
              (completed_status ~native_messages:[] "sum684");
          ])
       "Provider compaction");
  check "compaction usage negative input"
    (contains
       (render
          [
            compaction
              (completed_status ~tokens:(tokens (-500.) 1000.) "sum684");
          ])
       "-500 in · 1.0K out");
  check "compaction usage sum zero hidden"
    (not
       (contains
          (render
             [
               compaction
                 (completed_status ~tokens:(tokens 500. (-500.)) "sum684");
             ])
          "in ·"));
  let failed type_ =
    compaction
      (Message.Compaction_failed
         {
           error = err type_ "broke684";
           cost = None;
           tokens = Some (tokens 10. 5.);
         })
  in
  let failed_out = render [ failed "unknown" ] in
  check "compaction failed usage and cross"
    (contains failed_out "✗ Compaction · 10 in · 5 out"
    && contains failed_out "broke684");
  let cancelled_out = render [ failed "aborted" ] in
  check "compaction cancelled usage no cross no error"
    (contains cancelled_out "Compaction · cancelled · 10 in · 5 out"
    && not (contains cancelled_out "✗")
    && not (contains cancelled_out "broke684"))

(* --- index.tsx SessionNoticeMessageV2: the completion
   suffix is unconditional (a codemode notice without a
   jobID still ends " · "), an unknown state names itself
   after "!", a subagent actor titlecases per word, and the
   suffix truncates to the row with an ellipsis. --- *)
let () =
  let notice metadata description =
    Message.synthetic ~metadata ~description "ignored"
  in
  let meta pairs =
    List.map (fun (k, v) -> (k, Message.String v)) pairs
  in
  check "notice codemode without jobID keeps separator"
    (contains
       (render
          [
            notice
              (meta [ ("source", "codemode"); ("state", "completed") ])
              "whatever684";
          ])
       "↳ Script finished · \n");
  check "notice unknown state names itself"
    (contains
       (render
          [
            notice
              (meta [ ("source", "shell"); ("state", "paused") ])
              "sleep 684";
          ])
       "! Shell paused · sleep 684");
  check "notice subagent actor titlecase"
    (contains
       (render
          [
            notice
              (meta
                 [
                   ("source", "subagent");
                   ("state", "completed");
                   ("agent", "general-purpose");
                 ])
              "did684";
          ])
       "↳ General-Purpose finished · did684");
  let narrow =
    render ~width:24
      [
        notice
          (meta [ ("source", "shell"); ("state", "completed") ])
          "a-very-long-command-684";
      ]
  in
  check "notice suffix truncates with ellipsis"
    (contains narrow "…" && not (contains narrow "command-684"))

(* --- transfer.ts sanitize: a failed compaction keeps its
   error verbatim (only metadata is touched), a completed
   tool's empty metadata object still redacts while a
   message's empty metadata stays empty, a whitespace-only
   session title is kept, and an empty directory becomes
   "/". --- *)
let () =
  let session =
    Session.create ~title:"  " ~metadata:[] "ses684"
  in
  let compaction =
    Message.Compaction
      {
        base =
          {
            Message.id = "comp684s";
            metadata = Some [];
            time_created = 0L;
            extra = [];
          };
        reason = "auto";
        status =
          Message.Compaction_failed
            {
              error = err "unknown" "keep-me-684";
              cost = None;
              tokens = None;
            };
      }
  in
  let step =
    assistant ~id:"step684s" ~finish:"stop" ~time_completed:2_000L
      [
        tool ~id:"t684s" "grep"
          (completed ~metadata:[] [ ("pattern", Message.String "x") ]);
      ]
  in
  ignore (Session.add_message session compaction);
  ignore (Session.add_message session step);
  let json =
    Session_cmd.export
      { Session_cmd.session; project_id = "p684"; directory = "" }
      ~sanitize:true ()
  in
  check "sanitize failed compaction error kept"
    (contains json "keep-me-684");
  check "sanitize completed tool empty metadata redacts"
    (contains json "\"redacted\": \"tool-metadata:step684s\"");
  check "sanitize empty metadata stays empty"
    (contains json "\"metadata\": {}");
  check "sanitize whitespace title kept"
    (contains json "\"title\": \"  \"");
  check "sanitize empty directory is root"
    (contains json "\"directory\": \"/\"")

(* --- index.tsx formatSessionTranscript + dialog-message
   Copy: an empty text part still heads an Assistant
   section and joins into copy text as a blank line; a tool
   file entry with an empty name exports the empty name,
   not its uri. --- *)
let () =
  let session = Session.create_new () in
  let step =
    assistant ~id:"tr684" ~finish:"stop" ~time_completed:2_000L
      [
        text_part "";
        tool ~id:"tf684" "read"
          (completed
             ~content:
               [
                 Message.ToolFile
                   {
                     uri = "file:///tmp/x684";
                     mime = "text/plain";
                     name = Some "";
                   };
                 Message.ToolText { text = "body684" };
               ]
             [ ("path", Message.String "x") ]);
      ]
  in
  let out = Session_cmd.format_session_transcript session [ step ] in
  check "transcript empty text heads assistant"
    (contains out "## Assistant\n\n\n\n**Tool: read**");
  check "transcript empty file name beats uri"
    (contains out "```\n\n\nbody684"
    && not (contains out "file:///tmp/x684"));
  let copy_step =
    assistant ~id:"cp684"
      [ text_part "a"; reasoning_part "think684"; text_part ""; text_part "b" ]
  in
  check "copy joins empty text parts"
    (Tui_feature.message_copy_text copy_step = "a\n\nb");
  check "copy shell is empty"
    (Tui_feature.message_copy_text
       (Message.shell ~shellID:"sh684" ~command:"ls" ~status:"exited" ())
     = "");
  check "copy skill is its text"
    (Tui_feature.message_copy_text
       (Message.skill ~skill:"s684" ~name:"S684" "skill-text-684")
     = "skill-text-684")

(* --- context/thinking.ts reasoningSummary: a whitespace
   title drops the block but names no title, a single
   newline does not close the title, CRLF blank lines do,
   and the body keeps its leading indentation while losing
   trailing whitespace. --- *)
let () =
  check "reasoning summary whitespace title"
    (Tui_message.reasoning_summary "**  **\n\nbody684" = (None, "body684"));
  check "reasoning summary single newline no title"
    (Tui_message.reasoning_summary "**T684**\nbody"
     = (None, "**T684**\nbody"));
  check "reasoning summary crlf blank line"
    (Tui_message.reasoning_summary "**T684**\r\n\r\n  body684  \n"
     = (Some "T684", "  body684"));
  check "reasoning summary title only"
    (Tui_message.reasoning_summary "**T684**" = (Some "T684", ""))

(* --- index.tsx TurnTokenUsage: a zero-total step drops
   without becoming the previous-cache baseline, a negative
   total step still rows, an empty finish stays empty, and
   a missing cache hit omits the parenthesised percent. --- *)
let () =
  let tokens input cache_read : Message.tokens =
    {
      input;
      output = 0.;
      reasoning = 0.;
      cache_read;
      cache_write = 0.;
    }
  in
  let step id finish tokens =
    assistant ~id ?finish ~tokens ~time_completed:2_000L [ text_part "x" ]
  in
  let lines =
    Tui_message.turn_usage_lines ~color:false ~expanded:true ~width:80
      ~steps:
        [
          step "s1" (Some "stop") (tokens 100. 900.);
          step "s2" (Some "stop") (tokens 0. 0.);
          step "s3" (Some "") (tokens (-50.) 100.);
        ]
      ~previous_cache:None ()
    |> String.concat "\n"
  in
  check "turn usage zero step dropped negative kept"
    (contains lines "Tokens: 2 steps");
  check "turn usage empty finish row"
    (contains lines "\n     " && not (contains lines "unknown"));
  let no_hit =
    Tui_message.turn_usage_lines ~color:false ~width:80
      ~steps:[ step "s4" (Some "stop") (tokens 0. 0.) ]
      ~previous_cache:None ()
  in
  check "turn usage only zero steps is empty" (no_hit = [])

(* --- markdown blocks (message-parts.tsx TextPart over
   OpenTUI markdown): an ATX closing sequence is concealed,
   a setext underline heads the paragraph above it while
   the same dashes after a blank line are a rule, and a
   tab-indented line is indented code, not a rule. --- *)
let () =
  let md text =
    Tui_message.markdown_lines ~color:false ~width:80 text
    |> String.concat "\n"
  in
  check "markdown atx closing concealed"
    (contains (md "# Title684 ##") "Title684"
    && not (contains (md "# Title684 ##") "##"));
  check "markdown setext heading"
    (contains (md "Head684\n---") "Head684"
    && not (contains (md "Head684\n---") "─"));
  check "markdown rule after blank"
    (contains (md "para684\n\n---") "─");
  check "markdown tab indented is code not rule"
    (not (contains (md "\t---") "─") && contains (md "\t---") "---")

(* --- find.ts findParts over rows.ts rows: an empty text
   part is no row, but its ordinal still counts, so the next
   text part is text:1; a whitespace-only user prompt is a
   find part verbatim. --- *)
let () =
  let parts =
    Tui_find.parts_of_messages
      [
        Message.user ~id:"fu684" "  ";
        assistant ~id:"fa684" [ text_part " "; text_part "needle684" ];
      ]
  in
  check "find whitespace user verbatim empty text ordinal counts"
    (List.map
       (fun (p : Tui_find.part) -> (p.message_id, p.part_id, p.text))
       parts
     = [ ("fu684", "message", "  "); ("fa684", "text:1", "needle684") ])

let () = print_endline "par684 ok"
