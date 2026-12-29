(* cxu save mode (user 2026-12-29): a per-session, non-persisted
   cheap-model override for compaction only. The override beats
   the compaction agent and native compaction, off restores the
   original selection, an unavailable override refuses visibly
   instead of silently falling back to the paid model, and a
   small cheap window shrinks by flattening (omission note kept)
   instead of dropping history silently. *)
open Ocaml_opencode_lib

let check name cond =
  if not cond then failwith ("cxu-save: " ^ name)

let summary_text = "## Objective\n- ship it\n\n## Next Move\n1. continue"

let expensive =
  { Message.id = "expensive"; providerID = "mock"; variant = None }

let agent_model =
  { Message.id = "agent-model"; providerID = "mock"; variant = None }

let cheap =
  { Message.id = "cheap"; providerID = "mock"; variant = None }

let make_session store ?(long = false) () =
  let session =
    Session.create_new ~agent:"build" ~model:expensive ()
  in
  ignore (Session_store.put store session);
  if long then
    for i = 1 to 30 do
      Session.add_user session
        (Printf.sprintf "task %d " i ^ String.make 4000 'x');
      ignore
        (Session.add_message session
           (Message.assistant_text ~agent:"build" ~model:expensive
              (Printf.sprintf "reply %d " i ^ String.make 4000 'y')))
    done
  else begin
    Session.add_user session "first task";
    ignore
      (Session.add_message session
         (Message.assistant_text ~agent:"build" ~model:expensive
            "working on it"))
  end;
  Session.add_user session "second task";
  session

let completed_of session =
  List.find_map
    (function
      | Message.Compaction { base; status = Message.Compaction_completed c; _ } ->
          Some (base, c.model, c.cost)
      | _ -> None)
    (Session.history session)

let usage_recorded cost =
  Some
    {
      Session_usage.tokens =
        {
          Message.input = 100.;
          output = 10.;
          reasoning = 0.;
          cache_read = 0.;
          cache_write = 0.;
        };
      cost;
    }

(* One executor whose override registry the test flips, exactly
   like the host registry /cxu-save writes into. *)
let make_exec ~override ~override_error ~summarize_calls ~native_calls
    ~captured ?limit () =
  let store = Session_store.create_store () in
  let deep = Session_deep.make_state () in
  let ops =
    {
      (Compaction_exec.default_ops
         ~summarize:(fun ~session_id:_ ~messages ->
           incr summarize_calls;
           captured := messages;
           Ok
             {
               Compaction_exec.text = summary_text;
               usage = usage_recorded 0.001;
             }))
      with
      model_of = (fun _ -> Some agent_model);
      override_of = (fun _ -> !override);
      override_error_of = (fun _ -> !override_error);
      native_of = (fun model -> model = expensive);
      native_compact =
        (fun ~session_id:_ ~messages:_ ~keep:_ ~budget:_ ->
          incr native_calls;
          Ok
            {
              Compaction_exec.native_messages = [];
              usage = usage_recorded 9.99;
            });
      limit_of =
        (fun model ->
          match limit with
          | Some limit -> limit
          | None ->
              if model = cheap then
                { Compaction.context = 128000; input = 0; output = 4096 }
              else
                { Compaction.context = 200000; input = 0; output = 8192 });
    }
  in
  (store, Compaction_exec.create ~deep ~store ~ops)

let () =
  (* override beats compaction agent AND native session model;
     completed model + saveModel metadata + cheap usage land *)
  let override = ref (Some cheap) in
  let override_error = ref None in
  let summarize_calls = ref 0 in
  let native_calls = ref 0 in
  let captured = ref [] in
  let store, exec =
    make_exec ~override ~override_error ~summarize_calls ~native_calls
      ~captured ()
  in
  let session = make_session store () in
  ignore
    (Compaction_exec.compact exec ~session_id:(Session.id session) ());
  check "override summarize ran" (!summarize_calls = 1);
  check "override suppresses native" (!native_calls = 0);
  (match completed_of session with
   | Some (base, model, cost) ->
       check "completed model is cheap" (model = Some cheap);
       check "saveModel metadata"
         (Option.bind base.metadata (List.assoc_opt "saveModel")
          = Some (Message.String "mock/cheap"));
       check "usage is cheap cost" (cost = Some 0.001)
   | None -> check "completed exists" false);
  (* off restores original selection: native session model again *)
  override := None;
  let session2 = make_session store () in
  ignore
    (Compaction_exec.compact exec ~session_id:(Session.id session2) ());
  check "off restores native" (!native_calls = 1);
  check "off does not summarize" (!summarize_calls = 1);
  (match completed_of session2 with
   | Some (base, model, _cost) ->
       check "off completed model is session model"
         (model = Some expensive);
       check "off has no saveModel metadata"
         (Option.bind base.metadata (List.assoc_opt "saveModel") = None)
   | None -> check "off completed exists" false);
  (* a brand-new session with no override entry defaults off
     (registry miss): compaction agent model when not native.
     Session model here is native, so use agent via model_of by
     making native_of false through a non-expensive session. *)
  let session3 =
    let s =
      Session.create_new ~agent:"build"
        ~model:{ Message.id = "other"; providerID = "mock"; variant = None }
        ()
    in
    ignore (Session_store.put store s);
    Session.add_user s "first";
    ignore
      (Session.add_message s
         (Message.assistant_text ~agent:"build" ~model:expensive "ok"));
    Session.add_user s "second";
    s
  in
  ignore
    (Compaction_exec.compact exec ~session_id:(Session.id session3) ());
  (match completed_of session3 with
   | Some (_, model, _) ->
       check "new session default uses compaction agent"
         (model = Some agent_model)
   | None -> check "new session completed exists" false);

  (* unavailable override: visible failure, no summarize, no
     native, history intact, no silent paid fallback *)
  let override = ref (Some cheap) in
  let override_error =
    ref
      (Some
         {
           Message.type_ = "compaction.model-unavailable";
           message =
             "Save-mode compaction model mock/cheap is unavailable; \
              pick another with /cxu-save";
           status = None;
           retryAfterMs = None;
           response_body = None;
         })
  in
  let summarize_calls = ref 0 in
  let native_calls = ref 0 in
  let captured = ref [] in
  let store, exec =
    make_exec ~override ~override_error ~summarize_calls ~native_calls
      ~captured ()
  in
  let session = make_session store () in
  let before = List.length (Session.history session) in
  ignore
    (Compaction_exec.compact exec ~session_id:(Session.id session) ());
  check "unavailable does not summarize" (!summarize_calls = 0);
  check "unavailable does not go native" (!native_calls = 0);
  check "unavailable keeps history"
    (List.length (Session.history session) >= before);
  check "unavailable has no completed" (completed_of session = None);
  check "unavailable failure visible"
    (List.exists
       (function
         | Message.Compaction
             { status = Message.Compaction_failed { error; _ }; _ } ->
             error.type_ = "compaction.model-unavailable"
             && String.length error.message > 0
         | _ -> false)
       (Session.history session));

  (* small cheap window: flatten+shrink keeps the omission note,
     summary completes, kept tail survives in the window *)
  let override = ref (Some cheap) in
  let override_error = ref None in
  let summarize_calls = ref 0 in
  let native_calls = ref 0 in
  let captured = ref [] in
  let store, exec =
    make_exec ~override ~override_error ~summarize_calls ~native_calls
      ~captured
      ~limit:{ Compaction.context = 6000; input = 0; output = 1000 }
      ()
  in
  let session = make_session store ~long:true () in
  ignore
    (Compaction_exec.compact exec ~session_id:(Session.id session) ());
  check "small window completes" (completed_of session <> None);
  let sent_text =
    String.concat "\n"
      (List.map
         (fun message ->
           Compaction.message_to_text (Compaction.entry_of_message message))
         !captured)
  in
  check "small window flatten omission note"
    (let needle = "omitted]" in
     let rec find i =
       i + String.length needle <= String.length sent_text
       && (String.sub sent_text i (String.length needle) = needle
           || find (i + 1))
     in
     find 0);
  let window = Compaction.window_history (Session.history session) in
  check "small window checkpoint + tail kept"
    (match window with
     | Message.Synthetic { text; _ } :: _ ->
         (* kept tail rides inside the checkpoint recent text *)
         let needle = "second task" in
         let rec find i =
           i + String.length needle <= String.length text
           && (String.sub text i (String.length needle) = needle
               || find (i + 1))
         in
         find 0
     | _ -> false);

  (* auto reason walks the same execute with the override *)
  let override = ref (Some cheap) in
  let override_error = ref None in
  let summarize_calls = ref 0 in
  let native_calls = ref 0 in
  let captured = ref [] in
  let store, exec =
    make_exec ~override ~override_error ~summarize_calls ~native_calls
      ~captured
      ~limit:{ Compaction.context = 6000; input = 0; output = 1000 }
      ()
  in
  let session = make_session store ~long:true () in
  (match Compaction_exec.auto exec ~session_id:(Session.id session) with
   | Compaction_exec.Completed _ -> ()
   | _ -> check "auto completes with override" false);
  check "auto suppresses native" (!native_calls = 0);
  (match completed_of session with
   | Some (_, model, _) ->
       check "auto completed model is cheap"
         (model = Some cheap)
   | None -> check "auto completed exists" false);
  (* overflow reason likewise *)
  let session = make_session store ~long:true () in
  (match
     Compaction_exec.overflow exec ~session_id:(Session.id session)
   with
   | Compaction_exec.Completed _ -> ()
   | _ -> check "overflow completes with override" false);
  (match completed_of session with
   | Some (_, model, _) ->
       check "overflow completed model is cheap"
         (model = Some cheap)
   | None -> check "overflow completed exists" false);

  (* held pre-summary from another model must not pose as the
     cheap model's output *)
  let override = ref (Some cheap) in
  let override_error = ref None in
  let summarize_calls = ref 0 in
  let native_calls = ref 0 in
  let captured = ref [] in
  let store, exec =
    make_exec ~override ~override_error ~summarize_calls ~native_calls
      ~captured ()
  in
  let session = make_session store () in
  let held : Compaction_exec.precomputed =
    {
      idle = ref None;
      first_id = None;
      keep_id = "msg_nope";
      fingerprint = "";
      tail_limit = max_int;
      failures = 0;
      usage = ref [];
      result =
        ref
          (Some
             (Ok
                {
                  Compaction_exec.summary =
                    "## Objective\n- stale expensive summary";
                  metadata = [];
                }));
      cancelled = ref false;
      thread = ref None;
      model = Some expensive;
    }
  in
  (match
     Compaction_exec.execute exec.ops store
       ~session_id:(Session.id session) ~reason:"manual"
       ~input_id:None ~held ()
   with
   | Compaction_exec.Completed { summary } ->
       check "held mismatch re-summarizes" (summary = summary_text)
   | _ -> check "held mismatch completes" false);
  check "held mismatch called summarize" (!summarize_calls = 1);

  (* slash registration + divider shows $ model only for save *)
  check "known plugin slash" (Tui_input.known_plugin_slash "cxu-save");
  print_endline "cxu-save ok"
