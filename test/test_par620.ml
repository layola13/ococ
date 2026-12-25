(* par620: transcript/message rescan vs opencode v2.6.6 (source
   read as text only, never compiled or run:
   routes/session/{index,message-parts,group-view,find,find-view,
   gallery,rows,anchors,message-navigation,mount-budget,
   dialog-message,dialog-timeline,dialog-execute,activity-summary,
   thinking-syntax}.tsx/ts, grouping/{session,tree}.ts,
   util/{tool-display,collapse-tool-output,locale,media,error}.ts,
   component/{usage,media/{model,strip,tile,viewer,zoom,file,
   source,seek-bar}}.tsx/ts, context/thinking.ts, core
   session/transfer.ts).

   One provable gap fixed: the server export sanitize path
   (transfer.ts redact: value.trim() is JS trim) used OCaml
   String.trim for the session title / location directory /
   revert file+patch, so a value of only JS whitespace String.trim
   does not know (NBSP, VT, U+3000, U+FEFF, ...) was redacted
   where the original keeps it verbatim, and a U+0085-only value
   (not JS whitespace) must redact. Session_cmd.redact already
   had the JS-trim semantics for the CLI export and the message
   sanitize; the server info path now delegates to it.

   The rest pins edge semantics probed in this lane that earlier
   lines did not pin: sanitizeMessage's failed-compaction and
   tool-state metadata rules, findParts inclusion/ordinals,
   message copy text, changeCounts negatives, subagent model
   label variant splitting, media duration/timecode/poster, and
   collapse tail/tool-output degenerate budgets. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par620: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let base id : Message.base =
  { id; metadata = None; time_created = 1000L; extra = [] }

let model : Message.model_ref =
  { providerID = "prov620"; id = "mod620"; variant = None }

(* --- transfer.ts redact via the server export sanitize path:
   JS-whitespace-only title kept verbatim, U+0085-only title
   redacted (NEL is not JS whitespace) --- *)
let () =
  let dir = Filename.temp_file "par620" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:dir ~project_id:"proj_620"
      ~version:"2.6.6" store
  in
  let bus = Server_sse.create_bus () in
  let producer = Server_events.of_context ctx bus in
  let call method_ path ?(body = "") () =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "%s %s HTTP/1.1\r\nhost: localhost\r\ncontent-length: %d\r\n\r\n%s"
             method_ path (String.length body) body)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_events.handler ctx producer)
      request
  in
  let export_sanitized sid title_json =
    let response =
      call "POST" "/api/session"
        ~body:
          (Printf.sprintf {|{"id":"%s","title":%s}|} sid title_json)
        ()
    in
    check "create session" (response.status < 300);
    call "GET"
      ("/api/experimental/session/" ^ sid ^ "/export?sanitize=true")
      ()
  in
  (* NBSP-only title: JS trim is empty, kept verbatim *)
  let response = export_sanitized "ses_par620nbsp" "\"\\u00a0\"" in
  check "nbsp title export status" (response.status = 200);
  check "nbsp-only title kept verbatim"
    (contains response.body "\xc2\xa0"
    && not (contains response.body "[redacted:session-title:"));
  (* VT-only title: JS whitespace, kept verbatim (JSON-escaped) *)
  let response = export_sanitized "ses_par620vt" "\"\\u000b\"" in
  check "vt-only title kept verbatim"
    (contains response.body "\\u000b"
    && not (contains response.body "[redacted:session-title:"));
  (* U+0085-only title: not JS whitespace, redacted *)
  let response = export_sanitized "ses_par620nel" "\"\\u0085\"" in
  check "nel-only title redacted"
    (contains response.body
       "[redacted:session-title:ses_par620nel]")

(* --- transfer.ts sanitizeMessage: a failed compaction keeps its
   error (only metadata is redacted); a running tool's metadata
   is always the redacted object; a completed tool's empty
   metadata object still redacts, an absent one stays absent;
   user file uri survives while data/source are forced --- *)
let () =
  let failed =
    Message.Compaction
      {
        base = base "msg_par620_comp";
        reason = "manual";
        status =
          Message.Compaction_failed
            {
              error =
                {
                  Message.type_ = "boom";
                  message = "compaction exploded";
                  status = None;
                  retryAfterMs = None;
                  response_body = None;
                };
              cost = None;
              tokens = None;
            };
      }
  in
  (match Session_cmd.sanitize_message failed with
   | Message.Compaction { status = Message.Compaction_failed { error; _ }; _ } ->
       check "failed compaction error kept"
         (error.message = "compaction exploded")
   | _ -> check "failed compaction shape" false);
  let tool state =
    Message.assistant ~id:"msg_par620_tool" ~agent:"build" ~model
      ~time_created:0L
      [
        Message.Tool
          {
            id = "tool620";
            name = "read";
            executed = None;
            native = None;
            state;
            time_created = 0L;
            time_ran = None;
            time_completed = Some 2000L;
          };
      ]
  in
  let metadata_of state =
    match Session_cmd.sanitize_message (tool state) with
    | Message.Assistant { content = [ Message.Tool { state; _ } ]; _ } ->
        Some state
    | _ -> None
  in
  (match
     metadata_of
       (Message.Running { input = []; metadata = []; data = None })
   with
   | Some (Message.Running { metadata; _ }) ->
       check "running tool metadata always redacted"
         (metadata
         = [
             ( "redacted",
               Message.String "tool-metadata:msg_par620_tool" );
           ])
   | _ -> check "running tool shape" false);
  (match
     metadata_of
       (Message.Completed
          { input = []; content = []; metadata = Some [] })
   with
   | Some (Message.Completed { metadata = Some [ ("redacted", _) ]; _ }) ->
       ()
   | _ -> check "completed empty metadata redacts" false);
  (match
     metadata_of
       (Message.Completed
          { input = []; content = []; metadata = None })
   with
   | Some (Message.Completed { metadata = None; _ }) -> ()
   | _ -> check "completed absent metadata stays absent" false);
  let user =
    Message.User
      {
        base = base "msg_par620_user";
        text = "hi";
        files =
          Some
            [
              Message.Object
                [
                  ("mime", Message.String "image/png");
                  ("uri", Message.String "media:abc");
                  ("name", Message.String "secret.png");
                ];
            ];
        agents = None;
        skills = None;
      }
  in
  match Session_cmd.sanitize_message user with
  | Message.User { files = Some [ Message.Object fields ]; _ } ->
      check "user file uri kept"
        (List.assoc_opt "uri" fields
        = Some (Message.String "media:abc"));
      check "user file data emptied and source forced inline"
        (List.assoc_opt "data" fields = Some (Message.String "")
        && List.assoc_opt "source" fields
           = Some
               (Message.Object
                  [ ("type", Message.String "inline") ]));
      check "user file name redacted by index"
        (List.assoc_opt "name" fields
        = Some (Message.String "[redacted:file-name:0]"))
  | _ -> check "user sanitize shape" false

(* --- find.ts findParts: a whitespace-only user prompt is a
   searchable part verbatim; an assistant text part that trims
   to nothing is dropped but its ordinal still counts; a failed
   compaction searches its error unless aborted --- *)
let () =
  let compaction id status =
    Message.Compaction { base = base id; reason = "auto"; status }
  in
  let error type_ message : Message.error =
    {
      type_;
      message;
      status = None;
      retryAfterMs = None;
      response_body = None;
    }
  in
  let parts =
    Tui_find.parts_of_messages
      [
        Message.user ~id:"msg_par620_ws" "  ";
        Message.assistant ~id:"msg_par620_asst" ~agent:"build" ~model
          ~time_created:0L
          [
            Message.Text { text = "   "; native = None };
            Message.Text { text = " hello "; native = None };
          ];
        compaction "msg_par620_abort"
          (Message.Compaction_failed
             { error = error "aborted" "cancelled"; cost = None; tokens = None });
        compaction "msg_par620_fail"
          (Message.Compaction_failed
             { error = error "boom" "  it broke  "; cost = None; tokens = None });
      ]
  in
  check "find parts inclusion and ordinals"
    (List.map
       (fun (part : Tui_find.part) ->
         (part.message_id, part.part_id, part.text))
       parts
    = [
        ("msg_par620_ws", "message", "  ");
        ("msg_par620_asst", "text:1", "hello");
        ("msg_par620_fail", "message", "it broke");
      ])

(* --- dialog-message.tsx Copy: assistant text parts join with a
   single newline; shell/compaction have no text field --- *)
let () =
  let assistant =
    Message.assistant ~id:"msg_par620_copy" ~agent:"build" ~model
      ~time_created:0L
      [
        Message.Text { text = "one"; native = None };
        Message.Reasoning
          {
            text = "thinking";
            native = None;
            time_created = None;
            time_completed = None;
          };
        Message.Text { text = "two"; native = None };
      ]
  in
  check "copy joins assistant text with single newline"
    (Tui_feature.message_copy_text assistant = "one\ntwo");
  let shell =
    Message.Shell
      {
        base = base "msg_par620_shell";
        shellID = "shell620";
        command = "ls";
        status = "exited";
        exit = Some 0.;
        output = None;
        time_completed = Some 2000L;
      }
  in
  check "copy of shell is empty"
    (Tui_feature.message_copy_text shell = "")

(* --- index.tsx changeCounts / subagentModelLabel edges --- *)
let () =
  check "change counts negative additions"
    (Tui_message.change_counts (-1.) 2. = Some "-2 line");
  check "change counts both negative"
    (Tui_message.change_counts (-1.) (-1.) = Some " lines");
  check "change counts zero"
    (Tui_message.change_counts 0. 0. = None);
  check "subagent label drops extra variant segments"
    (Tui_message.subagent_model_label (Some "prov/mod#var#extra") []
    = Some "prov/mod (var)");
  check "subagent label variant-only"
    (Tui_message.subagent_model_label (Some "#var") []
    = Some " (var)")

(* --- media/tile.tsx formatDuration, seek-bar formatTimecode,
   posterTime --- *)
let () =
  check "duration rounds up to the hour"
    (Tui_screens.media_format_duration 3599.5 = "1:00:00");
  check "duration pads minutes under hours"
    (Tui_screens.media_format_duration 3903. = "1:05:03");
  check "duration negative clamps"
    (Tui_screens.media_format_duration (-5.) = "0:00");
  check "timecode floors elapsed seconds"
    (Tui_screens.media_format_timecode 59.9 = "0:59");
  check "poster under three seconds at start"
    (Tui_screens.media_poster_time 2.99 = 0.);
  check "poster capped at thirty seconds"
    (Tui_screens.media_poster_time 1000. = 30.)

(* --- util/collapse-tool-output.ts degenerate budgets --- *)
let () =
  check "collapse tail one line budget is the label"
    (Tui_util.collapse_tail "a\nb\nc" 1 100 = "(3 earlier lines)");
  check "collapse tail label alone when no room"
    (Tui_util.collapse_tail "abcdef" 2 5 = "(1 earlier line)");
  check "collapse tool output zero line budget"
    (Tui_util.collapse_tool_output "ab\ncd" 0 100 = ("", true));
  check "collapse tool output marks last visible line"
    (Tui_util.collapse_tool_output "ab\ncd" 1 100 = ("ab…", true))

let () = print_endline "par620 ok"
