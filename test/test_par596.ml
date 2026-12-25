(* par596: transcript rescan vs opencode v2.6.6 (source read as
   text only, never compiled or run: routes/session/{index.tsx,
   rows.ts,find.ts,group-view.tsx,message-parts.tsx,
   activity-summary.ts}, grouping/{session,tree}.ts).

   Gaps fixed:
   - index.tsx findList searches findParts(rows), and rows.ts
     reduce() hides a staged revert's tail (by position, or by
     ID when the boundary is not loaded) and queued prompts.
     The replica searched the whole loaded history, so Find
     counted and jumped to matches in reverted-away and queued
     messages the transcript does not show.  find_matches_of now
     searches the visible history minus this session's queued
     prompt ids (a steered prompt's row stays searchable).
   - index.tsx messagesFromRevert is [] when the revert
     boundary is not among the loaded messages, so
     RevertMessage reads "0 messages reverted" even when loaded
     messages sort at/after the boundary (rows still hide them
     by ID).  visible_history counted those loaded users; the
     count now follows messagesFromRevert. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par596: " ^ name)

let model : Message.model_ref = { providerID = "p"; id = "m"; variant = None }

let assistant id text =
  Message.assistant ~id ~agent:"build" ~model
    [ Message.Text { text; native = None } ]

let make_state messages =
  let root = Filename.get_temp_dir_name () in
  let session =
    Session.create_new ~projectID:"par596"
      ~location:{ Session.directory = root; workspaceID = None }
      ()
  in
  List.iter (fun message -> ignore (Session.add_message session message)) messages;
  let tui =
    Tui.create ~agent:"build" ~model:"m" ~provider:"p" ~directory:root
      ~color_enabled:false session
  in
  let state = Tui_app.create ~width:80 ~height:24 tui in
  ( session,
    tui,
    { state with Tui_app.find_open = true; find_query = "needle" } )

let match_ids state =
  List.map
    (fun (m : Tui_find.match_) -> m.message_id)
    (Tui_app.find_matches_of state)

let set_revert session messageID =
  session.Session.revert <-
    Some { Session.messageID; partID = None; snapshot = None; files = None }

(* --- Find over the visible rows: staged revert tail hidden --- *)
let () =
  let session, tui, state =
    make_state
      [
        Message.user ~id:"msg_a" "needle before";
        assistant "msg_b" "needle answer";
        Message.user ~id:"msg_c" "needle boundary";
        assistant "msg_d" "needle after";
      ]
  in
  check "no revert: every needle matches"
    (match_ids state = [ "msg_a"; "msg_b"; "msg_c"; "msg_d" ]);
  set_revert session "msg_c";
  check "staged revert: tail not searchable"
    (match_ids state = [ "msg_a"; "msg_b" ]);
  let visible, revert = Tui_live.visible_history tui in
  check "loaded boundary: visible slice"
    (List.map Message.id visible = [ "msg_a"; "msg_b" ]);
  check "loaded boundary: count is reverted users only"
    (revert = Some (1, []));
  session.Session.revert <- None;
  check "revert cleared: tail searchable again"
    (match_ids state = [ "msg_a"; "msg_b"; "msg_c"; "msg_d" ])

(* --- Boundary not loaded: rows hide by ID, count stays 0 --- *)
let () =
  let session, tui, state =
    make_state
      [
        Message.user ~id:"msg_a" "needle before";
        Message.user ~id:"msg_z" "needle after";
      ]
  in
  set_revert session "msg_m";
  let visible, revert = Tui_live.visible_history tui in
  check "absent boundary: visible hides by ID"
    (List.map Message.id visible = [ "msg_a" ]);
  check "absent boundary: messagesFromRevert empty, count 0"
    (revert = Some (0, []));
  check "absent boundary: hidden tail not searchable"
    (match_ids state = [ "msg_a" ])

(* --- Queued prompts hidden from rows; steered rows searchable --- *)
let () =
  let session, _tui, state =
    make_state
      [
        Message.user ~id:"msg_a" "needle before";
        Message.user ~id:"msg_q" "needle queued";
      ]
  in
  let entry delivery session_id : Tui_app.pending_prompt =
    {
      pending_session_id = session_id;
      pending_id = "msg_q";
      pending_text = "needle queued";
      pending_files = [];
      pending_mentions = [];
      pending_delivery = delivery;
      pending_admitted_at = 0L;
    }
  in
  let queued =
    { state with Tui_app.queued = [ entry Tui_app.Queue (Session.id session) ] }
  in
  check "queued prompt not searchable" (match_ids queued = [ "msg_a" ]);
  let steered =
    { state with Tui_app.queued = [ entry Tui_app.Steer (Session.id session) ] }
  in
  check "steered prompt row searchable"
    (match_ids steered = [ "msg_a"; "msg_q" ]);
  let other =
    { state with Tui_app.queued = [ entry Tui_app.Queue "ses_other" ] }
  in
  check "another session's queue does not hide"
    (match_ids other = [ "msg_a"; "msg_q" ])

(* --- findParts pins: compaction text sources --- *)
let () =
  let compaction status =
    Message.Compaction
      {
        base =
          {
            Message.id = "msg_compact";
            time_created = 0L;
            metadata = None;
            extra = [];
          };
        reason = "manual";
        status;
      }
  in
  let parts status = Tui_find.parts_of_messages [ compaction status ] in
  check "running compaction summary searchable"
    (match
       parts (Message.Compaction_running { summary = " needle " })
     with
     | [ part ] -> part.Tui_find.text = "needle" && part.markdown
     | _ -> false);
  check "failed compaction searches its error"
    (match
       parts
         (Message.Compaction_failed
            {
              error =
                {
                  Message.type_ = "boom";
                  message = "needle failed";
                  status = None;
                  response_body = None;
                  retryAfterMs = None;
                };
              cost = None;
              tokens = None;
            })
     with
     | [ part ] -> part.Tui_find.text = "needle failed"
     | _ -> false);
  check "cancelled compaction searches nothing"
    (parts
       (Message.Compaction_failed
          {
            error =
              {
                Message.type_ = "aborted";
                message = "needle failed";
                status = None;
                response_body = None;
                retryAfterMs = None;
              };
            cost = None;
            tokens = None;
          })
     = [])
