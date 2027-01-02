(* Differential scenario: runner_multistep (slice 24).
   Mirror of runner_multistep_rattle.inc, line for line.
   Assumes p/pi/pb helpers and Runner_multistep plus the
   runner_dep_* substitute stubs (copied to module names
   Permission/Session_runner/Compaction/Session_store/
   Session/Acp/Message) and runner_multistep.ml verbatim.
   The stubs' shared Message.log records cross-module call
   order; each scenario flushes it under its label. *)
let runner_flush label =
  List.iter (fun s -> p (label ^ ".log") s) (Message.log_take ())

let runner_reply_name = function
  | Permission.Once -> "once"
  | Permission.Always -> "always"
  | Permission.Reject -> "reject"

let runner_req ?(required = false) id : Permission.request =
  {
    id;
    session_id = "ses1";
    action = "bash";
    resources = [ "ls" ];
    save = None;
    source = None;
    message = None;
    required;
    metadata = [];
    metadata_json = None;
    tool_name = None;
    tool_input = None;
    scope = None;
    files = None;
  }

let runner_err1 : Message.error =
  {
    type_ = "provider.rate-limit";
    message = "slow down";
    status = Some 429;
    retryAfterMs = Some 500;
  }

let runner_outcome_name = function
  | Session_runner.Succeeded -> "succeeded"
  | Session_runner.Failed e -> "failed:" ^ e.type_ ^ ":" ^ e.message
  | Session_runner.Interrupted -> "interrupted"
  | Session_runner.Declined -> "declined"
  | Session_runner.Busy -> "busy"
  | Session_runner.No_work -> "no_work"

let runner_result_name = function
  | Ok o -> "ok:" ^ runner_outcome_name o
  | Error m -> "error:" ^ m

let runner_event_name = function
  | Runner_multistep.Runner (Session_runner.Prompt_admitted i) ->
      "runner prompt_admitted " ^ i.id
  | Runner_multistep.Runner (Session_runner.Prompt_promoted i) ->
      "runner prompt_promoted " ^ i.id
  | Runner_multistep.Runner
      (Session_runner.Step_started { session_id; step; attempt }) ->
      Printf.sprintf "runner step_started %s step=%d attempt=%d" session_id
        step attempt
  | Runner_multistep.Runner
      (Session_runner.Retry_scheduled { session_id; attempt; delay_ms; error }) ->
      Printf.sprintf "runner retry %s attempt=%d delay=%d err=%s" session_id
        attempt delay_ms error.type_
  | Runner_multistep.Runner
      (Session_runner.Assistant_message { session_id; message }) ->
      "runner assistant " ^ session_id ^ " " ^ message.id
  | Runner_multistep.Runner
      (Session_runner.Title_generated { session_id; title }) ->
      "runner title " ^ session_id ^ " " ^ title
  | Runner_multistep.Runner (Session_runner.Idle { session_id; outcome; error }) ->
      Printf.sprintf "runner idle %s %s err=%s" session_id outcome
        (match error with None -> "-" | Some e -> e.type_)
  | Runner_multistep.Permission_asked r ->
      "permission_asked " ^ r.id ^ " required=" ^ string_of_bool r.required
  | Runner_multistep.Compaction_started { session_id; reason } ->
      "compaction_started " ^ session_id ^ " reason=" ^ reason
  | Runner_multistep.Compaction_completed { session_id; summary } ->
      "compaction_completed " ^ session_id ^ " summary=" ^ summary
  | Runner_multistep.Compaction_skipped { session_id } ->
      "compaction_skipped " ^ session_id

let runner_stats_name (s : Runner_multistep.stats) =
  Printf.sprintf "steps=%d retries=%d titles=%d compactions=%d asks=%d" s.steps
    s.retries s.titles s.compactions s.permission_asks

let runner_observed_stats : Runner_multistep.stats option ref = ref None
let runner_observed_t : Runner_multistep.t option ref = ref None
let runner_raise_on_event : string option ref = ref None

let runner_observer event =
  let stats =
    match !runner_observed_stats with
    | Some s -> runner_stats_name s
    | None -> "nostats"
  in
  let last =
    match !runner_observed_t with
    | Some t -> (
        match Runner_multistep.last_compaction t with
        | Some (sid, summary) -> sid ^ ":" ^ summary
        | None -> "none")
    | None -> "not"
  in
  Message.log_add
    (Printf.sprintf "event %s [%s last=%s]" (runner_event_name event) stats
       last);
  match !runner_raise_on_event with Some m -> failwith m | None -> ()

let runner_reset () =
  Message.log_clear ();
  runner_observed_stats := None;
  runner_observed_t := None;
  runner_raise_on_event := None;
  Permission.raise_auto := None;
  Permission.raise_noninteractive := None;
  Acp.raise_stop := None;
  Compaction.estimate_script := None;
  Compaction.plan_script := None;
  Session_runner.admit_script := None;
  Session_runner.drain_script := None;
  Session_runner.interrupt_script := None;
  Session_runner.is_active_script := None;
  Session_runner.pending_script := None

let runner_store_with sessions =
  let store = Session_store.create () in
  List.iter (Session_store.put store) sessions;
  store

let runner_session1
    ?(model =
      Some { Message.id = "m1"; providerID = "prov"; variant = Some "v1" }) () =
  Session.make ~id:"ses1" ~model
    ~history:
      [
        { Message.id = "msg1"; kind = "user" };
        { Message.id = "msg2"; kind = "assistant" };
      ]

(* summarize_mode: 0 = Some "SUM", 1 = None, 2 = raise *)
let runner_config ?(summarize_mode = 0) () :
    Runner_multistep.compaction_config =
  {
    settings =
      {
        Compaction.auto = true;
        buffer = Some (Compaction.Tokens 1000);
        keep = 15000;
        background = true;
      };
    limit = { Compaction.context = 200000; input = 180000; output = 8000 };
    summarize =
      (fun ~prompt ->
        Message.log_add ("summarize prompt=" ^ prompt);
        match summarize_mode with
        | 1 -> None
        | 2 -> failwith "sum-boom"
        | _ -> Some "SUM");
  }

let runner_make_t ?compaction
    ?(mode = Runner_multistep.Noninteractive { auto = true })
    ?(surface = Runner_multistep.Run) store =
  let t =
    Runner_multistep.create ~surface ~store ~agents:[ "build"; "plan" ]
      ~cwd:"/work" ~provider:"prov1" ~on_event:runner_observer ?compaction
      ~permission_mode:mode ()
  in
  runner_observed_stats := Some (Runner_multistep.stats t);
  runner_observed_t := Some t;
  t

let runner_captured () = Option.get !Session_runner.last_created

let runner_try label f =
  (match f () with
  | value -> p label value
  | exception Failure m -> p label ("raised Failure " ^ m)
  | exception exn -> p label ("raised " ^ Printexc.to_string exn));
  runner_flush label

let runner_outcomes =
  [
    Session_runner.Succeeded;
    Session_runner.Failed runner_err1;
    Session_runner.Interrupted;
    Session_runner.Declined;
    Session_runner.Busy;
    Session_runner.No_work;
  ]

let runner_run () =
  p "runner.surface.run"
    (Runner_multistep.surface_to_string Runner_multistep.Run);
  p "runner.surface.tui"
    (Runner_multistep.surface_to_string Runner_multistep.Tui);
  p "runner.surface.acp"
    (Runner_multistep.surface_to_string Runner_multistep.Acp);

  (* ask_of_mode direct *)
  runner_reset ();
  let ask_event e = Message.log_add ("event " ^ runner_event_name e) in
  let show_ask label ask r =
    runner_try label (fun () ->
        let reply, feedback = ask r in
        runner_reply_name reply ^ " feedback="
        ^ Option.value feedback ~default:"-")
  in
  show_ask "runner.ask.nonint.auto.notreq"
    (Runner_multistep.ask_of_mode ask_event
       (Runner_multistep.Noninteractive { auto = true }))
    (runner_req "r1");
  show_ask "runner.ask.nonint.auto.req"
    (Runner_multistep.ask_of_mode ask_event
       (Runner_multistep.Noninteractive { auto = true }))
    (runner_req ~required:true "r2");
  show_ask "runner.ask.nonint.noauto.notreq"
    (Runner_multistep.ask_of_mode ask_event
       (Runner_multistep.Noninteractive { auto = false }))
    (runner_req "r3");
  show_ask "runner.ask.nonint.noauto.req"
    (Runner_multistep.ask_of_mode ask_event
       (Runner_multistep.Noninteractive { auto = false }))
    (runner_req ~required:true "r4");
  let interactive_ask r =
    Message.log_add ("interactive_ask " ^ r.Permission.id);
    (Permission.Always, Some "fb")
  in
  show_ask "runner.ask.autoaccept.notreq"
    (Runner_multistep.ask_of_mode ask_event
       (Runner_multistep.Autoaccept { ask = interactive_ask }))
    (runner_req "r5");
  show_ask "runner.ask.autoaccept.req"
    (Runner_multistep.ask_of_mode ask_event
       (Runner_multistep.Autoaccept { ask = interactive_ask }))
    (runner_req ~required:true "r6");
  show_ask "runner.ask.interactive.notreq"
    (Runner_multistep.ask_of_mode ask_event
       (Runner_multistep.Interactive interactive_ask))
    (runner_req "r7");
  show_ask "runner.ask.interactive.req"
    (Runner_multistep.ask_of_mode ask_event
       (Runner_multistep.Interactive interactive_ask))
    (runner_req ~required:true "r8");
  Permission.raise_noninteractive := Some "nonint-boom";
  show_ask "runner.ask.nonint.raise"
    (Runner_multistep.ask_of_mode ask_event
       (Runner_multistep.Noninteractive { auto = true }))
    (runner_req "r9");
  Permission.raise_noninteractive := None;
  Permission.raise_auto := Some "auto-boom";
  show_ask "runner.ask.autoaccept.raise"
    (Runner_multistep.ask_of_mode ask_event
       (Runner_multistep.Autoaccept { ask = interactive_ask }))
    (runner_req "r10");
  Permission.raise_auto := None;
  show_ask "runner.ask.interactive.raise"
    (Runner_multistep.ask_of_mode ask_event
       (Runner_multistep.Interactive (fun _ -> failwith "ask-boom")))
    (runner_req "r11");
  show_ask "runner.ask.event.raise"
    (Runner_multistep.ask_of_mode
       (fun e ->
         Message.log_add ("event " ^ runner_event_name e);
         failwith "event-boom")
       (Runner_multistep.Interactive interactive_ask))
    (runner_req "r12");

  (* create + emit counting *)
  runner_reset ();
  let store = runner_store_with [ runner_session1 () ] in
  let t = runner_make_t store in
  runner_flush "runner.create";
  let runner = runner_captured () in
  let item : Session_runner.inbox_item =
    {
      id = "in1";
      session_id = "ses1";
      text = "hi";
      delivery = Steer;
      seq = 7;
      time_created = 99L;
    }
  in
  List.iter
    (fun e -> runner.Session_runner.on_event e)
    [
      Session_runner.Prompt_admitted item;
      Session_runner.Step_started { session_id = "ses1"; step = 1; attempt = 1 };
      Session_runner.Step_started { session_id = "ses1"; step = 2; attempt = 1 };
      Session_runner.Retry_scheduled
        { session_id = "ses1"; attempt = 1; delay_ms = 250; error = runner_err1 };
      Session_runner.Assistant_message
        {
          session_id = "ses1";
          message = { Message.id = "a1"; kind = "assistant" };
        };
      Session_runner.Title_generated { session_id = "ses1"; title = "T" };
      Session_runner.Prompt_promoted item;
      Session_runner.Idle
        { session_id = "ses1"; outcome = "succeeded"; error = None };
    ];
  runner_flush "runner.emit";
  p "runner.emit.stats" (runner_stats_name (Runner_multistep.stats t));
  pb "runner.emit.last.none" (Runner_multistep.last_compaction t = None);
  runner_try "runner.create.ask" (fun () ->
      let reply, feedback = runner.Session_runner.ask (runner_req "r20") in
      runner_reply_name reply ^ " feedback="
      ^ Option.value feedback ~default:"-");
  runner_raise_on_event := Some "observer-boom";
  runner_try "runner.emit.raise" (fun () ->
      runner.Session_runner.on_event
        (Session_runner.Step_started
           { session_id = "ses1"; step = 3; attempt = 1 });
      "returned");
  runner_raise_on_event := None;
  p "runner.emit.raise.stats" (runner_stats_name (Runner_multistep.stats t));
  runner_reset ();
  let t2 =
    Runner_multistep.create ~surface:Runner_multistep.Tui ~store ~agents:[]
      ~cwd:"/x" ~provider:"p"
      ~permission_mode:(Runner_multistep.Interactive interactive_ask) ()
  in
  runner_flush "runner.create.default";
  (runner_captured ()).Session_runner.on_event
    (Session_runner.Title_generated { session_id = "ses1"; title = "X" });
  p "runner.create.default.stats"
    (runner_stats_name (Runner_multistep.stats t2));

  (* maybe_compact branches *)
  let compact_case label ?compaction ?(session = Some (runner_session1 ()))
      ?plan ?(summarize_mode = 0) ?(reason = Compaction.Auto_trigger) () =
    runner_reset ();
    (match plan with
    | Some plan_value ->
        Compaction.plan_script :=
          Some
            (fun ~settings:_ ~limit:_ ~model:_ ~reason:_ ~estimate:_ _ ->
              plan_value)
    | None -> ());
    let store = runner_store_with (Option.to_list session) in
    let compaction =
      match compaction with
      | Some c -> Some c
      | None ->
          if summarize_mode = 0 then None
          else Some (runner_config ~summarize_mode ())
    in
    let t = runner_make_t ?compaction store in
    Message.log_clear ();
    runner_try label (fun () ->
        match Runner_multistep.maybe_compact t ~session_id:"ses1" ~reason with
        | `Skipped -> "skipped"
        | `Compacted s -> "compacted:" ^ s
        | `Failed -> "failed");
    p (label ^ ".stats") (runner_stats_name (Runner_multistep.stats t));
    p (label ^ ".last")
      (match Runner_multistep.last_compaction t with
      | None -> "none"
      | Some (sid, s) -> sid ^ ":" ^ s)
  in
  compact_case "runner.compact.noconfig" ();
  compact_case "runner.compact.noconfig.nosession" ~session:None ();
  compact_case "runner.compact.config.nosession" ~compaction:(runner_config ())
    ~session:None ();
  compact_case "runner.compact.plan.skipped" ~compaction:(runner_config ())
    ~plan:Compaction.Skipped ();
  compact_case "runner.compact.proceed.splitnone" ~compaction:(runner_config ())
    ~plan:
      (Compaction.Proceed
         { budget = 10; split = None; prompt = "P1"; update = false })
    ();
  compact_case "runner.compact.proceed.some" ~compaction:(runner_config ())
    ~plan:
      (Compaction.Proceed
         {
           budget = 10;
           split =
             Some { Compaction.keep_id = Some "msg2"; kept_text = "kept" };
           prompt = "P2";
           update = true;
         })
    ();
  compact_case "runner.compact.proceed.summarize-none" ~summarize_mode:1
    ~plan:
      (Compaction.Proceed
         {
           budget = 10;
           split = Some { Compaction.keep_id = None; kept_text = "" };
           prompt = "P3";
           update = false;
         })
    ();
  compact_case "runner.compact.overflow" ~compaction:(runner_config ())
    ~reason:Compaction.Overflow_trigger
    ~plan:
      (Compaction.Proceed
         {
           budget = 5;
           split = Some { Compaction.keep_id = None; kept_text = "" };
           prompt = "P4";
           update = false;
         })
    ();
  compact_case "runner.compact.manual" ~compaction:(runner_config ())
    ~reason:Compaction.Manual_trigger
    ~plan:
      (Compaction.Proceed
         {
           budget = 5;
           split = Some { Compaction.keep_id = None; kept_text = "" };
           prompt = "P5";
           update = false;
         })
    ();
  compact_case "runner.compact.nomodel" ~compaction:(runner_config ())
    ~session:(Some (runner_session1 ~model:None ())) ~plan:Compaction.Skipped
    ();
  compact_case "runner.compact.summarize.raise" ~summarize_mode:2
    ~plan:
      (Compaction.Proceed
         {
           budget = 5;
           split = Some { Compaction.keep_id = None; kept_text = "" };
           prompt = "P6";
           update = false;
         })
    ();
  runner_reset ();
  Compaction.plan_script :=
    Some
      (fun ~settings:_ ~limit:_ ~model:_ ~reason:_ ~estimate:_ _ ->
        failwith "plan-boom");
  let t =
    runner_make_t ~compaction:(runner_config ())
      (runner_store_with [ runner_session1 () ])
  in
  Message.log_clear ();
  runner_try "runner.compact.plan.raise" (fun () ->
      match
        Runner_multistep.maybe_compact t ~session_id:"ses1"
          ~reason:Compaction.Auto_trigger
      with
      | `Skipped -> "skipped"
      | `Compacted s -> s
      | `Failed -> "failed");
  runner_reset ();
  Compaction.estimate_script := Some (fun ~model:_ _ -> failwith "est-boom");
  let t =
    runner_make_t ~compaction:(runner_config ())
      (runner_store_with [ runner_session1 () ])
  in
  Message.log_clear ();
  runner_try "runner.compact.estimate.raise" (fun () ->
      match
        Runner_multistep.maybe_compact t ~session_id:"ses1"
          ~reason:Compaction.Auto_trigger
      with
      | `Skipped -> "skipped"
      | `Compacted s -> s
      | `Failed -> "failed");
  runner_reset ();
  Compaction.plan_script :=
    Some
      (fun ~settings:_ ~limit:_ ~model:_ ~reason:_ ~estimate:_ _ ->
        Compaction.Proceed
          {
            budget = 5;
            split = Some { Compaction.keep_id = None; kept_text = "" };
            prompt = "PN";
            update = false;
          });
  let t =
    runner_make_t ~compaction:(runner_config ())
      (runner_store_with [ runner_session1 () ])
  in
  Message.log_clear ();
  runner_try "runner.compact.now" (fun () ->
      match Runner_multistep.compact_now t ~session_id:"ses1" with
      | `Skipped -> "skipped"
      | `Compacted s -> "compacted:" ^ s
      | `Failed -> "failed");

  (* prompt / drain *)
  runner_reset ();
  let t =
    runner_make_t ~compaction:(runner_config ())
      (runner_store_with [ runner_session1 () ])
  in
  Message.log_clear ();
  Compaction.plan_script :=
    Some (fun ~settings:_ ~limit:_ ~model:_ ~reason:_ ~estimate:_ _ -> Compaction.Skipped);
  runner_try "runner.prompt.ok" (fun () ->
      runner_result_name (Runner_multistep.prompt t ~session_id:"ses1" "hello"));
  runner_reset ();
  let t =
    runner_make_t ~compaction:(runner_config ())
      (runner_store_with [ runner_session1 () ])
  in
  Message.log_clear ();
  Session_runner.admit_script :=
    Some (fun ~session_id:_ ~id:_ ~delivery:_ _ -> Error "admit-denied");
  runner_try "runner.prompt.admit-error" (fun () ->
      runner_result_name
        (Runner_multistep.prompt t ~session_id:"ses1" ~id:"msgX"
           ~delivery:Session_runner.Queue "hello"));
  runner_reset ();
  let t = runner_make_t (runner_store_with [ runner_session1 () ]) in
  Message.log_clear ();
  Session_runner.drain_script :=
    Some (fun ~session_id:_ ~reach_queue:_ -> Error "drain-denied");
  runner_try "runner.prompt.drain-error" (fun () ->
      runner_result_name (Runner_multistep.prompt t ~session_id:"ses1" "hello"));
  runner_reset ();
  let t =
    runner_make_t ~compaction:(runner_config ())
      (runner_store_with [ runner_session1 () ])
  in
  Message.log_clear ();
  Compaction.plan_script :=
    Some (fun ~settings:_ ~limit:_ ~model:_ ~reason:_ ~estimate:_ _ -> Compaction.Skipped);
  runner_try "runner.drain.default" (fun () ->
      runner_result_name (Runner_multistep.drain t ~session_id:"ses1" ()));
  runner_try "runner.drain.noqueue" (fun () ->
      runner_result_name
        (Runner_multistep.drain t ~session_id:"ses1" ~reach_queue:false ()));
  runner_reset ();
  let t =
    runner_make_t ~compaction:(runner_config ())
      (runner_store_with [ runner_session1 () ])
  in
  Message.log_clear ();
  Session_runner.admit_script :=
    Some (fun ~session_id:_ ~id:_ ~delivery:_ _ -> failwith "admit-boom");
  runner_try "runner.prompt.admit.raise" (fun () ->
      runner_result_name (Runner_multistep.prompt t ~session_id:"ses1" "hello"));

  (* outcome mapping *)
  List.iteri
    (fun i o ->
      pi
        (Printf.sprintf "runner.exit_code.%d" i)
        (Runner_multistep.exit_code_of_outcome o);
      p (Printf.sprintf "runner.exit_code.%d.name" i) (runner_outcome_name o))
    runner_outcomes;
  List.iteri
    (fun i o ->
      runner_reset ();
      let t = runner_make_t (runner_store_with [ runner_session1 () ]) in
      Message.log_clear ();
      Session_runner.drain_script :=
        Some (fun ~session_id:_ ~reach_queue:_ -> Ok o);
      runner_try (Printf.sprintf "runner.run_prompt.%d" i) (fun () ->
          let code, result =
            Runner_multistep.run_prompt t ~session_id:"ses1" "hi"
          in
          Printf.sprintf "code=%d %s" code (runner_result_name result)))
    runner_outcomes;
  runner_reset ();
  let t = runner_make_t (runner_store_with [ runner_session1 () ]) in
  Message.log_clear ();
  Session_runner.admit_script :=
    Some (fun ~session_id:_ ~id:_ ~delivery:_ _ -> Error "nope");
  runner_try "runner.run_prompt.error" (fun () ->
      let code, result =
        Runner_multistep.run_prompt t ~session_id:"ses1" ~id:"m9" "hi"
      in
      Printf.sprintf "code=%d %s" code (runner_result_name result));

  (* tui *)
  runner_reset ();
  let t =
    runner_make_t ~surface:Runner_multistep.Tui ~compaction:(runner_config ())
      (runner_store_with [ runner_session1 () ])
  in
  Message.log_clear ();
  Compaction.plan_script :=
    Some (fun ~settings:_ ~limit:_ ~model:_ ~reason:_ ~estimate:_ _ -> Compaction.Skipped);
  runner_try "runner.tui_submit" (fun () ->
      runner_result_name
        (Runner_multistep.tui_submit t ~session_id:"ses1" "steer-me"));
  runner_try "runner.tui_queue" (fun () ->
      match Runner_multistep.tui_queue t ~session_id:"ses1" "queue-me" with
      | Ok item ->
          Printf.sprintf "ok item=%s delivery=%s text=%s" item.id
            (Session_runner.delivery_name item.delivery) item.text
      | Error m -> "error:" ^ m);
  Session_runner.admit_script :=
    Some (fun ~session_id:_ ~id:_ ~delivery:_ _ -> Error "queue-denied");
  runner_try "runner.tui_queue.error" (fun () ->
      match Runner_multistep.tui_queue t ~session_id:"ses1" "queue-me" with
      | Ok item -> "ok " ^ item.id
      | Error m -> "error:" ^ m);

  (* acp *)
  let acp_cases =
    [
      (Session_runner.Succeeded, None, None);
      (Session_runner.No_work, None, None);
      (Session_runner.Interrupted, None, None);
      (Session_runner.Declined, Some "length", None);
      (Session_runner.Failed runner_err1, None, None);
      (Session_runner.Busy, None, None);
      (Session_runner.Succeeded, Some "length", None);
      (Session_runner.Succeeded, Some "content-filter", None);
      (Session_runner.Succeeded, None, Some "provider.content-filter");
      (Session_runner.Succeeded, None, Some "aborted");
      (Session_runner.Failed runner_err1, Some "length", Some "aborted");
      (Session_runner.Interrupted, Some "content-filter", None);
      (Session_runner.Succeeded, Some "stop", Some "other");
    ]
  in
  List.iteri
    (fun i (outcome, finish, error) ->
      runner_reset ();
      runner_try (Printf.sprintf "runner.acp_stop.%d" i) (fun () ->
          Runner_multistep.acp_stop_reason outcome ?finish ?error ()))
    acp_cases;
  runner_reset ();
  Acp.raise_stop := Some "acp-boom";
  runner_try "runner.acp_stop.raise" (fun () ->
      Runner_multistep.acp_stop_reason Session_runner.Succeeded ());
  List.iteri
    (fun i o ->
      runner_reset ();
      let t =
        runner_make_t ~surface:Runner_multistep.Acp
          (runner_store_with [ runner_session1 () ])
      in
      Message.log_clear ();
      Session_runner.drain_script :=
        Some (fun ~session_id:_ ~reach_queue:_ -> Ok o);
      runner_try (Printf.sprintf "runner.acp_prompt.%d" i) (fun () ->
          match Runner_multistep.acp_prompt t ~session_id:"ses1" "hi" with
          | Ok (outcome, reason) ->
              runner_outcome_name outcome ^ " reason=" ^ reason
          | Error m -> "error:" ^ m))
    runner_outcomes;
  runner_reset ();
  let t =
    runner_make_t ~surface:Runner_multistep.Acp
      (runner_store_with [ runner_session1 () ])
  in
  Message.log_clear ();
  Session_runner.admit_script :=
    Some (fun ~session_id:_ ~id:_ ~delivery:_ _ -> Error "acp-denied");
  runner_try "runner.acp_prompt.error" (fun () ->
      match Runner_multistep.acp_prompt t ~session_id:"ses1" "hi" with
      | Ok (outcome, reason) -> runner_outcome_name outcome ^ " " ^ reason
      | Error m -> "error:" ^ m);

  (* interrupt/is_active/pending passthrough *)
  runner_reset ();
  let t = runner_make_t (runner_store_with [ runner_session1 () ]) in
  Message.log_clear ();
  Session_runner.interrupt_script := Some (fun sid -> sid = "ses1");
  Session_runner.is_active_script := Some (fun _ -> true);
  Session_runner.pending_script :=
    Some
      (fun sid ->
        [
          {
            Session_runner.id = "p1";
            session_id = sid;
            text = "queued";
            delivery = Session_runner.Queue;
            seq = 3;
            time_created = 7L;
          };
        ]);
  pb "runner.interrupt.ses1" (Runner_multistep.interrupt t "ses1");
  pb "runner.interrupt.other" (Runner_multistep.interrupt t "ses2");
  pb "runner.is_active" (Runner_multistep.is_active t "ses1");
  p "runner.pending"
    (String.concat ","
       (List.map
          (fun (i : Session_runner.inbox_item) -> i.id ^ ":" ^ i.text)
          (Runner_multistep.pending t "ses1")));
  runner_flush "runner.passthrough"
