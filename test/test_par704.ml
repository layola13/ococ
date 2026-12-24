(* par704: transcript rescan vs opencode v2.6.6 (source read as
   text only via git show v2.6.6:<path>, never compiled or run:
   packages/tui/src/routes/session/{index,find,find-view,
   message-navigation,rows,grouping/session,activity-summary,
   dialog-execute}.tsx/.ts, packages/tui/src/util/{tool-display,
   todo,locale,model}.ts,
   packages/tui/src/component/dialog-workspace-file-changes.tsx,
   packages/util/src/{duration,execute-output}.ts).

   No provable new 1:1 gap found in this pass: find parts/ranges/
   shown counts, message navigation boundaries and slack, row
   projection, grouping, activity/exploration labels, notice/
   compaction/shell/user rows, tool rows and the execute dialog
   all matched the v2.6.6 text (the known cli-rs/TS divergences
   already settled in earlier par lines were left as they are).
   These probes pin edges no earlier par test names directly:
   the tool-display summary fitting, the generic tool summary's
   primitive filtering and JS entry order, ShellDisplay's
   writing-command and workdir prefix, RevertMessage's count and
   file rows, and the execute dialog's output derivation. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par704: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let model : Message.model_ref =
  { providerID = "prov704"; id = "mod704"; variant = None }

let assistant content =
  Message.assistant ~id:"msg704" ~agent:"build" ~model ~finish:"stop"
    ~time_created:1_000L ~time_completed:2_000L content

let tool ?(time_ran = None) ?(time_completed = Some 1L) name state =
  Message.Tool
    {
      id = "tool704";
      name;
      executed = None;
      native = None;
      state;
      time_created = 0L;
      time_ran;
      time_completed;
    }

let completed ?metadata ?(content = []) input =
  Message.Completed { input; content; metadata }

let render ?directory messages =
  Tui_message.render_messages ~color:false ~width:80
    ~verbosity:Tui_message.High ~grouping:Tui_message.Grouping_none
    ?directory messages
  |> String.concat "\n"

(* --- util/tool-display.ts primitiveInputSummary /
   executeCallSummary: the whitespace collapse runs over the
   bracketed summary, the tool name stays verbatim, and an
   empty primitive list appends no separator. --- *)
let () =
  check "primitive summary empty" (Tui_message.primitive_summary [] = "");
  check "primitive summary leading space key"
    (Tui_message.primitive_summary [ " x704=1" ] = "[ x704=1]");
  check "primitive summary trailing space value"
    (Tui_message.primitive_summary [ "a704=1 "; "b704=2" ]
     = "[a704=1 , b704=2]");
  check "execute summary tool verbatim, args collapse"
    (Tui_message.execute_call_summary "my  tool704"
       [ ("a704", "x  y704") ]
     = "my  tool704 [a704=x y704]");
  check "execute summary no entries"
    (Tui_message.execute_call_summary "tool704" [] = "tool704")

(* --- util/tool-display.ts fitExecuteCallSummary: no URL entry
   or a non-positive budget returns the full summary; a URL
   path compacts to head/.../last-segment (query kept) when
   that fits, else truncates; other entries trim only after
   the URL path pass, and the URL host pass runs last. --- *)
let () =
  let url = "https://example.com/a/b/c?x=1" in
  let full = "fetch704 [url=" ^ url ^ "]" in
  check "fit no url entry keeps full"
    (Tui_message.fit_execute_call_summary "fetch704"
       [ ("note704", "abcdefghij") ] 5
     = "fetch704 [note704=abcdefghij]");
  check "fit non-positive budget keeps full"
    (Tui_message.fit_execute_call_summary "fetch704"
       [ ("url", url) ] 0
     = full);
  check "fit within budget keeps full"
    (Tui_message.fit_execute_call_summary "fetch704"
       [ ("url", url) ] 100
     = full);
  check "fit url path compacts"
    (Tui_message.fit_execute_call_summary "fetch704"
       [ ("url", url) ] 42
     = "fetch704 [url=https://example.com/\xe2\x80\xa6/c?x=1]");
  check "fit url truncates when compact too wide"
    (Tui_message.fit_execute_call_summary "fetch704"
       [ ("url", url) ] 40
     = "fetch704 [url=https://example.com/a/b/\xe2\x80\xa6]");
  check "fit other entry trims after url path"
    (Tui_message.fit_execute_call_summary "fetch704"
       [
         ("url", "https://example.com/a/b");
         ("note704", "abcdefghij");
       ]
       50
     = "fetch704 [url=https://example.com/\xe2\x80\xa6, \
        note704=abc\xe2\x80\xa6]")

(* --- routes/session/index.tsx GenericTool: the summary lists
   primitive input entries only (objects, arrays and null are
   omitted), in JS Object.entries order -- integer-like keys
   ascending first, then insertion order -- with JS number and
   boolean text. --- *)
let () =
  let out =
    render
      [
        assistant
          [
            tool "custom704"
              (completed
                 [
                   ("a704", Message.Int 1);
                   ("2", Message.String "b704");
                   ("obj704", Message.Object []);
                   ("10", Message.Bool true);
                   ("arr704", Message.Array []);
                   ("nul704", Message.Null);
                   ("f704", Message.Float 1.5);
                 ]);
          ];
      ]
  in
  check "generic summary primitives in js entry order"
    (contains out "custom704 [2=b704, 10=true, a704=1, f704=1.5]");
  check "generic summary omits non-primitives"
    (not (contains out "obj704") && not (contains out "nul704"))

(* --- routes/session/index.tsx ShellDisplay: an empty or
   absent command is still being written; a workdir other than
   the session directory prefixes "cd <dir> && ", the session
   directory itself (formatted ".") prefixes nothing, and a
   settled command carries the "$ " prompt. --- *)
let () =
  let shell input =
    render ~directory:"/tmp/par704base"
      [ assistant [ tool "shell" (completed input) ] ]
  in
  check "shell empty command writing"
    (contains
       (shell [ ("command", Message.String "") ])
       "Writing command\xe2\x80\xa6");
  check "shell absent command writing"
    (contains (shell []) "Writing command\xe2\x80\xa6");
  check "shell workdir cd prefix"
    (contains
       (shell
          [
            ("command", Message.String "ls704");
            ("workdir", Message.String "/tmp/par704base/sub704");
          ])
       "$ cd sub704 && ls704");
  let own =
    shell
      [
        ("command", Message.String "ls704");
        ("workdir", Message.String "/tmp/par704base");
      ]
  in
  check "shell own workdir no cd prefix"
    (contains own "$ ls704" && not (contains own "cd "))

(* --- routes/session/index.tsx RevertMessage: the count
   pluralizes on exactly 1, file rows carry the A/D/M
   statusLabel (anything but added/deleted is M) and show
   additions/deletions only when positive, and the redo hint
   names the redo key. --- *)
let () =
  let lines count files =
    Tui_message.revert_message_lines ~color:false ~width:80 ~count
      ~files ()
    |> String.concat "\n"
  in
  check "revert singular count"
    (contains (lines 1 []) "1 message reverted");
  check "revert zero count plural"
    (contains (lines 0 []) "0 messages reverted");
  check "revert redo hint"
    (contains (lines 2 []) "ctrl+x r or /redo to restore");
  let out =
    lines 2
      [
        ("a704.txt", "added", 3, 0);
        ("b704.txt", "deleted", 0, 2);
        ("c704.txt", "modified", 0, 0);
        ("d704.txt", "whatever704", 1, 1);
      ]
  in
  check "revert added row" (contains out "A a704.txt +3");
  check "revert deleted row" (contains out "D b704.txt -2");
  check "revert modified row no counts"
    (contains out "M c704.txt" && not (contains out "c704.txt +"));
  check "revert unknown status is M"
    (contains out "M d704.txt +1 -1")

(* --- routes/session/dialog-execute.tsx outputText/executeCode:
   an error's output is ANSI-stripped but not trimmed, a
   completed output joins text items only (files dropped) and
   trims, metadata.error fails a completed call, and an empty
   or non-string code reads as no code yet. --- *)
let () =
  let view_of part =
    match Tui_message.execute_view_of_part part with
    | Some view -> view
    | None -> failwith "par704: execute view missing"
  in
  let errored =
    tool "execute"
      (Message.Error
         {
           input = [ ("code", Message.String "x704") ];
           metadata = None;
           content = None;
           error =
             {
               Message.type_ = "";
               message = "  boom704  ";
               status = None;
               response_body = None;
               retryAfterMs = None;
             };
         })
  in
  check "execute error output untrimmed"
    ((view_of errored).Tui_screens.execute_output
     = Some "  boom704  ");
  let done_ =
    tool "execute"
      (completed
         ~content:
           [
             Message.ToolText { text = "  a704" };
             Message.ToolFile
               {
                 uri = "file:///tmp/x704";
                 mime = "text/plain";
                 name = Some "x704";
               };
             Message.ToolText { text = "b704  " };
           ]
         [ ("code", Message.String "x704") ])
  in
  check "execute completed output text items joined and trimmed"
    ((view_of done_).Tui_screens.execute_output = Some "a704\nb704");
  let meta_failed =
    tool ~time_ran:(Some 1_000L) ~time_completed:(Some 2_500L)
      "execute"
      (completed
         ~metadata:[ ("error", Message.Bool true) ]
         [ ("code", Message.String "x704") ])
  in
  check "execute metadata error fails completed"
    (let view = view_of meta_failed in
     view.Tui_screens.execute_failed
     && view.execute_status = "Failed \xc2\xb7 1.5s");
  check "execute empty code is none"
    ((view_of
        (tool "execute"
           (completed [ ("code", Message.String "") ])))
       .Tui_screens.execute_code
     = None);
  check "execute non-string code is none"
    ((view_of
        (tool "execute" (completed [ ("code", Message.Int 704) ])))
       .Tui_screens.execute_code
     = None)
