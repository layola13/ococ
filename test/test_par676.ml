(* par676: transcript/message rendering rescan vs opencode
   v2.6.6 (source read as text only, never compiled or run:
   packages/tui/src/routes/session/{index,message-parts,
   group-view,activity-summary,rows,message-navigation,
   dialog-message}.tsx/.ts, util/tool-display.ts, plus the
   cli-rs messages/{background,skill,footer,compaction} twins).

   No provable gap found in this pass: the row projection
   (synthetic drop, idle-error dedup, terminal footer),
   notice/compaction/shell/user rows, inline tool rows,
   diagnostics, cache-reuse and the markdown transcript all
   matched. These probes pin edges no earlier par test names
   directly. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par676: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let count_occurrences haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i acc =
    if i + n > h then acc
    else go (i + 1) (if String.sub haystack i n = needle then acc + 1 else acc)
  in
  go 0 0

let model : Message.model_ref =
  { providerID = "prov676"; id = "mod676"; variant = None }

let err type_ message : Message.error =
  { type_; message; status = None; retryAfterMs = None; response_body = None }

let text_part text = Message.Text { text; native = None }

let assistant ?finish ?error ?retry ?time_completed content =
  Message.assistant ~id:"msg676" ~agent:"build" ~model ?finish ?error ?retry
    ~time_created:1_000L ?time_completed content

let render ?(width = 80) messages =
  Tui_message.render_messages ~color:false ~width messages
  |> String.concat "\n"

let tool ?(id = "tool676") name state =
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

(* --- rows.ts reduceSessionRows: a synthetic without a
   non-blank description is dropped before rendering, even a
   background-completion one; with a description the notice
   heading/suffix render, a missing state reads "! ... finished"
   and a cancelled state names itself. --- *)
let () =
  let completion ?description state =
    Message.synthetic
      ~metadata:
        [
          ("source", Message.String "shell");
          ("state", Message.String state);
        ]
      ?description "ignored text"
  in
  check "synthetic completion without description dropped"
    (not (contains (render [ completion "completed" ]) "Shell finished"));
  check "synthetic whitespace description dropped"
    (not
       (contains
          (render [ completion ~description:"  \t " "completed" ])
          "Shell finished"));
  check "synthetic completion with description"
    (contains
       (render [ completion ~description:"ls  -la" "completed" ])
       "↳ Shell finished · ls -la");
  let no_state =
    Message.synthetic
      ~metadata:[ ("source", Message.String "codemode"); ("jobID", Message.String "job-9") ]
      ~description:"whatever" "x"
  in
  check "codemode notice uses jobID, missing state is !"
    (contains (render [ no_state ]) "! Script finished · job-9");
  check "cancelled notice heading"
    (contains
       (render [ completion ~description:"sleep 9" "cancelled" ])
       "! Shell cancelled · sleep 9");
  check "plain synthetic without description dropped"
    (not (contains (render [ Message.synthetic "hello" ]) "Notice"));
  check "goal synthetic icon row"
    (contains
       (render
          [
            Message.synthetic
              ~metadata:[ ("source", Message.String "goal") ]
              ~description:"goal done" "x";
          ])
       "◎ goal done")

(* --- rows.ts shownError: an idle marker repeating the last
   step's error is hidden once, then the marker resets the
   dedup so a second identical idle error shows; a completed
   compaction in between also clears it. --- *)
let () =
  let quota = err "provider.quota" "Insufficient funds676" in
  let counter = ref 0 in
  let fresh () = incr counter; string_of_int !counter in
  let step () =
    Message.assistant ~id:("step676-" ^ fresh ()) ~agent:"build" ~model
      ~error:quota ~time_created:1_000L ~time_completed:2_000L
      [ text_part "hi" ]
  in
  let idle () = Message.idle ~error:quota "failed" in
  check "idle repeats step error once"
    (count_occurrences (render [ step (); idle () ]) "Insufficient funds676" = 1);
  check "second idle error shows after reset"
    (count_occurrences (render [ step (); idle (); idle () ]) "Insufficient funds676"
     = 2);
  let compaction =
    Message.Compaction
      {
        base = { Message.id = "comp676"; metadata = None; time_created = 0L; extra = [] };
        reason = "auto";
        status =
          Message.Compaction_completed
            {
              model = None;
              credentialID = None;
              native_messages = None;
              native_extra = [];
              summary = "summary676";
              cost = None;
              tokens = None;
            };
      }
  in
  check "completed compaction clears shown error"
    (count_occurrences
       (render [ step (); compaction; idle () ])
       "Insufficient funds676"
     = 2);
  check "idle error with different message shows"
    (contains
       (render
          [ step (); Message.idle ~error:(err "unknown" "other676") "failed" ])
       "Error: other676")

(* --- rows.ts terminal footer: finish tool-calls/unknown/""
   is not terminal, an error or a retry forces the footer. --- *)
let () =
  let footer_of msg = contains (render [ msg ]) "Build · prov676/mod676" in
  check "finish unknown no footer"
    (not
       (footer_of
          (assistant ~finish:"unknown" ~time_completed:2_000L
             [ text_part "a" ])));
  check "finish empty no footer"
    (not
       (footer_of
          (assistant ~finish:"" ~time_completed:2_000L [ text_part "a" ])));
  check "finish tool-calls no footer"
    (not
       (footer_of
          (assistant ~finish:"tool-calls" ~time_completed:2_000L
             [ text_part "a" ])));
  check "error forces footer"
    (footer_of
       (assistant ~finish:"tool-calls"
          ~error:(err "unknown" "boom676") ~time_completed:2_000L
          [ text_part "a" ]));
  let retry : Message.assistant_retry =
    { attempt = 2; at = 0L; error = err "unknown" "flaky676" }
  in
  let out =
    render
      [
        assistant ~finish:"tool-calls" ~retry ~time_completed:2_000L
          [ text_part "a" ];
      ]
  in
  check "retry forces footer and due line"
    (contains out "Build · prov676/mod676"
    && contains out "Retry due · attempt 2 · flaky676")

(* --- message-parts.tsx reasoningContent strips only the
   first [REDACTED]; toolDisplay canonicalizes bash/task/
   apply_patch case-sensitively. --- *)
let () =
  check "second redacted kept"
    (Tui_message.reasoning_content "[REDACTED] x [REDACTED]"
     = "x [REDACTED]");
  check "tool display canonical"
    (Tui_message.tool_display "bash" = "shell"
    && Tui_message.tool_display "task" = "subagent"
    && Tui_message.tool_display "apply_patch" = "patch"
    && Tui_message.tool_display "Bash" = "generic"
    && Tui_message.tool_display "todowrite" = "todowrite"
    && Tui_message.tool_display "mystery" = "generic")

(* --- index.tsx inline rows: glob/grep count 0 is falsy and
   hidden, a negative count shows; read range with a null
   offset / string limit; skill with an empty name stays
   pending; question answers that are not arrays read as
   (no answer) and empty questions drop from the count. --- *)
let () =
  let counter = ref 100 in
  let row_of part =
    incr counter;
    Tui_message.render_messages ~color:false
      ~grouping:Tui_message.Grouping_none ~verbosity:Tui_message.High ~width:80
      [
        Message.assistant
          ~id:("row676-" ^ string_of_int !counter)
          ~agent:"build" ~model ~finish:"stop" ~time_created:1_000L
          ~time_completed:2_000L [ part; text_part "x" ];
      ]
    |> String.concat "\n"
  in
  check "glob count zero hidden"
    (not
       (contains
          (row_of
             (tool "glob"
                (completed
                   ~metadata:[ ("count", Message.Int 0) ]
                   [ ("pattern", Message.String "*.ml") ])))
          "match"));
  check "glob negative count shows"
    (contains
       (row_of
          (tool "glob"
             (completed
                ~metadata:[ ("count", Message.Int (-2)) ]
                [ ("pattern", Message.String "*.ml") ])))
       "(-2 matches)");
  check "read null offset range"
    (contains
       (row_of
          (tool "read"
             (completed
                [ ("path", Message.String "a.ml"); ("offset", Message.Null) ])))
       "Read a.ml:1-");
  check "read string limit end"
    (contains
       (row_of
          (tool "read"
             (completed
                [
                  ("path", Message.String "a.ml");
                  ("offset", Message.Int 5);
                  ("limit", Message.String "x");
                ])))
       "Read a.ml:5-4");
  check "skill empty name pending"
    (contains
       (row_of
          (tool "skill"
             (completed
                ~metadata:[ ("name", Message.String "") ]
                [ ("id", Message.String "s1") ])))
       "Loading skill…");
  let questions =
    tool "question"
      (completed
         ~metadata:
           [
             ( "answers",
               Message.Array
                 [
                   Message.String "not-array";
                   Message.Array [ Message.String "yes"; Message.Int 3 ];
                 ] );
           ]
         [
           ( "questions",
             Message.Array
               [
                 Message.Object [ ("question", Message.String "First?") ];
                 Message.Object [ ("question", Message.String "") ];
                 Message.Object [ ("question", Message.String "Second?") ];
               ] );
         ])
  in
  let out = row_of questions in
  check "question answers parsing"
    (contains out "First?" && contains out "(no answer)"
    && contains out "Second?" && contains out "yes"
    && not (contains out "yes,"));
  check "question count drops empty"
    (contains
       (row_of
          (tool "question"
             (completed
                [
                  ( "questions",
                    Message.Array
                      [
                        Message.Object
                          [ ("question", Message.String "Only?") ];
                        Message.Object [ ("question", Message.String "") ];
                      ] );
                ])))
       "Asked 1 question")

(* --- index.tsx parseDiagnostics via Diagnostics: severity
   must be exactly 1, an empty message drops, at most three
   show, fractional line/character print as JS numbers. --- *)
let () =
  let diag severity line character message =
    Message.Object
      [
        ("severity", severity);
        ( "range",
          Message.Object
            [
              ( "start",
                Message.Object
                  [
                    ("line", Message.Float line);
                    ("character", Message.Float character);
                  ] );
            ] );
        ("message", Message.String message);
      ]
  in
  let metadata =
    [
      ( "diagnostics",
        Message.Object
          [
            ( "a.ml",
              Message.Array
                [
                  diag (Message.Int 2) 0. 0. "warning676";
                  diag (Message.Float 1.) 1.5 2. "first676";
                  diag (Message.Int 1) 0. 0. "";
                  diag (Message.Int 1) 2. 0. "second676";
                  diag (Message.Int 1) 3. 0. "third676";
                  diag (Message.Int 1) 4. 0. "fourth676";
                ] );
          ] );
    ]
  in
  let lines =
    Tui_message.diagnostics_lines ~color:false
      ~theme:Tui_theme.default metadata "a.ml"
    |> List.map fst |> String.concat "\n"
  in
  check "diagnostics filtering"
    (contains lines "Error [2.5:3] first676"
    && contains lines "second676" && contains lines "third676"
    && not (contains lines "warning676")
    && not (contains lines "fourth676"))

(* --- rows.ts cacheReuseDrop: the OpenAI bucket exemption is
   exactly [1024, 2048]; a variant change breaks comparison. --- *)
let () =
  let openai : Message.model_ref =
    { providerID = "openai"; id = "gpt676"; variant = None }
  in
  let drop prev cur m = Tui_message.cache_reuse_drop (Some (prev, m)) (cur, m) in
  check "openai drop 1023 counts" (drop 2023. 1000. openai = Some 1023.);
  check "openai drop 1024 exempt" (drop 2024. 1000. openai = None);
  check "openai drop 2048 exempt" (drop 3048. 1000. openai = None);
  check "openai drop 2049 counts" (drop 3049. 1000. openai = Some 2049.);
  check "variant mismatch no drop"
    (Tui_message.cache_reuse_drop
       (Some (5000., openai))
       (100., { openai with variant = Some "high" })
     = None);
  check "cache growth no drop" (drop 100. 5000. model = None)

(* --- index.tsx subagentModelLabel / changeCounts edges. --- *)
let () =
  check "subagent label variant split"
    (Tui_message.subagent_model_label (Some "prov676/mod676#high#extra") []
     = Some "prov676/mod676 (high)"
    && Tui_message.subagent_model_label (Some "prov676/mod676#") []
       = Some "prov676/mod676"
    && Tui_message.subagent_model_label (Some "#high") [] = Some " (high)"
    && Tui_message.subagent_model_label (Some "#") [] = None);
  check "change counts fractional and negative"
    (Tui_message.change_counts 0.5 0.5 = Some "+0.5 -0.5 line"
    && Tui_message.change_counts (-1.) (-1.) = Some " lines"
    && Tui_message.change_counts 0. 1. = Some "-1 line")

(* --- index.tsx UserMessage gate: whitespace-only text alone
   hides, beside a file chip it shows; ShellMessage error
   precedence killed > timeout > exit code. --- *)
let () =
  check "whitespace user hidden"
    (not (contains (render [ Message.user "  \n " ]) "┃"));
  let with_file =
    Message.user
      ~files:
        [
          Message.Object
            [
              ("mime", Message.String "application/x-directory");
              ("name", Message.String "src676");
            ];
        ]
      " "
  in
  check "whitespace user with dir chip"
    (contains (render [ with_file ]) "dir" && contains (render [ with_file ]) "src676");
  let shell status exit =
    Message.shell ~shellID:"sh676" ~command:"make" ~status ?exit ()
  in
  check "shell killed beats exit"
    (contains (render [ shell "killed" (Some 3.) ]) "Command cancelled");
  check "shell timeout beats exit"
    (contains (render [ shell "timeout" (Some 3.) ]) "Command timed out");
  check "shell exit zero quiet"
    (not (contains (render [ shell "exited" (Some 0.) ]) "Command exited"));
  check "shell negative exit"
    (contains
       (render [ shell "exited" (Some (-1.)) ])
       "Command exited with code -1")

(* --- index.tsx formatSessionTranscript: a running tool in a
   settled assistant exports empty output, a streaming tool's
   string input is verbatim, reasoning-only assistant drops
   with thinking off, an empty user still heads a section. --- *)
let () =
  let session = Session.create_new () in
  let settled =
    assistant ~finish:"stop" ~time_completed:2_000L
      [
        tool ~id:"run676" "grep"
          (Message.Running
             {
               input = [ ("pattern", Message.String "x") ];
               metadata = [];
               data = None;
             });
        tool ~id:"str676" "shell"
          (Message.Streaming { input = "{\"command\":\"ls\"}" });
      ]
  in
  let out =
    Session_cmd.format_session_transcript session
      [ Message.user ""; settled ]
  in
  check "transcript empty user section" (contains out "## User\n\n\n\n---");
  check "transcript running tool empty output"
    (contains out "**Tool: grep**" && contains out "```\n\n\n\n**Tool: shell**");
  check "transcript streaming input verbatim"
    (contains out "```json\n{\"command\":\"ls\"}\n```");
  let reasoning_only =
    assistant ~finish:"stop" ~time_completed:2_000L
      [
        Message.Reasoning
          {
            text = "secret676";
            native = None;
            time_created = None;
            time_completed = None;
          };
      ]
  in
  check "transcript reasoning-only drops without thinking"
    (not
       (contains
          (Session_cmd.format_session_transcript ~thinking:false session
             [ reasoning_only ])
          "## Assistant"))

let () = print_endline "par676 ok"
