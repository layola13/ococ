(* par572: transcript/message/tool scan against opencode v2.6.6
   (read-only text comparison; original not compiled or run).
   Sources checked: routes/session/index.tsx, message-parts.tsx,
   group-view.tsx, rows.ts, grouping/{session,tree}.ts,
   activity-summary.ts, find.ts, gallery.ts, dialog-{message,
   timeline,execute}.tsx, component/media/model.ts,
   prompt/attachment.ts, util/{tool-display,locale,presentation,
   error-details,marquee,thinking-syntax,model,error,todo,
   path-format,filetype}.ts, ui/{file-path,session-link,
   inline-math}.ts, component/{spinner,todo-item,patch-diff,
   retry-provider}.tsx, and packages/util/src/{session-turn,
   duration,execute-output}.ts.
   Conclusion: no provable gap in this lane; zero lib/ changes.
   The pins below lock edge semantics that are easy to regress:
   case-sensitive toolDisplay vs lowercase grouping paths,
   empty-string ?? (not ||) fallbacks in tool/notice rendering,
   JS number/key-order semantics in summaries, negative and
   fractional counts/ranges, reasoning duration fallbacks,
   footer tps toFixed binary-midpoint behavior, and duplicate
   inline-image chip deduplication (mention required).
   Known settled divergences left untouched: turn-usage Hit
   column (TS/cli-rs, par444) and ses_ mention click. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par572: " ^ name)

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
    else if String.sub haystack i n = needle then go (i + n) (acc + 1)
    else go (i + 1) acc
  in
  if n = 0 then 0 else go 0 0

let str k v = (k, Message.String v)

let model : Message.model_ref =
  { providerID = "p"; id = "m"; variant = None }

let tool ?(id = "t1") name state : Message.assistant_content =
  Message.Tool
    {
      id;
      name;
      executed = None;
      native = None;
      state;
      time_created = 0L;
      time_ran = None;
      time_completed = Some 10L;
    }

let completed ?(metadata = []) ?(content = []) input =
  Message.Completed { input; content; metadata = Some metadata }

let running ?(metadata = []) input =
  Message.Running { input; metadata; data = None }

let error_state ?(metadata = []) ?content input message =
  Message.Error
    {
      input;
      error =
        {
          Message.type_ = "unknown";
          message;
          status = None;
          retryAfterMs = None;
          response_body = None;
        };
      content;
      metadata = Some metadata;
    }

let assistant ?finish ?error ?time_completed content =
  Message.assistant ~id:"m1" ~agent:"build" ~model ~time_created:0L
    ?finish ?error ?time_completed content

let render ?(verbosity = Tui_message.Medium) ?(thinking = Tui_message.Hide)
    ?(subagent_costs = []) messages =
  Tui_message.render_messages ~color:false ~animations:false ~verbosity
    ~thinking ~subagent_costs ~width:80 messages
  |> String.concat "\n"

let render1 ?verbosity ?thinking ?subagent_costs message =
  render ?verbosity ?thinking ?subagent_costs [ message ]

let tool_lines ?subagent_costs part =
  Tui_message.tool_part_lines ~color:false ~animations:false
    ?subagent_costs ~width:80 part
  |> String.concat "\n"

(* A: case sensitivity *)
let () =
  let text =
    render1
      (assistant
         [
           tool ~id:"a" "Read" (completed [ str "path" "a.txt" ]);
           tool ~id:"b" "GREP" (completed [ str "pattern" "x" ]);
         ])
  in
  check "exploration uppercase generic" (contains text "Explored: 2 generics");
  let text =
    render1 ~verbosity:Tui_message.Low
      (assistant
         [
           tool ~id:"a" "Bash" (completed [ str "command" "ls" ]);
           tool ~id:"b" "READ" (completed [ str "path" "a.txt" ]);
         ])
  in
  check "activity uppercase tools" (contains text "2 tools");
  check "busy Bash"
    (Tui_message.busy_label (tool "Bash" (running [])) = "Running Bash\u{2026}");
  check "busy Apply_Patch"
    (Tui_message.busy_label (tool "Apply_Patch" (running []))
     = "Running Apply_Patch\u{2026}");
  let text =
    render1
      (assistant
         [
           tool ~id:"a" "read" (completed [ str "path" "a.txt" ]);
           tool ~id:"b" "QUESTION"
             (completed
                [
                  ( "questions",
                    Message.Array
                      [
                        Message.Object
                          [ str "question" "Why?" ];
                      ] );
                ]);
           tool ~id:"c" "read" (completed [ str "path" "b.txt" ]);
         ])
  in
  check "QUESTION generic standalone"
    (contains text "QUESTION" && not (contains text "Asked"));
  check "QUESTION splits exploration"
    (count_occurrences text "Explored: 1 read" = 2)

(* B: empty-string fallbacks *)
let () =
  let text =
    render1
      (assistant
         [
           tool "skill"
             (completed ~metadata:[ str "name" "" ] [ str "id" "x" ]);
         ])
  in
  check "skill empty metadata name pending"
    (contains text "Loading skill" && not (contains text "Skill \"x\""));
  let text =
    render1
      (assistant
         [
           tool "task"
             (completed
                [ str "description" "desc"; str "agent" "" ]);
         ])
  in
  check "subagent empty agent" (contains text " Subagent \u{2014} desc");
  let text =
    tool_lines
      (tool "websearch"
         (completed ~metadata:[ str "provider" "Opencode" ]
            [ str "query" "q" ]))
  in
  check "websearch Opencode not OpenCode"
    (contains text "Web Search via Opencode \"q\"");
  let notice metadata description =
    Message.synthetic ~metadata ~description "body"
  in
  let text =
    render1
      (notice
         [ str "source" "shell"; str "state" "" ]
         "ls")
  in
  check "notice empty state" (contains text "! Shell  \u{00b7} ls");
  let text =
    render1
      (notice
         [
           str "source" "subagent";
           str "state" "completed";
           str "agent" "";
         ]
         "done")
  in
  check "notice empty agent"
    (contains text "\u{21b3}  finished \u{00b7} done");
  let text =
    render1
      (notice
         [
           str "source" "codemode";
           str "state" "completed";
           str "jobID" "";
         ]
         "ignored")
  in
  check "notice codemode empty job"
    (contains text "\u{21b3} Script finished \u{00b7} ");
  let text = render1 (Message.system ~description:"" "body") in
  check "system empty description"
    (contains text "\u{25c8}" && not (contains text "Instructions updated"));
  let file =
    Message.Object
      [
        str "mime" "text/plain";
        str "name" "";
        ( "source",
          Message.Object
            [ str "type" "uri"; str "uri" "file:///tmp/x.txt" ] );
      ]
  in
  let text = render1 (Message.user ~files:[ file ] "hi") in
  check "user file empty name"
    (contains text "file" && not (contains text "attachment")
    && not (contains text "/tmp/x.txt"));
  let text =
    render1
      (Message.location_switched
         { Message.directory = ""; workspaceID = None })
  in
  check "location empty directory" (contains text "\u{21b3} Moved to")

(* C: tool edges *)
let () =
  let text =
    tool_lines
      (tool "read"
         (completed
            ~metadata:
              [
                ( "loaded",
                  Message.Array
                    [ Message.String ""; Message.String "AGENTS.md" ] );
              ]
            [ str "path" "a.txt" ]))
  in
  check "read loaded empty and named"
    (count_occurrences text "Loaded" = 2
    && contains text "Loaded AGENTS.md");
  let text =
    tool_lines
      (tool "glob"
         (completed ~metadata:[ ("count", Message.Int 3) ]
            [ str "pattern" ""; str "path" "src" ]))
  in
  check "glob empty pattern pending"
    (contains text "Finding files" && not (contains text "Glob"));
  let text =
    render1 (assistant [ tool "mytool" (error_state [] "") ])
  in
  check "generic empty error pending" (contains text "\u{22ef} mytool");
  let text =
    render1
      (assistant
         [ tool "mytool" (error_state [ str "k" "v" ] " ") ])
  in
  check "generic whitespace error failed"
    (contains text "\u{2717}" && contains text "mytool [k=v]");
  let text =
    render1
      (assistant
         [
           tool "execute"
             (completed
                ~metadata:
                  [
                    ( "toolCalls",
                      Message.Array
                        [
                          Message.Object
                            [
                              str "tool" "read";
                              str "status" "interrupted";
                            ];
                        ] );
                  ]
                [ str "code" "x" ]);
         ])
  in
  check "execute interrupted call row" (contains text "\u{203a} read");
  let text =
    render1 ~verbosity:Tui_message.Low
      (assistant
         [
           tool "execute"
             (completed
                ~metadata:
                  [
                    ( "toolCalls",
                      Message.Array
                        [
                          Message.Object
                            [
                              str "tool" "read";
                              str "status" "interrupted";
                            ];
                        ] );
                  ]
                [ str "code" "x" ]);
         ])
  in
  check "execute interrupted counts read" (contains text "1 read");
  let text =
    render1
      (assistant
         [
           tool "question"
             (completed
                ~metadata:[ ("answers", Message.Array []) ]
                [ ("questions", Message.Array []) ]);
         ])
  in
  check "question answers no questions"
    (contains text "# Questions" && not (contains text "(no answer)"));
  let text =
    render1
      (assistant
         [
           tool "todowrite"
             (completed
                [
                  ( "todos",
                    Message.Array
                      [
                        Message.Object
                          [ str "content" ""; str "status" "completed" ];
                      ] );
                ]);
         ])
  in
  check "todo empty content cleared" (contains text "Cleared todos");
  let text =
    render1
      (assistant
         [
           tool "write"
             (completed [ str "path" "a.txt"; str "content" "" ]);
         ])
  in
  check "write empty content block" (contains text "# Wrote");
  let text =
    render1
      (assistant [ tool "edit" (completed [ str "path" "" ]) ])
  in
  check "edit empty path preparing" (contains text "# Preparing edit");
  let text =
    render1
      (assistant
         [
           tool "apply_patch"
             (completed [ str "patchText" "*** Add File:  \n" ]);
         ])
  in
  check "patch blank target" (contains text "Patching");
  let text =
    render1
      (assistant
         [
           tool "apply_patch"
             (completed
                [
                  str "patchText"
                    "*** Update File: a.txt\n*** Move to: b.txt\n";
                ]);
         ])
  in
  check "patch move target single" (contains text "Patching");
  check "patch move names source" (contains text "a.txt");
  let shell_msg status exit =
    Message.shell ~shellID:"s1" ~command:"ls" ~status ?exit ()
  in
  check "shell exit -1"
    (contains (render1 (shell_msg "exited" (Some (-1.))))
       "Command exited with code -1");
  check "shell exit 0 quiet"
    (not (contains (render1 (shell_msg "exited" (Some 0.))) "exited with"));
  let text = render1 (shell_msg "killed" (Some 2.)) in
  check "shell killed overrides exit"
    (contains text "Command cancelled"
    && not (contains text "exited with code"));
  let text =
    render1
      (assistant
         [
           tool "shell"
             (completed [ str "command" "ls"; str "workdir" "." ]);
         ])
  in
  check "shell workdir dot" (contains text "$ ls" && not (contains text "cd ."));
  let text =
    render1
      (assistant
         [
           tool "shell"
             (completed
                ~content:[ Message.ToolText { text = "hi-output" } ]
                [ str "command" "" ]);
         ])
  in
  check "shell empty command hides output"
    (contains text "Writing command" && not (contains text "hi-output"));
  let text =
    render1
      (assistant
         [
           tool "task"
             (completed
                [
                  str "description" "desc";
                  str "agent" "general";
                  str "sessionID" "";
                ]);
         ])
  in
  check "subagent empty session not continuation"
    (contains text "General Subagent \u{2014} desc"
    && not (contains text "Continue"));
  let text =
    render1 ~subagent_costs:[ ("child", 1.5) ]
      (assistant
         [
           tool "task"
             (completed
                ~metadata:
                  [ str "sessionID" ""; str "sessionId" "child" ]
                [ str "description" "desc" ]);
         ])
  in
  check "subagent empty sessionID blocks sessionId cost"
    (not (contains text "$1.50"));
  let text =
    tool_lines
      (tool "read"
         (completed
            [
              str "path" "a.txt";
              ("offset", Message.Int (-5));
              ("limit", Message.Int (-2));
            ]))
  in
  check "read negative range" (contains text "Read a.txt:-5--8");
  let text =
    tool_lines
      (tool "read"
         (completed
            [
              str "path" "a.txt";
              str "offset" "5";
              ("limit", Message.Bool true);
            ]))
  in
  check "read nonnumber offset limit" (contains text "Read a.txt:1-0");
  let text =
    tool_lines
      (tool "grep"
         (completed ~metadata:[ ("matches", Message.Int (-1)) ]
            [ str "pattern" "x" ]))
  in
  check "grep negative matches" (contains text "(-1 matches)");
  let text =
    tool_lines
      (tool "grep"
         (completed ~metadata:[ ("matches", Message.Float 1.5) ]
            [ str "pattern" "x" ]))
  in
  check "grep fractional matches" (contains text "(1.5 matches)")

(* D: messages *)
let () =
  let compaction status =
    Message.Compaction
      {
        base = Message.base ~id:"c1" ~time_created:0L ();
        reason = "manual";
        status;
      }
  in
  let tokens : Message.tokens =
    {
      input = -500.;
      output = 1000.;
      reasoning = 0.;
      cache_read = 0.;
      cache_write = 0.;
    }
  in
  let text =
    render1
      (compaction
         (Message.Compaction_completed
            {
              model = None;
              credentialID = None;
              native_messages = None;
              native_extra = [];
              summary = "sum";
              cost = None;
              tokens = Some tokens;
            }))
  in
  check "compaction negative input usage"
    (contains text "-500 in" && contains text "1.0K out");
  let text =
    render1
      (compaction
         (Message.Compaction_failed
            {
              error =
                {
                  Message.type_ = "aborted";
                  message = "stop";
                  status = None;
                  retryAfterMs = None;
                  response_body = None;
                };
              cost = None;
              tokens = None;
            }))
  in
  check "compaction cancelled"
    (contains text "cancelled" && not (contains text "stop"));
  let empty_error : Message.error =
    {
      type_ = "unknown";
      message = "";
      status = None;
      retryAfterMs = None;
      response_body = None;
    }
  in
  let text = render1 (Message.idle ~error:empty_error "failed") in
  check "idle empty error json"
    (contains text "Error: {" && contains text "\"type\": \"unknown\"");
  let text =
    render1
      (assistant ~finish:"stop" ~error:empty_error
         [ Message.Text { text = "hi"; native = None } ])
  in
  check "footer empty error json" (contains text "\"message\": \"\"");
  let reasoning created completed_at =
    Message.Reasoning
      {
        text = "plan";
        native = None;
        time_created = created;
        time_completed = completed_at;
      }
  in
  let lines =
    Tui_message.reasoning_part_lines ~color:false ~animations:false
      ~thinking:Tui_message.Show ~message_created:1000L ~width:80
      (reasoning None (Some 2500L))
  in
  check "reasoning duration message created fallback"
    (List.exists (fun l -> contains l "Thought: 1.5s") lines);
  let lines =
    Tui_message.reasoning_group_lines ~color:false ~animations:false
      ~width:80
      [ reasoning None (Some 5000L); reasoning (Some 0L) (Some 1000L) ]
  in
  check "reasoning group duration both stamps only"
    (List.exists
       (fun l -> contains l "Thought \u{00b7} 2 steps \u{00b7} 1.0s")
       lines);
  let text =
    render1 ~verbosity:Tui_message.Low
      (assistant
         [
           tool ~id:"a" "shell" (completed [ str "command" "ls" ]);
           Message.Text { text = "  "; native = None };
           tool ~id:"b" "read" (completed [ str "path" "a.txt" ]);
         ])
  in
  check "empty text does not split activity"
    (contains text "1 command, 1 read");
  let text =
    render1
      (Message.synthetic
         ~metadata:[ str "source" "shell"; str "state" "completed" ]
         ~description:" " "ls")
  in
  check "synthetic whitespace description dropped"
    (not (contains text "Shell finished"));
  let text = render1 (Message.system ~description:" " "body") in
  check "system whitespace description row" (contains text "\u{25c8}");
  check "copy assistant empty text parts"
    (Tui_feature.message_copy_text
       (assistant
          [
            Message.Text { text = ""; native = None };
            Message.Text { text = "hi"; native = None };
            reasoning None None;
            Message.Text { text = ""; native = None };
          ])
     = "\nhi\n");
  check "copy synthetic text not description"
    (Tui_feature.message_copy_text
       (Message.synthetic ~description:"desc" "full text")
     = "full text");
  check "copy shell empty"
    (Tui_feature.message_copy_text
       (Message.shell ~shellID:"s" ~command:"ls" ~status:"exited" ())
     = "")

(* E: turn-token tool summary / generic summary / tool output *)
let () =
  let summary input =
    Tui_message.turn_token_tool_summary (tool "x" (completed input))
  in
  check "turn summary integer key order"
    (summary
       [
         str "b" "2";
         str "10" "x";
         str "2" "y";
         ("a", Message.Bool true);
       ]
     = "2: y  10: x  b: 2  a: true");
  check "turn summary primary nonprimitive"
    (summary
       [
         ("command", Message.Object [ str "x" "y" ]);
         str "pattern" "pat";
       ]
     = "pattern: pat");
  check "turn summary primary empty"
    (summary [ str "command" ""; str "k" "v" ] = "k: v");
  check "turn summary primary zero"
    (summary [ ("command", Message.Int 0); str "k" "v" ] = "0  k: v");
  check "turn summary primary false"
    (summary [ ("command", Message.Bool false); str "k" "v" ]
     = "false  k: v");
  check "turn summary detail empty value"
    (summary [ str "k" "" ] = "k: ");
  check "turn summary duplicate keys"
    (summary [ str "k" "1"; str "k" "2" ] = "k: 2");
  check "turn summary streaming raw"
    (Tui_message.turn_token_tool_summary
       (tool "x" (Message.Streaming { input = "raw {json" }))
     = "raw {json");
  let generic input = tool_lines (tool "mytool" (completed input)) in
  check "generic integer key order"
    (contains
       (generic
          [ str "b" "2"; str "10" "x"; str "2" "y" ])
       "mytool [2=y, 10=x, b=2]");
  check "generic duplicate keys"
    (contains (generic [ str "k" "1"; str "k" "2" ]) "mytool [k=2]");
  check "generic nan infinity"
    (contains
       (generic
          [
            ("a", Message.Float Float.nan);
            ("b", Message.Float Float.infinity);
            ("c", Message.Float Float.neg_infinity);
          ])
       "[a=NaN, b=Infinity, c=-Infinity]");
  check "generic negative zero and exponents"
    (contains
       (generic
          [
            ("a", Message.Float (-0.));
            ("b", Message.Float 1e21);
            ("c", Message.Float 1e-7);
          ])
       "[a=0, b=1e+21, c=1e-7]");
  check "generic omits null nested"
    (contains
       (generic
          [
            ("a", Message.Null);
            ("b", Message.Array [ Message.Int 1 ]);
            ("c", Message.Object []);
            str "d" "v";
          ])
       "mytool [d=v]");
  check "tool output file name empty kept"
    (Tui_message.tool_output
       (completed
          ~content:
            [
              Message.ToolText { text = "a" };
              Message.ToolFile
                { uri = "u"; mime = "text/plain"; name = Some "" };
              Message.ToolFile
                { uri = "v"; mime = "text/plain"; name = None };
              Message.ToolText { text = "" };
            ]
          [])
     = Some "a\n\nv\n");
  check "tool output running empty"
    (Tui_message.tool_output (running []) = Some "");
  check "tool output streaming none"
    (Tui_message.tool_output (Message.Streaming { input = "x" }) = None)

(* F: patched files / applied / execute preview / question answers *)
let () =
  let patch_file type_ file patch additions deletions =
    Message.Object
      [
        str "type" type_;
        str "file" file;
        str "filePath" file;
        str "patch" patch;
        ("additions", Message.Float additions);
        ("deletions", Message.Float deletions);
      ]
  in
  let text =
    tool_lines
      (tool "apply_patch"
         (completed
            ~metadata:
              [
                ( "files",
                  Message.Array
                    [
                      patch_file "delete" "gone.txt"
                        "@@ -1 +0 @@\n-old" 0. 1.;
                    ] );
              ]
            [ str "patchText" "x" ]))
  in
  check "patched delete shows counts not diff"
    (contains text "# Deleted" && contains text "-1 line"
    && not (contains text "old"));
  let text =
    tool_lines
      (tool "apply_patch"
         (completed
            ~metadata:
              [
                ( "files",
                  Message.Array
                    [ patch_file "add" "new.txt" "no hunk" 2. 0. ] );
              ]
            [ str "patchText" "x" ]))
  in
  check "patched add without hunk counts"
    (contains text "# Created" && contains text "+2 lines");
  let applied type_ resource =
    Message.Object [ str "type" type_; str "resource" resource ]
  in
  let text =
    tool_lines
      (tool "apply_patch"
         (completed
            ~metadata:
              [
                ( "applied",
                  Message.Array
                    [
                      applied "move" "a.txt";
                      applied "" "b.txt";
                      applied "add" "";
                    ] );
              ]
            [ str "patchText" "" ]))
  in
  check "applied unknown type patched"
    (contains text "Patched" && contains text "a.txt"
    && not (contains text "b.txt"));
  let text =
    tool_lines
      (tool "execute"
         (completed
            ~metadata:[ ("error", Message.Bool true) ]
            ~content:
              [ Message.ToolText { text = "  boom output  " } ]
            [ str "code" "x" ]))
  in
  check "execute metadata error preview"
    (contains text "\u{21b3} boom output");
  let text =
    tool_lines
      (tool "execute"
         (completed
            ~content:
              [ Message.ToolText { text = "quiet output" } ]
            [ str "code" "x" ]))
  in
  check "execute success output hidden"
    (not (contains text "quiet output"));
  let text =
    tool_lines
      (tool "question"
         (completed
            ~metadata:
              [
                ( "answers",
                  Message.Array
                    [
                      Message.Array
                        [
                          Message.String "";
                          Message.Int 3;
                          Message.String "yes";
                        ];
                      Message.String "notarray";
                    ] );
              ]
            [
              ( "questions",
                Message.Array
                  [
                    Message.Object [ str "question" "First?" ];
                    Message.Object [ str "question" "Second?" ];
                  ] );
            ]))
  in
  check "question answers filter nonstrings"
    (contains text ", yes" && contains text "(no answer)");
  let text =
    tool_lines
      (tool "skill"
         (completed ~metadata:[ ("name", Message.Int 3) ]
            [ str "id" "myskill" ]))
  in
  check "skill nonstring metadata name fallback"
    (contains text "Skill \"myskill\"");
  let text =
    tool_lines (tool "webfetch" (completed [ str "url" "" ]))
  in
  check "webfetch empty url pending" (contains text "Fetching from the web");
  let text =
    tool_lines
      (tool "read"
         (running
            ~metadata:
              [
                ( "loaded",
                  Message.Array [ Message.String "AGENTS.md" ] );
              ]
            [ str "path" "a.txt" ]))
  in
  check "read running loaded hidden" (not (contains text "Loaded"))


(* G: footer / compaction divider / user chips / shell / write *)
let () =
  let model : Message.model_ref =
    { providerID = "p"; id = "m"; variant = None }
  in
  let msg ?error ?retry () =
    Message.assistant ~agent:"build" ~model ~finish:"stop"
      ?error ?retry ~time_created:0L ~time_completed:10000L
      [ Message.Text { text = "hi"; native = None } ]
  in
  let footer ?duration ?tokens_per_second message =
    Tui_message.assistant_footer_lines ~color:false ~width:80 ?duration
      ?tokens_per_second message
    |> String.concat "\n"
  in
  check "footer tps one decimal"
    (contains (footer ~duration:10000 ~tokens_per_second:12.34 (msg ()))
       "12.3 tok/s");
  (* JS (12.35).toFixed(1) = "12.3": the binary value is below
     the decimal midpoint *)
  check "footer tps toFixed binary midpoint"
    (contains (footer ~duration:10000 ~tokens_per_second:12.35 (msg ()))
       "12.3 tok/s");
  (* SessionTurn.duration clamps at 0, so a negative duration
     never reaches the footer segment *)
  check "footer negative duration hidden"
    (not (contains (footer ~duration:(-500) (msg ())) "ms"));
  check "footer interrupted"
    (contains
       (footer ~duration:1000
          (msg
             ~error:
               {
                 Message.type_ = "aborted";
                 message = "Step interrupted";
                 status = None;
                 retryAfterMs = None;
                 response_body = None;
               }
             ()))
       "interrupted");
  let text =
    render1
      (Message.Compaction
         {
           base = Message.base ();
           reason = "manual";
           status =
             Message.Compaction_completed
               {
                 model = None;
                 credentialID = None;
                 native_messages = None;
                 native_extra = [];
                 summary = "the summary";
                 cost = None;
                 tokens = None;
               };
         })
  in
  check "compaction summary shown" (contains text "the summary");
  let image name =
    Message.Object
      [
        str "mime" "image/png";
        str "name" name;
        str "uri" "data:image/png;base64,AAAA";
        ( "source",
          Message.Object [ str "type" "inline" ] );
        ( "mention",
          Message.Object [ str "text" "[Image 1]" ] );
      ]
  in
  let text =
    render1
      (Message.user ~files:[ image "a.png"; image "a.png" ] "look")
  in
  check "user duplicate inline image chips once"
    (count_occurrences text "a.png" = 1);
  let doc name =
    Message.Object
      [
        str "mime" "text/plain";
        str "name" name;
        str "uri" "file:///tmp/a.txt";
        ( "source",
          Message.Object
            [ str "type" "uri"; str "uri" "file:///tmp/a.txt" ] );
      ]
  in
  let text =
    render1 (Message.user ~files:[ doc "a.txt"; doc "a.txt" ] "look")
  in
  check "user duplicate doc chips twice"
    (count_occurrences text "a.txt" = 2);
  let output =
    String.concat "\n"
      (List.init 30 (fun i -> Printf.sprintf "line%d" i))
  in
  let text =
    render1
      (Message.shell ~shellID:"sh1" ~command:"seq" ~status:"exited"
         ~exit:0.
         ~output:
           {
             Message.output;
             cursor = String.length output;
             size = String.length output;
             truncated = false;
           }
         ())
  in
  check "shell message output collapsed"
    (contains text "line29" && not (contains text "line0\n"));
  let content =
    String.concat "\n" (List.init 1000 (fun i -> string_of_int i))
  in
  let text =
    tool_lines
      (tool "write"
         (completed [ str "path" "a.txt"; str "content" content ]))
  in
  check "write gutter 1000 lines"
    (contains text "1000" && contains text "999");
  let text =
    tool_lines
      (tool "write"
         (completed [ str "path" "a.txt"; str "content" "one\n" ]))
  in
  check "write trailing newline one line"
    (count_occurrences text "one" = 1)


let () = print_endline "par572 ok"
