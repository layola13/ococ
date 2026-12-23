(* Slice A (xiaomao relay 83457 / muse 83453, 2026-12-23):
   scripted-provider serve e2e for prompt -> step loop -> tool
   backfill -> settle continuation.

   Seam, honestly: production serve wires prompt admission to
   Cli.wake_session_ids -> stream_turn_depth (lib/cli.ml), whose
   provider is Runner_routing over the real transport -- there is
   no scripted-provider injection point on that path, and this
   slice must not change production semantics to add one. So the
   test covers the two closest real seams and says so:

   1. Serve admission leg (real HTTP handler stack, in-process):
      POST /api/session, POST /api/session/:id/prompt through
      Server_handlers.make_context with a recording prompt_wake.
      Asserts admission appends the user message and wakes the
      session exactly once -- the contract Cli's wake relies on.

   2. Turn leg (scripted provider): Session_runner.prompt, the
      admit -> promote -> step_loop -> Tool_loop.settle_turn ->
      needs_continuation loop. This shares the settlement and
      continuation code with the serve loop (lib/tool_loop.ml
      settle_turn / needs_continuation) but is NOT the serve loop
      itself: it lacks stream_turn_depth's length-continuation,
      content-filter/unknown handling, max-steps prompt injection
      and overflow recovery. That divergence is slice C (drain
      drift), noted here and in the evidence pack, not fixed here.

   Cases: (1) single turn, no tool; (2) one tool roundtrip, the
   settled result backfilled into the second provider request's
   history, then a text turn; (3) max-steps (agent.steps) refuses
   tools on the last step and terminates without a further
   provider call. History order and termination reason (assistant
   finish + idle outcome) are asserted in every case. *)

open Ocaml_opencode_lib

let check name cond =
  if not cond then failwith ("test_serve_slice_a: " ^ name)

let contains haystack needle =
  let rec go i =
    i + String.length needle <= String.length haystack
    && (String.sub haystack i (String.length needle) = needle || go (i + 1))
  in
  go 0

(* ---------- scripted provider turns (test_session_runner shape) ---------- *)

let text_turn text =
  [
    Turn.Text_start { id = "t1"; native = None };
    Turn.Text_delta { id = "t1"; text; native = None };
    Turn.Text_end { id = "t1"; text = Some text; native = None };
    Turn.Finish
      {
        finish = { reason = Turn.Stop; detail = None; raw = None };
        usage = None;
        native = None;
      };
  ]

let tool_turn =
  [
    Turn.Tool_call
      {
        id = "call1";
        name = "read";
        namespace = None;
        input = Message.Object [ ("path", Message.String "hello.txt") ];
        providerExecuted = None;
        native = None;
      };
    Turn.Finish
      {
        finish = { reason = Turn.Tool_calls; detail = None; raw = None };
        usage = None;
        native = None;
      };
  ]

(* ---------- history inspection helpers ---------- *)

let types session = List.map Message.type_name (Session.history session)

let assistants session =
  List.filter
    (function Message.Assistant _ -> true | _ -> false)
    (Session.history session)

let finish_of = function
  | Message.Assistant { finish; _ } -> finish
  | _ -> None

let idle_outcome session =
  match List.rev (Session.history session) with
  | Message.Idle { outcome; error; _ } :: _ -> (outcome, error)
  | _ -> failwith "test_serve_slice_a: history does not end in idle"

let tool_parts (assistant : Message.t) =
  match assistant with
  | Message.Assistant { content; _ } ->
      List.filter_map
        (function
          | Message.Tool { id; name; state; _ } -> Some (id, name, state)
          | _ -> None)
        content
  | _ -> []

let assistant_text (assistant : Message.t) =
  match assistant with
  | Message.Assistant { content; _ } ->
      List.filter_map
        (function Message.Text { text; _ } -> Some text | _ -> None)
        content
      |> String.concat ""
  | _ -> ""

let tool_text state =
  match state with
  | Message.Completed { content; _ } ->
      List.filter_map
        (function Message.ToolText { text } -> Some text | _ -> None)
        content
      |> String.concat "\n"
  | _ -> ""

(* ---------- turn-leg harness ---------- *)

let make_dir () =
  let dir = Filename.temp_file "serve-slice-a" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  let oc = open_out (Filename.concat dir "hello.txt") in
  output_string oc "hello world";
  close_out oc;
  dir

(* Returns store, runner, captured provider requests (in order). *)
let make_runner ?steps provider =
  let store = Session_store.create_store () in
  let build = { (Agent.default_info "build") with Agent.steps = steps } in
  let agents = Agent.registry_of [ build ] in
  let requests = ref [] in
  let runner =
    Session_runner.create ~store ~agents ~cwd:(make_dir ())
      ~provider:(fun request ->
        requests := request :: !requests;
        provider request)
      ~sleep_ms:(fun _ -> ()) ()
  in
  (store, runner, requests)

let new_session store =
  match Session_store.create store () with
  | Ok session -> session
  | Error _ -> failwith "test_serve_slice_a: session create"

let prompt runner session text =
  match Session_runner.prompt runner ~session_id:(Session.id session) text with
  | Ok outcome -> outcome
  | Error message -> failwith ("test_serve_slice_a: prompt: " ^ message)

let () =
  (* ===== leg 1: serve admission over the real handler stack ===== *)
  let store = Session_store.create_store () in
  let wakes = ref [] in
  let ctx =
    Server_handlers.make_context ~directory:(make_dir ())
      ~project_id:"proj_slice_a" ~version:"2.5.1"
      ~prompt_wake:(fun session_id -> wakes := session_id :: !wakes)
      store
  in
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
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  let created =
    call "POST" "/api/session"
      ~body:{|{"id":"ses_slice_a","agent":"build"}|} ()
  in
  check "serve create status" (created.Http_server.status = 200);
  let admitted =
    call "POST" "/api/session/ses_slice_a/prompt"
      ~body:{|{"id":"msg_slice_a","text":"ping slice a"}|} ()
  in
  check "serve prompt status" (admitted.Http_server.status = 200);
  check "serve prompt wakes once" (!wakes = [ "ses_slice_a" ]);
  let served =
    match Session_store.get store "ses_slice_a" with
    | Some session -> session
    | None -> failwith "test_serve_slice_a: served session missing"
  in
  check "serve admission history" (types served = [ "user" ]);
  let listed = call "GET" "/api/session/ses_slice_a/message" () in
  check "serve message list status" (listed.Http_server.status = 200);
  check "serve message list carries prompt"
    (contains listed.Http_server.body "ping slice a");

  (* ===== case 1: single turn, no tool ===== *)
  let store, runner, requests =
    make_runner (fun _ -> Ok (text_turn "hello back"))
  in
  let session = new_session store in
  check "case1 outcome" (prompt runner session "hi" = Session_runner.Succeeded);
  check "case1 provider calls" (List.length !requests = 1);
  let request = List.hd !requests in
  check "case1 step" (request.Session_runner.step = 1);
  check "case1 not last step" (not request.Session_runner.last_step);
  check "case1 request history"
    (List.map Message.type_name request.Session_runner.history = [ "user" ]);
  check "case1 history order" (types session = [ "user"; "assistant"; "idle" ]);
  (match assistants session with
  | [ assistant ] ->
      check "case1 finish stop" (finish_of assistant = Some "stop");
      check "case1 assistant text"
        (assistant_text assistant = "hello back");
      check "case1 no tool parts"
        (tool_parts assistant = [])
  | _ -> failwith "test_serve_slice_a: case1 assistant count");
  check "case1 idle succeeded" (idle_outcome session = ("succeeded", None));
  check "case1 nothing pending"
    (Session_runner.pending runner (Session.id session) = []);
  check "case1 not active"
    (not (Session_runner.is_active runner (Session.id session)));

  (* ===== case 2: tool roundtrip, backfill, second turn ===== *)
  let store, runner, requests =
    make_runner (fun request ->
        if request.Session_runner.step = 1 then Ok tool_turn
        else Ok (text_turn "done reading"))
  in
  let session = new_session store in
  check "case2 outcome"
    (prompt runner session "read it" = Session_runner.Succeeded);
  let requests = List.rev !requests in
  check "case2 provider calls" (List.length requests = 2);
  check "case2 steps"
    (List.map (fun r -> r.Session_runner.step) requests = [ 1; 2 ]);
  (* The second request's history is the backfill proof: user, then
     the settled assistant message whose read tool part completed
     with the file content -- in that order, before step 2 runs. *)
  let second = List.nth requests 1 in
  check "case2 backfill history order"
    (List.map Message.type_name second.Session_runner.history
    = [ "user"; "assistant" ]);
  (match second.Session_runner.history with
  | [ _user; assistant ] -> (
      match tool_parts assistant with
      | [ (id, name, state) ] ->
          check "case2 backfill call id" (id = "call1");
          check "case2 backfill tool name" (name = "read");
          check "case2 backfill completed"
            (Message.tool_state_status state = "completed");
          check "case2 backfill carries file content"
            (contains (tool_text state) "hello world")
      | _ -> failwith "test_serve_slice_a: case2 backfill tool parts")
  | _ -> failwith "test_serve_slice_a: case2 backfill shape");
  check "case2 history order"
    (types session = [ "user"; "assistant"; "assistant"; "idle" ]);
  (match assistants session with
  | [ first; second ] ->
      check "case2 finishes"
        (finish_of first = Some "tool-calls" && finish_of second = Some "stop");
      check "case2 final text"
        (assistant_text second = "done reading")
  | _ -> failwith "test_serve_slice_a: case2 assistant count");
  check "case2 idle succeeded" (idle_outcome session = ("succeeded", None));

  (* ===== case 3: max-steps refuses tools and terminates ===== *)
  (* agent.steps = 1: step 1 is already the last step, so the read
     call must be refused (not executed), needs_continuation must
     stay false, and the provider must not be called again even
     though it would keep emitting tool calls forever. *)
  let store, runner, requests = make_runner ~steps:1 (fun _ -> Ok tool_turn) in
  let session = new_session store in
  check "case3 outcome"
    (prompt runner session "read forever" = Session_runner.Succeeded);
  check "case3 provider calls" (List.length !requests = 1);
  check "case3 last step flagged"
    (List.hd !requests).Session_runner.last_step;
  check "case3 history order" (types session = [ "user"; "assistant"; "idle" ]);
  (match assistants session with
  | [ assistant ] -> (
      check "case3 finish tool-calls" (finish_of assistant = Some "tool-calls");
      match tool_parts assistant with
      | [ (_id, _name, Message.Error { error; _ }) ] ->
          check "case3 refusal message"
            (error.Message.message = "Tools are disabled on the last step.")
      | _ -> failwith "test_serve_slice_a: case3 tool part not refused")
  | _ -> failwith "test_serve_slice_a: case3 assistant count");
  check "case3 idle succeeded" (idle_outcome session = ("succeeded", None));

  (* ===== case 3b: cap reached after one real roundtrip ===== *)
  (* agent.steps = 2 with an always-tool provider: step 1 executes
     and continues, step 2 is the last step and refuses. Exactly
     two provider calls, then termination. *)
  let store, runner, requests = make_runner ~steps:2 (fun _ -> Ok tool_turn) in
  let session = new_session store in
  check "case3b outcome"
    (prompt runner session "read twice" = Session_runner.Succeeded);
  let requests = List.rev !requests in
  check "case3b provider calls" (List.length requests = 2);
  check "case3b last-step flags"
    (List.map (fun r -> r.Session_runner.last_step) requests = [ false; true ]);
  check "case3b history order"
    (types session = [ "user"; "assistant"; "assistant"; "idle" ]);
  (match assistants session with
  | [ first; second ] -> (
      (match tool_parts first with
      | [ (_id, _name, state) ] ->
          check "case3b first tool executed"
            (Message.tool_state_status state = "completed")
      | _ -> failwith "test_serve_slice_a: case3b first tool part");
      match tool_parts second with
      | [ (_id, _name, Message.Error { error; _ }) ] ->
          check "case3b refusal message"
            (error.Message.message = "Tools are disabled on the last step.")
      | _ -> failwith "test_serve_slice_a: case3b second tool part")
  | _ -> failwith "test_serve_slice_a: case3b assistant count");
  check "case3b idle succeeded" (idle_outcome session = ("succeeded", None));

  (* ===== drain seam pins (muse 83535 / xiaomao 83539: option A) =====
     Drain is a declared test/model seam, not parity, not wired.
     These probes pin current drain behavior where it drifts from
     the live loop (evidence serve_drain_drift_0718 D1/D2/D4/D7/D12).
     A pin failing means the drift reading was wrong or behavior
     changed: report it, do not silently adjust the expectation.
     D3/D5/D6/D8-D11 remain spec-only in the evidence pack. *)

  let finish_turn reason text =
    [
      Turn.Text_start { id = "t1"; native = None };
      Turn.Text_delta { id = "t1"; text; native = None };
      Turn.Text_end { id = "t1"; text = Some text; native = None };
      Turn.Finish
        { finish = { reason; detail = None; raw = None };
          usage = None; native = None };
    ]
  in
  let tool_turn_reason reason =
    [
      Turn.Tool_call
        { id = "call1"; name = "read"; namespace = None;
          input = Message.Object [ ("path", Message.String "hello.txt") ];
          providerExecuted = None; native = None };
      Turn.Finish
        { finish = { reason; detail = None; raw = None };
          usage = None; native = None };
    ]
  in
  (* D1: no max-steps prompt injected on the last step (live loop
     appends Tool_loop.max_steps_prompt); refusal still applies. *)
  let store, runner, requests = make_runner ~steps:1 (fun _ -> Ok tool_turn) in
  let session = new_session store in
  check "D1 outcome" (prompt runner session "d1" = Session_runner.Succeeded);
  let request = List.hd !requests in
  check "D1 last step" request.Session_runner.last_step;
  check "D1 no prompt injection"
    (List.map Message.type_name request.Session_runner.history = [ "user" ]);
  (* D2: length finish silently succeeds in one call (live loop
     continues with a synthetic prompt, fails output-limit on 3rd). *)
  let store, runner, requests =
    make_runner (fun _ -> Ok (finish_turn Turn.Length "truncated"))
  in
  let session = new_session store in
  check "D2 outcome" (prompt runner session "d2" = Session_runner.Succeeded);
  check "D2 one call" (List.length !requests = 1);
  check "D2 idle succeeded" (idle_outcome session = ("succeeded", None));
  (* D4: content-filter finish still executes tools and continues
     (live loop fails provider.content-filter, tools never run).
     Bug-class if drain is ever wired; pinned, not aligned. *)
  let store, runner, requests =
    make_runner (fun request ->
        if request.Session_runner.step = 1
        then Ok (tool_turn_reason Turn.Content_filter)
        else Ok (text_turn "after filter"))
  in
  let session = new_session store in
  check "D4 outcome" (prompt runner session "d4" = Session_runner.Succeeded);
  check "D4 continued" (List.length !requests = 2);
  (match assistants session with
  | first :: _ -> (
      match tool_parts first with
      | [ (_id, _name, state) ] ->
          check "D4 tool executed"
            (Message.tool_state_status state = "completed")
      | _ -> failwith "test_serve_slice_a: D4 tool part")
  | [] -> failwith "test_serve_slice_a: D4 assistants");
  (* D7: duplicate call ids in one step both take the first settled
     result (settled_content find_opt), even when the second call
     would error on a missing file. Live loop consumes in order. *)
  let dup_turn =
    [
      Turn.Tool_call
        { id = "dup"; name = "read"; namespace = None;
          input = Message.Object [ ("path", Message.String "hello.txt") ];
          providerExecuted = None; native = None };
      Turn.Tool_call
        { id = "dup"; name = "read"; namespace = None;
          input = Message.Object [ ("path", Message.String "missing.txt") ];
          providerExecuted = None; native = None };
      Turn.Finish
        { finish = { reason = Turn.Tool_calls; detail = None; raw = None };
          usage = None; native = None };
    ]
  in
  let store, runner, requests =
    make_runner (fun request ->
        if request.Session_runner.step = 1 then Ok dup_turn
        else Ok (text_turn "dup done"))
  in
  let session = new_session store in
  check "D7 outcome" (prompt runner session "d7" = Session_runner.Succeeded);
  check "D7 continued" (List.length !requests = 2);
  (match assistants session with
  | first :: _ -> (
      match tool_parts first with
      | [ (_i1, _n1, s1); (_i2, _n2, s2) ] ->
          check "D7 first carries content" (contains (tool_text s1) "hello world");
          check "D7 second takes first result"
            (contains (tool_text s2) "hello world")
      | _ -> failwith "test_serve_slice_a: D7 tool parts")
  | [] -> failwith "test_serve_slice_a: D7 assistants");
  (* D12: settlement pin -- final assistant present exactly once,
     history order user/assistant/assistant/idle on tool->stop. *)
  let store, runner, _requests =
    make_runner (fun request ->
        if request.Session_runner.step = 1 then Ok tool_turn
        else Ok (text_turn "final"))
  in
  let session = new_session store in
  check "D12 outcome" (prompt runner session "d12" = Session_runner.Succeeded);
  check "D12 history order"
    (types session = [ "user"; "assistant"; "assistant"; "idle" ]);
  check "D12 final once" (List.length (assistants session) = 2);

  print_endline "test_serve_slice_a ok"
