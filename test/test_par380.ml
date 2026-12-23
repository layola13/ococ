(* par380: transcript/markdown/tool rescan vs opencode v2.6.6
   (TS TUI routes/session/{index,message-parts,dialog-execute}.tsx,
   util/{tool-display,collapse-tool-output}.ts,
   util/execute-output.ts; original read as text only).

   Gaps fixed:
   - Markdown code/verbatim lines were truncated to the column
     width, dropping their tails: fenced and indented code
     char-wraps, HTML blocks and reference/footnote definitions
     word-wrap, source-mode fence markers wrap too (OpenTUI
     <code>/<text> wrap, never truncate).
   - Execute row click did nothing; the original opens
     DialogExecute (onClick and onErrorClick).  The dialog now
     opens from the row and follows the live part, with the
     original code/output/status/failed derivation.
   - DialogExecute output: a JSON result is indented and
     guttered with the Warnings/Logs rest indented under it
     (formatExecuteOutput), a plain output is word-wrapped
     text with no gutter, and the shared gutter digits count
     code and JSON lines only.
   - Execute call detail span height counted a multiline value
     as one row (wrap_styled treats '\n' as a word character)
     while the paint splits it, so the click span ended above
     the painted details.
   - Subagent row and subagent completion-notice clicks did
     nothing; the original navigates to the child session
     (a failed subagent row still expands its error instead).
   - Shell message (ShellMessage -> ShellDisplay) was never
     expandable; it always carries a shell ID, so clicking
     toggles the full command/output like the shell tool. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par380: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let join = String.concat "\n"
let str k v = (k, Message.String v)

let md ?(width = 80) ?(mode = Tui_message.Rendered) text =
  Tui_message.markdown_lines ~color:false ~width ~mode text

let tool ?(time_ran = None) ?(time_completed = None) name state =
  Message.Tool
    {
      id = "tool-1";
      name;
      executed = None;
      native = None;
      state;
      time_created = 1000L;
      time_ran;
      time_completed;
    }

let completed ?(metadata = None) ?(content = []) input =
  Message.Completed { input; content; metadata }

let running ?(metadata = []) input =
  Message.Running { input; metadata; data = None }

let errored ?(metadata = None) input message =
  Message.Error
    {
      input;
      error =
        {
          Message.type_ = "x";
          message;
          status = None;
          retryAfterMs = None;
          response_body = None;
        };
      content = None;
      metadata;
    }

let model : Message.model_ref = { providerID = "p"; id = "m"; variant = None }

let spans_of ?(expanded_groups = []) messages =
  Tui_message.group_summary_spans ~color:false
    ~verbosity:Tui_message.High ~width:80 ~expanded_groups messages

let span_keys_of messages =
  spans_of messages
  |> List.map (fun (span : Tui_message.summary_span) -> span.span_key)

let assistant_of part =
  Message.assistant ~agent:"build" ~model ~time_completed:1L [ part ]

(* --- markdown long lines wrap, never truncate --- *)
let () =
  check "fenced code long line wraps whole"
    (md ~width:30 "```\nthis is a very long code line that exceeds\nshort\n```"
     = [ "this is a very long code line "; "that exceeds"; "short" ]);
  check "indented code long line wraps whole"
    (contains
       (join (md ~width:20 "para\n\n    indented code line here more\n"))
       "more");
  check "html block long line wraps whole"
    (contains
       (join (md ~width:20 "<div>some very long html content here</div>"))
       "here</div>");
  check "reference definition long line wraps whole"
    (contains
       (join
          (md ~width:20
             "[foo]: https://example.com/a/very/long/path \"title\""))
       "\"title\"");
  check "footnote definition long line wraps whole"
    (contains
       (join
          (md ~width:20 "text[^1]\n\n[^1]: a very long footnote note here"))
       "here");
  check "source fence marker wraps whole"
    (contains
       (join
          (md ~width:20 ~mode:Tui_message.Source
             "```ocaml-with-a-very-long-info-string\ncode\n```"))
       "info-string");
  check "setext after wrapped reference definition"
    (join
       (md ~width:20
          "Title\n[foo]: https://example.com/a/very/long/path\n===")
     |> fun text ->
     contains text "Title" && contains text "long/path"
     && not (contains text "==="))

(* --- execute dialog span + view derivation --- *)
let () =
  let part =
    tool "execute"
      (completed
         ~metadata:(Some [ ("toolCalls", Message.Array []) ])
         ~content:[ Message.ToolText { text = "{\"a\":1}" } ]
         [ str "code" "return 1" ])
  in
  check "execute row carries dialog span"
    (List.mem "execute-dialog:tool-1" (span_keys_of [ assistant_of part ]));
  let view = Tui_message.execute_view_of_part part in
  check "execute view completed"
    (match view with
     | Some view ->
         view.Tui_screens.execute_code = Some "return 1"
         && view.execute_output = Some "{\"a\":1}"
         && view.execute_status = "Completed"
         && not view.execute_failed && view.execute_completed
     | None -> false);
  let running_part =
    tool "execute"
      (running
         ~metadata:[ ("error", Message.Bool true) ]
         [ str "code" "x" ])
  in
  check "execute view running with metadata error"
    (match Tui_message.execute_view_of_part running_part with
     | Some view ->
         view.Tui_screens.execute_status = "Running"
         && view.execute_failed && view.execute_output = None
         && not view.execute_completed
     | None -> false);
  let failed_part =
    tool ~time_ran:(Some 2000L) ~time_completed:(Some 3500L) "execute"
      (errored [ str "code" "x" ] "\027[31mboom\027[0m")
  in
  check "execute view failed strips ansi, duration from ran"
    (match Tui_message.execute_view_of_part failed_part with
     | Some view ->
         view.Tui_screens.execute_status = "Failed \xc2\xb7 1.5s"
         && view.execute_output = Some "boom" && view.execute_failed
     | None -> false);
  let streaming_part =
    tool "execute" (Message.Streaming { input = "{\"code\":\"x" })
  in
  check "execute view streaming"
    (match Tui_message.execute_view_of_part streaming_part with
     | Some view ->
         view.Tui_screens.execute_status = "Receiving code\xe2\x80\xa6"
         && view.execute_code = None && not view.execute_failed
     | None -> false)

(* --- formatExecuteOutput --- *)
let () =
  check "json result indented"
    (Tui_screens.format_execute_output "{\"a\":1,\"b\":[2]}"
     = (Some "{\n  \"a\": 1,\n  \"b\": [\n    2\n  ]\n}", None));
  check "json with warnings and logs rest"
    (Tui_screens.format_execute_output
       "[\"x\"]\n\nWarnings:\n- [unhandled] boom\n\nLogs:\nhi"
     = ( Some "[\n  \"x\"\n]",
         Some "Warnings:\n- [unhandled] boom\n\nLogs:\nhi" ));
  check "plain result has no json, rest split"
    (Tui_screens.format_execute_output "exit 0\nok\n\nLogs:\nhi"
     = (None, Some "Logs:\nhi"));
  check "invalid json stays plain"
    (Tui_screens.format_execute_output "{not json" = (None, None));
  check "logs only stays plain"
    (Tui_screens.format_execute_output "Logs:\nhi" = (None, None));
  check "non-finite number becomes null, index keys first"
    (Tui_screens.format_execute_output "{\"b\":1e400,\"2\":\"x\",\"1\":\"y\"}"
     = (Some "{\n  \"1\": \"y\",\n  \"2\": \"x\",\n  \"b\": null\n}", None))

(* --- execute call detail span height counts painted rows --- *)
let () =
  let call =
    Message.Object
      [
        str "tool" "read";
        str "status" "completed";
        ( "input",
          Message.Object [ str "path" "a.ml"; str "note" "one\ntwo\nthree" ]
        );
      ]
  in
  let part =
    tool "execute"
      (completed
         ~metadata:(Some [ ("toolCalls", Message.Array [ call ]) ])
         [ str "code" "x" ])
  in
  let expanded = [ "execute tool-1 0" ] in
  let painted =
    Tui_message.tool_part_lines ~color:false ~width:80
      ~expanded_keys:expanded part
  in
  let span =
    spans_of ~expanded_groups:expanded [ assistant_of part ]
    |> List.find_opt (fun (span : Tui_message.summary_span) ->
           span.span_key = "execute tool-1 0")
  in
  check "execute call span covers painted detail rows"
    (match span with
     | Some span ->
         span.span_offset + span.span_height = List.length painted
     | None -> false)

(* --- subagent / notice navigation spans --- *)
let () =
  let part =
    tool "task"
      (completed
         ~metadata:(Some [ str "sessionID" "child-1" ])
         [ str "description" "do it"; str "agent" "explore" ])
  in
  check "subagent row navigates to child"
    (List.mem "subagent:child-1" (span_keys_of [ assistant_of part ]));
  let failed =
    tool "task"
      (errored
         ~metadata:(Some [ str "sessionID" "child-1" ])
         [ str "description" "do it" ]
         "boom")
  in
  let keys = span_keys_of [ assistant_of failed ] in
  check "failed subagent expands error, not navigate"
    (List.mem "error tool-1" keys
    && not (List.mem "subagent:child-1" keys));
  let notice =
    Message.synthetic
      ~metadata:
        [
          str "source" "subagent";
          str "state" "completed";
          str "childID" "child-2";
          str "agent" "explore";
        ]
      ~description:"done" "done"
  in
  (* par664: the notice span keys by its own message (hover),
     not the child; the click resolves childID from metadata *)
  check "completion notice navigates to child"
    (List.mem
       (Tui_message.notice_key (Message.id notice))
       (span_keys_of [ notice ]))

(* --- shell message expandable --- *)
let () =
  let output =
    String.concat "\n" (List.init 20 (fun i -> "line " ^ string_of_int i))
  in
  let message =
    Message.shell ~id:"shell-msg-1" ~shellID:"sh1"
      ~command:"echo hi" ~status:"exited" ~exit:0.
      ~output:
        { Message.output; cursor = 0; size = String.length output; truncated = false }
      ()
  in
  check "shell message carries toggle span"
    (List.mem "shellmsg shell-msg-1" (span_keys_of [ message ]));
  let collapsed =
    join
      (Tui_message.message_lines ~color:false ~width:80 message)
  in
  let expanded =
    join
      (Tui_message.message_lines ~color:false ~width:80
         ~expanded_groups:[ "shellmsg shell-msg-1" ] message)
  in
  (* collapseShellOutput keeps the tail behind an
     "(N earlier lines)" label; expanding shows the middle too *)
  check "shell message collapsed hides middle"
    (contains collapsed "earlier lines"
    && not (contains collapsed "line 2 "));
  check "shell message expanded shows whole output"
    (contains expanded "line 19" && contains expanded "line 2 "
    && not (contains expanded "earlier lines"))

let () = print_endline "test_par380 ok"
