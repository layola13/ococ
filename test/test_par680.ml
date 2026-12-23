(* par680: transcript/message export rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   tui routes/session/{index,message-parts,dialog-message,
   dialog-timeline,message-navigation,rows,activity-summary,
   gallery,anchors,find}.tsx/ts, grouping/{session,tree}.ts,
   ui/dialog-export-{options,result}.tsx, plugin/markdown.ts,
   util/{tool-display,collapse-tool-output,locale,model,error}.ts,
   core session/transfer.ts, cli handlers/session/{list,export,
   import,delete}.ts, cli-rs commands/session.rs).

   Gaps fixed: the export picker listed the 100 newest sessions
   of every directory (remote: child sessions too) labelled
   "Untitled session" when untitled; the original picker is the
   50 newest top-level sessions in this directory, an untitled
   one labelled by its id. The session list JSON printed
   "title": null for an untitled session; JSON.stringify drops
   the undefined title key (only the table falls back). *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par680: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let get_ok = function Ok v -> v | Error _ -> assert false

(* --- list JSON: an untitled session has no title key at all,
   a titled one keeps it; the table still says Untitled. --- *)
let () =
  let store = Session_store.create_store () in
  let _untitled =
    get_ok (Session_store.create store ~id:"ses_untitled680" ())
  in
  let _titled =
    get_ok
      (Session_store.create store ~id:"ses_titled680" ~title:"Named680" ())
  in
  let json =
    Session_cmd.list store ~project_id:"p680" ~directory:"/d680"
      ~format:Session_cmd.Json ()
  in
  check "list json untitled omits title"
    (contains json "\"id\": \"ses_untitled680\""
    && not (contains json "\"title\": null"));
  check "list json titled keeps title"
    (contains json "\"title\": \"Named680\"");
  let table =
    Session_cmd.list store ~project_id:"p680" ~directory:"/d680" ()
  in
  check "list table untitled fallback" (contains table "Untitled session")

(* --- export picker: 50 newest top-level in this directory;
   an untitled label is the id, a titled one the title. --- *)
let () =
  check "export picker limit" (Session_cmd.export_picker_limit = 50);
  check "export picker untitled label is id"
    (Session_cmd.export_picker_label ~id:"ses_abc680" None = "ses_abc680");
  check "export picker titled label"
    (Session_cmd.export_picker_label ~id:"ses_abc680" (Some "T680") = "T680");
  check "export picker empty title kept"
    (Session_cmd.export_picker_label ~id:"ses_abc680" (Some "") = "")

(* --- formatSessionTranscript pins: shell without output, a
   tool error's message as output, tools=false dropping tool
   blocks, non user/shell/assistant messages absent, and a
   child session's timestamped fallback title. --- *)
let () =
  let model : Message.model_ref =
    { providerID = "prov680"; id = "mod680"; variant = None }
  in
  let session =
    Session.create ~parentID:"ses_parent680" ~title:"T680" "ses_child680"
  in
  let assistant content =
    Message.assistant ~id:"msg680" ~agent:"build" ~model ~finish:"stop"
      ~time_created:1_000L ~time_completed:2_000L content
  in
  let failed_tool =
    Message.Tool
      {
        id = "tool680";
        name = "grep";
        executed = None;
        native = None;
        state =
          Message.Error
            {
              input = [ ("pattern", Message.String "x680") ];
              content = None;
              metadata = None;
              error =
                {
                  Message.type_ = "unknown";
                  message = "boom680";
                  status = None;
                  retryAfterMs = None;
                  response_body = None;
                };
            };
        time_created = 0L;
        time_ran = None;
        time_completed = Some 1L;
      }
  in
  let messages =
    [
      Message.shell ~shellID:"sh680" ~command:"make680" ~status:"exited" ();
      Message.system "sys680";
      Message.synthetic "syn680";
      assistant [ Message.Text { text = "hi680"; native = None }; failed_tool ];
    ]
  in
  let out = Session_cmd.format_session_transcript session messages in
  check "transcript shell no output"
    (contains out "## Shell\n\n```\n$ make680\n\n```");
  check "transcript tool error output"
    (contains out "**Tool: grep**" && contains out "\n\nboom680");
  check "transcript system/synthetic absent"
    (not (contains out "sys680") && not (contains out "syn680"));
  let no_tools =
    Session_cmd.format_session_transcript ~tools:false session messages
  in
  check "transcript tools excluded"
    (contains no_tools "hi680" && not (contains no_tools "**Tool:"));
  let child =
    Session.create ~parentID:"ses_parent680" ~time_created:0L
      ~time_updated:0L "ses_child680"
  in
  let child_out = Session_cmd.format_session_transcript child [] in
  check "transcript child fallback title"
    (contains child_out
       "# Child session - 1970-01-01T00:00:00.000Z\n\n**Session ID:** \
        ses_child680");
  check "transcript empty body tail"
    (contains child_out "\n\n---\n\n\n")

let () = print_endline "par680 ok"
