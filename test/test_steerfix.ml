open Ocaml_opencode_lib

(* Steer vs queue, original v2.5.1:
   - component/prompt submit() defaults delivery="steer" (Enter);
     prompt.queue (<leader>return) submits delivery="queue".
   - mini footer.prompt submitPrompt defaults "steer", leader
     menu prompt.queue submits "queue"; blank Enter steers the
     first queued prompt (routes/session onEmptySubmit too).
   - core runner advanceToStep promotes steers at a step
     boundary (before the next model call); queued prompts stay
     parked until the turn ends, then run one at a time.
   Regression: mini mid-turn admission was local-only, so a
   steer never reached the session inbox and waited for the
   whole turn like a queued prompt. *)

let assert_ cond msg = if not cond then failwith msg

let wire deep =
  Mini_live.set_pending_hooks
    ~admit:(fun session_id (queued : Mini_service.queued_prompt) ->
      ignore
        (Session_deep.admit deep ~session_id ~id:queued.message_id
           ~kind:"user"
           ~payload:(Json.Object [ ("text", Json.String queued.text) ])
           ~delivery:
             (match queued.delivery with
              | Mini_service.Steer -> "steer"
              | Mini_service.Queue -> "queue")
           ~admitted_after:0))
    ~update:(fun session_id inbox_id action ->
      match action with
      | `Cancel -> Session_deep.cancel_inbox deep ~session_id ~inbox_id
      | `Steer ->
          ignore
            (Session_deep.change_delivery deep ~session_id ~inbox_id
               ~delivery:"steer")
      | `Queue ->
          ignore
            (Session_deep.change_delivery deep ~session_id ~inbox_id
               ~delivery:"queue"))

let texts session = Session.history session |> List.map Message.text_of

let () =
  let deep = Session_deep.make_state () in
  wire deep;
  let session = Session.create_new ~title:"Steerfix" () in
  let state = Mini_live.create session in
  let state, _ = Mini_live.submit_text state "first" in
  assert_ (Mini_live.is_running state) "mini running";
  (* busy Enter = steer, admitted to the inbox at once *)
  let state, action = Mini_live.submit_text state "steer me" in
  assert_ (action = Mini_live.Queued Mini_service.Steer) "enter steers";
  (* leader+return = queue, parked *)
  let state, action =
    Mini_live.submit_text state ~delivery:Mini_service.Queue "queue me"
  in
  assert_ (action = Mini_live.Queued Mini_service.Queue) "leader queues";
  assert_ (List.length state.Mini_live.pending = 2) "both pending";
  (* step boundary: steer promotes, queue stays parked *)
  let promoted = Session_deep.promote_inbox deep session in
  assert_ (promoted = 1) "steer promoted at boundary";
  assert_ (List.mem "steer me" (texts session)) "steer in history";
  assert_ (not (List.mem "queue me" (texts session))) "queue parked";
  (* settle: promoted steer leaves pending (no second drive),
     queue is promoted as the next turn *)
  let state, next, _ = Mini_live.finish_turn state in
  assert_ (state.Mini_live.pending = []) "pending drained";
  (match next with
   | Some prompt ->
       assert_ (prompt.Mini_service.text = "queue me")
         "queue runs after turn"
   | None -> assert_ false "queue runs after turn");
  let steer_rows =
    texts session |> List.filter (fun t -> t = "steer me") |> List.length
  in
  assert_ (steer_rows = 1) "steer not duplicated";

  (* blank Enter steers the first queued prompt: delivery change
     reaches the inbox, so the boundary promotes it *)
  let deep = Session_deep.make_state () in
  wire deep;
  let session = Session.create_new ~title:"Steerfix2" () in
  let state = Mini_live.create session in
  let state, _ = Mini_live.submit_text state "first" in
  let state, action =
    Mini_live.submit_text state ~delivery:Mini_service.Queue "later"
  in
  assert_ (action = Mini_live.Queued Mini_service.Queue) "queued first";
  let promoted = Session_deep.promote_inbox deep session in
  assert_ (promoted = 0) "queue parked at boundary";
  let state, action = Mini_live.step_key state Mini.Enter in
  assert_ (action = Mini_live.Queued Mini_service.Steer)
    "blank enter steers queued";
  let promoted = Session_deep.promote_inbox deep session in
  assert_ (promoted = 1) "steered queue promotes at boundary";
  assert_ (List.mem "later" (texts session)) "steered text in history";
  let state, next, _ = Mini_live.finish_turn state in
  assert_ (next = None) "no second drive after steer";
  assert_ (state.Mini_live.pending = []) "pending empty";

  (* Cross-process steer (user 2026-12-31: steer felt like
     queue): two terminal processes share one durable inbox.
     The owner loaded its inbox at attach; a steer admitted by
     the second terminal afterwards must promote at the
     owner's next step boundary, not wait for the turn to end
     and re-drive. Seq allocation must not collide across
     processes (INSERT OR IGNORE would drop the admission). *)
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      ("steerfix-" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o755 with _ -> ());
  let db_path = Filename.concat dir "opencode.db" in
  let open_db () =
    match Sqlite_store.open_store db_path with
    | Ok db -> db
    | Error e -> failwith (Sqlite_store.error_to_string e)
  in
  let owner = Session_deep.make_state () in
  Session_deep.attach_db owner (open_db ());
  let second = Session_deep.make_state () in
  Session_deep.attach_db second (open_db ());
  let session = Session.create_new ~title:"Steerfix3" () in
  let sid = Session.id session in
  (* session_inbox FK: the session row must exist durably, as
     it does before any real turn *)
  let setup_db = open_db () in
  ignore
    (Sqlite_store.exec setup_db
       "INSERT OR IGNORE INTO project (id, worktree, sandboxes, \
        time_created, time_updated) VALUES ('proj_steer', '/tmp', \
        '[]', 0, 0);");
  (match
     Sqlite_store.save_session setup_db
       ~location:
         {
           Sqlite_store.project_id = "proj_steer";
           directory = dir;
           workspace_id = None;
           path = None;
           slug = "steerfix";
           version = "2.6.6";
         }
       session
   with
  | Ok _ -> ()
  | Error e -> failwith (Sqlite_store.error_to_string e));
  (* both processes admit: seqs must differ durably *)
  ignore
    (Session_deep.admit owner ~session_id:sid ~id:"msg_owner1"
       ~kind:"user"
       ~payload:(Json.Object [ ("text", Json.String "owner note") ])
       ~delivery:"queue" ~admitted_after:0);
  ignore
    (Session_deep.admit second ~session_id:sid ~id:"msg_steer_x"
       ~kind:"user"
       ~payload:(Json.Object [ ("text", Json.String "cross steer") ])
       ~delivery:"steer" ~admitted_after:0);
  (* owner boundary: cross-process steer promotes, queue parks *)
  let promoted = Session_deep.promote_inbox owner session in
  assert_ (promoted = 1) "cross-process steer promoted at boundary";
  assert_ (List.mem "cross steer" (texts session))
    "cross steer in owner history";
  assert_ (not (List.mem "owner note" (texts session)))
    "queue still parked";
  assert_ (Session_deep.has_pending_input owner sid)
    "queue still pending after steer";
  print_endline "test_steerfix ok"
