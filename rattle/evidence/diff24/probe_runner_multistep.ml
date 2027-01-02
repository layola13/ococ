(* Oracle probe for lib/runner_multistep.ml (slice24).
   Compiled against the runner_dep_* substitute stubs
   (copied to their module names) + runner_multistep.ml
   verbatim from cat-sla/lib. Pins event order, stats
   counting order, compaction branches, short-circuits,
   outcome mappings and exception propagation. *)

let flush_log label =
  List.iter (fun s -> Printf.printf "%s log %s\n" label s) (Message.log_take ())

let reply_name = function
  | Permission.Once -> "once"
  | Permission.Always -> "always"
  | Permission.Reject -> "reject"

let req ?(required = false) id : Permission.request =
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

let err1 : Message.error =
  { type_ = "provider.rate-limit"; message = "slow down"; status = Some 429; retryAfterMs = Some 500 }

let outcome_name = function
  | Session_runner.Succeeded -> "succeeded"
  | Session_runner.Failed e -> "failed:" ^ e.type_ ^ ":" ^ e.message
  | Session_runner.Interrupted -> "interrupted"
  | Session_runner.Declined -> "declined"
  | Session_runner.Busy -> "busy"
  | Session_runner.No_work -> "no_work"

let result_name = function
  | Ok o -> "ok:" ^ outcome_name o
  | Error m -> "error:" ^ m

let event_name = function
  | Runner_multistep.Runner (Session_runner.Prompt_admitted i) ->
      "runner prompt_admitted " ^ i.id
  | Runner_multistep.Runner (Session_runner.Prompt_promoted i) ->
      "runner prompt_promoted " ^ i.id
  | Runner_multistep.Runner
      (Session_runner.Step_started { session_id; step; attempt }) ->
      Printf.sprintf "runner step_started %s step=%d attempt=%d" session_id step
        attempt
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

let stats_name (s : Runner_multistep.stats) =
  Printf.sprintf "steps=%d retries=%d titles=%d compactions=%d asks=%d" s.steps
    s.retries s.titles s.compactions s.permission_asks

(* on_event observer: logs event plus the stats/last_compaction
   visible at delivery time (pins count-before-callback and
   last_compaction-set-before-completed). *)
let observed_stats : Runner_multistep.stats option ref = ref None
let observed_t : Runner_multistep.t option ref = ref None
let raise_on_event : string option ref = ref None

let observer event =
  let stats =
    match !observed_stats with
    | Some s -> stats_name s
    | None -> "nostats"
  in
  let last =
    match !observed_t with
    | Some t -> (
        match Runner_multistep.last_compaction t with
        | Some (sid, summary) -> sid ^ ":" ^ summary
        | None -> "none")
    | None -> "not"
  in
  Message.log_add
    (Printf.sprintf "event %s [%s last=%s]" (event_name event) stats last);
  match !raise_on_event with Some m -> failwith m | None -> ()

let reset () =
  Message.log_clear ();
  observed_stats := None;
  observed_t := None;
  raise_on_event := None;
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

let store_with sessions =
  let store = Session_store.create () in
  List.iter (Session_store.put store) sessions;
  store

let session1 ?(model = Some { Message.id = "m1"; providerID = "prov"; variant = Some "v1" }) () =
  Session.make ~id:"ses1" ~model
    ~history:
      [
        { Message.id = "msg1"; kind = "user" };
        { Message.id = "msg2"; kind = "assistant" };
      ]

let config ?(summarize = fun ~prompt:_ -> Some "SUM") () :
    Runner_multistep.compaction_config =
  {
    settings =
      { Compaction.auto = true; buffer = Some (Compaction.Tokens 1000); keep = 15000; background = true };
    limit = { Compaction.context = 200000; input = 180000; output = 8000 };
    summarize =
      (fun ~prompt ->
        Message.log_add ("summarize prompt=" ^ prompt);
        summarize ~prompt);
  }

let make_t ?compaction ?(mode = Runner_multistep.Noninteractive { auto = true })
    ?(surface = Runner_multistep.Run) store =
  let t =
    Runner_multistep.create ~surface ~store ~agents:[ "build"; "plan" ]
      ~cwd:"/work" ~provider:"prov1" ~on_event:observer ?compaction
      ~permission_mode:mode ()
  in
  observed_stats := Some (Runner_multistep.stats t);
  observed_t := Some t;
  t

let captured () = Option.get !Session_runner.last_created

let try_label label f =
  match f () with
  | value -> Printf.printf "%s -> %s\n" label value
  | exception Failure m -> Printf.printf "%s -> raised Failure %s\n" label m
  | exception exn ->
      Printf.printf "%s -> raised %s\n" label (Printexc.to_string exn)

let () =
  Printf.printf "surface run=%s tui=%s acp=%s\n"
    (Runner_multistep.surface_to_string Runner_multistep.Run)
    (Runner_multistep.surface_to_string Runner_multistep.Tui)
    (Runner_multistep.surface_to_string Runner_multistep.Acp);

  (* ---- ask_of_mode direct ---- *)
  reset ();
  let ask_event e = Message.log_add ("event " ^ event_name e) in
  let show_ask label ask r =
    try_label label (fun () ->
        let reply, feedback = ask r in
        reply_name reply ^ " feedback="
        ^ Option.value feedback ~default:"-");
    flush_log label
  in
  show_ask "ask.nonint.auto.notreq"
    (Runner_multistep.ask_of_mode ask_event
       (Runner_multistep.Noninteractive { auto = true }))
    (req "r1");
  show_ask "ask.nonint.auto.req"
    (Runner_multistep.ask_of_mode ask_event
       (Runner_multistep.Noninteractive { auto = true }))
    (req ~required:true "r2");
  show_ask "ask.nonint.noauto.notreq"
    (Runner_multistep.ask_of_mode ask_event
       (Runner_multistep.Noninteractive { auto = false }))
    (req "r3");
  show_ask "ask.nonint.noauto.req"
    (Runner_multistep.ask_of_mode ask_event
       (Runner_multistep.Noninteractive { auto = false }))
    (req ~required:true "r4");
  let interactive_ask r =
    Message.log_add ("interactive_ask " ^ r.Permission.id);
    (Permission.Always, Some "fb")
  in
  show_ask "ask.autoaccept.notreq"
    (Runner_multistep.ask_of_mode ask_event
       (Runner_multistep.Autoaccept { ask = interactive_ask }))
    (req "r5");
  show_ask "ask.autoaccept.req"
    (Runner_multistep.ask_of_mode ask_event
       (Runner_multistep.Autoaccept { ask = interactive_ask }))
    (req ~required:true "r6");
  show_ask "ask.interactive.notreq"
    (Runner_multistep.ask_of_mode ask_event
       (Runner_multistep.Interactive interactive_ask))
    (req "r7");
  show_ask "ask.interactive.req"
    (Runner_multistep.ask_of_mode ask_event
       (Runner_multistep.Interactive interactive_ask))
    (req ~required:true "r8");
  (* exceptions in ask paths *)
  Permission.raise_noninteractive := Some "nonint-boom";
  show_ask "ask.nonint.raise"
    (Runner_multistep.ask_of_mode ask_event
       (Runner_multistep.Noninteractive { auto = true }))
    (req "r9");
  Permission.raise_noninteractive := None;
  Permission.raise_auto := Some "auto-boom";
  show_ask "ask.autoaccept.raise"
    (Runner_multistep.ask_of_mode ask_event
       (Runner_multistep.Autoaccept { ask = interactive_ask }))
    (req "r10");
  Permission.raise_auto := None;
  show_ask "ask.interactive.raise"
    (Runner_multistep.ask_of_mode ask_event
       (Runner_multistep.Interactive (fun _ -> failwith "ask-boom")))
    (req "r11");
  show_ask "ask.event.raise"
    (Runner_multistep.ask_of_mode
       (fun e ->
         Message.log_add ("event " ^ event_name e);
         failwith "event-boom")
       (Runner_multistep.Interactive interactive_ask))
    (req "r12");

  (* ---- create + emit counting ---- *)
  reset ();
  let store = store_with [ session1 () ] in
  let t = make_t store in
  flush_log "create";
  let runner = captured () in
  let item : Session_runner.inbox_item =
    { id = "in1"; session_id = "ses1"; text = "hi"; delivery = Steer; seq = 7; time_created = 99L }
  in
  List.iter
    (fun e -> runner.Session_runner.on_event e)
    [
      Session_runner.Prompt_admitted item;
      Session_runner.Step_started { session_id = "ses1"; step = 1; attempt = 1 };
      Session_runner.Step_started { session_id = "ses1"; step = 2; attempt = 1 };
      Session_runner.Retry_scheduled
        { session_id = "ses1"; attempt = 1; delay_ms = 250; error = err1 };
      Session_runner.Assistant_message
        { session_id = "ses1"; message = { Message.id = "a1"; kind = "assistant" } };
      Session_runner.Title_generated { session_id = "ses1"; title = "T" };
      Session_runner.Prompt_promoted item;
      Session_runner.Idle { session_id = "ses1"; outcome = "succeeded"; error = None };
    ];
  flush_log "emit";
  Printf.printf "emit stats %s last=%s\n"
    (stats_name (Runner_multistep.stats t))
    (match Runner_multistep.last_compaction t with None -> "none" | Some _ -> "some");
  (* ask through create: permission_asks counted before observer *)
  try_label "create.ask" (fun () ->
      let reply, feedback = runner.Session_runner.ask (req "r20") in
      reply_name reply ^ " feedback=" ^ Option.value feedback ~default:"-");
  flush_log "create.ask";
  (* on_event raises: count already incremented, propagates *)
  raise_on_event := Some "observer-boom";
  try_label "emit.raise" (fun () ->
      runner.Session_runner.on_event
        (Session_runner.Step_started { session_id = "ses1"; step = 3; attempt = 1 });
      "returned");
  raise_on_event := None;
  flush_log "emit.raise";
  Printf.printf "emit.raise stats %s\n" (stats_name (Runner_multistep.stats t));
  (* default on_event (none supplied) still counts *)
  reset ();
  let t2 =
    Runner_multistep.create ~surface:Runner_multistep.Tui ~store
      ~agents:[] ~cwd:"/x" ~provider:"p"
      ~permission_mode:(Runner_multistep.Interactive interactive_ask) ()
  in
  flush_log "create.default";
  (captured ()).Session_runner.on_event
    (Session_runner.Title_generated { session_id = "ses1"; title = "X" });
  Printf.printf "create.default stats %s\n"
    (stats_name (Runner_multistep.stats t2));

  (* ---- maybe_compact branches ---- *)
  let compact_case label ?compaction ?(session = Some (session1 ()))
      ?plan ?summarize ?(reason = Compaction.Auto_trigger) () =
    reset ();
    (match plan with
    | Some p -> Compaction.plan_script := Some (fun ~settings:_ ~limit:_ ~model:_ ~reason:_ ~estimate:_ _ -> p)
    | None -> ());
    let store = store_with (Option.to_list session) in
    let compaction =
      match compaction with
      | Some c -> Some c
      | None -> (
          match summarize with
          | Some s -> Some (config ~summarize:s ())
          | None -> None)
    in
    let t = make_t ?compaction store in
    Message.log_clear ();
    try_label label (fun () ->
        match Runner_multistep.maybe_compact t ~session_id:"ses1" ~reason with
        | `Skipped -> "skipped"
        | `Compacted s -> "compacted:" ^ s
        | `Failed -> "failed");
    flush_log label;
    Printf.printf "%s stats %s last=%s\n" label
      (stats_name (Runner_multistep.stats t))
      (match Runner_multistep.last_compaction t with
      | None -> "none"
      | Some (sid, s) -> sid ^ ":" ^ s)
  in
  compact_case "compact.noconfig" ();
  compact_case "compact.noconfig.nosession" ~session:None ();
  compact_case "compact.config.nosession" ~compaction:(config ()) ~session:None ();
  compact_case "compact.plan.skipped" ~compaction:(config ()) ~plan:Compaction.Skipped ();
  compact_case "compact.proceed.splitnone" ~compaction:(config ())
    ~plan:
      (Compaction.Proceed { budget = 10; split = None; prompt = "P1"; update = false })
    ();
  compact_case "compact.proceed.some" ~compaction:(config ())
    ~plan:
      (Compaction.Proceed
         {
           budget = 10;
           split = Some { Compaction.keep_id = Some "msg2"; kept_text = "kept" };
           prompt = "P2";
           update = true;
         })
    ();
  compact_case "compact.proceed.summarize-none"
    ~summarize:(fun ~prompt:_ -> None)
    ~plan:
      (Compaction.Proceed
         {
           budget = 10;
           split = Some { Compaction.keep_id = None; kept_text = "" };
           prompt = "P3";
           update = false;
         })
    ();
  compact_case "compact.overflow" ~compaction:(config ())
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
  compact_case "compact.manual" ~compaction:(config ())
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
  compact_case "compact.nomodel" ~compaction:(config ())
    ~session:(Some (session1 ~model:None ())) ~plan:Compaction.Skipped ();
  compact_case "compact.summarize.raise"
    ~summarize:(fun ~prompt:_ -> failwith "sum-boom")
    ~plan:
      (Compaction.Proceed
         {
           budget = 5;
           split = Some { Compaction.keep_id = None; kept_text = "" };
           prompt = "P6";
           update = false;
         })
    ();
  (* plan / estimate raising *)
  reset ();
  Compaction.plan_script :=
    Some (fun ~settings:_ ~limit:_ ~model:_ ~reason:_ ~estimate:_ _ -> failwith "plan-boom");
  let t = make_t ~compaction:(config ()) (store_with [ session1 () ]) in
  Message.log_clear ();
  try_label "compact.plan.raise" (fun () ->
      match Runner_multistep.maybe_compact t ~session_id:"ses1" ~reason:Compaction.Auto_trigger with
      | `Skipped -> "skipped" | `Compacted s -> s | `Failed -> "failed");
  flush_log "compact.plan.raise";
  reset ();
  Compaction.estimate_script := Some (fun ~model:_ _ -> failwith "est-boom");
  let t = make_t ~compaction:(config ()) (store_with [ session1 () ]) in
  Message.log_clear ();
  try_label "compact.estimate.raise" (fun () ->
      match Runner_multistep.maybe_compact t ~session_id:"ses1" ~reason:Compaction.Auto_trigger with
      | `Skipped -> "skipped" | `Compacted s -> s | `Failed -> "failed");
  flush_log "compact.estimate.raise";
  (* compact_now = manual *)
  reset ();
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
  let t = make_t ~compaction:(config ()) (store_with [ session1 () ]) in
  Message.log_clear ();
  try_label "compact.now" (fun () ->
      match Runner_multistep.compact_now t ~session_id:"ses1" with
      | `Skipped -> "skipped" | `Compacted s -> "compacted:" ^ s | `Failed -> "failed");
  flush_log "compact.now";

  (* ---- prompt / drain ---- *)
  reset ();
  let t = make_t ~compaction:(config ()) (store_with [ session1 () ]) in
  Message.log_clear ();
  Compaction.plan_script := Some (fun ~settings:_ ~limit:_ ~model:_ ~reason:_ ~estimate:_ _ -> Compaction.Skipped);
  try_label "prompt.ok" (fun () ->
      result_name (Runner_multistep.prompt t ~session_id:"ses1" "hello"));
  flush_log "prompt.ok";
  reset ();
  let t = make_t ~compaction:(config ()) (store_with [ session1 () ]) in
  Message.log_clear ();
  Session_runner.admit_script :=
    Some (fun ~session_id:_ ~id:_ ~delivery:_ _ -> Error "admit-denied");
  try_label "prompt.admit-error" (fun () ->
      result_name
        (Runner_multistep.prompt t ~session_id:"ses1" ~id:"msgX"
           ~delivery:Session_runner.Queue "hello"));
  flush_log "prompt.admit-error";
  reset ();
  let t = make_t (store_with [ session1 () ]) in
  Message.log_clear ();
  Session_runner.drain_script :=
    Some (fun ~session_id:_ ~reach_queue:_ -> Error "drain-denied");
  try_label "prompt.drain-error" (fun () ->
      result_name (Runner_multistep.prompt t ~session_id:"ses1" "hello"));
  flush_log "prompt.drain-error";
  reset ();
  let t = make_t ~compaction:(config ()) (store_with [ session1 () ]) in
  Message.log_clear ();
  Compaction.plan_script := Some (fun ~settings:_ ~limit:_ ~model:_ ~reason:_ ~estimate:_ _ -> Compaction.Skipped);
  try_label "drain.default" (fun () ->
      result_name (Runner_multistep.drain t ~session_id:"ses1" ()));
  flush_log "drain.default";
  Message.log_clear ();
  try_label "drain.noqueue" (fun () ->
      result_name (Runner_multistep.drain t ~session_id:"ses1" ~reach_queue:false ()));
  flush_log "drain.noqueue";
  (* admit/drain raising propagates, compaction not reached after admit raise *)
  reset ();
  let t = make_t ~compaction:(config ()) (store_with [ session1 () ]) in
  Message.log_clear ();
  Session_runner.admit_script :=
    Some (fun ~session_id:_ ~id:_ ~delivery:_ _ -> failwith "admit-boom");
  try_label "prompt.admit.raise" (fun () ->
      result_name (Runner_multistep.prompt t ~session_id:"ses1" "hello"));
  flush_log "prompt.admit.raise";

  (* ---- outcome mapping ---- *)
  let outcomes =
    [
      Session_runner.Succeeded;
      Session_runner.Failed err1;
      Session_runner.Interrupted;
      Session_runner.Declined;
      Session_runner.Busy;
      Session_runner.No_work;
    ]
  in
  List.iter
    (fun o ->
      Printf.printf "exit_code %s=%d\n" (outcome_name o)
        (Runner_multistep.exit_code_of_outcome o))
    outcomes;
  List.iter
    (fun o ->
      reset ();
      let t = make_t (store_with [ session1 () ]) in
      Message.log_clear ();
      Session_runner.drain_script := Some (fun ~session_id:_ ~reach_queue:_ -> Ok o);
      try_label ("run_prompt." ^ outcome_name o) (fun () ->
          let code, result = Runner_multistep.run_prompt t ~session_id:"ses1" "hi" in
          Printf.sprintf "code=%d %s" code (result_name result));
      flush_log ("run_prompt." ^ outcome_name o))
    outcomes;
  reset ();
  let t = make_t (store_with [ session1 () ]) in
  Message.log_clear ();
  Session_runner.admit_script :=
    Some (fun ~session_id:_ ~id:_ ~delivery:_ _ -> Error "nope");
  try_label "run_prompt.error" (fun () ->
      let code, result =
        Runner_multistep.run_prompt t ~session_id:"ses1" ~id:"m9" "hi"
      in
      Printf.sprintf "code=%d %s" code (result_name result));
  flush_log "run_prompt.error";

  (* ---- tui ---- *)
  reset ();
  let t =
    make_t ~surface:Runner_multistep.Tui ~compaction:(config ())
      (store_with [ session1 () ])
  in
  Message.log_clear ();
  Compaction.plan_script := Some (fun ~settings:_ ~limit:_ ~model:_ ~reason:_ ~estimate:_ _ -> Compaction.Skipped);
  try_label "tui_submit" (fun () ->
      result_name (Runner_multistep.tui_submit t ~session_id:"ses1" "steer-me"));
  flush_log "tui_submit";
  Message.log_clear ();
  try_label "tui_queue" (fun () ->
      match Runner_multistep.tui_queue t ~session_id:"ses1" "queue-me" with
      | Ok item ->
          Printf.sprintf "ok item=%s delivery=%s text=%s" item.id
            (Session_runner.delivery_name item.delivery) item.text
      | Error m -> "error:" ^ m);
  flush_log "tui_queue";
  Session_runner.admit_script :=
    Some (fun ~session_id:_ ~id:_ ~delivery:_ _ -> Error "queue-denied");
  Message.log_clear ();
  try_label "tui_queue.error" (fun () ->
      match Runner_multistep.tui_queue t ~session_id:"ses1" "queue-me" with
      | Ok item -> "ok " ^ item.id
      | Error m -> "error:" ^ m);
  flush_log "tui_queue.error";

  (* ---- acp ---- *)
  let acp_cases =
    [
      (Session_runner.Succeeded, None, None);
      (Session_runner.No_work, None, None);
      (Session_runner.Interrupted, None, None);
      (Session_runner.Declined, Some "length", None);
      (Session_runner.Failed err1, None, None);
      (Session_runner.Busy, None, None);
      (Session_runner.Succeeded, Some "length", None);
      (Session_runner.Succeeded, Some "content-filter", None);
      (Session_runner.Succeeded, None, Some "provider.content-filter");
      (Session_runner.Succeeded, None, Some "aborted");
      (Session_runner.Failed err1, Some "length", Some "aborted");
      (Session_runner.Interrupted, Some "content-filter", None);
      (Session_runner.Succeeded, Some "stop", Some "other");
    ]
  in
  List.iteri
    (fun i (outcome, finish, error) ->
      reset ();
      let label = Printf.sprintf "acp_stop.%d" i in
      try_label label (fun () ->
          Runner_multistep.acp_stop_reason outcome ?finish ?error ());
      flush_log label)
    acp_cases;
  reset ();
  Acp.raise_stop := Some "acp-boom";
  try_label "acp_stop.raise" (fun () ->
      Runner_multistep.acp_stop_reason Session_runner.Succeeded ());
  flush_log "acp_stop.raise";
  List.iter
    (fun o ->
      reset ();
      let t =
        make_t ~surface:Runner_multistep.Acp (store_with [ session1 () ])
      in
      Message.log_clear ();
      Session_runner.drain_script := Some (fun ~session_id:_ ~reach_queue:_ -> Ok o);
      try_label ("acp_prompt." ^ outcome_name o) (fun () ->
          match Runner_multistep.acp_prompt t ~session_id:"ses1" "hi" with
          | Ok (outcome, reason) -> outcome_name outcome ^ " reason=" ^ reason
          | Error m -> "error:" ^ m);
      flush_log ("acp_prompt." ^ outcome_name o))
    outcomes;
  reset ();
  let t = make_t ~surface:Runner_multistep.Acp (store_with [ session1 () ]) in
  Message.log_clear ();
  Session_runner.admit_script :=
    Some (fun ~session_id:_ ~id:_ ~delivery:_ _ -> Error "acp-denied");
  try_label "acp_prompt.error" (fun () ->
      match Runner_multistep.acp_prompt t ~session_id:"ses1" "hi" with
      | Ok (outcome, reason) -> outcome_name outcome ^ " " ^ reason
      | Error m -> "error:" ^ m);
  flush_log "acp_prompt.error";

  (* ---- interrupt/is_active/pending passthrough ---- *)
  reset ();
  let t = make_t (store_with [ session1 () ]) in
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
  let interrupt1 = Runner_multistep.interrupt t "ses1" in
  let interrupt2 = Runner_multistep.interrupt t "ses2" in
  Printf.printf "interrupt ses1=%b other=%b\n" interrupt1 interrupt2;
  Printf.printf "is_active=%b\n" (Runner_multistep.is_active t "ses1");
  Printf.printf "pending=[%s]\n"
    (String.concat ","
       (List.map
          (fun (i : Session_runner.inbox_item) -> i.id ^ ":" ^ i.text)
          (Runner_multistep.pending t "ses1")));
  flush_log "passthrough";
  Printf.printf "probe done\n"
