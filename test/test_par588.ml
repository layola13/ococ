open Ocaml_opencode_lib

let contains text needle =
  let n = String.length text and m = String.length needle in
  let rec go i = i + m <= n && (String.sub text i m = needle || go (i + 1)) in
  m = 0 || go 0

let check name cond =
  if not cond then failwith ("par588: " ^ name)

let model : Message.model_ref =
  { id = "m"; providerID = "p"; variant = None }

let tool name state : Message.assistant_content =
  Message.Tool
    {
      id = "call-" ^ name;
      name;
      executed = None;
      native = None;
      state;
      time_created = 1700000000000L;
      time_ran = None;
      time_completed = None;
    }

let () =
  (* routes/session session.copy / session.export format the
     messages from experimental.session.export; transfer.ts
     export drops unsettled messages first (assistant without
     time.completed, shell/compaction still running). *)
  let session =
    Session.create ~title:"T" ~time_created:1700000000000L
      ~time_updated:1700000060000L "ses_par588"
  in
  let messages =
    [
      Message.user "settled user";
      Message.shell ~shellID:"sh-run" ~command:"sleep 9"
        ~status:"running" ();
      Message.shell ~shellID:"sh-done" ~command:"ls" ~status:"exited"
        ~output:
          {
            Message.output = "done-output";
            cursor = 11;
            size = 11;
            truncated = false;
          }
        ();
      (* unsettled assistant: no time_completed *)
      Message.assistant ~agent:"build" ~model
        [ Message.Text { text = "streaming-answer"; native = None } ];
      (* settled assistant, even with a streaming tool part:
         formatSessionTranscript still renders it (input raw,
         output empty) *)
      Message.assistant ~agent:"build" ~model
        ~time_completed:1700000060000L
        [
          Message.Text { text = "final-answer"; native = None };
          tool "custom" (Message.Streaming { input = "{\"x\":1}" });
        ];
    ]
  in
  let text =
    Session_cmd.format_session_transcript ~thinking:true ~tools:true
      session messages
  in
  check "user kept" (contains text "settled user");
  check "running shell dropped" (not (contains text "sleep 9"));
  check "exited shell kept" (contains text "done-output");
  check "unsettled assistant dropped"
    (not (contains text "streaming-answer"));
  check "settled assistant kept" (contains text "final-answer");
  check "streaming tool in settled assistant kept"
    (contains text "**Tool: custom**" && contains text "{\"x\":1}");
  (* transfer.ts sanitizeToolState running: {...state} keeps
     [data] verbatim, only input/metadata are redacted. *)
  let exported_session =
    Session.create ~title:"T" ~time_created:1700000000000L
      ~time_updated:1700000060000L "ses_par588b"
  in
  ignore
    (Session.add_message exported_session
       (Message.assistant ~agent:"build" ~model
          ~time_completed:1700000060000L
          [
            tool "execute"
              (Message.Running
                 {
                   input =
                     [ ("secret", Message.String "input-secret-588") ];
                   metadata =
                     [ ("secret", Message.String "meta-secret-588") ];
                   data =
                     Some
                       (Message.Object
                          [ ("job", Message.String "job-588") ]);
                 });
          ]));
  let json =
    Session_cmd.export
      {
        Session_cmd.session = exported_session;
        project_id = "proj";
        directory = "/work";
      }
      ~sanitize:true ()
  in
  check "sanitize running data kept" (contains json "job-588");
  check "sanitize running input redacted"
    (not (contains json "input-secret-588")
    && contains json "tool-input:");
  check "sanitize running metadata redacted"
    (not (contains json "meta-secret-588")
    && contains json "tool-metadata:");
  print_endline "test_par588 ok"
