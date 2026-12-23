open Ocaml_opencode_lib

(* muse 84255 P1-P4 differential, post-fix side. Pre-fix readings
   (evidence usage_p1p4_1030/probe_before.out): recorded two-step
   cost 4.0 / context-sized input 290, history cost None / input
   300, Info.cost 0; final fold dropped error metadata and the
   hosted executed flag; wake exception skipped persist silently.

   Seam, honestly: production serve/step_loop has no
   scripted-provider injection point, so the cli.ml wiring
   (record_step_usage once per Turn.complete Ok step, settlement
   sites stamping recorded_of_turn, Tool_result emit fields,
   wake handler) is pinned by parse + static evidence, while the
   units it calls -- Session_usage.record, Session.record_usage,
   Turn.fold, Message.assistant ~cost/~tokens, Session.info_json
   -- run for real here. P3 (Length+local-tool order) is not
   pinned here: in-repo evidence conflicts across layers
   (runner comment vs packages/ai pending_calls), recorded as
   residual, behavior unchanged. *)

let check name cond =
  if not cond then failwith ("test_usage_p1p4: " ^ name)

let model : Message.model_ref =
  { id = "gpt-x"; providerID = "openai"; variant = None }

let usage1 : Turn.usage =
  { contextTokens = Some 200.; inputTokens = None; outputTokens = Some 40.;
    nonCachedInputTokens = Some 100.; cacheReadInputTokens = Some 50.;
    cacheWriteInputTokens = Some 10.; reasoningTokens = Some 10.;
    totalTokens = None; cost_usd = Some 1.5; cost_source = Some "provider" }

let usage2 : Turn.usage =
  { contextTokens = Some 150.; inputTokens = None; outputTokens = Some 20.;
    nonCachedInputTokens = Some 200.; cacheReadInputTokens = Some 0.;
    cacheWriteInputTokens = Some 0.; reasoningTokens = Some 0.;
    totalTokens = None; cost_usd = Some 2.5; cost_source = Some "provider" }

(* recorded_of_turn conversion (cli.ml), catalog empty: provider
   cost wins, tokens context-sized. *)
let recorded (u : Turn.usage) costs =
  Session_usage.record
    { Session_usage.non_cached_input_tokens = u.nonCachedInputTokens;
      cache_read_input_tokens = u.cacheReadInputTokens;
      cache_write_input_tokens = u.cacheWriteInputTokens;
      output_tokens = u.outputTokens;
      reasoning_tokens = u.reasoningTokens;
      context_tokens = u.contextTokens;
      cost_usd = u.cost_usd; cost_source = u.cost_source; native = [] }
    costs

let () =
  (* P1: two steps, accumulate once each, stamp assistants. *)
  let session =
    Session.create ~agent:"build" ~model
      ~location:{ Session.directory = "/work"; workspaceID = None }
      "ses_p1"
  in
  Session.add_user session "ping";
  List.iter
    (fun (label, usage) ->
      let r = recorded usage [] in
      Session.record_usage session r;
      (* Final-surface stamp recomputes recorded (pure): it must
         not accumulate a second time. *)
      let stamp = recorded usage [] in
      check "stamp equals recorded" (stamp = r);
      ignore
        (Session.add_message session
           (Message.assistant ~agent:"build" ~model ~finish:"stop"
              ~cost:stamp.cost ~tokens:stamp.tokens
              [ Message.Text { text = label; native = None } ])))
    [ ("step1", usage1); ("step2", usage2) ];
  Printf.printf "P1 session.cost=%.4f tokens in=%d out=%d reas=%d cr=%d cw=%d\n"
    session.cost session.tokens.input session.tokens.output
    session.tokens.reasoning session.tokens.cache_read
    session.tokens.cache_write;
  check "P1 cost sum" (session.cost = 4.);
  check "P1 tokens column"
    (session.tokens
     = { Session.input = 290; output = 50; reasoning = 10; cache_read = 50;
         cache_write = 10 });
  let info = Json.to_string (Session.info_json session) in
  Printf.printf "P1 info=%s\n" info;
  check "P1 info cost" (String.contains info '4');
  (match Json.parse info with
   | Ok (Json.Object fields) ->
       check "P1 info cost value"
         (List.assoc_opt "cost" fields = Some (Json.Number "4"));
       (match List.assoc_opt "tokens" fields with
        | Some (Json.Object tokens) ->
            check "P1 info input"
              (List.assoc_opt "input" tokens = Some (Json.Number "290"))
        | _ -> failwith "test_usage_p1p4: P1 info tokens")
   | _ -> failwith "test_usage_p1p4: P1 info shape");
  (* Catalog fallback: no provider cost, billed tokens priced. *)
  let catalog =
    [ { Session_usage.tier_context_size = None; input = 3.; output = 15.;
        cache_read = 0.3; cache_write = 3.75 } ]
  in
  let r =
    recorded { usage2 with cost_usd = None; cost_source = None } catalog
  in
  Printf.printf "P1 catalog cost=%.6f tokens in=%.0f\n" r.cost r.tokens.input;
  check "P1 catalog cost" (Float.abs (r.cost -. 0.0009) < 1e-12);
  check "P1 catalog context-sized" (r.tokens.input = 150.);
  (* P2: final fold keeps error metadata + hosted executed. *)
  let events =
    [ Turn.Tool_call
        { id = "c1"; name = "read"; namespace = None;
          input = Message.Object []; providerExecuted = Some true;
          native = None };
      Turn.Tool_result
        { id = "c1"; name = "read"; namespace = None;
          result =
            Message.Object
              [ ("type", Message.String "error");
                ( "value",
                  Message.Object
                    [ ( "error",
                        Message.Object
                          [ ("type", Message.String "tool.execution");
                            ("message", Message.String "boom") ] );
                      ("content", Message.Array []) ] ) ];
          providerExecuted = Some true; native = None;
          metadata = Some [ ("secret", Message.String "cancelled") ] };
      Turn.Finish
        { finish = { reason = Turn.Stop; detail = None; raw = None };
          usage = None; native = None } ]
  in
  (match Turn.complete (Turn.fold events) with
   | Ok turn -> (
       match turn.content with
       | [ Message.Tool tool ] -> (
           Printf.printf "P2 fold executed=%s\n"
             (match tool.executed with
              | Some true -> "Some true"
              | _ -> "other");
           check "P2 executed" (tool.executed = Some true);
           match tool.state with
           | Message.Error e ->
               check "P2 error metadata"
                 (e.metadata = Some [ ("secret", Message.String "cancelled") ]);
               Printf.printf "P2 fold error metadata=Some\n"
           | _ -> failwith "test_usage_p1p4: P2 state")
       | _ -> failwith "test_usage_p1p4: P2 content")
   | Error e -> failwith ("test_usage_p1p4: P2 " ^ e));
  (* P4: new wake handler shape replay -- exception between
     final add_message and persist logs and still persists. *)
  let persisted = ref false in
  let logged = ref "" in
  let wake_session = ref None in
  (try
     wake_session := Some session;
     ignore
       (Session.add_message session
          (Message.assistant_text ~agent:"build" ~model "final"));
     failwith "injected";
     persisted := true
   with exn ->
     logged := Printexc.to_string exn;
     Option.iter (fun _ -> persisted := true) !wake_session);
  Printf.printf "P4 persist_ran=%b logged=%s\n" !persisted !logged;
  check "P4 persist ran" !persisted;
  check "P4 logged" (!logged <> "");
  print_endline "test_usage_p1p4 ok"
