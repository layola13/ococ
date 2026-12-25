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
      itself: it lacks stream_turn_depth's max-steps prompt
      injection and overflow recovery (length and
      content-filter/unknown finishes are aligned, muse
      85790/86388). That divergence is slice C (drain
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

  (* ===== web shell leg (muse 86496): GET /nope falls back to
     the shell (cli services/web-ui.ts serveUI). Unknown
     non-static paths serve index.html before API auth;
     missing static assets 404 no-store; /api/* never becomes
     the shell. ===== *)
  let call_h method_ path headers ?password () =
    let request : Http_server.request =
      { method_; path; query = []; headers; body = "" }
    in
    Http_server.handle ?password
      ~handler:(Server_handlers.handler ctx) request
  in
  let root = call "GET" "/" () in
  check "web root status" (root.Http_server.status = 200);
  let nope = call "GET" "/nope" () in
  check "web nope status" (nope.Http_server.status = 200);
  check "web nope is shell" (nope.Http_server.body = root.Http_server.body);
  check "web nope content-type"
    (List.assoc_opt "content-type" nope.Http_server.headers
     = Some "text/html");
  check "web nope cache-control"
    (List.assoc_opt "cache-control" nope.Http_server.headers
     = Some "no-cache");
  check "web nope nosniff"
    (List.assoc_opt "x-content-type-options" nope.Http_server.headers
     = Some "nosniff");
  check "web nope csp"
    (List.mem_assoc "content-security-policy" nope.Http_server.headers);
  let etag =
    match List.assoc_opt "etag" nope.Http_server.headers with
    | Some etag -> etag
    | None -> failwith "test_serve_slice_a: web nope etag missing"
  in
  let cached = call_h "GET" "/nope" [ ("if-none-match", etag) ] () in
  check "web nope etag 304"
    (cached.Http_server.status = 304 && cached.Http_server.body = "");
  let head = call "HEAD" "/nope" () in
  check "web nope head"
    (head.Http_server.status = 200 && head.Http_server.body = "");
  let post = call "POST" "/nope" () in
  check "web nope post 405" (post.Http_server.status = 405);
  let asset = call "GET" "/assets/nope.js" () in
  check "web missing asset 404"
    (asset.Http_server.status = 404 && asset.Http_server.body = "");
  check "web missing asset no-store"
    (List.assoc_opt "cache-control" asset.Http_server.headers
     = Some "no-store");
  let api_nope = call "GET" "/api/nope" () in
  check "web api nope not shell"
    (api_nope.Http_server.status = 404
     && api_nope.Http_server.body <> root.Http_server.body);
  (* shell is served before API authentication; the API is not *)
  let locked_nope = call_h "GET" "/nope" [] ~password:"secret" () in
  check "web nope before auth"
    (locked_nope.Http_server.status = 200
     && locked_nope.Http_server.body = root.Http_server.body);
  let locked_api = call_h "GET" "/api/nope" [] ~password:"secret" () in
  check "web api nope locked" (locked_api.Http_server.status = 401);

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
     D2/D4/D5/D6 now pin the aligned behavior
     (muse 85790/86388/86445); D3/D8-D11 remain spec-only
     in the evidence pack. *)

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
  (* D2: length finish aligned with the live loop (muse 85790):
     synthetic continue prompt + same-step rerun, output-limit
     failure on the 3rd length in a row, local tools unexecuted. *)
  let d2_calls = ref 0 in
  let store, runner, requests =
    make_runner (fun _ ->
        incr d2_calls;
        if !d2_calls = 1
        then Ok (finish_turn Turn.Length "truncated")
        else Ok (text_turn "continued"))
  in
  let session = new_session store in
  check "D2 outcome" (prompt runner session "d2" = Session_runner.Succeeded);
  check "D2 two calls" (List.length !requests = 2);
  check "D2 synthetic injected"
    (List.mem "synthetic" (types session));
  check "D2 idle succeeded" (idle_outcome session = ("succeeded", None));
  let store, runner, requests =
    make_runner (fun _ -> Ok (finish_turn Turn.Length "truncated"))
  in
  let session = new_session store in
  (match prompt runner session "d2cap" with
   | Session_runner.Failed error ->
       check "D2 cap type" (error.Message.type_ = "output-limit")
   | _ -> failwith "test_serve_slice_a: D2 cap outcome");
  check "D2 cap three calls" (List.length !requests = 3);
  check "D2 cap two assistants" (List.length (assistants session) = 2);
  check "D2 cap idle failed"
    (match idle_outcome session with
     | "failed", Some error -> error.Message.type_ = "output-limit"
     | _ -> false);
  let d2t_calls = ref 0 in
  let store, runner, requests =
    make_runner (fun _ ->
        incr d2t_calls;
        if !d2t_calls = 1
        then Ok (tool_turn_reason Turn.Length)
        else Ok (text_turn "after length tool"))
  in
  let session = new_session store in
  check "D2 tool outcome"
    (prompt runner session "d2tool" = Session_runner.Succeeded);
  check "D2 tool two calls" (List.length !requests = 2);
  (match assistants session with
   | first :: _ -> (
       match tool_parts first with
       | [ (_id, _name, state) ] ->
           check "D2 tool unexecuted"
             (Message.tool_state_status state = "error")
       | _ -> failwith "test_serve_slice_a: D2 tool part")
   | [] -> failwith "test_serve_slice_a: D2 tool assistants");
  (* G5: length persistence aligned with the live loop
     (muse 86445 sequence): hosted-only and streaming-
     incomplete length calls settle aborted
     (tools_interrupted), not result-missing /
     input-incomplete with excerpt; the D2 cap above pins
     the third length assistant not being recorded. *)
  let hosted_length_turn =
    [
      Turn.Tool_call
        { id = "call1"; name = "read"; namespace = None;
          input = Message.Object [ ("path", Message.String "hello.txt") ];
          providerExecuted = Some true; native = None };
      Turn.Finish
        { finish = { reason = Turn.Length; detail = None; raw = None };
          usage = None; native = None };
    ]
  in
  let g5_calls = ref 0 in
  let store, runner, requests =
    make_runner (fun _ ->
        incr g5_calls;
        if !g5_calls = 1 then Ok hosted_length_turn
        else Ok (text_turn "after hosted length"))
  in
  let session = new_session store in
  check "G5 hosted outcome"
    (prompt runner session "g5hosted" = Session_runner.Succeeded);
  check "G5 hosted two calls" (List.length !requests = 2);
  (match assistants session with
   | first :: _ -> (
       match tool_parts first with
       | [ (_id, _name, Message.Error { error; _ }) ] ->
           check "G5 hosted aborted" (error.Message.type_ = "aborted");
           check "G5 hosted message"
             (error.Message.message = "Tool execution interrupted")
       | _ -> failwith "test_serve_slice_a: G5 hosted tool part")
   | [] -> failwith "test_serve_slice_a: G5 hosted assistants");
  let incomplete_length_turn =
    [
      Turn.Tool_input_start
        { id = "call1"; name = "read"; namespace = None;
          providerExecuted = None; native = None };
      Turn.Tool_input_delta
        { id = "call1"; name = "read"; namespace = None;
          text = "{\"path\":\"hel" };
      Turn.Finish
        { finish = { reason = Turn.Length; detail = None; raw = None };
          usage = None; native = None };
    ]
  in
  let g5i_calls = ref 0 in
  let store, runner, requests =
    make_runner (fun _ ->
        incr g5i_calls;
        if !g5i_calls = 1 then Ok incomplete_length_turn
        else Ok (text_turn "after incomplete length"))
  in
  let session = new_session store in
  check "G5 incomplete outcome"
    (prompt runner session "g5incomplete" = Session_runner.Succeeded);
  check "G5 incomplete two calls" (List.length !requests = 2);
  (match assistants session with
   | first :: _ -> (
       match tool_parts first with
       | [ (_id, _name, Message.Error { error; _ }) ] ->
           check "G5 incomplete aborted"
             (error.Message.type_ = "aborted");
           check "G5 incomplete no excerpt"
             (error.Message.message = "Tool execution interrupted")
       | _ -> failwith "test_serve_slice_a: G5 incomplete tool part")
   | [] -> failwith "test_serve_slice_a: G5 incomplete assistants");
  (* G6 R3 edges pinned (muse 86445 sequence; both loops
     agree, no behavior change): a length finish reruns the
     same step even on the last step -- max-steps tool
     refusal still applies on every rerun and the streak
     caps the bypass at two continuations. An ends-turn
     (structured_output) call cut by length never settles
     Completed, so ends_turn stays false and the synthetic
     length continuation owns the rerun (settle-level, as
     P7: no structured session seam in the drain harness). *)
  let g6_calls = ref 0 in
  let store, runner, requests =
    make_runner ~steps:1 (fun _ ->
        incr g6_calls;
        if !g6_calls = 1 then Ok (finish_turn Turn.Length "truncated")
        else Ok (text_turn "last step continued"))
  in
  let session = new_session store in
  check "G6 last-step outcome"
    (prompt runner session "g6last" = Session_runner.Succeeded);
  check "G6 last-step two calls" (List.length !requests = 2);
  check "G6 same step rerun"
    (List.for_all
       (fun r ->
         r.Session_runner.step = 1 && r.Session_runner.last_step)
       !requests);
  check "G6 synthetic injected" (List.mem "synthetic" (types session));
  let store, runner, requests =
    make_runner ~steps:1 (fun _ -> Ok (finish_turn Turn.Length "truncated"))
  in
  let session = new_session store in
  (match prompt runner session "g6cap" with
   | Session_runner.Failed error ->
       check "G6 cap type" (error.Message.type_ = "output-limit")
   | _ -> failwith "test_serve_slice_a: G6 cap outcome");
  check "G6 cap three calls" (List.length !requests = 3);
  check "G6 cap same step"
    (List.for_all (fun r -> r.Session_runner.step = 1) !requests);
  check "G6 cap two assistants" (List.length (assistants session) = 2);
  let settle_length_ends_turn last_step =
    let context =
      Tool_loop.make_context ~cwd:(make_dir ()) ~session_id:"ses_g6"
        ~last_step ~ends_turn_tool:"structured_output"
        ~structured_output:(fun _ -> Ok "recorded") ()
    in
    let turn =
      match
        Turn.complete
          (Turn.fold
             [
               Turn.Tool_call
                 {
                   id = "call_g6";
                   name = "structured_output";
                   namespace = None;
                   input = Message.Object [];
                   providerExecuted = None;
                   native = None;
                 };
               Turn.Finish
                 {
                   finish =
                     { reason = Turn.Length; detail = None; raw = None };
                   usage = None;
                   native = None;
                 };
             ])
      with
      | Ok turn -> turn
      | Error message -> failwith message
    in
    Tool_loop.settle_turn context turn
  in
  List.iter
    (fun last_step ->
      let result = settle_length_ends_turn last_step in
      check "G6 ends-turn length not ended"
        (not result.Tool_loop.ends_turn);
      check "G6 ends-turn length no continuation"
        (not result.Tool_loop.needs_continuation);
      match result.Tool_loop.settled with
      | [ settled ] ->
          check "G6 ends-turn length aborted"
            (match settled.Tool_loop.outcome with
             | Tool_loop.Failed error -> error.type_ = "aborted"
             | _ -> false)
      | _ -> failwith "test_serve_slice_a: G6 settled count")
    [ false; true ];
  (* G7 R1 streak semantics pinned (muse 86445 sequence;
     both loops share the trailing-length count, no product
     change): synthetic prompts do not break the streak
     (D2 cap), a user message does, and a length finish
     carrying a tool call counts the same as a text-only
     length. *)
  let g7_calls = ref 0 in
  let store, runner, requests =
    make_runner (fun _ ->
        incr g7_calls;
        if !g7_calls <= 4 then Ok (finish_turn Turn.Length "truncated")
        else Ok (text_turn "after user break"))
  in
  let session = new_session store in
  (match prompt runner session "g7first" with
   | Session_runner.Failed error ->
       check "G7 first cap" (error.Message.type_ = "output-limit")
   | _ -> failwith "test_serve_slice_a: G7 first outcome");
  check "G7 first three calls" (List.length !requests = 3);
  (* Same session, second prompt: the user message must
     reset the streak, so one more length (call 4) continues
     instead of failing output-limit immediately. *)
  check "G7 user breaks streak"
    (prompt runner session "g7second" = Session_runner.Succeeded);
  check "G7 total five calls" (List.length !requests = 5);
  let g7t_calls = ref 0 in
  let store, runner, requests =
    make_runner (fun _ ->
        incr g7t_calls;
        if !g7t_calls = 1 then Ok (tool_turn_reason Turn.Length)
        else Ok (finish_turn Turn.Length "truncated"))
  in
  let session = new_session store in
  (match prompt runner session "g7tool" with
   | Session_runner.Failed error ->
       check "G7 tool length counts"
         (error.Message.type_ = "output-limit")
   | _ -> failwith "test_serve_slice_a: G7 tool outcome");
  check "G7 tool three calls" (List.length !requests = 3);
  check "G7 tool two assistants" (List.length (assistants session) = 2);
  (* D4: content-filter finish aligned with the live loop
     (G3, muse 86388): tools never run, unsettled calls settle
     interrupted, the step fails provider.content-filter with
     no continuation. *)
  let store, runner, requests =
    make_runner (fun request ->
        if request.Session_runner.step = 1
        then Ok (tool_turn_reason Turn.Content_filter)
        else Ok (text_turn "after filter"))
  in
  let session = new_session store in
  (match prompt runner session "d4" with
   | Session_runner.Failed error ->
       check "D4 type" (error.Message.type_ = "provider.content-filter");
       check "D4 message"
         (error.Message.message = "The provider response was filtered.")
   | _ -> failwith "test_serve_slice_a: D4 outcome");
  check "D4 no continuation" (List.length !requests = 1);
  check "D4 idle failed"
    (match idle_outcome session with
     | "failed", Some error ->
         error.Message.type_ = "provider.content-filter"
     | _ -> false);
  (match assistants session with
  | first :: _ -> (
      check "D4 finish error" (finish_of first = Some "error");
      match tool_parts first with
      | [ (_id, _name, state) ] ->
          check "D4 tool unexecuted"
            (Message.tool_state_status state = "error")
      | _ -> failwith "test_serve_slice_a: D4 tool part")
  | [] -> failwith "test_serve_slice_a: D4 assistants");
  (* D5: unknown finish, same alignment (G3): tools never run,
     the step fails incomplete-stream, no continuation. A
     text-only unknown finish fails the same way. *)
  let store, runner, requests =
    make_runner (fun request ->
        if request.Session_runner.step = 1
        then Ok (tool_turn_reason Turn.Unknown)
        else Ok (text_turn "after unknown"))
  in
  let session = new_session store in
  (match prompt runner session "d5" with
   | Session_runner.Failed error ->
       check "D5 type" (error.Message.type_ = "incomplete-stream");
       check "D5 message"
         (error.Message.message
          = "The provider response ended with an unknown finish reason.")
   | _ -> failwith "test_serve_slice_a: D5 outcome");
  check "D5 no continuation" (List.length !requests = 1);
  check "D5 idle failed"
    (match idle_outcome session with
     | "failed", Some error -> error.Message.type_ = "incomplete-stream"
     | _ -> false);
  (match assistants session with
  | first :: _ -> (
      check "D5 finish error" (finish_of first = Some "error");
      match tool_parts first with
      | [ (_id, _name, state) ] ->
          check "D5 tool unexecuted"
            (Message.tool_state_status state = "error")
      | _ -> failwith "test_serve_slice_a: D5 tool part")
  | [] -> failwith "test_serve_slice_a: D5 assistants");
  let store, runner, requests =
    make_runner (fun _ -> Ok (finish_turn Turn.Unknown "partial"))
  in
  let session = new_session store in
  (match prompt runner session "d5text" with
   | Session_runner.Failed error ->
       check "D5 text type" (error.Message.type_ = "incomplete-stream")
   | _ -> failwith "test_serve_slice_a: D5 text outcome");
  check "D5 text one call" (List.length !requests = 1);
  (* D4 detail: a content-filter detail becomes the error
     message, mirroring the live loop. *)
  let store, runner, _requests =
    make_runner (fun _ ->
        Ok
          [
            Turn.Finish
              {
                finish =
                  {
                    reason = Turn.Content_filter;
                    detail = Some "blocked by policy";
                    raw = None;
                  };
                usage = None;
                native = None;
              };
          ])
  in
  let session = new_session store in
  (match prompt runner session "d4detail" with
   | Session_runner.Failed error ->
       check "D4 detail type"
         (error.Message.type_ = "provider.content-filter");
       check "D4 detail message"
         (error.Message.message = "blocked by policy")
   | _ -> failwith "test_serve_slice_a: D4 detail outcome");
  (* D6: no terminal finish aligned with the live loop
     (G4, muse 86445): events without a Finish fail
     incomplete-stream (was type stream), one call, no
     assistant recorded for the partial turn, idle failed.
     A tool call in the partial turn never executes. Empty
     events fail the same way. *)
  let no_finish_text =
    [
      Turn.Text_start { id = "t1"; native = None };
      Turn.Text_delta { id = "t1"; text = "partial"; native = None };
    ]
  in
  let store, runner, requests = make_runner (fun _ -> Ok no_finish_text) in
  let session = new_session store in
  (match prompt runner session "d6" with
   | Session_runner.Failed error ->
       check "D6 type" (error.Message.type_ = "incomplete-stream");
       check "D6 message"
         (error.Message.message
          = "The stream ended without a finish event.")
   | _ -> failwith "test_serve_slice_a: D6 outcome");
  check "D6 one call" (List.length !requests = 1);
  check "D6 no assistant" (assistants session = []);
  check "D6 idle failed"
    (match idle_outcome session with
     | "failed", Some error -> error.Message.type_ = "incomplete-stream"
     | _ -> false);
  let store, runner, requests =
    make_runner (fun _ ->
        Ok
          [
            Turn.Tool_call
              { id = "call1"; name = "read"; namespace = None;
                input =
                  Message.Object
                    [ ("path", Message.String "hello.txt") ];
                providerExecuted = None; native = None };
          ])
  in
  let session = new_session store in
  (match prompt runner session "d6tool" with
   | Session_runner.Failed error ->
       check "D6 tool type" (error.Message.type_ = "incomplete-stream")
   | _ -> failwith "test_serve_slice_a: D6 tool outcome");
  check "D6 tool one call" (List.length !requests = 1);
  check "D6 tool no assistant" (assistants session = []);
  let store, runner, requests = make_runner (fun _ -> Ok []) in
  let session = new_session store in
  (match prompt runner session "d6empty" with
   | Session_runner.Failed error ->
       check "D6 empty type" (error.Message.type_ = "incomplete-stream")
   | _ -> failwith "test_serve_slice_a: D6 empty outcome");
  check "D6 empty one call" (List.length !requests = 1);
  (* D7: duplicate call ids in one step collapse in the shared
     Turn fold before settlement: upsert_tool (turn.ml:511-528)
     replaces a non-terminal same-id entry in place, so only the
     second call survives to turn.content and settles (here it
     errors on the missing file). The live loop folds through the
     same Turn.fold, so this is not drain drift (xiaomao 85838
     ruling A; evidence serve_p3_g1_d7_1635). *)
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
      | [ (_i1, _n1, s1) ] ->
          check "D7 survivor is second call"
            (Message.tool_state_status s1 = "error");
          check "D7 first call dropped"
            (not (contains (tool_text s1) "hello world"))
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

  (* ===== multi-turn / tool-loop differential (muse 86536) =====
     Case2/D12 pin one tool roundtrip. These pin the loop past
     that: (M1) a two-round tool chain -- step 3's request must
     carry both settled assistants in order, each backfilled
     completed, finishes tool-calls/tool-calls/stop; (M2) a
     second prompt on the same session -- step resets to 1 and
     the request history is the full prior turn (user, both
     assistants, idle) ahead of the new user message, matching
     the live loop's fresh load_history per step (cli.ml
     load_history_count: window filters compaction only, so the
     idle marker rides along at this layer); (M3) two tool
     calls in one step settle in call order and continue once,
     not once per call. *)
  let tool_turn_id id =
    [
      Turn.Tool_call
        {
          id;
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
  in
  (* M1: step1 tool -> step2 tool -> step3 text *)
  let store, runner, requests =
    make_runner (fun request ->
        match request.Session_runner.step with
        | 1 -> Ok (tool_turn_id "call_m1a")
        | 2 -> Ok (tool_turn_id "call_m1b")
        | _ -> Ok (text_turn "m1 done"))
  in
  let session = new_session store in
  check "M1 outcome" (prompt runner session "m1" = Session_runner.Succeeded);
  let requests = List.rev !requests in
  check "M1 provider calls" (List.length requests = 3);
  check "M1 steps"
    (List.map (fun r -> r.Session_runner.step) requests = [ 1; 2; 3 ]);
  check "M1 request history growth"
    (List.map
       (fun r -> List.map Message.type_name r.Session_runner.history)
       requests
    = [
        [ "user" ];
        [ "user"; "assistant" ];
        [ "user"; "assistant"; "assistant" ];
      ]);
  (match (List.nth requests 2).Session_runner.history with
  | [ _user; first; second ] ->
      let backfilled =
        List.concat_map
          (fun assistant ->
            List.map
              (fun (id, _name, state) ->
                (id, Message.tool_state_status state))
              (tool_parts assistant))
          [ first; second ]
      in
      check "M1 backfill order and completion"
        (backfilled
        = [ ("call_m1a", "completed"); ("call_m1b", "completed") ])
  | _ -> failwith "test_serve_slice_a: M1 third request shape");
  check "M1 history order"
    (types session
    = [ "user"; "assistant"; "assistant"; "assistant"; "idle" ]);
  check "M1 finishes"
    (List.map finish_of (assistants session)
    = [ Some "tool-calls"; Some "tool-calls"; Some "stop" ]);
  check "M1 idle succeeded" (idle_outcome session = ("succeeded", None));
  (* M2: second prompt, same session *)
  let m2_calls = ref 0 in
  let store, runner, requests =
    make_runner (fun _ ->
        incr m2_calls;
        match !m2_calls with
        | 1 -> Ok (tool_turn_id "call_m2")
        | 2 -> Ok (text_turn "m2 first done")
        | _ -> Ok (text_turn "m2 second done"))
  in
  let session = new_session store in
  check "M2 first outcome"
    (prompt runner session "m2 first" = Session_runner.Succeeded);
  check "M2 second outcome"
    (prompt runner session "m2 second" = Session_runner.Succeeded);
  let requests = List.rev !requests in
  check "M2 provider calls" (List.length requests = 3);
  check "M2 step resets"
    (List.map (fun r -> r.Session_runner.step) requests = [ 1; 2; 1 ]);
  check "M2 second-turn request history"
    (List.map Message.type_name
       (List.nth requests 2).Session_runner.history
    = [ "user"; "assistant"; "assistant"; "idle"; "user" ]);
  check "M2 history order"
    (types session
    = [
        "user";
        "assistant";
        "assistant";
        "idle";
        "user";
        "assistant";
        "idle";
      ]);
  check "M2 assistant texts"
    (List.map assistant_text (assistants session)
    = [ ""; "m2 first done"; "m2 second done" ]);
  check "M2 idle succeeded" (idle_outcome session = ("succeeded", None));
  check "M2 nothing pending"
    (Session_runner.pending runner (Session.id session) = []);
  (* M3: two calls in one step, one continuation *)
  let parallel_turn =
    [
      Turn.Tool_call
        {
          id = "call_pa";
          name = "read";
          namespace = None;
          input = Message.Object [ ("path", Message.String "hello.txt") ];
          providerExecuted = None;
          native = None;
        };
      Turn.Tool_call
        {
          id = "call_pb";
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
  in
  let store, runner, requests =
    make_runner (fun request ->
        if request.Session_runner.step = 1 then Ok parallel_turn
        else Ok (text_turn "m3 done"))
  in
  let session = new_session store in
  check "M3 outcome" (prompt runner session "m3" = Session_runner.Succeeded);
  check "M3 one continuation" (List.length !requests = 2);
  check "M3 history order"
    (types session = [ "user"; "assistant"; "assistant"; "idle" ]);
  (match assistants session with
  | first :: _ ->
      check "M3 parallel settle order"
        (List.map
           (fun (id, _name, state) ->
             (id, Message.tool_state_status state))
           (tool_parts first)
        = [ ("call_pa", "completed"); ("call_pb", "completed") ])
  | [] -> failwith "test_serve_slice_a: M3 assistants");
  check "M3 idle succeeded" (idle_outcome session = ("succeeded", None));

  (* ===== slice B probes (muse 83564 / xiaomao 83567) =====
     Ruling: no upstream opt-out spelling, so no opt-out; N waits
     on the upstream source. Writable now: P2/P3/P5/P7/P8 pin
     current behavior, P1 shape is parameterized on the expected
     count and NOT called until N is ruled (calling it today
     would fail by construction: None is still uncapped, and the
     provider guard below is what keeps that failure bounded).
     P4 (opt-out) is closed by the ruling: no spelling to pin.
     P6 (steer reset) still needs a live-loop seam. *)

  (* P1 shape: default cap terminates an always-tool provider at
     exactly expected_n calls, last-step flag only on the final
     call, refusal on that call, no continuation. The provider
     self-errors past expected_n + 5 so a broken/absent cap ends
     the probe in failure instead of hanging. *)
  let _p1_default_cap_shape ~expected_n () =
    let store, runner, requests =
      make_runner (fun request ->
          if request.Session_runner.step > expected_n + 5 then
            Error
              (Session_runner.provider_error
                 {
                   Message.type_ = "p1-guard";
                   message = "P1 provider guard: cap did not terminate";
                   status = None;
                   retryAfterMs = None;
                 })
          else Ok tool_turn)
    in
    let session = new_session store in
    check "P1 outcome" (prompt runner session "p1" = Session_runner.Succeeded);
    let requests = List.rev !requests in
    check "P1 provider calls" (List.length requests = expected_n);
    check "P1 last-step flags"
      (List.map (fun r -> r.Session_runner.last_step) requests
      = List.init expected_n (fun i -> i = expected_n - 1));
    (match List.rev (assistants session) with
    | last :: _ -> (
        match tool_parts last with
        | [ (_id, _name, Message.Error { error; _ }) ] ->
            check "P1 refusal message"
              (error.Message.message = "Tools are disabled on the last step.")
        | _ -> failwith "test_serve_slice_a: P1 final tool part")
    | [] -> failwith "test_serve_slice_a: P1 assistants");
    check "P1 idle succeeded" (idle_outcome session = ("succeeded", None))
  in
  (* Config decode helper for P2/P5/P8. *)
  let config_of text =
    match Json.parse text with
    | Error error -> failwith (Json.error_to_string error)
    | Ok value -> (
        let normalized, _diagnostics = Config_load.normalize_legacy value in
        match Config.decode normalized with
        | Ok (config, _) -> config
        | Error _ -> failwith "test_serve_slice_a: config decode")
  in
  let steps_of config =
    match Option.bind config.Config.agents (List.assoc_opt "build") with
    | Some agent -> agent.Config.steps
    | None -> failwith "test_serve_slice_a: build agent missing"
  in
  (* P2: explicit cap wins -- steps decodes as-is, legacy maxSteps
     alias normalizes to steps, steps beats maxSteps when both
     are present. Runtime half is case3b (steps=2, two calls). *)
  check "P2 steps decode"
    (steps_of (config_of {|{"agents":{"build":{"steps":2}}}|}) = Some 2);
  check "P2 maxSteps alias"
    (steps_of (config_of {|{"agent":{"build":{"maxSteps":2}}}|}) = Some 2);
  check "P2 steps beats maxSteps"
    (steps_of (config_of {|{"agent":{"build":{"steps":2,"maxSteps":9}}}|})
    = Some 2);
  (* P3 boundary: steps=1 makes the first step the last (case3);
     a text/stop turn under no cap is one call, not last-step,
     with no max-steps prompt side effect in the request. *)
  let store, runner, requests =
    make_runner (fun _ -> Ok (text_turn "p3 done"))
  in
  let session = new_session store in
  check "P3 outcome" (prompt runner session "p3" = Session_runner.Succeeded);
  check "P3 one call" (List.length !requests = 1);
  let request = List.hd !requests in
  check "P3 not last step" (not request.Session_runner.last_step);
  check "P3 no prompt side effect"
    (List.map Message.type_name request.Session_runner.history = [ "user" ]);
  check "P3 idle succeeded" (idle_outcome session = ("succeeded", None));
  (* P5 wire: placement C keeps the wire clean -- unset steps is
     omitted from agent JSON, set steps is emitted. *)
  let wire_of config = Json.to_string (Config.info_to_json config) in
  check "P5 unset omits steps"
    (not
       (contains
          (wire_of (config_of {|{"agents":{"build":{"mode":"primary"}}}|}))
          {|"steps"|}));
  check "P5 set emits steps"
    (contains
       (wire_of (config_of {|{"agents":{"build":{"steps":2}}}|}))
       {|"steps":2|});
  (* P7: ends-turn tool still runs on the last step (steps=1
     shortcut form): structured_output settles Completed under
     last_step, ends_turn true, no continuation; an ordinary
     tool on the same last step is refused. Settle-level probe:
     the drain harness has no structured-output session seam. *)
  let settle_last name input =
    let context =
      Tool_loop.make_context ~cwd:(make_dir ()) ~session_id:"ses_p7"
        ~last_step:true ~ends_turn_tool:"structured_output"
        ~structured_output:(fun _ -> Ok "recorded") ()
    in
    let turn =
      match
        Turn.complete
          (Turn.fold
             [
               Turn.Tool_call
                 {
                   id = "call_p7";
                   name;
                   namespace = None;
                   input;
                   providerExecuted = None;
                   native = None;
                 };
               Turn.Finish
                 {
                   finish =
                     { reason = Turn.Tool_calls; detail = None; raw = None };
                   usage = None;
                   native = None;
                 };
             ])
      with
      | Ok turn -> turn
      | Error message -> failwith message
    in
    Tool_loop.settle_turn context turn
  in
  let p7 = settle_last "structured_output" (Message.Object []) in
  check "P7 ends turn" p7.Tool_loop.ends_turn;
  check "P7 no continuation" (not p7.Tool_loop.needs_continuation);
  (match p7.Tool_loop.settled with
  | [ settled ] ->
      check "P7 completed on last step"
        (match settled.Tool_loop.outcome with
        | Tool_loop.Completed _ -> true
        | _ -> false)
  | _ -> failwith "test_serve_slice_a: P7 settled count");
  let p7_refused =
    settle_last "read"
      (Message.Object [ ("path", Message.String "hello.txt") ])
  in
  check "P7 ordinary tool not ends-turn" (not p7_refused.Tool_loop.ends_turn);
  (match p7_refused.Tool_loop.settled with
  | [ settled ] ->
      check "P7 ordinary tool refused on last step"
        (match settled.Tool_loop.outcome with
        | Tool_loop.Failed error ->
            error.message = "Tools are disabled on the last step."
        | _ -> false)
  | _ -> failwith "test_serve_slice_a: P7 refused settled count");
  (* P8 merge: older steps survives a newer unset; newer set
     steps wins. *)
  let merged_steps older newer =
    steps_of (Config.merge [ config_of older; config_of newer ])
  in
  check "P8 older survives newer unset"
    (merged_steps {|{"agents":{"build":{"steps":5}}}|}
       {|{"agents":{"build":{"mode":"primary"}}}|}
    = Some 5);
  check "P8 newer wins"
    (merged_steps {|{"agents":{"build":{"steps":5}}}|}
       {|{"agents":{"build":{"steps":9}}}|}
    = Some 9);


  (* ===== catalog leg (muse 86553): full serve catalog
     differential -- model.list / model.default / provider.list /
     provider.get over the real handler stack. Pins: default
     model.list is chat+untyped only; types filter is
     ArrayEnsure (each value one type, commas not split),
     grouped in request order and deduped; provider.list is
     available-only while provider.get searches the full
     catalog; catalog lists reload live via refresh and a
     failing refresh keeps the previous lists. ===== *)
  let jparse text =
    match Json.parse text with
    | Ok value -> value
    | Error error -> failwith (Json.error_to_string error)
  in
  let model_json id provider type_ =
    jparse
      (Printf.sprintf {|{"id":"%s","providerID":"%s"%s}|} id provider
         (match type_ with
          | None -> ""
          | Some t -> Printf.sprintf {|,"type":"%s"|} t))
  in
  let provider_json id =
    jparse (Printf.sprintf {|{"id":"%s","name":"%s"}|} id id)
  in
  let cat_models =
    [
      model_json "m1" "p1" (Some "chat");
      model_json "m2" "p1" None;
      model_json "m3" "p1" (Some "embedding");
      model_json "m4" "p2" (Some "chat");
      model_json "m5" "p2" (Some "image");
    ]
  in
  let cat_ctx =
    Server_handlers.make_context ~directory:"/cat" ~project_id:"proj_cat"
      ~version:"2.5.1" ~models:cat_models
      ~default_model:(jparse {|{"providerID":"p1","id":"m1"}|})
      ~providers:[ provider_json "p1" ]
      ~all_providers:[ provider_json "p1"; provider_json "p2" ]
      (Session_store.create_store ())
  in
  let cat_call path =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "GET %s HTTP/1.1\r\nhost: localhost\r\ncontent-length: 0\r\n\r\n"
             path)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler cat_ctx) request
  in
  let data_ids response =
    match jparse response.Http_server.body with
    | Json.Object fields -> (
        check "catalog location envelope"
          (List.assoc_opt "location" fields
           = Some
               (Json.Object [ ("directory", Json.String "/cat") ]));
        match List.assoc_opt "data" fields with
        | Some (Json.Array items) ->
            List.map
              (fun item ->
                match Json.find "id" item with
                | Some (Json.String id) -> id
                | _ -> failwith "test_serve_slice_a: catalog id missing")
              items
        | _ -> failwith "test_serve_slice_a: catalog data not array")
    | _ -> failwith "test_serve_slice_a: catalog body not object"
  in
  let models_default = cat_call "/api/model" in
  check "catalog model.list status" (models_default.Http_server.status = 200);
  check "catalog model.list chat+untyped"
    (data_ids models_default = [ "m1"; "m2"; "m4" ]);
  check "catalog model.list types=embedding"
    (data_ids (cat_call "/api/model?types=embedding") = [ "m3" ]);
  check "catalog model.list types grouped request order"
    (data_ids (cat_call "/api/model?types=image&types=chat")
     = [ "m5"; "m1"; "m4" ]);
  check "catalog model.list types deduped"
    (data_ids (cat_call "/api/model?types=chat&types=chat")
     = [ "m1"; "m4" ]);
  check "catalog model.list types comma not split"
    (data_ids (cat_call "/api/model?types=chat,embedding") = []);
  check "catalog model.list types unknown empty"
    (data_ids (cat_call "/api/model?types=nope") = []);
  let default_model = cat_call "/api/model/default" in
  check "catalog model.default status"
    (default_model.Http_server.status = 200);
  check "catalog model.default body"
    (contains default_model.Http_server.body {|"providerID":"p1"|}
     && contains default_model.Http_server.body {|"id":"m1"|});
  check "catalog provider.list available only"
    (data_ids (cat_call "/api/provider") = [ "p1" ]);
  let provider_p2 = cat_call "/api/provider/p2" in
  check "catalog provider.get full catalog"
    (provider_p2.Http_server.status = 200
     && contains provider_p2.Http_server.body {|"id":"p2"|});
  let provider_missing = cat_call "/api/provider/nope" in
  check "catalog provider.get missing 404"
    (provider_missing.Http_server.status = 404
     && contains provider_missing.Http_server.body "ProviderNotFoundError"
     && contains provider_missing.Http_server.body
          "Provider not found: nope");
  (* live reload: refresh swaps every list; a raising refresh
     keeps the previous lists instead of failing the request *)
  cat_ctx.Server_handlers.refresh_catalog_lists <-
    Some
      (fun () ->
        ( [ model_json "m9" "p9" (Some "chat") ],
          [ provider_json "p9" ],
          [ provider_json "p9" ],
          None ));
  check "catalog refresh model.list"
    (data_ids (cat_call "/api/model") = [ "m9" ]);
  check "catalog refresh provider.list"
    (data_ids (cat_call "/api/provider") = [ "p9" ]);
  check "catalog refresh model.default null"
    (contains (cat_call "/api/model/default").Http_server.body
       {|"data":null|});
  check "catalog refresh provider.get old gone"
    ((cat_call "/api/provider/p2").Http_server.status = 404);
  cat_ctx.Server_handlers.refresh_catalog_lists <-
    Some (fun () -> failwith "refresh boom");
  check "catalog refresh failure keeps lists"
    (data_ids (cat_call "/api/model") = [ "m9" ]);


  (* ===== persistence/usage leg (muse 86578): durable writes
     fire exactly on real mutations (create / changed update /
     agent+model switch), no-op mutations persist nothing,
     remove goes through the wired remover, and recorded step
     usage accumulates into the session Info cost/tokens the
     serve GET returns. ===== *)
  let persisted = ref [] in
  let removed = ref [] in
  let pu_store = Session_store.create_store () in
  let pu_ctx =
    Server_handlers.make_context ~directory:"/pu" ~project_id:"proj_pu"
      ~version:"2.5.1"
      ~persist_session:(fun session ->
        persisted := Session.id session :: !persisted)
      ~remove_session:(fun session_id ->
        removed := session_id :: !removed;
        if session_id = "ses_pu_gone" then Error "gone" else Ok ())
      pu_store
  in
  let pu_call method_ path ?(body = "") () =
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
    Http_server.handle ~handler:(Server_handlers.handler pu_ctx) request
  in
  let pu_created =
    pu_call "POST" "/api/session"
      ~body:{|{"id":"ses_pu","agent":"build","model":{"providerID":"p1","id":"m1"}}|}
      ()
  in
  check "pu create status" (pu_created.Http_server.status = 200);
  check "pu create persists once" (!persisted = [ "ses_pu" ]);
  let pu_noop = pu_call "PATCH" "/api/session/ses_pu" ~body:{|{}|} () in
  check "pu noop update status" (pu_noop.Http_server.status = 204);
  check "pu noop update persists nothing" (!persisted = [ "ses_pu" ]);
  let pu_title =
    pu_call "PATCH" "/api/session/ses_pu" ~body:{|{"title":"renamed"}|} ()
  in
  check "pu title update status" (pu_title.Http_server.status = 204);
  check "pu title update persists"
    (!persisted = [ "ses_pu"; "ses_pu" ]);
  let pu_same_agent =
    pu_call "POST" "/api/session/ses_pu/agent" ~body:{|{"agent":"build"}|} ()
  in
  check "pu same agent no persist"
    (pu_same_agent.Http_server.status = 204
     && !persisted = [ "ses_pu"; "ses_pu" ]);
  let pu_agent =
    pu_call "POST" "/api/session/ses_pu/agent" ~body:{|{"agent":"plan"}|} ()
  in
  check "pu agent switch persists"
    (pu_agent.Http_server.status = 204
     && List.length !persisted = 3);
  let pu_same_model =
    pu_call "POST" "/api/session/ses_pu/model"
      ~body:{|{"model":{"providerID":"p1","id":"m1"}}|} ()
  in
  check "pu same model no persist"
    (pu_same_model.Http_server.status = 204
     && List.length !persisted = 3);
  let pu_model =
    pu_call "POST" "/api/session/ses_pu/model"
      ~body:{|{"model":{"providerID":"p2","id":"m4"}}|} ()
  in
  check "pu model switch persists"
    (pu_model.Http_server.status = 204 && List.length !persisted = 4);
  (* usage: two recorded steps accumulate; provider cost wins,
     visible output excludes reasoning *)
  let pu_session =
    match Session_store.get pu_store "ses_pu" with
    | Some session -> session
    | None -> failwith "test_serve_slice_a: pu session missing"
  in
  let step_usage =
    {
      Session_usage.empty_usage with
      non_cached_input_tokens = Some 100.;
      cache_read_input_tokens = Some 20.;
      cache_write_input_tokens = Some 5.;
      output_tokens = Some 50.;
      reasoning_tokens = Some 10.;
      cost_source = Some "provider";
      cost_usd = Some 0.25;
    }
  in
  Session.record_usage pu_session (Session_usage.record step_usage []);
  Session.record_usage pu_session (Session_usage.record step_usage []);
  check "pu usage cost accumulates" (pu_session.Session.cost = 0.5);
  check "pu usage tokens accumulate"
    (pu_session.Session.tokens
     = {
         Session.input = 200;
         output = 80;
         reasoning = 20;
         cache_read = 40;
         cache_write = 10;
       });
  let pu_info = pu_call "GET" "/api/session/ses_pu" () in
  check "pu info status" (pu_info.Http_server.status = 200);
  check "pu info carries cost" (contains pu_info.Http_server.body {|"cost":0.5|});
  check "pu info carries tokens"
    (contains pu_info.Http_server.body {|"input":200|}
     && contains pu_info.Http_server.body {|"output":80|});
  (* remove: wired remover decides; its Error is a 404 *)
  let pu_remove = pu_call "DELETE" "/api/session/ses_pu" () in
  check "pu remove via wiring"
    (pu_remove.Http_server.status = 204 && !removed = [ "ses_pu" ]);
  let pu_remove_gone = pu_call "DELETE" "/api/session/ses_pu_gone" () in
  check "pu remove error 404"
    (pu_remove_gone.Http_server.status = 404
     && !removed = [ "ses_pu_gone"; "ses_pu" ]);

  (* ===== empty-response guard differential (muse 86610 root
     cause, muse 86624 fix) =====
     A real model can finish with no visible content. The guard
     mirrors the length guard on both faces (drain runner here,
     live serve loop in cli.ml): record the empty assistant,
     inject the synthetic continuation, rerun the same step; the
     third empty in a row fails empty-response without recording
     the current assistant -- never a blank success:
     (E1) finish-only stop x3 fails, 2 empty assistants kept;
     (E2) empty text slot x3 fails the same way;
     (E3) whitespace-only x3 fails, recorded verbatim;
     (E4) reasoning-only x3 fails, reasoning kept;
     (E5) empty length finish: synthetic continue + rerun;
     (E6) empty content-filter fails provider.content-filter;
     (E7) empty then text recovers in one rerun;
     (E8) reasoning + text is not guarded (no false rejection). *)
  let content_of = function
    | Message.Assistant { content; _ } -> content
    | _ -> []
  in
  let finish_only reason =
    [
      Turn.Finish
        { finish = { reason; detail = None; raw = None };
          usage = None; native = None };
    ]
  in
  let expect_empty_failure name outcome =
    match outcome with
    | Session_runner.Failed error ->
        check (name ^ " type") (error.Message.type_ = "empty-response")
    | _ -> failwith ("test_serve_slice_a: " ^ name ^ " outcome")
  in
  let store, runner, requests =
    make_runner (fun _ -> Ok (finish_only Turn.Stop))
  in
  let session = new_session store in
  expect_empty_failure "E1" (prompt runner session "e1");
  check "E1 three calls" (List.length !requests = 3);
  (match assistants session with
   | [ first; second ] ->
       check "E1 content empty"
         (content_of first = [] && content_of second = []);
       check "E1 finish stop" (finish_of first = Some "stop")
   | _ -> failwith "test_serve_slice_a: E1 assistants");
  check "E1 idle failed" (fst (idle_outcome session) = "failed");
  let store, runner, requests =
    make_runner (fun _ -> Ok (text_turn ""))
  in
  let session = new_session store in
  expect_empty_failure "E2" (prompt runner session "e2");
  check "E2 three calls" (List.length !requests = 3);
  (match assistants session with
   | first :: _ ->
       check "E2 one empty text part"
         (match content_of first with
          | [ Message.Text { text = ""; _ } ] -> true
          | _ -> false)
   | [] -> failwith "test_serve_slice_a: E2 assistants");
  let store, runner, requests =
    make_runner (fun _ -> Ok (text_turn "  \n "))
  in
  let session = new_session store in
  expect_empty_failure "E3" (prompt runner session "e3");
  check "E3 three calls" (List.length !requests = 3);
  (match assistants session with
   | first :: _ ->
       check "E3 whitespace verbatim" (assistant_text first = "  \n ")
   | [] -> failwith "test_serve_slice_a: E3 assistants");
  let reasoning_only =
    [
      Turn.Reasoning_start { id = "r1"; native = None };
      Turn.Reasoning_delta { id = "r1"; text = "thinking"; native = None };
      Turn.Finish
        { finish = { reason = Turn.Stop; detail = None; raw = None };
          usage = None; native = None };
    ]
  in
  let store, runner, requests = make_runner (fun _ -> Ok reasoning_only) in
  let session = new_session store in
  expect_empty_failure "E4" (prompt runner session "e4");
  check "E4 three calls" (List.length !requests = 3);
  (match assistants session with
   | first :: _ ->
       check "E4 visible text empty" (assistant_text first = "");
       check "E4 reasoning kept"
         (match content_of first with
          | [ Message.Reasoning { text = "thinking"; _ } ] -> true
          | _ -> false)
   | [] -> failwith "test_serve_slice_a: E4 assistants");
  let calls = ref 0 in
  let store, runner, requests =
    make_runner (fun _ ->
        incr calls;
        if !calls = 1 then Ok (finish_only Turn.Length)
        else Ok (text_turn "recovered"))
  in
  let session = new_session store in
  check "E5 outcome" (prompt runner session "e5" = Session_runner.Succeeded);
  check "E5 reran once" (List.length !requests = 2);
  check "E5 recovered text"
    (match List.rev (assistants session) with
     | last :: _ -> assistant_text last = "recovered"
     | [] -> false);
  let store, runner, requests =
    make_runner (fun _ -> Ok (finish_only Turn.Content_filter))
  in
  let session = new_session store in
  (match prompt runner session "e6" with
   | Session_runner.Failed error ->
       check "E6 type" (error.Message.type_ = "provider.content-filter")
   | _ -> failwith "test_serve_slice_a: E6 outcome");
  check "E6 one call" (List.length !requests = 1);
  check "E6 idle failed" (fst (idle_outcome session) = "failed");
  let calls = ref 0 in
  let store, runner, requests =
    make_runner (fun _ ->
        incr calls;
        if !calls = 1 then Ok (finish_only Turn.Stop)
        else Ok (text_turn "recovered"))
  in
  let session = new_session store in
  check "E7 outcome" (prompt runner session "e7" = Session_runner.Succeeded);
  check "E7 reran once" (List.length !requests = 2);
  (match assistants session with
   | [ empty; last ] ->
       check "E7 empty kept" (content_of empty = []);
       check "E7 recovered text" (assistant_text last = "recovered")
   | _ -> failwith "test_serve_slice_a: E7 assistants");
  check "E7 idle succeeded" (fst (idle_outcome session) = "succeeded");
  let reasoning_text =
    [
      Turn.Reasoning_start { id = "r1"; native = None };
      Turn.Reasoning_delta { id = "r1"; text = "thinking"; native = None };
      Turn.Text_start { id = "t1"; native = None };
      Turn.Text_delta { id = "t1"; text = "answer"; native = None };
      Turn.Text_end { id = "t1"; text = Some "answer"; native = None };
      Turn.Finish
        { finish = { reason = Turn.Stop; detail = None; raw = None };
          usage = None; native = None };
    ]
  in
  let store, runner, requests =
    make_runner (fun _ -> Ok reasoning_text)
  in
  let session = new_session store in
  check "E8 outcome" (prompt runner session "e8" = Session_runner.Succeeded);
  check "E8 one call" (List.length !requests = 1);
  check "E8 text kept"
    (match assistants session with
     | [ assistant ] -> assistant_text assistant = "answer"
     | _ -> false);

  (* ===== D10a retry-exclusion differential (xiaomao 86652) =====
     Live path: Provider_transport.retryable_of classifies
     context-overflow non-retryable (absent from the retryable
     problem list, absent an x-should-retry hint), so the live
     loop never in-step retries it -- overflow recovery
     (compaction, cli.ml recoverOverflow) is the only rerun.
     The drain face has no such exclusion of its own:
     Session_runner.call_provider trusts the provider_error
     retryable flag, so a scripted retryable context-overflow
     (a flag the live transport would not produce) IS retried
     in-step. Pin both sides of that seam, no product change:
     (D10a) retryable context-overflow then text: 2 calls
     (attempts 1,2), Succeeded, one assistant with the text,
     idle succeeded -- the failed attempt records nothing.
     (D10a-ctl) non-retryable context-overflow (the live
     classification): 1 call, Failed context-overflow, no
     assistant recorded, idle failed with the same type. *)
  let overflow_error ~retryable =
    Session_runner.provider_error ~retryable
      {
        Message.type_ = "context-overflow";
        message = "context window exceeded";
        status = None;
        retryAfterMs = None;
      }
  in
  let calls = ref 0 in
  let store, runner, requests =
    make_runner (fun _ ->
        incr calls;
        if !calls = 1 then Error (overflow_error ~retryable:true)
        else Ok (text_turn "after overflow"))
  in
  let session = new_session store in
  check "D10a outcome"
    (prompt runner session "d10a" = Session_runner.Succeeded);
  check "D10a two calls" (List.length !requests = 2);
  check "D10a attempts"
    (List.map
       (fun r -> r.Session_runner.attempt)
       (List.rev !requests)
    = [ 1; 2 ]);
  check "D10a history order"
    (types session = [ "user"; "assistant"; "idle" ]);
  check "D10a assistant text"
    (match assistants session with
     | [ assistant ] -> assistant_text assistant = "after overflow"
     | _ -> false);
  check "D10a idle succeeded" (idle_outcome session = ("succeeded", None));
  let store, runner, requests =
    make_runner (fun _ -> Error (overflow_error ~retryable:false))
  in
  let session = new_session store in
  (match prompt runner session "d10a-ctl" with
   | Session_runner.Failed error ->
       check "D10a-ctl type" (error.Message.type_ = "context-overflow")
   | _ -> failwith "test_serve_slice_a: D10a-ctl outcome");
  check "D10a-ctl one call" (List.length !requests = 1);
  check "D10a-ctl no assistant" (assistants session = []);
  check "D10a-ctl history order" (types session = [ "user"; "idle" ]);
  check "D10a-ctl idle failed"
    (match idle_outcome session with
     | "failed", Some error -> error.Message.type_ = "context-overflow"
     | _ -> false);

  (* ===== D10b interrupt-in-wait differential (muse 86722) =====
     Face boundary: the drain retry wait is one injected
     sleep_ms call for the full scheduled delay
     (Session_runner.call_provider); the interrupt flag is
     only re-checked at the top of the next attempt, so an
     interrupt raised during the wait does not cut the wait
     short -- the full delay is recorded, then the loop
     settles Interrupted without a second provider call.
     (The live wait would cut at <=50ms; that timing face is
     blocked-on-seam here, asserted only via the recorded
     sleep, never wall clock.) Pin both sides, no product
     change: (D10b) sleep_ms raises the interrupt ->
     Interrupted, 1 call, one full-length recorded sleep
     (first-retry base 2000ms jittered x[0.8,1.2]), interrupt
     accepted exactly once, no assistant, idle interrupted
     with no error, post-drain interrupt is a no-op.
     (D10b-ctl) same script, sleep_ms only records -> the
     retry proceeds: 2 calls, Succeeded, idle succeeded. *)
  let make_wait_runner ~interrupt_in_wait provider =
    let store = Session_store.create_store () in
    let agents = Agent.registry_of [ Agent.default_info "build" ] in
    let requests = ref [] in
    let sleeps = ref [] in
    let interrupt_results = ref [] in
    let runner_ref = ref None in
    let session_id_ref = ref "" in
    let runner =
      Session_runner.create ~store ~agents ~cwd:(make_dir ())
        ~provider:(fun request ->
          requests := request :: !requests;
          provider request)
        ~sleep_ms:(fun ms ->
          sleeps := ms :: !sleeps;
          if interrupt_in_wait then
            match !runner_ref with
            | Some runner ->
                interrupt_results :=
                  Session_runner.interrupt runner !session_id_ref
                  :: !interrupt_results
            | None -> ())
        ()
    in
    runner_ref := Some runner;
    (store, runner, requests, sleeps, interrupt_results, session_id_ref)
  in
  let calls = ref 0 in
  let store, runner, requests, sleeps, interrupt_results, session_id_ref =
    make_wait_runner ~interrupt_in_wait:true (fun _ ->
        incr calls;
        if !calls = 1 then Error (overflow_error ~retryable:true)
        else Ok (text_turn "after wait"))
  in
  let session = new_session store in
  session_id_ref := Session.id session;
  check "D10b outcome"
    (prompt runner session "d10b" = Session_runner.Interrupted);
  check "D10b one call" (List.length !requests = 1);
  check "D10b full delay recorded"
    (match !sleeps with [ ms ] -> ms >= 1600 && ms <= 2400 | _ -> false);
  check "D10b interrupt accepted once" (!interrupt_results = [ true ]);
  check "D10b no assistant" (assistants session = []);
  check "D10b history order" (types session = [ "user"; "idle" ]);
  check "D10b idle interrupted"
    (idle_outcome session = ("interrupted", None));
  check "D10b post-drain interrupt no-op"
    (not (Session_runner.interrupt runner (Session.id session)));
  let calls = ref 0 in
  let store, runner, requests, sleeps, _, session_id_ref =
    make_wait_runner ~interrupt_in_wait:false (fun _ ->
        incr calls;
        if !calls = 1 then Error (overflow_error ~retryable:true)
        else Ok (text_turn "after wait"))
  in
  let session = new_session store in
  session_id_ref := Session.id session;
  check "D10b-ctl outcome"
    (prompt runner session "d10b-ctl" = Session_runner.Succeeded);
  check "D10b-ctl two calls" (List.length !requests = 2);
  check "D10b-ctl full delay recorded"
    (match !sleeps with [ ms ] -> ms >= 1600 && ms <= 2400 | _ -> false);
  check "D10b-ctl assistant text"
    (match assistants session with
     | [ assistant ] -> assistant_text assistant = "after wait"
     | _ -> false);
  check "D10b-ctl idle succeeded"
    (idle_outcome session = ("succeeded", None));

  (* ===== D8 mid-drain steer differential (xiaomao 86759) =====
     Face boundary: drain promotes inbox prompts once, before
     step 1 (Session_runner.drain); step_loop never re-checks
     the inbox, so a steer admitted from inside the step-1
     provider callback is invisible to the tool continuation
     at step 2 -- no step reset, steer text absent from the
     step-2 request history -- and is promoted only by the
     next drain, ahead of that drain's own prompt (admission
     order). The live loop would surface the steer at the
     step boundary and reset the step; that face is
     blocked-on-seam here. Pin both sides, no product change:
     (D8) steer admitted mid-step-1, tool turn then text:
     2 calls steps [1;2], step-2 history user texts = [d8]
     only, steer still pending after the drain, next prompt
     promotes [d8 steer; d8 next] at step 1.
     (D8-ctl) same script without the steer: 2 calls steps
     [1;2], Succeeded, idle succeeded, nothing pending. *)
  let user_texts history =
    List.filter_map
      (function Message.User m -> Some m.text | _ -> None)
      history
  in
  let make_steer_runner ~steer_in_step1 provider =
    let store = Session_store.create_store () in
    let agents = Agent.registry_of [ Agent.default_info "build" ] in
    let requests = ref [] in
    let admit_results = ref [] in
    let runner_ref = ref None in
    let session_id_ref = ref "" in
    let steered = ref false in
    let runner =
      Session_runner.create ~store ~agents ~cwd:(make_dir ())
        ~provider:(fun request ->
          requests := request :: !requests;
          if steer_in_step1 && (not !steered)
             && request.Session_runner.step = 1 then begin
            steered := true;
            (match !runner_ref with
             | Some runner ->
                 admit_results :=
                   (match
                      Session_runner.admit runner
                        ~session_id:!session_id_ref "d8 steer"
                    with
                    | Ok _ -> true
                    | Error _ -> false)
                   :: !admit_results
             | None -> ())
          end;
          provider request)
        ~sleep_ms:(fun _ -> ()) ()
    in
    runner_ref := Some runner;
    (store, runner, requests, admit_results, session_id_ref)
  in
  let calls = ref 0 in
  let store, runner, requests, admit_results, session_id_ref =
    make_steer_runner ~steer_in_step1:true (fun _ ->
        incr calls;
        if !calls = 1 then Ok tool_turn
        else Ok (text_turn "d8 done"))
  in
  let session = new_session store in
  session_id_ref := Session.id session;
  check "D8 outcome"
    (prompt runner session "d8" = Session_runner.Succeeded);
  check "D8 steer admitted once" (!admit_results = [ true ]);
  check "D8 two calls" (List.length !requests = 2);
  check "D8 steps not reset"
    (List.map
       (fun r -> r.Session_runner.step)
       (List.rev !requests)
    = [ 1; 2 ]);
  check "D8 steer absent step2 history"
    (match List.rev !requests with
     | [ _; step2 ] ->
         user_texts step2.Session_runner.history = [ "d8" ]
     | _ -> false);
  check "D8 steer still pending"
    (List.map
       (fun (item : Session_runner.inbox_item) -> item.text)
       (Session_runner.pending runner (Session.id session))
    = [ "d8 steer" ]);
  check "D8 idle succeeded" (idle_outcome session = ("succeeded", None));
  check "D8 next drain outcome"
    (prompt runner session "d8 next" = Session_runner.Succeeded);
  check "D8 next drain three calls" (List.length !requests = 3);
  check "D8 steer promoted next drain"
    (match !requests with
     | step1 :: _ ->
         step1.Session_runner.step = 1
         && user_texts step1.Session_runner.history
            = [ "d8"; "d8 steer"; "d8 next" ]
     | [] -> false);
  check "D8 nothing pending after next drain"
    (Session_runner.pending runner (Session.id session) = []);
  let calls = ref 0 in
  let store, runner, requests, admit_results, session_id_ref =
    make_steer_runner ~steer_in_step1:false (fun _ ->
        incr calls;
        if !calls = 1 then Ok tool_turn
        else Ok (text_turn "d8 done"))
  in
  let session = new_session store in
  session_id_ref := Session.id session;
  check "D8-ctl outcome"
    (prompt runner session "d8-ctl" = Session_runner.Succeeded);
  check "D8-ctl no steer admitted" (!admit_results = []);
  check "D8-ctl two calls" (List.length !requests = 2);
  check "D8-ctl steps"
    (List.map
       (fun r -> r.Session_runner.step)
       (List.rev !requests)
    = [ 1; 2 ]);
  check "D8-ctl step2 history"
    (match List.rev !requests with
     | [ _; step2 ] ->
         user_texts step2.Session_runner.history = [ "d8-ctl" ]
     | _ -> false);
  check "D8-ctl nothing pending"
    (Session_runner.pending runner (Session.id session) = []);
  check "D8-ctl idle succeeded"
    (idle_outcome session = ("succeeded", None));

  (* ===== D11 retry-exhaustion differential (muse 86764) =====
     Drain face retry budget (Session_runner.call_provider +
     retry_policy_decision), pin all three stop rules with a
     scripted always-failing provider, no product change:
     (D11) general retryable failure: 10 retries then the
     schedule is exhausted -- 11 calls attempts 1..11, 10
     recorded sleeps (bases 2000/4000/8000 then 10000 capped,
     jitter x[0.8,1.2]), Failed with the provider type, no
     assistant recorded, idle failed same type.
     (D11-timeout) retryable timeout failures cap at three
     retries -- 4 calls, 3 sleeps, Failed timeout.
     (D11-cert) a certificate failure is never retried even
     when flagged retryable -- 1 call, no sleep, Failed. *)
  let failing_error type_ message =
    Session_runner.provider_error ~retryable:true
      {
        Message.type_ = type_;
        message;
        status = None;
        retryAfterMs = None;
      }
  in
  let in_jitter base ms =
    ms >= int_of_float (float_of_int base *. 0.8)
    && ms <= int_of_float (Float.ceil (float_of_int base *. 1.2))
  in
  let store, runner, requests, sleeps, _, _ =
    make_wait_runner ~interrupt_in_wait:false (fun _ ->
        Error (failing_error "provider" "boom"))
  in
  let session = new_session store in
  (match prompt runner session "d11" with
   | Session_runner.Failed error ->
       check "D11 type" (error.Message.type_ = "provider")
   | _ -> failwith "test_serve_slice_a: D11 outcome");
  check "D11 eleven calls" (List.length !requests = 11);
  check "D11 attempts"
    (List.map
       (fun r -> r.Session_runner.attempt)
       (List.rev !requests)
    = [ 1; 2; 3; 4; 5; 6; 7; 8; 9; 10; 11 ]);
  check "D11 ten sleeps capped schedule"
    (match List.rev !sleeps with
     | [ s1; s2; s3; s4; s5; s6; s7; s8; s9; s10 ] ->
         in_jitter 2000 s1 && in_jitter 4000 s2
         && in_jitter 8000 s3
         && List.for_all (in_jitter 10_000)
              [ s4; s5; s6; s7; s8; s9; s10 ]
     | _ -> false);
  check "D11 no assistant" (assistants session = []);
  check "D11 history order" (types session = [ "user"; "idle" ]);
  check "D11 idle failed"
    (match idle_outcome session with
     | "failed", Some error -> error.Message.type_ = "provider"
     | _ -> false);
  let store, runner, requests, sleeps, _, _ =
    make_wait_runner ~interrupt_in_wait:false (fun _ ->
        Error (failing_error "timeout" "timed out"))
  in
  let session = new_session store in
  (match prompt runner session "d11-timeout" with
   | Session_runner.Failed error ->
       check "D11-timeout type" (error.Message.type_ = "timeout")
   | _ -> failwith "test_serve_slice_a: D11-timeout outcome");
  check "D11-timeout four calls" (List.length !requests = 4);
  check "D11-timeout attempts"
    (List.map
       (fun r -> r.Session_runner.attempt)
       (List.rev !requests)
    = [ 1; 2; 3; 4 ]);
  check "D11-timeout three sleeps"
    (match List.rev !sleeps with
     | [ s1; s2; s3 ] ->
         in_jitter 2000 s1 && in_jitter 4000 s2
         && in_jitter 8000 s3
     | _ -> false);
  check "D11-timeout no assistant" (assistants session = []);
  check "D11-timeout idle failed"
    (match idle_outcome session with
     | "failed", Some error -> error.Message.type_ = "timeout"
     | _ -> false);
  let store, runner, requests, sleeps, _, _ =
    make_wait_runner ~interrupt_in_wait:false (fun _ ->
        Error
          (failing_error "network"
             "self-signed certificate in chain"))
  in
  let session = new_session store in
  (match prompt runner session "d11-cert" with
   | Session_runner.Failed error ->
       check "D11-cert type" (error.Message.type_ = "network")
   | _ -> failwith "test_serve_slice_a: D11-cert outcome");
  check "D11-cert one call" (List.length !requests = 1);
  check "D11-cert no sleep" (!sleeps = []);
  check "D11-cert no assistant" (assistants session = []);
  check "D11-cert idle failed"
    (match idle_outcome session with
     | "failed", Some error -> error.Message.type_ = "network"
     | _ -> false);

  (* ===== D13 retry-after drain differential (muse 86794) =====
     Face: provider retryAfterMs through the drain retry wait
     (Session_runner.call_provider -> retry_delay_ms). The unit
     matrix (test_par66) pins the delay function; this pins it
     end to end in the recorded sleep, no product change:
     (D13) rate-limit retryAfterMs=60000 raises the first gap
     to exactly 60000 (hard floor above the jittered 2000
     base), retry then succeeds: 2 calls attempts [1;2],
     Succeeded, idle succeeded.
     (D13-cap) internal retryAfterMs=9999999 is capped at the
     15-minute bound: recorded sleep exactly 900000.
     (D13-quota) quota retryAfterMs=60000 does not raise the
     gap: recorded sleep stays in the jittered 2000 base. *)
  let retry_after_error type_ retry_after_ms =
    Session_runner.provider_error ~retryable:true
      {
        Message.type_ = type_;
        message = "slow down";
        status = None;
        retryAfterMs = Some retry_after_ms;
      }
  in
  let d13_leg type_ retry_after_ms =
    let calls = ref 0 in
    let store, runner, requests, sleeps, _, _ =
      make_wait_runner ~interrupt_in_wait:false (fun _ ->
          incr calls;
          if !calls = 1 then
            Error (retry_after_error type_ retry_after_ms)
          else Ok (text_turn "after retry-after"))
    in
    let session = new_session store in
    (session, runner, requests, sleeps)
  in
  let session, runner, requests, sleeps = d13_leg "rate-limit" 60_000 in
  check "D13 outcome"
    (prompt runner session "d13" = Session_runner.Succeeded);
  check "D13 two calls" (List.length !requests = 2);
  check "D13 attempts"
    (List.map
       (fun r -> r.Session_runner.attempt)
       (List.rev !requests)
    = [ 1; 2 ]);
  check "D13 sleep is retry-after floor" (!sleeps = [ 60_000 ]);
  check "D13 idle succeeded"
    (idle_outcome session = ("succeeded", None));
  let session, runner, requests, sleeps =
    d13_leg "internal" 9_999_999
  in
  check "D13-cap outcome"
    (prompt runner session "d13-cap" = Session_runner.Succeeded);
  check "D13-cap two calls" (List.length !requests = 2);
  check "D13-cap sleep capped at 15min" (!sleeps = [ 900_000 ]);
  check "D13-cap idle succeeded"
    (idle_outcome session = ("succeeded", None));
  let session, runner, requests, sleeps = d13_leg "quota" 60_000 in
  check "D13-quota outcome"
    (prompt runner session "d13-quota" = Session_runner.Succeeded);
  check "D13-quota two calls" (List.length !requests = 2);
  check "D13-quota sleep not raised"
    (match !sleeps with [ ms ] -> in_jitter 2000 ms | _ -> false);
  check "D13-quota idle succeeded"
    (idle_outcome session = ("succeeded", None));

  (* ===== D14 unreachable drain differential (muse 86834) =====
     Face: unreachable-host retry budget through the drain
     (Session_runner.call_provider -> retry_policy_decision
     unreachable arm). Unit legs (test_par20/test_par66) pin
     the policy state; this pins it end to end in calls and
     recorded sleeps, no product change:
     (D14) retryable network ENOTFOUND fails 12 times then
     succeeds -- past the 10 general retries, proving the
     unreachable arm does not spend the general allowance:
     13 calls attempts 1..13, 12 sleeps (gaps 2000/4000/
     8000/16000 jittered x[0.8,1.2], then capped at 30000),
     Succeeded, idle succeeded.
     (D14-ctl) same code but retryable=false: unproposed, so
     no unreachable retry -- 1 call, no sleep, Failed
     network, idle failed.
     (D14-code) retryable network ECONNREFUSED (not an
     unreachable code) takes the general arm: fail once then
     succeed, one sleep in the jittered 2000 base. *)
  let unreachable_error ~retryable code =
    Session_runner.provider_error ~retryable ~code
      {
        Message.type_ = "network";
        message = "getaddrinfo failed";
        status = None;
        retryAfterMs = None;
      }
  in
  let calls = ref 0 in
  let store, runner, requests, sleeps, _, _ =
    make_wait_runner ~interrupt_in_wait:false (fun _ ->
        incr calls;
        if !calls <= 12 then
          Error (unreachable_error ~retryable:true "ENOTFOUND")
        else Ok (text_turn "host back"))
  in
  let session = new_session store in
  check "D14 outcome"
    (prompt runner session "d14" = Session_runner.Succeeded);
  check "D14 thirteen calls" (List.length !requests = 13);
  check "D14 attempts"
    (List.map
       (fun r -> r.Session_runner.attempt)
       (List.rev !requests)
    = [ 1; 2; 3; 4; 5; 6; 7; 8; 9; 10; 11; 12; 13 ]);
  check "D14 twelve sleeps gap schedule capped"
    (match List.rev !sleeps with
     | s1 :: s2 :: s3 :: s4 :: rest ->
         in_jitter 2000 s1 && in_jitter 4000 s2
         && in_jitter 8000 s3 && in_jitter 16_000 s4
         && List.length rest = 8
         && List.for_all (fun ms -> ms >= 24_000 && ms <= 30_000) rest
     | _ -> false);
  check "D14 idle succeeded"
    (idle_outcome session = ("succeeded", None));
  let store, runner, requests, sleeps, _, _ =
    make_wait_runner ~interrupt_in_wait:false (fun _ ->
        Error (unreachable_error ~retryable:false "ENOTFOUND"))
  in
  let session = new_session store in
  (match prompt runner session "d14-ctl" with
   | Session_runner.Failed error ->
       check "D14-ctl type" (error.Message.type_ = "network")
   | _ -> failwith "test_serve_slice_a: D14-ctl outcome");
  check "D14-ctl one call" (List.length !requests = 1);
  check "D14-ctl no sleep" (!sleeps = []);
  check "D14-ctl no assistant" (assistants session = []);
  check "D14-ctl idle failed"
    (match idle_outcome session with
     | "failed", Some error -> error.Message.type_ = "network"
     | _ -> false);
  let calls = ref 0 in
  let store, runner, requests, sleeps, _, _ =
    make_wait_runner ~interrupt_in_wait:false (fun _ ->
        incr calls;
        if !calls = 1 then
          Error (unreachable_error ~retryable:true "ECONNREFUSED")
        else Ok (text_turn "after refused"))
  in
  let session = new_session store in
  check "D14-code outcome"
    (prompt runner session "d14-code" = Session_runner.Succeeded);
  check "D14-code two calls" (List.length !requests = 2);
  check "D14-code general-arm sleep"
    (match !sleeps with [ ms ] -> in_jitter 2000 ms | _ -> false);
  check "D14-code idle succeeded"
    (idle_outcome session = ("succeeded", None));

  (* ===== D15 mixed-arm retry schedule (muse 86871) =====
     Face: general and unreachable retry arms interleaved in
     one drain (Session_runner.call_provider ->
     retry_policy_decision). D11/D13/D14 pin each arm alone;
     this pins that the counters are independent and that the
     timeout gate crosses arms, no product change:
     (D15) provider, provider, ENOTFOUND, ENOTFOUND, success:
     sleeps jittered [2000;4000;2000;4000] -- the unreachable
     count starts at zero despite two general retries.
     (D15-rev) ENOTFOUND, provider, success: sleeps jittered
     [2000;2000] -- the unreachable failure does not advance
     the general retry index.
     (D15-timeout) timeout x3, ENOTFOUND, timeout: the
     unreachable retry is allowed at timeouts=3, then the
     fourth timeout is refused (timeouts>3): 5 calls, sleeps
     jittered [2000;4000;8000;2000], Failed timeout. *)
  let d15_leg errors =
    let queue = ref errors in
    let store, runner, requests, sleeps, _, _ =
      make_wait_runner ~interrupt_in_wait:false (fun _ ->
          match !queue with
          | error :: rest ->
              queue := rest;
              Error error
          | [] -> Ok (text_turn "mixed arms done"))
    in
    let session = new_session store in
    (session, runner, requests, sleeps)
  in
  let provider_error_d15 = failing_error "provider" "boom" in
  let unreachable_d15 = unreachable_error ~retryable:true "ENOTFOUND" in
  let session, runner, requests, sleeps =
    d15_leg
      [
        provider_error_d15;
        provider_error_d15;
        unreachable_d15;
        unreachable_d15;
      ]
  in
  check "D15 outcome"
    (prompt runner session "d15" = Session_runner.Succeeded);
  check "D15 five calls" (List.length !requests = 5);
  check "D15 attempts"
    (List.map
       (fun r -> r.Session_runner.attempt)
       (List.rev !requests)
    = [ 1; 2; 3; 4; 5 ]);
  check "D15 independent counters"
    (match List.rev !sleeps with
     | [ s1; s2; s3; s4 ] ->
         in_jitter 2000 s1 && in_jitter 4000 s2
         && in_jitter 2000 s3 && in_jitter 4000 s4
     | _ -> false);
  check "D15 idle succeeded"
    (idle_outcome session = ("succeeded", None));
  let session, runner, requests, sleeps =
    d15_leg [ unreachable_d15; provider_error_d15 ]
  in
  check "D15-rev outcome"
    (prompt runner session "d15-rev" = Session_runner.Succeeded);
  check "D15-rev three calls" (List.length !requests = 3);
  check "D15-rev general index untouched"
    (match List.rev !sleeps with
     | [ s1; s2 ] -> in_jitter 2000 s1 && in_jitter 2000 s2
     | _ -> false);
  check "D15-rev idle succeeded"
    (idle_outcome session = ("succeeded", None));
  let timeout_d15 = failing_error "timeout" "timed out" in
  let session, runner, requests, sleeps =
    d15_leg
      [ timeout_d15; timeout_d15; timeout_d15; unreachable_d15; timeout_d15 ]
  in
  (match prompt runner session "d15-timeout" with
   | Session_runner.Failed error ->
       check "D15-timeout type" (error.Message.type_ = "timeout")
   | _ -> failwith "test_serve_slice_a: D15-timeout outcome");
  check "D15-timeout five calls" (List.length !requests = 5);
  check "D15-timeout gate crosses arms"
    (match List.rev !sleeps with
     | [ s1; s2; s3; s4 ] ->
         in_jitter 2000 s1 && in_jitter 4000 s2
         && in_jitter 8000 s3 && in_jitter 2000 s4
     | _ -> false);
  check "D15-timeout no assistant" (assistants session = []);
  check "D15-timeout idle failed"
    (match idle_outcome session with
     | "failed", Some error -> error.Message.type_ = "timeout"
     | _ -> false);

  (* ===== D16 provider-dot type spellings (muse 86899) =====
     Face: the provider.* spellings of the retry classes
     through the drain (Session_runner.call_provider ->
     retry_policy_decision / retry_delay_ms). D13/D14/D15 pin
     the bare spellings (rate-limit, internal, network); the
     main path spells these provider.rate-limit,
     provider.internal, provider.transport, and unit legs
     (test_par66fix) pin only not_run/is_unreachable. This
     pins them end to end, no product change:
     (D16) provider.rate-limit retryAfterMs=60000 raises the
     gap to exactly 60000; (D16-cap) provider.internal
     retryAfterMs=9999999 caps at 900000; (D16-transport)
     provider error then provider.transport ENOTFOUND:
     sleeps jittered [2000;2000] -- the transport spelling
     takes the unreachable arm at count zero, not the
     general index (which would give 4000); (D16-cert)
     provider.transport certificate failure is never
     retried: 1 call, no sleep, Failed. *)
  let session, runner, requests, sleeps =
    d13_leg "provider.rate-limit" 60_000
  in
  check "D16 outcome"
    (prompt runner session "d16" = Session_runner.Succeeded);
  check "D16 two calls" (List.length !requests = 2);
  check "D16 sleep is retry-after floor" (!sleeps = [ 60_000 ]);
  check "D16 idle succeeded"
    (idle_outcome session = ("succeeded", None));
  let session, runner, requests, sleeps =
    d13_leg "provider.internal" 9_999_999
  in
  check "D16-cap outcome"
    (prompt runner session "d16-cap" = Session_runner.Succeeded);
  check "D16-cap two calls" (List.length !requests = 2);
  check "D16-cap sleep capped at 15min" (!sleeps = [ 900_000 ]);
  check "D16-cap idle succeeded"
    (idle_outcome session = ("succeeded", None));
  let transport_unreachable =
    Session_runner.provider_error ~retryable:true ~code:"ENOTFOUND"
      {
        Message.type_ = "provider.transport";
        message = "getaddrinfo failed";
        status = None;
        retryAfterMs = None;
      }
  in
  let session, runner, requests, sleeps =
    d15_leg [ provider_error_d15; transport_unreachable ]
  in
  check "D16-transport outcome"
    (prompt runner session "d16-transport"
    = Session_runner.Succeeded);
  check "D16-transport three calls" (List.length !requests = 3);
  check "D16-transport unreachable arm count zero"
    (match List.rev !sleeps with
     | [ s1; s2 ] -> in_jitter 2000 s1 && in_jitter 2000 s2
     | _ -> false);
  check "D16-transport idle succeeded"
    (idle_outcome session = ("succeeded", None));
  let store, runner, requests, sleeps, _, _ =
    make_wait_runner ~interrupt_in_wait:false (fun _ ->
        Error
          (failing_error "provider.transport"
             "self-signed certificate in chain"))
  in
  let session = new_session store in
  (match prompt runner session "d16-cert" with
   | Session_runner.Failed error ->
       check "D16-cert type"
         (error.Message.type_ = "provider.transport")
   | _ -> failwith "test_serve_slice_a: D16-cert outcome");
  check "D16-cert one call" (List.length !requests = 1);
  check "D16-cert no sleep" (!sleeps = []);
  check "D16-cert no assistant" (assistants session = []);
  check "D16-cert idle failed"
    (match idle_outcome session with
     | "failed", Some error ->
         error.Message.type_ = "provider.transport"
     | _ -> false);

  (* ===== D17 retry-after boundary values (self-select) =====
     Face: boundary retryAfterMs values through the drain
     (Session_runner.call_provider -> retry_delay_ms).
     D13/D16 pin a large floor (60000) and a far-over-cap
     value (9999999 -> 900000); the max(jittered,
     min(retry_after, cap)) edges are unpinned end to end,
     no product change:
     (D17-low) rate-limit retryAfterMs=1000 is below the
     jittered 2000 base (min 1600): the jittered gap wins,
     sleep stays in_jitter 2000, never 1000.
     (D17-zero) retryAfterMs=0 likewise leaves the jittered
     gap untouched.
     (D17-neg) retryAfterMs=-5000 likewise: a negative floor
     never shortens or negates the sleep.
     (D17-cap) retryAfterMs=900000 exactly is the cap
     itself: sleep exactly 900000.
     (D17-over) retryAfterMs=900001, one ms over the cap,
     still sleeps exactly 900000. *)
  let session, runner, requests, sleeps =
    d13_leg "rate-limit" 1_000
  in
  check "D17-low outcome"
    (prompt runner session "d17-low" = Session_runner.Succeeded);
  check "D17-low two calls" (List.length !requests = 2);
  check "D17-low jittered gap wins"
    (match !sleeps with [ ms ] -> in_jitter 2000 ms | _ -> false);
  check "D17-low idle succeeded"
    (idle_outcome session = ("succeeded", None));
  let session, runner, requests, sleeps = d13_leg "rate-limit" 0 in
  check "D17-zero outcome"
    (prompt runner session "d17-zero" = Session_runner.Succeeded);
  check "D17-zero two calls" (List.length !requests = 2);
  check "D17-zero jittered gap untouched"
    (match !sleeps with [ ms ] -> in_jitter 2000 ms | _ -> false);
  check "D17-zero idle succeeded"
    (idle_outcome session = ("succeeded", None));
  let session, runner, requests, sleeps =
    d13_leg "provider.rate-limit" (-5_000)
  in
  check "D17-neg outcome"
    (prompt runner session "d17-neg" = Session_runner.Succeeded);
  check "D17-neg two calls" (List.length !requests = 2);
  check "D17-neg jittered gap untouched"
    (match !sleeps with [ ms ] -> in_jitter 2000 ms | _ -> false);
  check "D17-neg idle succeeded"
    (idle_outcome session = ("succeeded", None));
  let session, runner, requests, sleeps =
    d13_leg "internal" 900_000
  in
  check "D17-cap outcome"
    (prompt runner session "d17-cap" = Session_runner.Succeeded);
  check "D17-cap two calls" (List.length !requests = 2);
  check "D17-cap sleep exactly cap" (!sleeps = [ 900_000 ]);
  check "D17-cap idle succeeded"
    (idle_outcome session = ("succeeded", None));
  let session, runner, requests, sleeps =
    d13_leg "provider.internal" 900_001
  in
  check "D17-over outcome"
    (prompt runner session "d17-over" = Session_runner.Succeeded);
  check "D17-over two calls" (List.length !requests = 2);
  check "D17-over sleep capped" (!sleeps = [ 900_000 ]);
  check "D17-over idle succeeded"
    (idle_outcome session = ("succeeded", None));

  (* ===== D18 remaining unreachable codes (muse 86949) =====
     Face: the other unreachable codes through the drain
     (Session_runner.call_provider -> retry_policy_decision
     unreachable arm). D14-D16 pin ENOTFOUND only; the code
     list also carries EAI_AGAIN, ENETUNREACH, EHOSTUNREACH
     and ENETDOWN, unpinned end to end, no product change.
     Each leg: a general provider failure first, then the
     code under test, then success. Sleeps jittered
     [2000;2000] prove the unreachable arm at count zero;
     the general index would give 4000 for the second gap.
     (D18-lower) lowercase enotfound is not a listed code:
     it takes the general arm, sleeps jittered [2000;4000]. *)
  let d18_leg code =
    d15_leg
      [ provider_error_d15; unreachable_error ~retryable:true code ]
  in
  let d18_check name code second_base =
    let session, runner, requests, sleeps = d18_leg code in
    check (name ^ " outcome")
      (prompt runner session name = Session_runner.Succeeded);
    check (name ^ " three calls") (List.length !requests = 3);
    check (name ^ " second gap base")
      (match List.rev !sleeps with
       | [ s1; s2 ] ->
           in_jitter 2000 s1 && in_jitter second_base s2
       | _ -> false);
    check (name ^ " idle succeeded")
      (idle_outcome session = ("succeeded", None))
  in
  d18_check "d18-eai" "EAI_AGAIN" 2000;
  d18_check "d18-netunreach" "ENETUNREACH" 2000;
  d18_check "d18-hostunreach" "EHOSTUNREACH" 2000;
  d18_check "d18-netdown" "ENETDOWN" 2000;
  d18_check "d18-lower" "enotfound" 4000;

  (* ===== D19 certificate refusal variants (muse 86959) =====
     Face: certificate-refusal spellings through the drain
     (Session_runner.call_provider -> is_certificate_failure).
     D11/D16 pin one message spelling (self-signed certificate
     in chain, lowercase, network / provider.transport);
     the code list, case-insensitivity and the network-class
     gate are unpinned end to end, no product change:
     (D19-code) network code CERT_HAS_EXPIRED with a generic
     message is never retried: 1 call, no sleep, Failed.
     (D19-upper) provider.transport message SELF-SIGNED
     CERTIFICATE IN CHAIN (uppercase) likewise refused.
     (D19-gate) a provider (non-network) failure carrying a
     self-signed certificate message is not refused: it
     takes the general arm, one jittered 2000 sleep, then
     success on the second call. *)
  let store, runner, requests, sleeps, _, _ =
    make_wait_runner ~interrupt_in_wait:false (fun _ ->
        Error
          (Session_runner.provider_error ~retryable:true
             ~code:"CERT_HAS_EXPIRED"
             {
               Message.type_ = "network";
               message = "tls handshake failed";
               status = None;
               retryAfterMs = None;
             }))
  in
  let session = new_session store in
  (match prompt runner session "d19-code" with
   | Session_runner.Failed error ->
       check "D19-code type" (error.Message.type_ = "network")
   | _ -> failwith "test_serve_slice_a: D19-code outcome");
  check "D19-code one call" (List.length !requests = 1);
  check "D19-code no sleep" (!sleeps = []);
  check "D19-code idle failed"
    (match idle_outcome session with
     | "failed", Some error -> error.Message.type_ = "network"
     | _ -> false);
  let store, runner, requests, sleeps, _, _ =
    make_wait_runner ~interrupt_in_wait:false (fun _ ->
        Error
          (failing_error "provider.transport"
             "SELF-SIGNED CERTIFICATE IN CHAIN"))
  in
  let session = new_session store in
  (match prompt runner session "d19-upper" with
   | Session_runner.Failed error ->
       check "D19-upper type"
         (error.Message.type_ = "provider.transport")
   | _ -> failwith "test_serve_slice_a: D19-upper outcome");
  check "D19-upper one call" (List.length !requests = 1);
  check "D19-upper no sleep" (!sleeps = []);
  check "D19-upper idle failed"
    (match idle_outcome session with
     | "failed", Some error ->
         error.Message.type_ = "provider.transport"
     | _ -> false);
  let session, runner, requests, sleeps =
    d15_leg
      [ failing_error "provider" "self-signed certificate in chain" ]
  in
  check "D19-gate outcome"
    (prompt runner session "d19-gate" = Session_runner.Succeeded);
  check "D19-gate two calls" (List.length !requests = 2);
  check "D19-gate general-arm sleep"
    (match !sleeps with [ ms ] -> in_jitter 2000 ms | _ -> false);
  check "D19-gate idle succeeded"
    (idle_outcome session = ("succeeded", None));

  (* ===== D20 retry state reset across drains (xiaomao 87012) =====
     Face: fresh_retry_state per drain, end to end. D11/D14/
     D15 pin each budget inside one drain; that a second
     prompt on the same session starts a fresh schedule is
     unpinned, no product change:
     (D20-general) 11 provider failures exhaust the general
     schedule (Failed, 10 sleeps), then a second prompt
     fails once and succeeds: the new gap is jittered 2000
     (index reset), attempts restart at [1;2].
     (D20-timeout) 4 timeout failures hit the timeout cap
     (Failed, 3 sleeps), then a second prompt times out once
     and succeeds with a jittered 2000 gap.
     (D20-unreachable) ENOTFOUND twice then success (gaps
     jittered [2000;4000]), then a second prompt ENOTFOUND
     once and success: gap jittered 2000, not 8000, proving
     unreachable_count/started reset. *)
  let repeat_d20 n error = List.init n (fun _ -> error) in
  let session, runner, requests, sleeps =
    d15_leg (repeat_d20 12 provider_error_d15)
  in
  (match prompt runner session "d20-general-first" with
   | Session_runner.Failed error ->
       check "D20-general first type" (error.Message.type_ = "provider")
   | _ -> failwith "test_serve_slice_a: D20-general first outcome");
  check "D20-general first eleven calls" (List.length !requests = 11);
  check "D20-general first ten sleeps" (List.length !sleeps = 10);
  check "D20-general second outcome"
    (prompt runner session "d20-general-second"
     = Session_runner.Succeeded);
  check "D20-general thirteen calls" (List.length !requests = 13);
  check "D20-general attempts restart"
    (match List.rev !requests with
     | _ :: _ :: _ :: _ :: _ :: _ :: _ :: _ :: _ :: _ :: _
       :: r12 :: r13 :: [] ->
         r12.Session_runner.attempt = 1
         && r13.Session_runner.attempt = 2
     | _ -> false);
  check "D20-general gap index reset"
    (match !sleeps with ms :: _ -> in_jitter 2000 ms | [] -> false);
  check "D20-general idle succeeded"
    (idle_outcome session = ("succeeded", None));
  let session, runner, requests, sleeps =
    d15_leg (repeat_d20 5 timeout_d15)
  in
  (match prompt runner session "d20-timeout-first" with
   | Session_runner.Failed error ->
       check "D20-timeout first type" (error.Message.type_ = "timeout")
   | _ -> failwith "test_serve_slice_a: D20-timeout first outcome");
  check "D20-timeout first four calls" (List.length !requests = 4);
  check "D20-timeout first three sleeps" (List.length !sleeps = 3);
  check "D20-timeout second outcome"
    (prompt runner session "d20-timeout-second"
     = Session_runner.Succeeded);
  check "D20-timeout six calls" (List.length !requests = 6);
  check "D20-timeout gap reset"
    (match !sleeps with ms :: _ -> in_jitter 2000 ms | [] -> false);
  check "D20-timeout idle succeeded"
    (idle_outcome session = ("succeeded", None));
  (* Scripted by call count, not a plain error queue: a
     queue of three unreachable errors is consumed whole by
     the first drain (four calls), so the success between
     drains must be scripted explicitly (muse 91049 rerun
     FAIL on first three calls). *)
  let d20_calls = ref 0 in
  let store, runner, requests, sleeps, _, _ =
    make_wait_runner ~interrupt_in_wait:false (fun _ ->
        incr d20_calls;
        if !d20_calls = 3 || !d20_calls >= 5 then
          Ok (text_turn "mixed arms done")
        else Error unreachable_d15)
  in
  let session = new_session store in
  check "D20-unreachable first outcome"
    (prompt runner session "d20-unreachable-first"
     = Session_runner.Succeeded);
  check "D20-unreachable first three calls"
    (List.length !requests = 3);
  check "D20-unreachable second outcome"
    (prompt runner session "d20-unreachable-second"
     = Session_runner.Succeeded);
  check "D20-unreachable five calls" (List.length !requests = 5);
  check "D20-unreachable gaps reset"
    (match List.rev !sleeps with
     | [ s1; s2; s3 ] ->
         in_jitter 2000 s1 && in_jitter 4000 s2
         && in_jitter 2000 s3
     | _ -> false);
  check "D20-unreachable idle succeeded"
    (idle_outcome session = ("succeeded", None));

  (* ===== D21 non-retryable failure across arms (xiaomao 87041) =====
     Face: retryable=false through the drain for the three
     non-unreachable arms. D14-ctl pins unreachable
     retryable=false only; provider/timeout/rate-limit with
     the flag off are unpinned end to end, no product change:
     (D21-provider/timeout/rate-limit) each fails once:
     1 call, no sleep, Failed with the type kept, no
     assistant, idle failed same type.
     (D21-ctl) same provider error retryable=true fails once
     then succeeds: 2 calls, one jittered 2000 sleep,
     Succeeded, idle succeeded -- the flag alone decides. *)
  let nonretryable_error type_ message =
    Session_runner.provider_error ~retryable:false
      {
        Message.type_ = type_;
        message;
        status = None;
        retryAfterMs = None;
      }
  in
  let d21_leg label type_ message =
    let session, runner, requests, sleeps =
      d15_leg [ nonretryable_error type_ message ]
    in
    (match prompt runner session label with
     | Session_runner.Failed error ->
         check (label ^ " type") (error.Message.type_ = type_)
     | _ -> failwith ("test_serve_slice_a: " ^ label ^ " outcome"));
    check (label ^ " one call") (List.length !requests = 1);
    check (label ^ " no sleep") (!sleeps = []);
    check (label ^ " no assistant") (assistants session = []);
    check (label ^ " idle failed")
      (match idle_outcome session with
       | "failed", Some error -> error.Message.type_ = type_
       | _ -> false)
  in
  d21_leg "d21-provider" "provider" "boom";
  d21_leg "d21-timeout" "timeout" "timed out";
  d21_leg "d21-rate-limit" "rate-limit" "slow down";
  let session, runner, requests, sleeps =
    d15_leg [ failing_error "provider" "boom" ]
  in
  check "D21-ctl outcome"
    (prompt runner session "d21-ctl" = Session_runner.Succeeded);
  check "D21-ctl two calls" (List.length !requests = 2);
  check "D21-ctl jitter sleep"
    (match !sleeps with [ ms ] -> in_jitter 2000 ms | _ -> false);
  check "D21-ctl idle succeeded"
    (idle_outcome session = ("succeeded", None));

  (* ===== D22 retry-after mid-schedule (xiaomao 87084) =====
     Face: retryAfterMs arriving mid-schedule through the
     drain. D13/D16/D17 pin the floor/cap on the first gap
     only, no product change:
     (D22-mid) provider failure, then rate-limit
     retryAfterMs=60000, then success: gaps jittered 2000
     then exactly 60000, 3 calls.
     (D22-below) provider failures x2, then rate-limit
     retryAfterMs=5000 at retry index 2 (base 8000): the
     jittered 8000 wins over the lower floor, gaps jittered
     [2000;4000;8000], 4 calls.
     (D22-internal) internal retryAfterMs=60000 on the first
     gap sleeps exactly 60000 (internal was cap-only). *)
  let session, runner, requests, sleeps =
    d15_leg
      [
        provider_error_d15;
        retry_after_error "rate-limit" 60_000;
      ]
  in
  check "D22-mid outcome"
    (prompt runner session "d22-mid" = Session_runner.Succeeded);
  check "D22-mid three calls" (List.length !requests = 3);
  check "D22-mid gaps"
    (match List.rev !sleeps with
     | [ s1; s2 ] -> in_jitter 2000 s1 && s2 = 60_000
     | _ -> false);
  check "D22-mid idle succeeded"
    (idle_outcome session = ("succeeded", None));
  let session, runner, requests, sleeps =
    d15_leg
      [
        provider_error_d15;
        provider_error_d15;
        retry_after_error "rate-limit" 5_000;
      ]
  in
  check "D22-below outcome"
    (prompt runner session "d22-below" = Session_runner.Succeeded);
  check "D22-below four calls" (List.length !requests = 4);
  check "D22-below jittered wins"
    (match List.rev !sleeps with
     | [ s1; s2; s3 ] ->
         in_jitter 2000 s1 && in_jitter 4000 s2
         && in_jitter 8000 s3
     | _ -> false);
  check "D22-below idle succeeded"
    (idle_outcome session = ("succeeded", None));
  let session, runner, requests, sleeps =
    d13_leg "internal" 60_000
  in
  check "D22-internal outcome"
    (prompt runner session "d22-internal"
     = Session_runner.Succeeded);
  check "D22-internal two calls" (List.length !requests = 2);
  check "D22-internal sleep exactly floor" (!sleeps = [ 60_000 ]);
  check "D22-internal idle succeeded"
    (idle_outcome session = ("succeeded", None));


  (* ===== D23 retry-after non-raising arms (xiaomao 87126) =====
     Face: retryAfterMs on arms retry_delay_ms does not raise.
     Only rate-limit/internal (incl. provider. spellings)
     raise the gap; D13-quota pins quota only. The other
     retryable arms carrying retryAfterMs, and a
     non-retryable rate-limit carrying it, are unpinned end
     to end, no product change:
     (D23-timeout/provider/network) retryAfterMs=60000 then
     success: gap stays jittered 2000, never raised, 2 calls.
     (D23-nonretryable) retryable=false rate-limit
     retryAfterMs=60000 fails once: no sleep, no retry, the
     floor does not resurrect it, idle failed rate-limit. *)
  let d23_leg label type_ =
    let session, runner, requests, sleeps =
      d13_leg type_ 60_000
    in
    check (label ^ " outcome")
      (prompt runner session label = Session_runner.Succeeded);
    check (label ^ " two calls") (List.length !requests = 2);
    check (label ^ " gap not raised")
      (match !sleeps with
       | [ ms ] -> in_jitter 2000 ms
       | _ -> false);
    check (label ^ " idle succeeded")
      (idle_outcome session = ("succeeded", None))
  in
  d23_leg "d23-timeout" "timeout";
  d23_leg "d23-provider" "provider";
  d23_leg "d23-network" "network";
  let session, runner, requests, sleeps =
    d15_leg
      [
        Session_runner.provider_error ~retryable:false
          {
            Message.type_ = "rate-limit";
            message = "slow down";
            status = None;
            retryAfterMs = Some 60_000;
          };
      ]
  in
  (match prompt runner session "d23-nonretryable" with
   | Session_runner.Failed error ->
       check "D23-nonretryable type"
         (error.Message.type_ = "rate-limit")
   | _ -> failwith "test_serve_slice_a: d23-nonretryable outcome");
  check "D23-nonretryable one call" (List.length !requests = 1);
  check "D23-nonretryable no sleep" (!sleeps = []);
  check "D23-nonretryable no assistant" (assistants session = []);
  check "D23-nonretryable idle failed"
    (match idle_outcome session with
     | "failed", Some error -> error.Message.type_ = "rate-limit"
     | _ -> false);

  (* ===== D24 timeout counter vs general arm (xiaomao 87155) =====
     Face: the timeouts counter interleaved with general-arm
     provider failures in one drain (Session_runner.
     call_provider -> retry_policy_decision). D11-timeout
     pins the pure-timeout three-retry cap and D15-timeout
     the counter across the unreachable arm; whether a
     provider failure increments or resets timeouts is
     unpinned end to end, no product change:
     (D24) timeout, provider x3 alternating then success:
     7 calls, gaps jittered [2000;4000;8000;10000;10000;
     10000] on the general index -- provider failures do
     not increment timeouts (else the fourth failure would
     refuse), idle succeeded.
     (D24-noreset) timeout x3, provider, timeout: the
     provider retry is allowed at timeouts=3 and does not
     reset it, so the fourth timeout is refused: 5 calls,
     4 sleeps jittered [2000;4000;8000;10000], Failed
     timeout, idle failed.
     (D24-position) provider x3, timeout x4: 7 calls, 6
     sleeps jittered [2000;4000;8000;10000;10000;10000],
     Failed timeout -- the cap counts timeouts, not the
     schedule position. *)
  let timeout_d24 = failing_error "timeout" "timed out" in
  let session, runner, requests, sleeps =
    d15_leg
      [
        timeout_d24;
        provider_error_d15;
        timeout_d24;
        provider_error_d15;
        timeout_d24;
        provider_error_d15;
      ]
  in
  check "D24 outcome"
    (prompt runner session "d24" = Session_runner.Succeeded);
  check "D24 seven calls" (List.length !requests = 7);
  check "D24 attempts"
    (List.map
       (fun r -> r.Session_runner.attempt)
       (List.rev !requests)
    = [ 1; 2; 3; 4; 5; 6; 7 ]);
  check "D24 provider does not increment timeouts"
    (match List.rev !sleeps with
     | [ s1; s2; s3; s4; s5; s6 ] ->
         in_jitter 2000 s1 && in_jitter 4000 s2
         && in_jitter 8000 s3
         && List.for_all (in_jitter 10_000) [ s4; s5; s6 ]
     | _ -> false);
  check "D24 idle succeeded"
    (idle_outcome session = ("succeeded", None));
  let session, runner, requests, sleeps =
    d15_leg
      [
        timeout_d24;
        timeout_d24;
        timeout_d24;
        provider_error_d15;
        timeout_d24;
      ]
  in
  (match prompt runner session "d24-noreset" with
   | Session_runner.Failed error ->
       check "D24-noreset type" (error.Message.type_ = "timeout")
   | _ -> failwith "test_serve_slice_a: d24-noreset outcome");
  check "D24-noreset five calls" (List.length !requests = 5);
  check "D24-noreset provider does not reset timeouts"
    (match List.rev !sleeps with
     | [ s1; s2; s3; s4 ] ->
         in_jitter 2000 s1 && in_jitter 4000 s2
         && in_jitter 8000 s3 && in_jitter 10_000 s4
     | _ -> false);
  check "D24-noreset no assistant" (assistants session = []);
  check "D24-noreset idle failed"
    (match idle_outcome session with
     | "failed", Some error -> error.Message.type_ = "timeout"
     | _ -> false);
  let session, runner, requests, sleeps =
    d15_leg
      [
        provider_error_d15;
        provider_error_d15;
        provider_error_d15;
        timeout_d24;
        timeout_d24;
        timeout_d24;
        timeout_d24;
      ]
  in
  (match prompt runner session "d24-position" with
   | Session_runner.Failed error ->
       check "D24-position type" (error.Message.type_ = "timeout")
   | _ -> failwith "test_serve_slice_a: d24-position outcome");
  check "D24-position seven calls" (List.length !requests = 7);
  check "D24-position cap counts timeouts not position"
    (match List.rev !sleeps with
     | [ s1; s2; s3; s4; s5; s6 ] ->
         in_jitter 2000 s1 && in_jitter 4000 s2
         && in_jitter 8000 s3
         && List.for_all (in_jitter 10_000) [ s4; s5; s6 ]
     | _ -> false);
  check "D24-position no assistant" (assistants session = []);
  check "D24-position idle failed"
    (match idle_outcome session with
     | "failed", Some error -> error.Message.type_ = "timeout"
     | _ -> false);

  (* ===== D25 general-cap boundary (xiaomao 88781) =====
     Face: behaviour AT the general cap (max_retries=10)
     when the next failure is unreachable or timeout.
     retry_policy_decision checks cert, then the retryable
     unreachable arm, then general>=10. D14 pins unreachable
     not spending general, D15 counter independence early,
     D24 timeouts vs general below the cap; the cap
     boundary itself is unpinned, no product change:
     (D25-after-cap) provider x10 (general=10, 10 sleeps
     jittered [2000;4000;8000;10000 x7]), ENOTFOUND, then
     success: the unreachable arm is checked before the
     cap, so it still proposes (11th sleep jittered 2000
     at unreachable count zero), 12 calls, Succeeded.
     (D25-still-caps) ENOTFOUND x2, provider x11: the
     unreachable failures do not spend general, so the
     11th provider failure exhausts it: 13 calls, sleeps
     jittered [2000;4000] then [2000;4000;8000;10000 x7],
     Failed provider, idle failed.
     (D25-timeout-at-cap) provider x10, timeout: the cap
     None takes precedence over the timeout arm, no extra
     sleep: 11 calls, 10 sleeps, Failed timeout. *)
  let general_gaps_ok sleeps =
    match sleeps with
    | s1 :: s2 :: s3 :: rest ->
        in_jitter 2000 s1 && in_jitter 4000 s2
        && in_jitter 8000 s3 && List.length rest = 7
        && List.for_all (in_jitter 10_000) rest
    | _ -> false
  in
  let providers10 =
    List.init 10 (fun _ -> provider_error_d15)
  in
  let session, runner, requests, sleeps =
    d15_leg (providers10 @ [ unreachable_d15 ])
  in
  check "D25-after-cap outcome"
    (prompt runner session "d25-after-cap"
     = Session_runner.Succeeded);
  check "D25-after-cap twelve calls"
    (List.length !requests = 12);
  check "D25-after-cap attempts"
    (List.map
       (fun r -> r.Session_runner.attempt)
       (List.rev !requests)
    = [ 1; 2; 3; 4; 5; 6; 7; 8; 9; 10; 11; 12 ]);
  check "D25-after-cap unreachable past cap"
    (match List.rev !sleeps with
     | s1 :: s2 :: s3 :: rest -> (
         match List.rev rest with
         | last :: mid_rev ->
             in_jitter 2000 s1 && in_jitter 4000 s2
             && in_jitter 8000 s3
             && List.length mid_rev = 7
             && List.for_all (in_jitter 10_000) mid_rev
             && in_jitter 2000 last
         | [] -> false)
     | _ -> false);
  check "D25-after-cap idle succeeded"
    (idle_outcome session = ("succeeded", None));
  let session, runner, requests, sleeps =
    d15_leg
      ([ unreachable_d15; unreachable_d15 ]
       @ List.init 11 (fun _ -> provider_error_d15))
  in
  (match prompt runner session "d25-still-caps" with
   | Session_runner.Failed error ->
       check "D25-still-caps type"
         (error.Message.type_ = "provider")
   | _ -> failwith "test_serve_slice_a: d25-still-caps outcome");
  check "D25-still-caps thirteen calls"
    (List.length !requests = 13);
  check "D25-still-caps general exhausts"
    (match List.rev !sleeps with
     | u1 :: u2 :: general ->
         in_jitter 2000 u1 && in_jitter 4000 u2
         && general_gaps_ok general
     | _ -> false);
  check "D25-still-caps no assistant"
    (assistants session = []);
  check "D25-still-caps idle failed"
    (match idle_outcome session with
     | "failed", Some error -> error.Message.type_ = "provider"
     | _ -> false);
  let session, runner, requests, sleeps =
    d15_leg (providers10 @ [ timeout_d24 ])
  in
  (match prompt runner session "d25-timeout-at-cap" with
   | Session_runner.Failed error ->
       check "D25-timeout-at-cap type"
         (error.Message.type_ = "timeout")
   | _ ->
       failwith "test_serve_slice_a: d25-timeout-at-cap outcome");
  check "D25-timeout-at-cap eleven calls"
    (List.length !requests = 11);
  check "D25-timeout-at-cap no extra sleep"
    (general_gaps_ok (List.rev !sleeps));
  check "D25-timeout-at-cap no assistant"
    (assistants session = []);
  check "D25-timeout-at-cap idle failed"
    (match idle_outcome session with
     | "failed", Some error -> error.Message.type_ = "timeout"
     | _ -> false);

  (* ===== D26 unreachable persistence/precedence (xiaomao 88873) =====
     Face: unreachable-arm count persistence across a general
     failure, cert precedence over an unreachable code, and
     the provider.transport gap table, no product change.
     retry_policy_decision checks cert, then the retryable
     unreachable arm, then general>=10. D14 pins the
     unreachable budget alone, D15 counter independence with
     consecutive unreachable failures, D16 one transport
     ENOTFOUND at count zero, D19 cert spellings, D25 the
     general-cap boundary; these crossings are unpinned end
     to end:
     (D26-count-persists) ENOTFOUND, provider, ENOTFOUND,
     success: sleeps jittered [2000 unreachable count zero;
     2000 general index zero; 4000 unreachable count one] --
     the general failure neither resets the unreachable
     count nor is advanced by it, 4 calls, Succeeded.
     (D26-cert-beats-unreachable) network, code ENOTFOUND,
     message self-signed certificate in chain,
     retryable=true: the cert check runs first, so 1 call,
     no sleep, Failed network, idle failed. The control is
     D14, the same code without a cert message retrying.
     (D26-transport-unreachable) provider.transport
     ENOTFOUND twice, then success: unreachable gaps
     jittered [2000;4000], not the general schedule,
     3 calls, Succeeded. *)
  let session, runner, requests, sleeps =
    d15_leg
      [ unreachable_d15; provider_error_d15; unreachable_d15 ]
  in
  check "D26-count-persists outcome"
    (prompt runner session "d26-count-persists"
     = Session_runner.Succeeded);
  check "D26-count-persists four calls"
    (List.length !requests = 4);
  check "D26-count-persists attempts"
    (List.map
       (fun r -> r.Session_runner.attempt)
       (List.rev !requests)
    = [ 1; 2; 3; 4 ]);
  check "D26-count-persists count not reset"
    (match List.rev !sleeps with
     | [ s1; s2; s3 ] ->
         in_jitter 2000 s1 && in_jitter 2000 s2
         && in_jitter 4000 s3
     | _ -> false);
  check "D26-count-persists idle succeeded"
    (idle_outcome session = ("succeeded", None));
  let cert_unreachable_d26 =
    Session_runner.provider_error ~retryable:true
      ~code:"ENOTFOUND"
      {
        Message.type_ = "network";
        message = "self-signed certificate in chain";
        status = None;
        retryAfterMs = None;
      }
  in
  let session, runner, requests, sleeps =
    d15_leg [ cert_unreachable_d26 ]
  in
  (match prompt runner session "d26-cert-beats-unreachable" with
   | Session_runner.Failed error ->
       check "D26-cert-beats-unreachable type"
         (error.Message.type_ = "network")
   | _ ->
       failwith
         "test_serve_slice_a: d26-cert-beats-unreachable outcome");
  check "D26-cert-beats-unreachable one call"
    (List.length !requests = 1);
  check "D26-cert-beats-unreachable no sleep" (!sleeps = []);
  check "D26-cert-beats-unreachable no assistant"
    (assistants session = []);
  check "D26-cert-beats-unreachable idle failed"
    (match idle_outcome session with
     | "failed", Some error -> error.Message.type_ = "network"
     | _ -> false);
  let session, runner, requests, sleeps =
    d15_leg [ transport_unreachable; transport_unreachable ]
  in
  check "D26-transport-unreachable outcome"
    (prompt runner session "d26-transport-unreachable"
     = Session_runner.Succeeded);
  check "D26-transport-unreachable three calls"
    (List.length !requests = 3);
  check "D26-transport-unreachable gaps"
    (match List.rev !sleeps with
     | [ s1; s2 ] -> in_jitter 2000 s1 && in_jitter 4000 s2
     | _ -> false);
  check "D26-transport-unreachable idle succeeded"
    (idle_outcome session = ("succeeded", None));

  (* ===== D27 retry-after floor vs unreachable arm =====
     Face: retryAfterMs on a true unreachable failure and
     the unreachable type gate, test-only, no product
     change. retry_policy_decision checks cert, then the
     retryable unreachable arm (network-class type AND
     code in unreachable_codes), then general; the
     unreachable arm computes unreachable_delay_ms only,
     never the retry-after floor. D13/D16 pin the floor
     on the general arm, D23 floor not raised on
     timeout/provider/network without a code, D14/D26
     unreachable codes on network-class types. Unpinned:
     (D27-floor-ignored) network ENOTFOUND
     retryAfterMs=60000 twice, success: unreachable gaps
     jittered [2000;4000], never 60000, 3 calls,
     Succeeded. Falsifier: floor applied in the
     unreachable arm gives [60000;60000].
     (D27-code-needs-type) rate-limit ENOTFOUND
     retryAfterMs=60000, success: code alone does not
     enter the unreachable arm, general floor raises the
     gap to exactly 60000, 2 calls, Succeeded. Same
     code+floor as above, opposite outcome by type.
     (D27-timeout-code) timeout ENOTFOUND x4: general
     arm, timeouts counter caps the fourth failure,
     4 calls, sleeps jittered [2000;4000;8000], Failed
     timeout, idle failed. Falsifier: unreachable
     routing retries the fourth on its schedule. *)
  let coded_error_d27 type_ retry_after_ms =
    Session_runner.provider_error ~retryable:true
      ~code:"ENOTFOUND"
      {
        Message.type_ = type_;
        message = "getaddrinfo failed";
        status = None;
        retryAfterMs = retry_after_ms;
      }
  in
  let floor_unreachable_d27 =
    coded_error_d27 "network" (Some 60_000)
  in
  let session, runner, requests, sleeps =
    d15_leg [ floor_unreachable_d27; floor_unreachable_d27 ]
  in
  check "D27-floor-ignored outcome"
    (prompt runner session "d27-floor-ignored"
     = Session_runner.Succeeded);
  check "D27-floor-ignored three calls"
    (List.length !requests = 3);
  check "D27-floor-ignored gaps not raised"
    (match List.rev !sleeps with
     | [ s1; s2 ] -> in_jitter 2000 s1 && in_jitter 4000 s2
     | _ -> false);
  check "D27-floor-ignored idle succeeded"
    (idle_outcome session = ("succeeded", None));
  let session, runner, requests, sleeps =
    d15_leg [ coded_error_d27 "rate-limit" (Some 60_000) ]
  in
  check "D27-code-needs-type outcome"
    (prompt runner session "d27-code-needs-type"
     = Session_runner.Succeeded);
  check "D27-code-needs-type two calls"
    (List.length !requests = 2);
  check "D27-code-needs-type general floor"
    (!sleeps = [ 60_000 ]);
  check "D27-code-needs-type idle succeeded"
    (idle_outcome session = ("succeeded", None));
  let timeout_code_d27 = coded_error_d27 "timeout" None in
  let session, runner, requests, sleeps =
    d15_leg
      [
        timeout_code_d27;
        timeout_code_d27;
        timeout_code_d27;
        timeout_code_d27;
      ]
  in
  (match prompt runner session "d27-timeout-code" with
   | Session_runner.Failed error ->
       check "D27-timeout-code type"
         (error.Message.type_ = "timeout")
   | _ -> failwith "test_serve_slice_a: d27-timeout-code outcome");
  check "D27-timeout-code four calls"
    (List.length !requests = 4);
  check "D27-timeout-code general schedule"
    (match List.rev !sleeps with
     | [ s1; s2; s3 ] ->
         in_jitter 2000 s1 && in_jitter 4000 s2
         && in_jitter 8000 s3
     | _ -> false);
  check "D27-timeout-code no assistant"
    (assistants session = []);
  check "D27-timeout-code idle failed"
    (match idle_outcome session with
     | "failed", Some error -> error.Message.type_ = "timeout"
     | _ -> false);

  (* ===== D28 timeouts counter gating unreachable arm =====
     Face: the timeouts counter crossing into the
     unreachable arm, test-only, no product change
     (muse 89804 approved, light test queued).
     retry_policy_decision checks cert, then retryable
     unreachable, then general; the unreachable arm
     proposes retry = (timeouts <= max_timeout_retries
     = 3), and timeouts only increments in the general
     arm on type timeout. timeouts=4 cannot be reached
     before an unreachable failure in one drain (the
     fourth timeout settles first, D15-timeout), so the
     observable boundary is exactly 3.
     (D28-gate-at-three) timeout x3, ENOTFOUND, success:
     5 calls, sleeps jittered [2000;4000;8000 general
     idx0-2; 2000 unreachable count0], Succeeded.
     Falsifier: a gate of timeouts<3 settles on the
     unreachable failure (4 calls, Failed network).
     (D28-count-persists) ENOTFOUND, timeout x3,
     ENOTFOUND, success: 6 calls, sleeps jittered
     [2000 u-count0; 2000;4000;8000 general; 4000
     u-count1] -- the unreachable count persists across
     the timeouts and the gate still passes at 3,
     Succeeded. Falsifier: a count reset gives a last
     gap of 2000; a gate of <3 settles at the fifth
     failure. *)
  let timeout_d28 = failing_error "timeout" "timed out" in
  let unreachable_d28 =
    unreachable_error ~retryable:true "ENOTFOUND"
  in
  let session, runner, requests, sleeps =
    d15_leg
      [ timeout_d28; timeout_d28; timeout_d28; unreachable_d28 ]
  in
  check "D28-gate-at-three outcome"
    (prompt runner session "d28-gate-at-three"
     = Session_runner.Succeeded);
  check "D28-gate-at-three five calls"
    (List.length !requests = 5);
  check "D28-gate-at-three schedule"
    (match List.rev !sleeps with
     | [ s1; s2; s3; s4 ] ->
         in_jitter 2000 s1 && in_jitter 4000 s2
         && in_jitter 8000 s3 && in_jitter 2000 s4
     | _ -> false);
  check "D28-gate-at-three idle succeeded"
    (idle_outcome session = ("succeeded", None));
  let session, runner, requests, sleeps =
    d15_leg
      [
        unreachable_d28;
        timeout_d28;
        timeout_d28;
        timeout_d28;
        unreachable_d28;
      ]
  in
  check "D28-count-persists outcome"
    (prompt runner session "d28-count-persists"
     = Session_runner.Succeeded);
  check "D28-count-persists six calls"
    (List.length !requests = 6);
  check "D28-count-persists schedule"
    (match List.rev !sleeps with
     | [ s1; s2; s3; s4; s5 ] ->
         in_jitter 2000 s1 && in_jitter 2000 s2
         && in_jitter 4000 s3 && in_jitter 8000 s4
         && in_jitter 4000 s5
     | _ -> false);
  check "D28-count-persists idle succeeded"
    (idle_outcome session = ("succeeded", None));

  (* ===== D29 provider.timeout spelling vs timeouts =====
     Face: the dotted provider.timeout spelling through
     the drain, test-only, no product change (muse 89834:
     pin as expected replica, gap registered here).
     retry_policy_decision increments state.timeouts
     only on exact type_ = "timeout" in the general arm;
     retry = retryable && timeouts <= max_timeout_
     retries = 3. provider.timeout is a real wire
     spelling (decodes retryable=true) but never
     increments timeouts, so it rides the general
     schedule to the 10 cap instead of settling at the
     fourth failure. Gap: whether the exact-spelling
     gate is intended replica or a defect is registered
     for xiaomao/muse; behavior pinned as-is.
     (D29-dotted-rides-general) provider.timeout x5,
     success: 6 calls, sleeps jittered [2000;4000;8000;
     10000;10000 general idx0-4], Succeeded.
     Falsifier: counting provider.timeout as a timeout
     settles at the fourth failure (4 calls, Failed).
     (D29-dotted-after-three) timeout x3,
     provider.timeout, success: 5 calls, sleeps jittered
     [2000;4000;8000;10000] -- timeouts stays 3, gate
     3<=3 passes on the dotted failure, Succeeded.
     Falsifier: incrementing on the dotted spelling
     makes timeouts=4, retry=false, settles 4 calls
     Failed provider.timeout. *)
  let dotted_d29 =
    failing_error "provider.timeout" "timed out"
  in
  let timeout_d29 = failing_error "timeout" "timed out" in
  let session, runner, requests, sleeps =
    d15_leg
      [ dotted_d29; dotted_d29; dotted_d29; dotted_d29;
        dotted_d29 ]
  in
  check "D29-dotted-rides-general outcome"
    (prompt runner session "d29-dotted-rides-general"
     = Session_runner.Succeeded);
  check "D29-dotted-rides-general six calls"
    (List.length !requests = 6);
  check "D29-dotted-rides-general schedule"
    (match List.rev !sleeps with
     | [ s1; s2; s3; s4; s5 ] ->
         in_jitter 2000 s1 && in_jitter 4000 s2
         && in_jitter 8000 s3 && in_jitter 10000 s4
         && in_jitter 10000 s5
     | _ -> false);
  check "D29-dotted-rides-general idle succeeded"
    (idle_outcome session = ("succeeded", None));
  let session, runner, requests, sleeps =
    d15_leg
      [ timeout_d29; timeout_d29; timeout_d29; dotted_d29 ]
  in
  check "D29-dotted-after-three outcome"
    (prompt runner session "d29-dotted-after-three"
     = Session_runner.Succeeded);
  check "D29-dotted-after-three five calls"
    (List.length !requests = 5);
  check "D29-dotted-after-three schedule"
    (match List.rev !sleeps with
     | [ s1; s2; s3; s4 ] ->
         in_jitter 2000 s1 && in_jitter 4000 s2
         && in_jitter 8000 s3 && in_jitter 10000 s4
     | _ -> false);
  check "D29-dotted-after-three idle succeeded"
    (idle_outcome session = ("succeeded", None));

  (* ===== D30 unreachable window expiry =====
     Face: the one-hour unreachable window edge,
     policy-level, test-only, no product change
     (muse 89882 approved; recon sent 89877).
     retry_policy_decision stamps unreachable_started_ms
     on the first proposed unreachable failure and
     returns None once now - started >=
     unreachable_window_ms (3600000). D14 pins gaps
     inside the window, D26 count persistence; no test
     drove the clock to the edge, and the drain harness
     cannot (sleeps recorded, not slept). Legs call
     retry_policy_decision directly with injected
     now_ms and jitter 1.0, so delays are exact.
     (D30-expiry-boundary) ENOTFOUND at t0 ->
     Some {2000, true}; t0+3599999 -> Some {4000,
     true}; t0+3600000 -> None. Falsifier: > instead
     of >=, or a refreshed start, retries at the
     exact hour.
     (D30-start-not-refreshed) ENOTFOUND at t0,
     t0+1800000 -> Some {4000, true}, then
     t0+3600000 -> None. Falsifier: restamping on
     each unreachable failure keeps the window open.
     (D30-general-survives-expiry) after expiry, a
     retryable provider failure -> Some {2000, true}
     (general index 0, unreachable spent none).
     Falsifier: expiry poisoning the whole state, or
     unreachable spending general allowance. *)
  let decide_d30 state error =
    match Session_runner.retry_policy_decision state error with
    | Some d -> Some (d.Session_runner.delay_ms, d.Session_runner.retry)
    | None -> None
  in
  let unreachable_d30 =
    unreachable_error ~retryable:true "ENOTFOUND"
  in
  let now_d30 = ref 1_000_000 in
  let state_d30 =
    Session_runner.fresh_retry_state ~jitter:(fun () -> 1.0)
      ~now_ms:(fun () -> !now_d30) ()
  in
  check "D30-expiry-boundary first gap"
    (decide_d30 state_d30 unreachable_d30 = Some (2000, true));
  now_d30 := 1_000_000 + 3_599_999;
  check "D30-expiry-boundary inside window"
    (decide_d30 state_d30 unreachable_d30 = Some (4000, true));
  now_d30 := 1_000_000 + 3_600_000;
  check "D30-expiry-boundary exact hour none"
    (decide_d30 state_d30 unreachable_d30 = None);
  check "D30-general-survives-expiry"
    (decide_d30 state_d30 (failing_error "provider" "boom")
     = Some (2000, true));
  let now_d30 = ref 5_000_000 in
  let state_d30 =
    Session_runner.fresh_retry_state ~jitter:(fun () -> 1.0)
      ~now_ms:(fun () -> !now_d30) ()
  in
  check "D30-start-not-refreshed first gap"
    (decide_d30 state_d30 unreachable_d30 = Some (2000, true));
  now_d30 := 5_000_000 + 1_800_000;
  check "D30-start-not-refreshed half hour"
    (decide_d30 state_d30 unreachable_d30 = Some (4000, true));
  now_d30 := 5_000_000 + 3_600_000;
  check "D30-start-not-refreshed exact hour none"
    (decide_d30 state_d30 unreachable_d30 = None);

  (* ===== D31 cert refusal leaves retry state untouched =====
     Face: a certificate refusal mutates no retry state,
     policy-level, test-only, no product change
     (muse 89925 approved; recon sent 89908).
     retry_policy_decision checks is_certificate_failure
     first and returns None before the unreachable arm
     stamps unreachable_started_ms / increments
     unreachable_count, and before the general arm
     increments general/timeouts. D19 pins cert spellings
     through the drain, D26 cert precedence over an
     unreachable code in the drain; a drain ends at the
     refusal, so the state side effects are invisible
     there. Legs call retry_policy_decision directly
     with injected now_ms and jitter 1.0, as D30.
     (D31-window-not-stamped) cert ENOTFOUND at t0 ->
     None; plain ENOTFOUND at t0+3600000 -> Some
     {2000, true} (window starts at the second failure,
     count 0). Falsifier: stamping before the cert
     check makes the second failure expire (None, the
     D30 boundary).
     (D31-general-not-spent) cert at t0 -> None;
     provider failure -> Some {2000, true} (general
     index 0); provider again -> Some {4000, true}.
     Falsifier: cert spending general shifts both
     delays.
     (D31-count-not-spent) ENOTFOUND -> Some {2000,
     true}; cert ENOTFOUND -> None; ENOTFOUND -> Some
     {4000, true} (unreachable count 1, cert added
     none). Falsifier: cert incrementing
     unreachable_count gives 8000 on the third leg. *)
  let decide_d31 state error =
    match Session_runner.retry_policy_decision state error with
    | Some d -> Some (d.Session_runner.delay_ms, d.Session_runner.retry)
    | None -> None
  in
  let cert_d31 =
    Session_runner.provider_error ~retryable:true
      ~code:"ENOTFOUND"
      {
        Message.type_ = "network";
        message = "self-signed certificate in chain";
        status = None;
        retryAfterMs = None;
      }
  in
  let unreachable_d31 =
    unreachable_error ~retryable:true "ENOTFOUND"
  in
  let now_d31 = ref 1_000_000 in
  let state_d31 =
    Session_runner.fresh_retry_state ~jitter:(fun () -> 1.0)
      ~now_ms:(fun () -> !now_d31) ()
  in
  check "D31-window-not-stamped cert none"
    (decide_d31 state_d31 cert_d31 = None);
  now_d31 := 1_000_000 + 3_600_000;
  check "D31-window-not-stamped plain starts window"
    (decide_d31 state_d31 unreachable_d31 = Some (2000, true));
  let state_d31 =
    Session_runner.fresh_retry_state ~jitter:(fun () -> 1.0)
      ~now_ms:(fun () -> !now_d31) ()
  in
  check "D31-general-not-spent cert none"
    (decide_d31 state_d31 cert_d31 = None);
  check "D31-general-not-spent provider index zero"
    (decide_d31 state_d31 (failing_error "provider" "boom")
     = Some (2000, true));
  check "D31-general-not-spent provider index one"
    (decide_d31 state_d31 (failing_error "provider" "boom")
     = Some (4000, true));
  let state_d31 =
    Session_runner.fresh_retry_state ~jitter:(fun () -> 1.0)
      ~now_ms:(fun () -> !now_d31) ()
  in
  check "D31-count-not-spent first gap"
    (decide_d31 state_d31 unreachable_d31 = Some (2000, true));
  check "D31-count-not-spent cert none"
    (decide_d31 state_d31 cert_d31 = None);
  check "D31-count-not-spent second gap"
    (decide_d31 state_d31 unreachable_d31 = Some (4000, true));

  (* ===== D32 unproposed unreachable spends general =====
     Face: a retryable=false unreachable failure spends
     the general schedule, stamps no one-hour window and
     spends no unreachable count, policy-level, test-only,
     no product change (muse 89954 approved; recon sent
     89941). retry_policy_decision enters the unreachable
     arm only when retryable && is_unreachable; an
     unproposed ENOTFOUND falls to the general arm
     (general+1, decision retry=false, hook may still
     flip it), as the policy comment states. D14-ctl
     pins the drain outcome only; the drain ends there,
     so the state spending is invisible. D31 pins the
     mirror image for cert (spends nothing). Legs call
     retry_policy_decision directly with injected now_ms
     and jitter 1.0, as D30/D31.
     (D32-general-spent) non-retryable ENOTFOUND -> Some
     {2000, false}; provider -> Some {4000, true}
     (general index 1); provider -> Some {8000, true}.
     Falsifier: routing unproposed unreachable to its
     own arm, or spending nothing, shifts provider to
     2000.
     (D32-window-not-stamped) non-retryable ENOTFOUND
     at t0 -> Some {2000, false}; retryable ENOTFOUND
     at t0+3600000 -> Some {2000, true} (window starts
     at the second failure, count 0). Falsifier:
     stamping on the unproposed failure makes the
     second expire (None, the D30 boundary).
     (D32-count-not-spent) retryable ENOTFOUND -> Some
     {2000, true}; non-retryable ENOTFOUND -> Some
     {2000, false} (general index 0); retryable
     ENOTFOUND -> Some {4000, true} (count 1).
     Falsifier: unproposed incrementing
     unreachable_count gives 8000 on the third leg.
     (D32-cap) provider x10 (general=10), then
     non-retryable ENOTFOUND -> None (general cap; the
     unreachable arm needs retryable), while D25 shows
     retryable ENOTFOUND still proposes past the cap.
     Falsifier: cap checked after unreachable routing
     regardless of retryable gives Some. *)
  let decide_d32 state error =
    match Session_runner.retry_policy_decision state error with
    | Some d -> Some (d.Session_runner.delay_ms, d.Session_runner.retry)
    | None -> None
  in
  let unproposed_d32 =
    unreachable_error ~retryable:false "ENOTFOUND"
  in
  let unreachable_d32 =
    unreachable_error ~retryable:true "ENOTFOUND"
  in
  let now_d32 = ref 1_000_000 in
  let fresh_d32 () =
    Session_runner.fresh_retry_state ~jitter:(fun () -> 1.0)
      ~now_ms:(fun () -> !now_d32) ()
  in
  let state_d32 = fresh_d32 () in
  check "D32-general-spent unproposed index zero"
    (decide_d32 state_d32 unproposed_d32 = Some (2000, false));
  check "D32-general-spent provider index one"
    (decide_d32 state_d32 (failing_error "provider" "boom")
     = Some (4000, true));
  check "D32-general-spent provider index two"
    (decide_d32 state_d32 (failing_error "provider" "boom")
     = Some (8000, true));
  let state_d32 = fresh_d32 () in
  check "D32-window-not-stamped unproposed at t0"
    (decide_d32 state_d32 unproposed_d32 = Some (2000, false));
  now_d32 := 1_000_000 + 3_600_000;
  check "D32-window-not-stamped plain starts window"
    (decide_d32 state_d32 unreachable_d32 = Some (2000, true));
  let state_d32 = fresh_d32 () in
  check "D32-count-not-spent first gap"
    (decide_d32 state_d32 unreachable_d32 = Some (2000, true));
  check "D32-count-not-spent unproposed general zero"
    (decide_d32 state_d32 unproposed_d32 = Some (2000, false));
  check "D32-count-not-spent second gap"
    (decide_d32 state_d32 unreachable_d32 = Some (4000, true));
  let state_d32 = fresh_d32 () in
  for _ = 1 to 10 do
    ignore (decide_d32 state_d32 (failing_error "provider" "boom"))
  done;
  check "D32-cap unproposed none past general cap"
    (decide_d32 state_d32 unproposed_d32 = None);

  (* ===== D33 exact jitter scaling =====
     Face: exact jitter scaling at policy level, test-only,
     no product change (muse 89983 approved; recon sent
     89976). D28-D32 inject jitter 1.0; drain legs pin
     only the in_jitter range x[0.8,1.2]. Exact ceil,
     general no-recap, unreachable recap and
     jitter-before-retry-after-max are unpinned exactly.
     Source sr_retry_delay_ms (base 2000<<index, index>=3
     base 10000, ceil(base*jitter), retry-after max after
     jitter, bounded 900000), sr_unreachable_delay_ms
     (base 2000<<count, count>=4 base 30000, ceil, recap
     30000). Legs call retry_policy_decision directly
     with injected jitter and fixed now_ms, as D30-D32.
     (D33-general-no-recap) jitter 1.2 provider x4 ->
     2400/4800/9600/12000. Falsifier: recap at 10000.
     (D33-ceil-fraction) jitter 0.8001 provider -> 1601
     (2000*0.8001=1600.2). Falsifier: trunc/floor 1600.
     (D33-unreachable-recap) jitter 1.2 ENOTFOUND x5 ->
     2400/4800/9600/19200/30000 (count 4: 36000 recap).
     Falsifier: no recap 36000.
     (D33-retry-after-vs-jitter) jitter 1.2 rate-limit
     retry_after 2000 -> 2400; fresh retry_after 3000
     -> 3000. Falsifier: jitter after max gives 3600
     on the second leg. *)
  let decide_d33 state error =
    match Session_runner.retry_policy_decision state error with
    | Some d -> Some (d.Session_runner.delay_ms, d.Session_runner.retry)
    | None -> None
  in
  let fresh_d33 jitter =
    Session_runner.fresh_retry_state ~jitter:(fun () -> jitter)
      ~now_ms:(fun () -> 1_000_000) ()
  in
  let state_d33 = fresh_d33 1.2 in
  check "D33-general-no-recap index zero"
    (decide_d33 state_d33 (failing_error "provider" "boom")
     = Some (2400, true));
  check "D33-general-no-recap index one"
    (decide_d33 state_d33 (failing_error "provider" "boom")
     = Some (4800, true));
  check "D33-general-no-recap index two"
    (decide_d33 state_d33 (failing_error "provider" "boom")
     = Some (9600, true));
  check "D33-general-no-recap index three capped base"
    (decide_d33 state_d33 (failing_error "provider" "boom")
     = Some (12000, true));
  let state_d33 = fresh_d33 0.8001 in
  check "D33-ceil-fraction"
    (decide_d33 state_d33 (failing_error "provider" "boom")
     = Some (1601, true));
  let state_d33 = fresh_d33 1.2 in
  let unreachable_d33 =
    unreachable_error ~retryable:true "ENOTFOUND"
  in
  check "D33-unreachable-recap count zero"
    (decide_d33 state_d33 unreachable_d33 = Some (2400, true));
  check "D33-unreachable-recap count one"
    (decide_d33 state_d33 unreachable_d33 = Some (4800, true));
  check "D33-unreachable-recap count two"
    (decide_d33 state_d33 unreachable_d33 = Some (9600, true));
  check "D33-unreachable-recap count three"
    (decide_d33 state_d33 unreachable_d33 = Some (19200, true));
  check "D33-unreachable-recap count four recapped"
    (decide_d33 state_d33 unreachable_d33 = Some (30000, true));
  let state_d33 = fresh_d33 1.2 in
  check "D33-retry-after-vs-jitter below jittered"
    (decide_d33 state_d33 (retry_after_error "rate-limit" 2_000)
     = Some (2400, true));
  let state_d33 = fresh_d33 1.2 in
  check "D33-retry-after-vs-jitter above jittered"
    (decide_d33 state_d33 (retry_after_error "rate-limit" 3_000)
     = Some (3000, true));

  (* ===== D34 timeouts=4 gate across arms =====
     Face: timeouts=4 gate across arms, policy-level,
     test-only, no product change (muse 90046 continue
     D34; recon sent 90043). D28 pins gate-at-three in
     drain (timeouts=4 unreachable there: the fourth
     timeout settles first); par20 pins timeout x4 retry
     flags [T,T,T,F] only. Unpinned: exact delays,
     provider after timeouts=4, unreachable count
     spending while retry=false, non-retryable timeout
     spending timeouts. Source retry_policy_decision:
     general arm general+1, timeouts+1 iff
     type_="timeout" (retryable or not), retry =
     retryable && timeouts<=3; unreachable arm count+1
     and waited+=delay before retry = timeouts<=3.
     Legs call retry_policy_decision directly with
     jitter 1.0 and fixed now_ms, as D30-D33.
     (D34-general-poisoned) timeout x4 ->
     (2000,T)(4000,T)(8000,T)(10000,F); provider ->
     (10000,F) general index 4. Falsifier: gate only
     on timeout type gives provider T.
     (D34-unreachable-spends) timeout x4, then
     ENOTFOUND x2 -> (2000,F)(4000,F). Falsifier: not
     incrementing count when retry=false gives second
     2000; gate missing gives T.
     (D34-unproposed-timeout-spends) non-retryable
     timeout x3 -> (2000,F)(4000,F)(8000,F), provider
     -> (10000,T) timeouts=3; fresh non-retryable
     timeout x4 -> provider (10000,F). Falsifier: only
     retryable timeouts increment gives T on last leg. *)
  let decide_d34 state error =
    match Session_runner.retry_policy_decision state error with
    | Some d -> Some (d.Session_runner.delay_ms, d.Session_runner.retry)
    | None -> None
  in
  let fresh_d34 () =
    Session_runner.fresh_retry_state ~jitter:(fun () -> 1.0)
      ~now_ms:(fun () -> 1_000_000) ()
  in
  let timeout_d34 = failing_error "timeout" "timed out" in
  let unproposed_timeout_d34 =
    Session_runner.provider_error ~retryable:false
      {
        Message.type_ = "timeout";
        message = "timed out";
        status = None;
        retryAfterMs = None;
      }
  in
  let state_d34 = fresh_d34 () in
  check "D34-general-poisoned timeout one"
    (decide_d34 state_d34 timeout_d34 = Some (2000, true));
  check "D34-general-poisoned timeout two"
    (decide_d34 state_d34 timeout_d34 = Some (4000, true));
  check "D34-general-poisoned timeout three"
    (decide_d34 state_d34 timeout_d34 = Some (8000, true));
  check "D34-general-poisoned timeout four gate"
    (decide_d34 state_d34 timeout_d34 = Some (10000, false));
  check "D34-general-poisoned provider after gate"
    (decide_d34 state_d34 (failing_error "provider" "boom")
     = Some (10000, false));
  let state_d34 = fresh_d34 () in
  for _ = 1 to 4 do
    ignore (decide_d34 state_d34 timeout_d34)
  done;
  let unreachable_d34 =
    unreachable_error ~retryable:true "ENOTFOUND"
  in
  check "D34-unreachable-spends first gap gate"
    (decide_d34 state_d34 unreachable_d34 = Some (2000, false));
  check "D34-unreachable-spends second gap count spent"
    (decide_d34 state_d34 unreachable_d34 = Some (4000, false));
  let state_d34 = fresh_d34 () in
  check "D34-unproposed-timeout-spends one"
    (decide_d34 state_d34 unproposed_timeout_d34
     = Some (2000, false));
  check "D34-unproposed-timeout-spends two"
    (decide_d34 state_d34 unproposed_timeout_d34
     = Some (4000, false));
  check "D34-unproposed-timeout-spends three"
    (decide_d34 state_d34 unproposed_timeout_d34
     = Some (8000, false));
  check "D34-unproposed-timeout-spends provider at three"
    (decide_d34 state_d34 (failing_error "provider" "boom")
     = Some (10000, true));
  let state_d34 = fresh_d34 () in
  for _ = 1 to 4 do
    ignore (decide_d34 state_d34 unproposed_timeout_d34)
  done;
  check "D34-unproposed-timeout-spends provider past gate"
    (decide_d34 state_d34 (failing_error "provider" "boom")
     = Some (10000, false));

  (* ===== D35 refusal arms leave retry state untouched =====
     Face: refusal arms untouched, policy-level, test-only,
     no product change (muse 90082 approved; recon sent
     90077). D31 pins cert refusal untouched. Source
     retry_policy_decision: unreachable expiry returns None
     before count/waited increment and without restamping
     started; general>=10 returns None before general and
     timeouts increment. Unpinned: cap refusal spending
     timeouts (state invisible in drain legs), expiry
     refusal spending unreachable_count or restamping
     started, unreachable arm still served at general cap.
     Legs call retry_policy_decision directly, jitter 1.0,
     injected now, as D30-D34.
     (D35-cap-refusal-untouched) provider x10 exact ->
     provider None, timeout x4 None, ENOTFOUND (2000,T).
     Falsifier: timeouts incremented before cap check ->
     ENOTFOUND (2000,F) by the D34 gate.
     (D35-expiry-refusal-untouched) ENOTFOUND t0 (2000,T);
     t0+3600000 None; t0+3599999 (4000,T) count still 1;
     t0+3600000 None again. Falsifier: count spent on
     expiry refusal -> 8000; started restamped at expiry
     -> second expiry probe Some (8000,T).
     (D35-cap-after-expiry-order) ENOTFOUND t0 (2000,T),
     provider x10 to cap, t0+3599999 ENOTFOUND (4000,T)
     at cap; t0+3600000 ENOTFOUND None; provider None;
     timeout None. Falsifier: cap checked before the
     unreachable arm -> in-window ENOTFOUND None. *)
  let decide_d35 state error =
    match Session_runner.retry_policy_decision state error with
    | Some d -> Some (d.Session_runner.delay_ms, d.Session_runner.retry)
    | None -> None
  in
  let provider_d35 = failing_error "provider" "boom" in
  let timeout_d35 = failing_error "timeout" "timed out" in
  let unreachable_d35 = unreachable_error ~retryable:true "ENOTFOUND" in
  let now_d35 = ref 1_000_000 in
  let fresh_d35 () =
    Session_runner.fresh_retry_state ~jitter:(fun () -> 1.0)
      ~now_ms:(fun () -> !now_d35) ()
  in
  let to_cap_d35 state =
    List.init 10 (fun _ -> decide_d35 state provider_d35)
  in
  let cap_delays_d35 =
    [
      Some (2000, true);
      Some (4000, true);
      Some (8000, true);
      Some (10000, true);
      Some (10000, true);
      Some (10000, true);
      Some (10000, true);
      Some (10000, true);
      Some (10000, true);
      Some (10000, true);
    ]
  in
  let state_d35 = fresh_d35 () in
  check "D35-cap-refusal-untouched provider ten exact"
    (to_cap_d35 state_d35 = cap_delays_d35);
  check "D35-cap-refusal-untouched provider refused"
    (decide_d35 state_d35 provider_d35 = None);
  check "D35-cap-refusal-untouched timeouts refused"
    (List.init 4 (fun _ -> decide_d35 state_d35 timeout_d35)
     = [ None; None; None; None ]);
  check "D35-cap-refusal-untouched unreachable still retries"
    (decide_d35 state_d35 unreachable_d35 = Some (2000, true));
  now_d35 := 1_000_000;
  let state_d35 = fresh_d35 () in
  check "D35-expiry-refusal-untouched first gap"
    (decide_d35 state_d35 unreachable_d35 = Some (2000, true));
  now_d35 := 1_000_000 + 3_600_000;
  check "D35-expiry-refusal-untouched expiry refused"
    (decide_d35 state_d35 unreachable_d35 = None);
  now_d35 := 1_000_000 + 3_599_999;
  check "D35-expiry-refusal-untouched count unspent"
    (decide_d35 state_d35 unreachable_d35 = Some (4000, true));
  now_d35 := 1_000_000 + 3_600_000;
  check "D35-expiry-refusal-untouched started not restamped"
    (decide_d35 state_d35 unreachable_d35 = None);
  now_d35 := 1_000_000;
  let state_d35 = fresh_d35 () in
  check "D35-cap-after-expiry-order first gap"
    (decide_d35 state_d35 unreachable_d35 = Some (2000, true));
  check "D35-cap-after-expiry-order provider ten exact"
    (to_cap_d35 state_d35 = cap_delays_d35);
  now_d35 := 1_000_000 + 3_599_999;
  check "D35-cap-after-expiry-order unreachable at cap"
    (decide_d35 state_d35 unreachable_d35 = Some (4000, true));
  now_d35 := 1_000_000 + 3_600_000;
  check "D35-cap-after-expiry-order expiry refused"
    (decide_d35 state_d35 unreachable_d35 = None);
  check "D35-cap-after-expiry-order provider refused"
    (decide_d35 state_d35 provider_d35 = None);
  check "D35-cap-after-expiry-order timeout refused"
    (decide_d35 state_d35 timeout_d35 = None);

  (* ===== D36 unreachable window anchoring under clock movement =====
     Face: window anchoring, policy-level, test-only, no
     product change (muse 90103 approved; recon sent
     90099). Source retry_policy_decision:
     unreachable_started_ms is stamped only on entering
     the retryable-unreachable arm when None; expiry is
     now-started>=3600000, signed subtraction, no clamp,
     abs or restamp; the general arm never touches
     started. D30 pins the expiry boundary and start not
     refreshed forward; D35 pins refusal arms untouched.
     Unpinned: general failures before the first proposed
     unreachable, clock regression inside the window.
     Legs call retry_policy_decision directly, jitter 1.0,
     injected now, as D30-D35.
     (D36-general-first-anchor) provider t0 (2000,T),
     timeout t0 (4000,T), ENOTFOUND t0+3600000 (2000,T),
     t0+7199999 (4000,T), t0+7200000 None. Falsifier:
     window stamped at creation or first general failure
     -> ENOTFOUND at t0+3600000 expires None.
     (D36-clock-regression-inside) ENOTFOUND t0 (2000,T);
     t0-3600000 ENOTFOUND (4000,T), negative elapsed
     neither expires nor restamps; t0+3599999 (8000,T)
     count two; t0+3600000 None. Falsifier: abs(elapsed)
     expiry -> second leg None; restamp to regressed now
     -> third leg None (elapsed 7199999).
     (D36-anchor-earlier-than-prior) provider t0+7200000
     (2000,T); ENOTFOUND t0 (2000,T), anchor is the
     first-proposed instant even when earlier than prior
     failures; t0+3599999 (4000,T); t0+3600000 None.
     Falsifier: anchor clamped to latest seen time ->
     second and third legs None. *)
  let decide_d36 state error =
    match Session_runner.retry_policy_decision state error with
    | Some d -> Some (d.Session_runner.delay_ms, d.Session_runner.retry)
    | None -> None
  in
  let provider_d36 = failing_error "provider" "boom" in
  let timeout_d36 = failing_error "timeout" "timed out" in
  let unreachable_d36 = unreachable_error ~retryable:true "ENOTFOUND" in
  let now_d36 = ref 1_000_000 in
  let fresh_d36 () =
    Session_runner.fresh_retry_state ~jitter:(fun () -> 1.0)
      ~now_ms:(fun () -> !now_d36) ()
  in
  let state_d36 = fresh_d36 () in
  check "D36-general-first-anchor provider first"
    (decide_d36 state_d36 provider_d36 = Some (2000, true));
  check "D36-general-first-anchor timeout second"
    (decide_d36 state_d36 timeout_d36 = Some (4000, true));
  now_d36 := 1_000_000 + 3_600_000;
  check "D36-general-first-anchor window starts at first unreachable"
    (decide_d36 state_d36 unreachable_d36 = Some (2000, true));
  now_d36 := 1_000_000 + 7_199_999;
  check "D36-general-first-anchor inside window"
    (decide_d36 state_d36 unreachable_d36 = Some (4000, true));
  now_d36 := 1_000_000 + 7_200_000;
  check "D36-general-first-anchor expiry from anchor"
    (decide_d36 state_d36 unreachable_d36 = None);
  now_d36 := 1_000_000;
  let state_d36 = fresh_d36 () in
  check "D36-clock-regression-inside first gap"
    (decide_d36 state_d36 unreachable_d36 = Some (2000, true));
  now_d36 := 1_000_000 - 3_600_000;
  check "D36-clock-regression-inside negative elapsed retries"
    (decide_d36 state_d36 unreachable_d36 = Some (4000, true));
  now_d36 := 1_000_000 + 3_599_999;
  check "D36-clock-regression-inside anchor not restamped"
    (decide_d36 state_d36 unreachable_d36 = Some (8000, true));
  now_d36 := 1_000_000 + 3_600_000;
  check "D36-clock-regression-inside expiry"
    (decide_d36 state_d36 unreachable_d36 = None);
  now_d36 := 1_000_000 + 7_200_000;
  let state_d36 = fresh_d36 () in
  check "D36-anchor-earlier-than-prior provider late"
    (decide_d36 state_d36 provider_d36 = Some (2000, true));
  now_d36 := 1_000_000;
  check "D36-anchor-earlier-than-prior anchor at first unreachable"
    (decide_d36 state_d36 unreachable_d36 = Some (2000, true));
  now_d36 := 1_000_000 + 3_599_999;
  check "D36-anchor-earlier-than-prior inside window"
    (decide_d36 state_d36 unreachable_d36 = Some (4000, true));
  now_d36 := 1_000_000 + 3_600_000;
  check "D36-anchor-earlier-than-prior expiry"
    (decide_d36 state_d36 unreachable_d36 = None);

  (* ===== D37 jitter-sequence consumption by refusal arms =====
     Face: jitter consumption, policy-level, test-only, no
     product change (muse 90127 approved; recon sent
     90123). Source retry_policy_decision: cert refusal
     returns None before any delay computation; unreachable
     expiry returns None before unreachable_delay_ms;
     general>=10 returns None before retry_delay_ms. Each
     served arm calls state.jitter exactly once, including
     when the retry-after floor wins the max. D31/D35 pin
     refusal arms leave counters/window untouched with
     constant jitter 1.0; D33 pins exact scaling.
     Unpinned: whether refusals consume a jitter draw
     (observable only with a sequence jitter), and
     exactly-once consumption on the floor leg.
     Legs: fresh_retry_state, sequence jitter popped per
     call (default 1.0 when exhausted), injected now.
     (D37-cert-no-consume) seq [1.2;1.0]; cert ENOTFOUND
     None; provider (2400,T) idx0 2000x1.2; provider
     (4000,T) idx1 4000x1.0. Falsifier: cert drawing
     jitter -> first provider 2000.
     (D37-expiry-no-consume) seq [1.2;1.0;1.2]; ENOTFOUND
     t0 (2400,T); t0+3600000 None; t0+3599999 ENOTFOUND
     (4000,T) count1 4000x1.0. Falsifier: expiry drawing
     -> 4800.
     (D37-floor-exactly-one) seq [1.2;0.8;1.0] rate-limit
     retryAfterMs=60000 (60000,T); provider (3200,T) idx1
     4000x0.8. Falsifiers: zero draws on floor leg ->
     4800; two draws -> 4000.
     (D37-cap-no-consume) seq ten 1.0 then [1.2;1.0]:
     provider x10 2000/4000/8000/10000x7; provider None
     at cap; ENOTFOUND (2400,T) count0 2000x1.2.
     Falsifier: cap refusal drawing -> ENOTFOUND 2000. *)
  let decide_d37 state error =
    match Session_runner.retry_policy_decision state error with
    | Some d -> Some (d.Session_runner.delay_ms, d.Session_runner.retry)
    | None -> None
  in
  let seq_jitter_d37 seq =
    let rest = ref seq in
    fun () ->
      match !rest with
      | x :: xs ->
          rest := xs;
          x
      | [] -> 1.0
  in
  let cert_d37 =
    Session_runner.provider_error ~retryable:true
      ~code:"ENOTFOUND"
      {
        Message.type_ = "network";
        message = "self-signed certificate in chain";
        status = None;
        retryAfterMs = None;
      }
  in
  let provider_d37 = failing_error "provider" "boom" in
  let unreachable_d37 =
    unreachable_error ~retryable:true "ENOTFOUND"
  in
  let rate_limit_d37 =
    Session_runner.provider_error ~retryable:true
      {
        Message.type_ = "rate-limit";
        message = "slow down";
        status = None;
        retryAfterMs = Some 60_000;
      }
  in
  let now_d37 = ref 1_000_000 in
  let fresh_d37 seq =
    Session_runner.fresh_retry_state
      ~jitter:(seq_jitter_d37 seq)
      ~now_ms:(fun () -> !now_d37) ()
  in
  let state_d37 = fresh_d37 [ 1.2; 1.0 ] in
  check "D37-cert-no-consume cert none"
    (decide_d37 state_d37 cert_d37 = None);
  check "D37-cert-no-consume provider first draw"
    (decide_d37 state_d37 provider_d37 = Some (2400, true));
  check "D37-cert-no-consume provider second draw"
    (decide_d37 state_d37 provider_d37 = Some (4000, true));
  now_d37 := 1_000_000;
  let state_d37 = fresh_d37 [ 1.2; 1.0; 1.2 ] in
  check "D37-expiry-no-consume first gap"
    (decide_d37 state_d37 unreachable_d37 = Some (2400, true));
  now_d37 := 1_000_000 + 3_600_000;
  check "D37-expiry-no-consume expiry none"
    (decide_d37 state_d37 unreachable_d37 = None);
  now_d37 := 1_000_000 + 3_599_999;
  check "D37-expiry-no-consume second draw intact"
    (decide_d37 state_d37 unreachable_d37 = Some (4000, true));
  now_d37 := 1_000_000;
  let state_d37 = fresh_d37 [ 1.2; 0.8; 1.0 ] in
  check "D37-floor-exactly-one floor wins"
    (decide_d37 state_d37 rate_limit_d37 = Some (60_000, true));
  check "D37-floor-exactly-one one draw spent"
    (decide_d37 state_d37 provider_d37 = Some (3200, true));
  let state_d37 =
    fresh_d37
      [ 1.0; 1.0; 1.0; 1.0; 1.0; 1.0; 1.0; 1.0; 1.0; 1.0; 1.2; 1.0 ]
  in
  check "D37-cap-no-consume gap0"
    (decide_d37 state_d37 provider_d37 = Some (2000, true));
  check "D37-cap-no-consume gap1"
    (decide_d37 state_d37 provider_d37 = Some (4000, true));
  check "D37-cap-no-consume gap2"
    (decide_d37 state_d37 provider_d37 = Some (8000, true));
  List.iter
    (fun i ->
      check
        ("D37-cap-no-consume capped gap " ^ string_of_int i)
        (decide_d37 state_d37 provider_d37 = Some (10_000, true)))
    [ 3; 4; 5; 6; 7; 8; 9 ];
  check "D37-cap-no-consume cap none"
    (decide_d37 state_d37 provider_d37 = None);
  check "D37-cap-no-consume unreachable draw intact"
    (decide_d37 state_d37 unreachable_d37 = Some (2400, true));

  (* ===== D38 certificate pattern-list remainder =====
     Face: cert pattern remainder + substring/boundary
     semantics, policy-level, test-only, no product
     change (muse 90184 approved; recon sent 90174).
     Source is_certificate_failure: network-class gate
     AND contains_ci (code ^ " " ^ message) over 17
     patterns. Pinned earlier: CERT_HAS_EXPIRED (D19),
     self-signed certificate message (D11/D16/D19),
     non-network gate (D19), state untouched
     (D31/D35), jitter no-consume (D37).
     Unpinned: the other code patterns, message
     phrases, substring (not token) matching,
     code/message join-boundary matching, near-miss
     non-matches. A dropped/renamed pattern or a
     token-match refactor passes every current gate
     while silently retrying cert failures.
     Legs: fresh_retry_state jitter 1.0, network
     retryable; each refusal then provider -> (2000,T)
     proving state untouched.
     (D38-code-patterns) 11 codes, generic message,
     all None. Falsifier: any Some = pattern lost.
     (D38-message-phrases) 5 phrases, no code, all
     None incl. mixed case and space variant.
     (D38-substring-boundary) XUNKNOWN_CAY None
     (substring, not token); code "certificate
     verify" + message "failed" None (single-space
     join completes the phrase).
     (D38-near-miss) message "certificate" alone,
     code ERR_CERT (no trailing underscore), code
     UNKNOWN_C -> general arm (2000,T) each. *)
  let decide_d38 state error =
    match Session_runner.retry_policy_decision state error with
    | Some d -> Some (d.Session_runner.delay_ms, d.Session_runner.retry)
    | None -> None
  in
  let fresh_d38 () =
    Session_runner.fresh_retry_state ~jitter:(fun () -> 1.0)
      ~now_ms:(fun () -> 1_000_000) ()
  in
  let cert_err_d38 ?code message =
    Session_runner.provider_error ~retryable:true ?code
      {
        Message.type_ = "network";
        message;
        status = None;
        retryAfterMs = None;
      }
  in
  let provider_d38 = failing_error "provider" "boom" in
  let refuse_d38 name error =
    let state = fresh_d38 () in
    check (name ^ " none") (decide_d38 state error = None);
    check (name ^ " state untouched")
      (decide_d38 state provider_d38 = Some (2000, true))
  in
  List.iter
    (fun code ->
      refuse_d38 ("D38-code-patterns " ^ code)
        (cert_err_d38 ~code "tls handshake failed"))
    [
      "ERR_CERT_AUTHORITY_INVALID";
      "ERR_TLS_CERT_ALTNAME_INVALID";
      "DEPTH_ZERO_SELF_SIGNED_CERT";
      "SELF_SIGNED_CERT_IN_CHAIN";
      "UNABLE_TO_VERIFY_LEAF_SIGNATURE";
      "UNABLE_TO_GET_ISSUER_CERT";
      "CERT_NOT_YET_VALID";
      "CERT_SIGNATURE_FAILURE";
      "CERT_REVOKED";
      "HOSTNAME_MISMATCH";
      "UNKNOWN_CA";
    ];
  List.iteri
    (fun i message ->
      refuse_d38
        ("D38-message-phrases " ^ string_of_int i)
        (cert_err_d38 message))
    [
      "certificate verify failed";
      "certificate chain verification failed";
      "certificate does not match host";
      "self signed certificate";
      "CeRtIfIcAtE VeRiFy FaIlEd";
    ];
  refuse_d38 "D38-substring XUNKNOWN_CAY"
    (cert_err_d38 ~code:"XUNKNOWN_CAY" "tls handshake failed");
  refuse_d38 "D38-join-boundary"
    (cert_err_d38 ~code:"certificate verify" "failed");
  List.iteri
    (fun i error ->
      check
        ("D38-near-miss " ^ string_of_int i)
        (decide_d38 (fresh_d38 ()) error = Some (2000, true)))
    [
      cert_err_d38 "certificate";
      cert_err_d38 ~code:"ERR_CERT" "tls handshake failed";
      cert_err_d38 ~code:"UNKNOWN_C" "tls handshake failed";
    ];

  (* ===== D39 not_run remainder =====
     Face: not_run remainder semantics, policy-level,
     test-only, no product change (muse 90217 approved;
     recon sent 90215). Source not_run: x-should-retry
     decides outright only when http status >= 400 and
     value exactly true/false; else rate-limit spellings
     always, internal spellings only status 503/529,
     network spellings only delivery not-sent or code
     in [ECONNREFUSED; ENOTFOUND; EAI_AGAIN].
     Pinned earlier: par66 core matrix, par66fix
     provider.transport + ECONNREFUSED.
     Unpinned: hint gate boundary, non-exact values,
     duplicate first-wins, header-name case,
     provider.rate-limit, 529 arms, internal None/502,
     ENOTFOUND/EAI_AGAIN, excluded codes, delivery
     values, not-sent beating excluded code.
     Falsifier: any check flips = gate/spelling/code
     dropped or assoc order changed. *)
  let err_d39 ?code ?delivery ?http ?status type_ =
    Session_runner.provider_error ?code ?delivery ?http
      ~retryable:true
      { Message.type_; message = "m"; status; retryAfterMs = None }
  in
  let http_d39 status headers : Provider_error.http_context =
    { url = "https://api.example/v1"; status; headers }
  in
  let hint_d39 status value =
    http_d39 status [ ("x-should-retry", value) ]
  in
  check "D39-hint 399 ignored"
    (Session_runner.not_run
       (err_d39 ~http:(hint_d39 399 "false") "rate-limit"));
  check "D39-hint 400 decides"
    (not
       (Session_runner.not_run
          (err_d39 ~http:(hint_d39 400 "false") "rate-limit")));
  List.iter
    (fun value ->
      check ("D39-hint nonexact " ^ value)
        (not
           (Session_runner.not_run
              (err_d39 ~http:(hint_d39 400 value) "auth"))))
    [ "TRUE"; "1"; "" ];
  check "D39-hint dup false-first"
    (not
       (Session_runner.not_run
          (err_d39
             ~http:
               (http_d39 400
                  [ ("x-should-retry", "false");
                    ("x-should-retry", "true") ])
             "auth")));
  check "D39-hint dup true-first"
    (Session_runner.not_run
       (err_d39
          ~http:
            (http_d39 400
               [ ("x-should-retry", "true");
                 ("x-should-retry", "false") ])
          "auth"));
  check "D39-hint name case-sensitive"
    (not
       (Session_runner.not_run
          (err_d39
             ~http:(http_d39 400 [ ("X-Should-Retry", "true") ])
             "auth")));
  check "D39-spelling provider.rate-limit"
    (Session_runner.not_run (err_d39 "provider.rate-limit"));
  check "D39-internal 529"
    (Session_runner.not_run (err_d39 ~status:529 "internal"));
  check "D39-provider.internal 529"
    (Session_runner.not_run
       (err_d39 ~status:529 "provider.internal"));
  check "D39-provider.internal 503"
    (Session_runner.not_run
       (err_d39 ~status:503 "provider.internal"));
  check "D39-internal status none"
    (not (Session_runner.not_run (err_d39 "internal")));
  check "D39-internal 502"
    (not (Session_runner.not_run (err_d39 ~status:502 "internal")));
  List.iter
    (fun code ->
      check ("D39-network code " ^ code)
        (Session_runner.not_run (err_d39 ~code "network")))
    [ "ENOTFOUND"; "EAI_AGAIN" ];
  List.iter
    (fun code ->
      check ("D39-network excluded " ^ code)
        (not (Session_runner.not_run (err_d39 ~code "network"))))
    [ "ENETDOWN"; "EHOSTUNREACH"; "ECONNRESET" ];
  List.iter
    (fun delivery ->
      check ("D39-delivery " ^ delivery)
        (not
           (Session_runner.not_run
              (err_d39 ~delivery "network"))))
    [ "sent"; "unknown" ];
  check "D39-not-sent beats excluded code"
    (Session_runner.not_run
       (err_d39 ~delivery:"not-sent" ~code:"ENETUNREACH" "network"));
  check "D39-provider.transport EAI_AGAIN"
    (Session_runner.not_run
       (err_d39 ~code:"EAI_AGAIN" "provider.transport"));

  (* ===== D40 retry_one_shot remainder =====
     Face: retry_one_shot remainder semantics, policy-level,
     test-only, no product change (muse 90253 approved;
     recon sent 90249). Source retry_one_shot: fresh state,
     Ok passes through; Error e goes to the policy with
     retryable overwritten by not_run e; retry only on
     Some retry=true while retries < 3, sleeping delay_ms
     (recorded, never slept here); otherwise the original
     last error returns verbatim. Jitter is default random
     with no injection, so general/unreachable delays are
     ranges; the retry-after floor/cap is exact.
     Pinned earlier: par66 cap only (rate-limit always:
     4 attempts, 3 sleeps, Error); D39 not_run matrix.
     Unpinned: success after k failures and exactly at
     cap, retryable overwrite both ways, mixed sequence
     returning the stopping error, certificate arm ahead
     of not-run, retry-after exact through one-shot,
     unreachable-arm delay ranges through one-shot.
     Falsifier: any check flips = overwrite dropped, cap
     off by one, first error returned, or cert arm
     reordered. *)
  let err_d40 ?code ?retry_after ?(retryable = true)
      ?(message = "m") type_ =
    Session_runner.provider_error ?code ~retryable
      { Message.type_; message; status = None;
        retryAfterMs = retry_after }
  in
  let run_d40 script =
    let attempts = ref 0 in
    let sleeps = ref [] in
    let queue = ref script in
    let result =
      Session_runner.retry_one_shot
        ~sleep_ms:(fun ms -> sleeps := ms :: !sleeps)
        (fun () ->
          incr attempts;
          match !queue with
          | [] -> Ok "exhausted"
          | outcome :: rest ->
              queue := rest;
              outcome)
    in
    (!attempts, List.rev !sleeps, result)
  in
  let rl_d40 = Error (err_d40 "rate-limit") in
  (* success paths *)
  let attempts, sleeps, result = run_d40 [ Ok "v" ] in
  check "D40-ok first attempts" (attempts = 1);
  check "D40-ok first sleeps" (sleeps = []);
  check "D40-ok first value" (result = Ok "v");
  let attempts, sleeps, result =
    run_d40 [ rl_d40; rl_d40; Ok "v" ]
  in
  check "D40-ok after 2 attempts" (attempts = 3);
  check "D40-ok after 2 sleeps" (List.length sleeps = 2);
  check "D40-ok after 2 value" (result = Ok "v");
  let attempts, sleeps, result =
    run_d40 [ rl_d40; rl_d40; rl_d40; Ok "v" ]
  in
  check "D40-ok at cap attempts" (attempts = 4);
  check "D40-ok at cap sleeps" (List.length sleeps = 3);
  check "D40-ok at cap value" (result = Ok "v");
  (* stop paths: retryable overwritten by not_run *)
  let attempts, sleeps, result =
    run_d40
      [ Error
          (err_d40 ~retryable:true ~message:"auth-m" "auth");
        Ok "v" ]
  in
  check "D40-auth retryable attempts" (attempts = 1);
  check "D40-auth retryable sleeps" (sleeps = []);
  check "D40-auth retryable verbatim"
    (match result with
     | Error e ->
         e.Session_runner.error.Message.type_ = "auth"
         && e.Session_runner.error.Message.message = "auth-m"
     | Ok _ -> false);
  let attempts, sleeps, result =
    run_d40
      [ Error (err_d40 ~retryable:false "rate-limit"); Ok "v" ]
  in
  check "D40-rl unretryable attempts" (attempts = 2);
  check "D40-rl unretryable sleeps" (List.length sleeps = 1);
  check "D40-rl unretryable value" (result = Ok "v");
  let attempts, sleeps, result =
    run_d40
      [ rl_d40;
        Error (err_d40 ~message:"auth-second" "auth");
        Ok "v" ]
  in
  check "D40-mixed attempts" (attempts = 2);
  check "D40-mixed sleeps" (List.length sleeps = 1);
  check "D40-mixed returns stopping error"
    (match result with
     | Error e ->
         e.Session_runner.error.Message.message = "auth-second"
     | Ok _ -> false);
  let attempts, sleeps, result =
    run_d40
      [ Error
          (err_d40 ~code:"ECONNREFUSED"
             ~message:"certificate verify failed" "network");
        Ok "v" ]
  in
  check "D40-cert attempts" (attempts = 1);
  check "D40-cert sleeps" (sleeps = []);
  check "D40-cert error" (Result.is_error result);
  (* delay paths *)
  let rl_floor_d40 =
    Error (err_d40 ~retry_after:9_999_999 "rate-limit")
  in
  let attempts, sleeps, result =
    run_d40
      [ rl_floor_d40; rl_floor_d40; rl_floor_d40; rl_floor_d40 ]
  in
  check "D40-retry-after attempts" (attempts = 4);
  check "D40-retry-after sleeps exact"
    (sleeps = [ 900_000; 900_000; 900_000 ]);
  check "D40-retry-after error" (Result.is_error result);
  let dns_d40 =
    Error (err_d40 ~code:"ENOTFOUND" "network")
  in
  let attempts, sleeps, result =
    run_d40 [ dns_d40; dns_d40; dns_d40; dns_d40 ]
  in
  check "D40-unreachable attempts" (attempts = 4);
  check "D40-unreachable sleeps ranges"
    (match sleeps with
     | [ a; b; c ] ->
         a >= 1600 && a <= 2400 && b >= 3200 && b <= 4800
         && c >= 6400 && c <= 9600
     | _ -> false);
  check "D40-unreachable error" (Result.is_error result);

  (* D41 (muse 90279): Session_runner.plan remainder. Queued
     items interleaved among steers neither break the steered
     prompt run nor trigger control; steered Move alone wins
     over queued prompt; first queued item decides when no
     steered prompts (queued prompt shields queued control
     behind it, second queued control ignored). *)
  let item_d41 name kind delivery =
    { Session_runner.plan_id = "msg_" ^ name; kind; delivery }
  in
  let prompt_d41 name delivery =
    item_d41 name Session_runner.User delivery
  in
  let synthetic_d41 name delivery =
    item_d41 name Session_runner.Synthetic delivery
  in
  let compaction_d41 name delivery =
    item_d41 name Session_runner.Compaction delivery
  in
  let move_d41 name delivery =
    item_d41 name Session_runner.Move delivery
  in
  let reaches_d41 =
    [ Session_runner.Steer_reach; Session_runner.Control_reach;
      Session_runner.Input_reach ]
  in
  let ids_d41 items =
    List.map (fun i -> i.Session_runner.plan_id) items
  in
  let promote_ids_d41 pending reach =
    match Session_runner.plan pending reach with
    | Session_runner.Promote items -> Some (ids_d41 items)
    | _ -> None
  in
  let control_id_d41 pending reach =
    match Session_runner.plan pending reach with
    | Session_runner.Control item -> Some item.plan_id
    | _ -> None
  in
  (* leg 1: queued interleaved among steers *)
  List.iter
    (fun reach ->
      check "D41-interleave queued prompt ignored"
        (promote_ids_d41
           [ prompt_d41 "a" Steer; prompt_d41 "q" Queue;
             synthetic_d41 "b" Steer ]
           reach
         = Some [ "msg_a"; "msg_b" ]);
      check "D41-interleave queued compaction no control"
        (promote_ids_d41
           [ prompt_d41 "a" Steer; compaction_d41 "qc" Queue;
             synthetic_d41 "b" Steer ]
           reach
         = Some [ "msg_a"; "msg_b" ]))
    reaches_d41;
  (* leg 2: steered control vs prompts *)
  List.iter
    (fun reach ->
      check "D41-steered move alone over queued prompt"
        (control_id_d41
           [ move_d41 "m" Steer; prompt_d41 "q" Queue ] reach
         = Some "msg_m");
      check "D41-synthetic head before steered compaction"
        (control_id_d41
           [ synthetic_d41 "s" Steer; compaction_d41 "c" Steer ]
           reach
         = Some "msg_c");
      check "D41-prompts behind steered move not promoted"
        (promote_ids_d41
           [ synthetic_d41 "s" Steer; move_d41 "m" Steer;
             prompt_d41 "b" Steer ]
           reach
         = Some [ "msg_s" ]))
    reaches_d41;
  (* leg 3: first queued item decides *)
  check "D41-queued prompt shields queued compaction Input"
    (promote_ids_d41
       [ prompt_d41 "q1" Queue; compaction_d41 "qc" Queue ]
       Session_runner.Input_reach
     = Some [ "msg_q1" ]);
  check "D41-queued prompt shields compaction Steer parked"
    (Session_runner.plan
       [ prompt_d41 "q1" Queue; compaction_d41 "qc" Queue ]
       Session_runner.Steer_reach
     = Session_runner.Parked);
  check "D41-queued prompt shields compaction Control parked"
    (Session_runner.plan
       [ prompt_d41 "q1" Queue; compaction_d41 "qc" Queue ]
       Session_runner.Control_reach
     = Session_runner.Parked);
  check "D41-queued synthetic shields queued move Input"
    (promote_ids_d41
       [ synthetic_d41 "q1" Queue; move_d41 "qm" Queue ]
       Session_runner.Input_reach
     = Some [ "msg_q1" ]);
  check "D41-first queued control wins Control"
    (control_id_d41
       [ move_d41 "qm" Queue; compaction_d41 "qc" Queue ]
       Session_runner.Control_reach
     = Some "msg_qm");
  check "D41-first queued control wins Input"
    (control_id_d41
       [ move_d41 "qm" Queue; compaction_d41 "qc" Queue ]
       Session_runner.Input_reach
     = Some "msg_qm");
  check "D41-queued controls parked Steer"
    (Session_runner.plan
       [ move_d41 "qm" Queue; compaction_d41 "qc" Queue ]
       Session_runner.Steer_reach
     = Session_runner.Parked);

  (* D42 (muse 90306): Session_runner.set_delivery / steer /
     queue + promotable remainder. Steers win outright over
     queued items regardless of reach_queue; with no steers,
     reach_queue promotes only the queued head as a singleton.
     set_delivery is session-guarded: unknown and cross-session
     ids return false with no mutation. *)
  let store, runner, _requests =
    make_runner (fun _ -> Ok (text_turn "d42"))
  in
  let session = new_session store in
  let sid = Session.id session in
  let other = new_session store in
  let other_sid = Session.id other in
  let empty_session = new_session store in
  let admit_d42 session_id id delivery =
    match
      Session_runner.admit runner ~session_id ~id ~delivery id
    with
    | Ok _ -> true
    | Error _ -> false
  in
  let promotable_ids_d42 session_id reach_queue =
    List.map
      (fun (item : Session_runner.inbox_item) -> item.id)
      (Session_runner.promotable runner session_id ~reach_queue)
  in
  check "D42 admit a queue" (admit_d42 sid "msg_d42_a" Queue);
  check "D42 admit b queue" (admit_d42 sid "msg_d42_b" Queue);
  check "D42 admit c steer" (admit_d42 sid "msg_d42_c" Steer);
  (* leg 1: steer blocks queued even when queue is reachable *)
  check "D42 steer blocks queued reach"
    (promotable_ids_d42 sid true = [ "msg_d42_c" ]);
  check "D42 steer blocks queued no-reach"
    (promotable_ids_d42 sid false = [ "msg_d42_c" ]);
  (* leg 2: queue wrapper, then queued head singleton only *)
  check "D42 queue c true"
    (Session_runner.queue runner ~session_id:sid ~id:"msg_d42_c");
  check "D42 queued head singleton reach"
    (promotable_ids_d42 sid true = [ "msg_d42_a" ]);
  check "D42 queued none no-reach"
    (promotable_ids_d42 sid false = []);
  (* leg 3: steer wrapper, admission order among steers *)
  check "D42 steer b true"
    (Session_runner.steer runner ~session_id:sid ~id:"msg_d42_b");
  check "D42 single steer promotable"
    (promotable_ids_d42 sid true = [ "msg_d42_b" ]);
  check "D42 steer a true"
    (Session_runner.steer runner ~session_id:sid ~id:"msg_d42_a");
  check "D42 steers admission order"
    (promotable_ids_d42 sid false
     = [ "msg_d42_a"; "msg_d42_b" ]);
  (* leg 4: unknown / cross-session / idempotent set_delivery *)
  check "D42 set_delivery unknown false"
    (not
       (Session_runner.set_delivery runner ~session_id:sid
          ~id:"msg_d42_missing" Queue));
  check "D42 unknown leaves promotable unchanged"
    (promotable_ids_d42 sid false
     = [ "msg_d42_a"; "msg_d42_b" ]);
  check "D42 admit other queue"
    (admit_d42 other_sid "msg_d42_other" Queue);
  check "D42 set_delivery cross-session false"
    (not
       (Session_runner.set_delivery runner ~session_id:sid
          ~id:"msg_d42_other" Steer));
  check "D42 cross-session owner unchanged reach"
    (promotable_ids_d42 other_sid true = [ "msg_d42_other" ]);
  check "D42 cross-session owner unchanged no-reach"
    (promotable_ids_d42 other_sid false = []);
  check "D42 set_delivery same value idempotent"
    (Session_runner.set_delivery runner ~session_id:sid
       ~id:"msg_d42_a" Steer);
  check "D42 idempotent leaves promotable unchanged"
    (promotable_ids_d42 sid false
     = [ "msg_d42_a"; "msg_d42_b" ]);
  (* leg 5: empty / other-session-only inbox view *)
  check "D42 empty promotable reach"
    (promotable_ids_d42 (Session.id empty_session) true = []);
  check "D42 empty promotable no-reach"
    (promotable_ids_d42 (Session.id empty_session) false = []);

  (* D43 (muse 90326): Session_runner string codecs remainder.
     delivery words are exact lowercase, parsing is strict (no
     case-fold, trim, or prefix acceptance, and reach words
     control/input are not deliveries); Declined aliases to
     interrupted and No_work is hyphenated no-work. *)
  check "D43 delivery steer word"
    (Session_runner.delivery_to_string Session_runner.Steer
     = "steer");
  check "D43 delivery queue word"
    (Session_runner.delivery_to_string Session_runner.Queue
     = "queue");
  check "D43 delivery parse steer"
    (Session_runner.delivery_of_string "steer"
     = Some Session_runner.Steer);
  check "D43 delivery parse queue"
    (Session_runner.delivery_of_string "queue"
     = Some Session_runner.Queue);
  check "D43 delivery roundtrip steer"
    (Session_runner.delivery_of_string
       (Session_runner.delivery_to_string Session_runner.Steer)
     = Some Session_runner.Steer);
  check "D43 delivery roundtrip queue"
    (Session_runner.delivery_of_string
       (Session_runner.delivery_to_string Session_runner.Queue)
     = Some Session_runner.Queue);
  List.iter
    (fun bad ->
      check ("D43 delivery strict reject [" ^ bad ^ "]")
        (Session_runner.delivery_of_string bad = None))
    [ "Steer"; "QUEUE"; ""; " steer"; "queue "; "steerx";
      "control"; "input" ];
  check "D43 outcome succeeded"
    (Session_runner.outcome_to_string Session_runner.Succeeded
     = "succeeded");
  check "D43 outcome failed"
    (Session_runner.outcome_to_string
       (Session_runner.Failed (Message.error_of_message "d43"))
     = "failed");
  check "D43 outcome interrupted"
    (Session_runner.outcome_to_string Session_runner.Interrupted
     = "interrupted");
  check "D43 outcome declined aliases interrupted"
    (Session_runner.outcome_to_string Session_runner.Declined
     = "interrupted");
  check "D43 outcome busy"
    (Session_runner.outcome_to_string Session_runner.Busy = "busy");
  check "D43 outcome no-work hyphen"
    (Session_runner.outcome_to_string Session_runner.No_work
     = "no-work");
  check "D43 reach steer"
    (Session_runner.reach_to_string Session_runner.Steer_reach
     = "steer");
  check "D43 reach control"
    (Session_runner.reach_to_string Session_runner.Control_reach
     = "control");
  check "D43 reach input"
    (Session_runner.reach_to_string Session_runner.Input_reach
     = "input");

  (* D44 (muse 90351): Session_runner kind classification,
     inbox lookup, hooks default remainder. User/Synthetic are
     prompts, Compaction/Move controls, exact complements;
     find_inbox is by id alone across sessions (admit conflict
     detection depends on it); no_tool_hooks grants no host
     service and no codemode. *)
  let plan_d44 kind =
    { Session_runner.plan_id = "d44"; kind;
      delivery = Session_runner.Steer }
  in
  check "D44 user is prompt"
    (Session_runner.is_prompt (plan_d44 Session_runner.User));
  check "D44 synthetic is prompt"
    (Session_runner.is_prompt (plan_d44 Session_runner.Synthetic));
  check "D44 compaction is control"
    (Session_runner.is_control
       (plan_d44 Session_runner.Compaction));
  check "D44 move is control"
    (Session_runner.is_control (plan_d44 Session_runner.Move));
  List.iter
    (fun kind ->
      check "D44 prompt/control exact complements"
        (Session_runner.is_prompt (plan_d44 kind)
         <> Session_runner.is_control (plan_d44 kind)))
    [ Session_runner.User; Session_runner.Synthetic;
      Session_runner.Compaction; Session_runner.Move ];
  let store44, runner44, _requests44 =
    make_runner (fun _ -> Ok (text_turn "d44"))
  in
  let session44 = new_session store44 in
  let sid44 = Session.id session44 in
  let other44 = new_session store44 in
  let other_sid44 = Session.id other44 in
  check "D44 find_inbox empty none"
    (Session_runner.find_inbox runner44 "msg_d44_a" = None);
  check "D44 admit a"
    (match
       Session_runner.admit runner44 ~session_id:sid44
         ~id:"msg_d44_a" "hello d44"
     with
     | Ok _ -> true
     | Error _ -> false);
  check "D44 find_inbox hit same item"
    (match Session_runner.find_inbox runner44 "msg_d44_a" with
     | Some item ->
         item.Session_runner.id = "msg_d44_a"
         && item.Session_runner.session_id = sid44
         && item.Session_runner.text = "hello d44"
     | None -> false);
  check "D44 find_inbox unknown none"
    (Session_runner.find_inbox runner44 "msg_d44_missing" = None);
  check "D44 admit other"
    (match
       Session_runner.admit runner44 ~session_id:other_sid44
         ~id:"msg_d44_other" "other d44"
     with
     | Ok _ -> true
     | Error _ -> false);
  check "D44 find_inbox by id alone cross-session"
    (match Session_runner.find_inbox runner44 "msg_d44_other" with
     | Some item -> item.Session_runner.session_id = other_sid44
     | None -> false);
  let hooks44 = Session_runner.no_tool_hooks in
  check "D44 no_tool_hooks all handlers none"
    (hooks44.Session_runner.question_ask = None
     && hooks44.Session_runner.subagent_handler = None
     && hooks44.Session_runner.websearch_handler = None
     && hooks44.Session_runner.skill_resolve = None
     && hooks44.Session_runner.instruction_discover = None
     && hooks44.Session_runner.wait_handler = None
     && hooks44.Session_runner.cancel_handler = None
     && hooks44.Session_runner.env_secret_handler = None
     && hooks44.Session_runner.shell_env = None
     && hooks44.Session_runner.redactor = None
     && hooks44.Session_runner.namespace_handler = None
     && hooks44.Session_runner.media_handler = None
     && hooks44.Session_runner.cd_handler = None
     && hooks44.Session_runner.classify_handler = None
     && hooks44.Session_runner.todo_enabled = None);
  check "D44 no_tool_hooks full_codemode false"
    (not hooks44.Session_runner.full_codemode);

  (* D45 (muse 90371): Session_runner network-class / agent
     resolution / history-owner remainder. Both spellings are
     one network class, near-misses are not; agent_of defaults
     to build, resolves an explicit known id, and errors
     exactly on an unknown id; find_history_owner crosses
     sessions (admit id-conflict detection depends on it). *)
  check "D45 network class plain"
    (Session_runner.is_network_class "network");
  check "D45 network class provider transport"
    (Session_runner.is_network_class "provider.transport");
  List.iter
    (fun type_ ->
      check "D45 network class near-miss false"
        (not (Session_runner.is_network_class type_)))
    [ "Network"; "provider"; "transport"; ""; "network ";
      "provider.transport "; "network.transport" ];
  let store45 = Session_store.create_store () in
  let agents45 =
    Agent.registry_of
      [ Agent.default_info "build"; Agent.default_info "plan" ]
  in
  let runner45 =
    Session_runner.create ~store:store45 ~agents:agents45
      ~cwd:(make_dir ())
      ~provider:(fun _ -> Ok (text_turn "d45"))
      ~sleep_ms:(fun _ -> ()) ()
  in
  let session45 = new_session store45 in
  let sid45 = Session.id session45 in
  check "D45 agent default build"
    (match Session_runner.agent_of runner45 session45 with
     | Ok agent -> agent.Agent.id = "build"
     | Error _ -> false);
  session45.Session.agent <- Some "plan";
  check "D45 agent explicit plan"
    (match Session_runner.agent_of runner45 session45 with
     | Ok agent -> agent.Agent.id = "plan"
     | Error _ -> false);
  session45.Session.agent <- Some "d45_missing";
  check "D45 agent unknown exact error"
    (Session_runner.agent_of runner45 session45
     = Error "Agent not found: d45_missing");
  session45.Session.agent <- None;
  check "D45 history owner unknown none"
    (Session_runner.find_history_owner runner45 "msg_d45_missing"
     = None);
  let other45 = new_session store45 in
  let other_sid45 = Session.id other45 in
  ignore
    (Session.add_message other45
       (Message.user ~id:"msg_d45_hist" "history d45"));
  check "D45 history owner cross-session hit"
    (match
       Session_runner.find_history_owner runner45 "msg_d45_hist"
     with
     | Some (owner, Message.User m) ->
         owner = other_sid45 && owner <> sid45
         && Message.id (Message.User m) = "msg_d45_hist"
     | _ -> false);
  check "D45 history owner still unknown none"
    (Session_runner.find_history_owner runner45 "msg_d45_nope"
     = None);

  (* D46 (muse 90441): Session_runner contains_ci /
     is_unreachable / retry constants / model_of remainder.
     Empty needle matches, matching is case-insensitive, an
     over-long or near-miss needle does not; unreachable needs
     a network class plus one of the five codes; model_of
     defaults to the empty ref and passes Some through. *)
  check "D46 contains_ci empty needle"
    (Session_runner.contains_ci "anything" "");
  check "D46 contains_ci empty both"
    (Session_runner.contains_ci "" "");
  check "D46 contains_ci case-insensitive"
    (Session_runner.contains_ci "Err_Cert_Expired" "cert_exp");
  check "D46 contains_ci exact whole"
    (Session_runner.contains_ci "ENOTFOUND" "enotfound");
  check "D46 contains_ci longer needle false"
    (not (Session_runner.contains_ci "abc" "abcd"));
  check "D46 contains_ci near-miss false"
    (not (Session_runner.contains_ci "certificate" "certifcate"));
  check "D46 contains_ci empty haystack false"
    (not (Session_runner.contains_ci "" "x"));
  let unreachable46 type_ code =
    Session_runner.is_unreachable
      (Session_runner.provider_error ?code
         {
           Message.type_;
           message = "d46";
           status = None;
           retryAfterMs = None;
         })
  in
  List.iter
    (fun type_ ->
      List.iter
        (fun code ->
          check "D46 unreachable network code true"
            (unreachable46 type_ (Some code)))
        [ "ENOTFOUND"; "EAI_AGAIN"; "ENETUNREACH"; "EHOSTUNREACH";
          "ENETDOWN" ])
    [ "network"; "provider.transport" ];
  check "D46 unreachable no code false"
    (not (unreachable46 "network" None));
  check "D46 unreachable refused false"
    (not (unreachable46 "network" (Some "ECONNREFUSED")));
  check "D46 unreachable lowercase code false"
    (not (unreachable46 "network" (Some "enotfound")));
  check "D46 unreachable non-network false"
    (not (unreachable46 "provider.api" (Some "ENOTFOUND")));
  check "D46 retry constants"
    (Session_runner.retry_after_max_ms = 900_000
     && Session_runner.max_retries = 10
     && Session_runner.max_timeout_retries = 3
     && Session_runner.unreachable_window_ms = 3_600_000
     && Session_runner.unreachable_gap_max_ms = 30_000);
  let store46 = Session_store.create_store () in
  let session46 = new_session store46 in
  check "D46 model_of none empty ref"
    (let model = Session_runner.model_of session46 in
     model.Message.id = "" && model.Message.providerID = ""
     && model.Message.variant = None);
  session46.Session.model <-
    Some
      { Message.id = "m46"; providerID = "p46"; variant = Some "v46" };
  check "D46 model_of some passthrough"
    (let model = Session_runner.model_of session46 in
     model.Message.id = "m46" && model.Message.providerID = "p46"
     && model.Message.variant = Some "v46");

  (* D47 (muse 90502): Session_runner settled_content /
     append_idle / session_not_found remainder. Settled content
     swaps in by call id (first duplicate wins), unmatched and
     non-tool parts pass through; append_idle appends the idle
     message and fires one Idle event; not-found wording exact. *)
  let tool47 id text : Message.assistant_content =
    Message.Tool
      {
        id;
        name = "read";
        executed = None;
        native = None;
        state =
          Message.Completed
            {
              input = [];
              content = [ Message.ToolText { text } ];
              metadata = None;
            };
        time_created = 1L;
        time_ran = None;
        time_completed = None;
      }
  in
  let settled47 id text : Tool_loop.settled =
    let call = Tool_loop.call ~id ~name:"read" Message.Null in
    let outcome =
      Tool_loop.Completed
        {
          content = [ Message.ToolText { text } ];
          metadata = None;
          output = None;
        }
    in
    {
      Tool_loop.call;
      outcome;
      error_metadata = None;
      content = tool47 id text;
    }
  in
  let turn47 : Turn.result =
    {
      content =
        [
          Message.Text { text = "d47 text"; native = None };
          tool47 "call47" "original";
          tool47 "call47_other" "keep";
          Message.Reasoning
            {
              text = "d47 why";
              native = None;
              time_created = None;
              time_completed = None;
            };
        ];
      usage = None;
      tokens =
        {
          Message.input = 0.;
          output = 0.;
          reasoning = 0.;
          cache_read = 0.;
          cache_write = 0.;
        };
      finish = { Turn.reason = Turn.Stop; detail = None; raw = None };
      invalid = [];
      time_first_token = None;
      time_streamed = None;
    }
  in
  let tool_texts47 contents =
    List.filter_map
      (function
        | Message.Tool { id; state; _ } -> Some (id, tool_text state)
        | _ -> None)
      contents
  in
  check "D47 settled empty identity"
    (tool_texts47 (Session_runner.settled_content turn47 [])
     = [ ("call47", "original"); ("call47_other", "keep") ]);
  check "D47 settled match swaps by call id"
    (tool_texts47
       (Session_runner.settled_content turn47
          [ settled47 "call47" "settled" ])
     = [ ("call47", "settled"); ("call47_other", "keep") ]);
  check "D47 settled duplicate first wins"
    (tool_texts47
       (Session_runner.settled_content turn47
          [ settled47 "call47" "first"; settled47 "call47" "second" ])
     = [ ("call47", "first"); ("call47_other", "keep") ]);
  check "D47 settled unmatched keeps original"
    (tool_texts47
       (Session_runner.settled_content turn47
          [ settled47 "call47_nope" "settled" ])
     = [ ("call47", "original"); ("call47_other", "keep") ]);
  check "D47 settled non-tool passthrough"
    (match Session_runner.settled_content turn47
             [ settled47 "call47" "settled" ] with
     | Message.Text { text = "d47 text"; _ } :: _
       :: _
       :: [ Message.Reasoning { text = "d47 why"; _ } ] -> true
     | _ -> false);
  let store47 = Session_store.create_store () in
  let events47 = ref [] in
  let runner47 =
    Session_runner.create ~store:store47
      ~agents:(Agent.registry_of [ Agent.default_info "build" ])
      ~cwd:(make_dir ())
      ~provider:(fun _ -> Ok (text_turn "d47"))
      ~sleep_ms:(fun _ -> ())
      ~on_event:(fun event -> events47 := event :: !events47)
      ()
  in
  let session47 = new_session store47 in
  let sid47 = Session.id session47 in
  Session_runner.append_idle runner47 session47 "succeeded" None;
  check "D47 append_idle history none error"
    (idle_outcome session47 = ("succeeded", None));
  check "D47 append_idle event once none error"
    (match !events47 with
     | [ Session_runner.Idle { session_id; outcome; error } ] ->
         session_id = sid47 && outcome = "succeeded" && error = None
     | _ -> false);
  let error47 : Message.error =
    {
      type_ = "provider.api";
      message = "d47 boom";
      status = None;
      retryAfterMs = None;
    }
  in
  Session_runner.append_idle runner47 session47 "failed" (Some error47);
  check "D47 append_idle history with error"
    (idle_outcome session47 = ("failed", Some error47));
  check "D47 append_idle event with error"
    (match !events47 with
     | Session_runner.Idle { session_id; outcome; error } :: _ ->
         session_id = sid47 && outcome = "failed"
         && error = Some error47
     | _ -> false);
  check "D47 session_not_found exact"
    (Session_runner.session_not_found "ses47"
     = "Session not found: ses47");
  check "D47 session_not_found empty id"
    (Session_runner.session_not_found "" = "Session not found: ");


  (* D48 (muse 90548): Session_runner maybe_generate_title /
     unreachable_delay_ms / interrupted remainder. Title only
     for root exact-fallback sessions with a provider; delay
     exponential capped and re-capped after jitter; unknown
     session never interrupted. *)
  let store48 = Session_store.create_store () in
  let events48 = ref [] in
  let calls48 = ref 0 in
  let raw48 = ref (Some "  D48 Title  ") in
  let runner48 =
    Session_runner.create ~store:store48
      ~agents:(Agent.registry_of [ Agent.default_info "build" ])
      ~cwd:(make_dir ())
      ~provider:(fun _ -> Ok (text_turn "d48"))
      ~title_provider:(fun _ -> incr calls48; !raw48)
      ~sleep_ms:(fun _ -> ())
      ~on_event:(fun event -> events48 := event :: !events48)
      ()
  in
  let session48 = new_session store48 in
  Session_runner.maybe_generate_title runner48 session48 "hello";
  check "D48 title trimmed set"
    (session48.Session.title = Some "D48 Title" && !calls48 = 1);
  check "D48 title event once"
    (match !events48 with
     | [ Session_runner.Title_generated { session_id; title } ] ->
         session_id = Session.id session48 && title = "D48 Title"
     | _ -> false);
  let session48b = new_session store48 in
  raw48 := None;
  Session_runner.maybe_generate_title runner48 session48b "hello";
  check "D48 title provider none skip"
    (session48b.Session.title = None && List.length !events48 = 1);
  let session48c = new_session store48 in
  raw48 := Some "   ";
  Session_runner.maybe_generate_title runner48 session48c "hello";
  check "D48 title whitespace skip"
    (session48c.Session.title = None && List.length !events48 = 1);
  let child48 =
    match
      Session_store.create store48 ~parentID:(Session.id session48) ()
    with
    | Ok session -> session
    | Error _ -> failwith "test_serve_slice_a: D48 child create"
  in
  raw48 := Some "Child Title";
  let calls_before48 = !calls48 in
  Session_runner.maybe_generate_title runner48 child48 "hello";
  check "D48 title child skip uncalled"
    (child48.Session.title = None && !calls48 = calls_before48
     && List.length !events48 = 1);
  let titled48 = new_session store48 in
  titled48.Session.title <- Some "Real Title";
  Session_runner.maybe_generate_title runner48 titled48 "hello";
  check "D48 title real title skip uncalled"
    (titled48.Session.title = Some "Real Title"
     && !calls48 = calls_before48 && List.length !events48 = 1);
  let runner48_no_provider =
    Session_runner.create ~store:store48
      ~agents:(Agent.registry_of [ Agent.default_info "build" ])
      ~cwd:(make_dir ())
      ~provider:(fun _ -> Ok (text_turn "d48"))
      ~sleep_ms:(fun _ -> ())
      ~on_event:(fun event -> events48 := event :: !events48)
      ()
  in
  let session48d = new_session store48 in
  Session_runner.maybe_generate_title runner48_no_provider session48d
    "hello";
  check "D48 title no provider skip"
    (session48d.Session.title = None && List.length !events48 = 1);
  let delay48 jitter count =
    Session_runner.unreachable_delay_ms ~jitter:(fun () -> jitter) count
  in
  check "D48 delay exponential"
    (List.map (delay48 1.0) [ 0; 1; 2; 3 ]
     = [ 2000; 4000; 8000; 16000 ]);
  check "D48 delay cap"
    (delay48 1.0 4 = 30000 && delay48 1.0 100 = 30000);
  check "D48 delay jitter recap" (delay48 1.2 4 = 30000);
  check "D48 delay jitter ceil" (delay48 1.0001 0 = 2001);
  check "D48 interrupted unknown false"
    (not (Session_runner.interrupted runner48 "ses_d48_unknown"));
  check "D48 interrupt unknown no phantom"
    (not (Session_runner.interrupt runner48 "ses_d48_unknown")
     && not (Session_runner.interrupted runner48 "ses_d48_unknown")
     && not (Session_runner.is_active runner48 "ses_d48_unknown"));

  (* D49 (muse 90585): Session_runner default_jitter /
     not_sent_codes / one_shot_retries / truncate_title
     remainder. Jitter stays in [0.8, 1.2); not-sent codes are
     exactly the pre-connection trio; one-shot retries cap at
     3; title truncation is the Message alias. *)
  let jitter_min49 = ref infinity in
  let jitter_max49 = ref neg_infinity in
  let jitter_ok49 = ref true in
  for _ = 1 to 10000 do
    let sample = Session_runner.default_jitter () in
    if Float.is_nan sample || sample < 0.8 || sample >= 1.2 then
      jitter_ok49 := false;
    if sample < !jitter_min49 then jitter_min49 := sample;
    if sample > !jitter_max49 then jitter_max49 := sample
  done;
  check "D49 jitter range" !jitter_ok49;
  check "D49 jitter spread" (!jitter_min49 < 0.9 && !jitter_max49 > 1.1);
  check "D49 not_sent_codes exact"
    (Session_runner.not_sent_codes
     = [ "ECONNREFUSED"; "ENOTFOUND"; "EAI_AGAIN" ]);
  check "D49 not_sent_codes exclusions"
    (List.for_all
       (fun code -> not (List.mem code Session_runner.not_sent_codes))
       [ "ENETUNREACH"; "ENETDOWN"; "ECONNRESET"; "ETIMEDOUT" ]);
  check "D49 one_shot_retries exact"
    (Session_runner.one_shot_retries = 3);
  check "D49 truncate_title short"
    (Session_runner.truncate_title "short" = "short");
  check "D49 truncate_title empty"
    (Session_runner.truncate_title "" = "");
  let ascii100_49 = String.make 100 'a' in
  check "D49 truncate_title at limit"
    (Session_runner.truncate_title ascii100_49 = ascii100_49);
  check "D49 truncate_title over limit"
    (Session_runner.truncate_title (String.make 101 'a')
     = String.make 97 'a' ^ "...");
  let cjk49 = String.concat "" (List.init 101 (fun _ -> "\228\184\173")) in
  check "D49 truncate_title alias cjk"
    (Session_runner.truncate_title cjk49 = Message.truncate_title cjk49
     && Session_runner.truncate_title cjk49
        = String.concat "" (List.init 97 (fun _ -> "\228\184\173"))
          ^ "...");
  let emoji49 =
    String.concat "" (List.init 51 (fun _ -> "\240\159\152\128"))
  in
  check "D49 truncate_title alias emoji"
    (Session_runner.truncate_title emoji49
     = Message.truncate_title emoji49);

  (* D50 (muse 90610): Message empty-response guard remainder.
     content_visibly_empty / empty_response_continuation /
     tools_interrupted_error / trailing_empty_assistants shared
     by drain runner and live serve loop; pin exact legs. *)
  let text50 text : Message.assistant_content =
    Message.Text { text; native = None }
  in
  let reasoning50 text : Message.assistant_content =
    Message.Reasoning
      { text; native = None; time_created = None; time_completed = None }
  in
  let tool50 : Message.assistant_content =
    Message.Tool
      {
        id = "call50";
        name = "read";
        executed = None;
        native = None;
        state =
          Message.Completed
            {
              input = [];
              content = [ Message.ToolText { text = "ok" } ];
              metadata = None;
            };
        time_created = 1L;
        time_ran = None;
        time_completed = None;
      }
  in
  let compaction50 : Message.assistant_content =
    Message.Compaction_part
      { provider = "p"; id = None; encrypted = None; text = Some "sum" }
  in
  check "D50 visibly empty none" (Message.content_visibly_empty []);
  check "D50 visibly empty whitespace"
    (Message.content_visibly_empty [ text50 " \t\n\r " ]);
  check "D50 visibly empty text"
    (not (Message.content_visibly_empty [ text50 " x " ]));
  check "D50 visibly empty reasoning"
    (Message.content_visibly_empty [ reasoning50 "thinking" ]);
  check "D50 visibly empty tool compaction"
    (not (Message.content_visibly_empty [ tool50 ])
     && not (Message.content_visibly_empty [ compaction50 ]));
  check "D50 visibly empty mixed"
    (Message.content_visibly_empty
       [ reasoning50 "why"; text50 "  " ]
     && not
          (Message.content_visibly_empty
             [ reasoning50 "why"; text50 "answer" ]));
  check "D50 visibly empty vt ff visible"
    (not (Message.content_visibly_empty [ text50 "\011\012" ]));
  check "D50 continuation exact"
    (Message.empty_response_continuation
     = "Your last response was empty. Do not apologize or recap. \
        Provide the response now.");
  check "D50 interrupted error exact"
    (Message.tools_interrupted_error.Message.type_ = "aborted"
     && Message.tools_interrupted_error.Message.message
        = "Tool execution interrupted"
     && Message.tools_interrupted_error.Message.status = None
     && Message.tools_interrupted_error.Message.retryAfterMs = None);
  let model50 : Message.model_ref =
    { id = "m50"; providerID = "p50"; variant = None }
  in
  let empty_asst50 ?finish ?error () =
    Message.assistant ~agent:"build" ~model:model50 ?finish ?error
      [ text50 "  " ]
  in
  let stop50 = empty_asst50 ~finish:"stop" () in
  check "D50 trailing none"
    (Message.trailing_empty_assistants [] = 0);
  check "D50 trailing one two"
    (Message.trailing_empty_assistants [ stop50 ] = 1
     && Message.trailing_empty_assistants [ stop50; stop50 ] = 2);
  check "D50 trailing synthetic skipped"
    (Message.trailing_empty_assistants
       [ stop50; Message.synthetic "cont"; stop50 ]
     = 2);
  check "D50 trailing user breaks"
    (Message.trailing_empty_assistants
       [ stop50; Message.user "hi"; stop50 ]
     = 1);
  check "D50 trailing nonempty breaks"
    (Message.trailing_empty_assistants
       [
         stop50;
         Message.assistant_text ~finish:"stop" ~agent:"build"
           ~model:model50 "answer";
       ]
     = 0);
  check "D50 trailing error breaks"
    (Message.trailing_empty_assistants
       [
         empty_asst50 ~finish:"stop"
           ~error:Message.tools_interrupted_error ();
       ]
     = 0);
  check "D50 trailing finish legs"
    (Message.trailing_empty_assistants [ empty_asst50 () ] = 0
     && Message.trailing_empty_assistants
          [ empty_asst50 ~finish:"length" () ]
        = 0
     && Message.trailing_empty_assistants
          [ empty_asst50 ~finish:"tool-calls" () ]
        = 1);

  (* D51 (muse 90932): interrupt settle remainder.
     Message.fail_unsettled_tools shared by every interrupt/abort
     settle face; assistant_content_type feeds the sqlite
     part-type column. Pin exact legs. *)
  let tool51 ?(executed = Some true)
      ?(native = Some [ ("k51", Message.String "v51") ])
      ?(time_ran = Some 7L) ?(time_completed = None) id state :
      Message.assistant_content =
    Message.Tool
      {
        id;
        name = "read51";
        executed;
        native;
        state;
        time_created = 3L;
        time_ran;
        time_completed;
      }
  in
  let is_aborted51 = function
    | Message.Tool
        {
          state =
            Message.Error
              { input; error; content = None; metadata };
          time_completed = Some _;
          _;
        } ->
        Some (input, error, metadata)
    | _ -> None
  in
  check "D51 fail unsettled empty"
    (Message.fail_unsettled_tools [] = []);
  let streaming51 =
    tool51 "call51s"
      (Message.Streaming { input = "{\"partial\":" })
  in
  (match Message.fail_unsettled_tools [ streaming51 ] with
   | [
       Message.Tool
         {
           id = "call51s";
           name = "read51";
           executed = Some true;
           native = Some [ ("k51", Message.String "v51") ];
           state =
             Message.Error
               {
                 input = [];
                 error;
                 content = None;
                 metadata = None;
               };
           time_created = 3L;
           time_ran = Some 7L;
           time_completed = Some _;
         };
     ] ->
       check "D51 streaming settled exact"
         (error = Message.tools_interrupted_error)
   | _ -> check "D51 streaming settled exact" false);
  let running51 input metadata =
    tool51 "call51r"
      (Message.Running
         { input; metadata; data = Some (Message.Int 9) })
  in
  (match
     Message.fail_unsettled_tools
       [ running51 [ ("path", Message.String "a.txt") ] [] ]
   with
   | [ settled ] -> (
       match is_aborted51 settled with
       | Some (input, error, None) ->
           check "D51 running empty metadata none"
             (input = [ ("path", Message.String "a.txt") ]
              && error = Message.tools_interrupted_error)
       | _ -> check "D51 running empty metadata none" false)
   | _ -> check "D51 running empty metadata none" false);
  (match
     Message.fail_unsettled_tools
       [
         running51
           [ ("n", Message.Int 2) ]
           [ ("m", Message.Bool true) ];
       ]
   with
   | [ settled ] -> (
       match is_aborted51 settled with
       | Some (input, _, Some metadata) ->
           check "D51 running metadata preserved"
             (input = [ ("n", Message.Int 2) ]
              && metadata = [ ("m", Message.Bool true) ])
       | _ -> check "D51 running metadata preserved" false)
   | _ -> check "D51 running metadata preserved" false);
  let completed51 =
    tool51 ~time_completed:(Some 11L) "call51c"
      (Message.Completed
         {
           input = [ ("path", Message.String "b.txt") ];
           content = [ Message.ToolText { text = "done" } ];
           metadata = Some [ ("m", Message.Int 1) ];
         })
  in
  check "D51 completed passthrough"
    (Message.fail_unsettled_tools [ completed51 ] = [ completed51 ]);
  let error51 =
    tool51 ~time_completed:(Some 12L) "call51e"
      (Message.Error
         {
           input = [];
           error =
             {
               Message.type_ = "tool.boom";
               message = "boom";
               status = Some 500;
               retryAfterMs = None;
             };
           content = Some [ Message.ToolText { text = "partial" } ];
           metadata = Some [];
         })
  in
  check "D51 error passthrough"
    (Message.fail_unsettled_tools [ error51 ] = [ error51 ]);
  let text51 : Message.assistant_content =
    Message.Text { text = "hi51"; native = None }
  in
  let reasoning51 : Message.assistant_content =
    Message.Reasoning
      {
        text = "why51";
        native = None;
        time_created = Some 1L;
        time_completed = Some 2L;
      }
  in
  let compaction51 : Message.assistant_content =
    Message.Compaction_part
      {
        provider = "p51";
        id = Some "c51";
        encrypted = None;
        text = Some "sum51";
      }
  in
  check "D51 non-tool passthrough"
    (Message.fail_unsettled_tools [ text51; reasoning51; compaction51 ]
     = [ text51; reasoning51; compaction51 ]);
  let mixed51 =
    Message.fail_unsettled_tools
      [ text51; streaming51; completed51; running51 [] []; error51 ]
  in
  check "D51 mixed order preserved"
    (List.map Message.assistant_content_type mixed51
     = [ "text"; "tool"; "tool"; "tool"; "tool" ]
     && List.nth mixed51 2 = completed51
     && List.nth mixed51 4 = error51
     && is_aborted51 (List.nth mixed51 1) <> None
     && is_aborted51 (List.nth mixed51 3) <> None);
  check "D51 content type text"
    (Message.assistant_content_type text51 = "text");
  check "D51 content type reasoning"
    (Message.assistant_content_type reasoning51 = "reasoning");
  check "D51 content type compaction"
    (Message.assistant_content_type compaction51 = "compaction");
  check "D51 content type tool"
    (Message.assistant_content_type completed51 = "tool");

  (* D52 (muse 90942 self-select): model-ref parse/render and
     legacy error-type normalization remainder. parse_model_ref
     feeds serve model selection (server_handlers); normalize_error
     feeds every recorded/reported session error surface. Pin
     exact legs incl. invalid forms. *)
  let ref52 = Message.parse_model_ref "anthropic/claude-x" in
  check "D52 parse plain"
    (ref52.providerID = "anthropic" && ref52.id = "claude-x"
     && ref52.variant = None);
  let ref52v = Message.parse_model_ref "openai/gpt-5#high" in
  check "D52 parse variant"
    (ref52v.providerID = "openai" && ref52v.id = "gpt-5"
     && ref52v.variant = Some "high");
  let ref52s = Message.parse_model_ref "prov/a/b/c" in
  check "D52 parse slash in id"
    (ref52s.providerID = "prov" && ref52s.id = "a/b/c"
     && ref52s.variant = None);
  check "D52 render plain"
    (Message.model_ref_to_string ref52 = "anthropic/claude-x");
  check "D52 render variant"
    (Message.model_ref_to_string ref52v = "openai/gpt-5#high");
  check "D52 roundtrip slash id"
    (Message.model_ref_to_string ref52s = "prov/a/b/c");
  let invalid52 input =
    try
      ignore (Message.parse_model_ref input);
      false
    with Invalid_argument msg ->
      msg = "Invalid model reference: " ^ input
  in
  check "D52 invalid no slash" (invalid52 "claude-x");
  check "D52 invalid empty provider" (invalid52 "/claude-x");
  check "D52 invalid empty id" (invalid52 "anthropic/");
  check "D52 invalid empty variant" (invalid52 "anthropic/claude-x#");
  check "D52 invalid hash in variant"
    (invalid52 "anthropic/claude-x#a#b");
  check "D52 invalid hash in provider" (invalid52 "anth#ropic/claude-x");
  check "D52 invalid empty" (invalid52 "");
  let err52 type_ : Message.error =
    { type_; message = "m52"; status = Some 429; retryAfterMs = Some 5 }
  in
  let norm52 type_ = (Message.normalize_error (err52 type_)).type_ in
  check "D52 norm passthrough provider"
    (norm52 "provider.rate-limit" = "provider.rate-limit");
  check "D52 norm passthrough compaction"
    (norm52 "compaction.failed" = "compaction.failed");
  check "D52 norm passthrough tool"
    (norm52 "tool.boom" = "tool.boom");
  check "D52 norm passthrough unknown" (norm52 "unknown" = "unknown");
  check "D52 norm passthrough aborted" (norm52 "aborted" = "aborted");
  check "D52 norm passthrough output-limit"
    (norm52 "output-limit" = "output-limit");
  check "D52 norm rate-limit" (norm52 "rate-limit" = "provider.rate-limit");
  check "D52 norm quota" (norm52 "quota" = "provider.quota");
  check "D52 norm context-overflow"
    (norm52 "context-overflow" = "provider.invalid-request");
  check "D52 norm payload-too-large"
    (norm52 "payload-too-large" = "provider.invalid-request");
  check "D52 norm media-limit"
    (norm52 "media-limit" = "provider.invalid-request");
  check "D52 norm invalid-reasoning"
    (norm52 "invalid-reasoning" = "provider.invalid-request");
  check "D52 norm invalid-request"
    (norm52 "invalid-request" = "provider.invalid-request");
  check "D52 norm auth" (norm52 "auth" = "provider.auth");
  check "D52 norm content-policy"
    (norm52 "content-policy" = "provider.content-filter");
  check "D52 norm content-filter"
    (norm52 "content-filter" = "provider.content-filter");
  check "D52 norm internal" (norm52 "internal" = "provider.internal");
  check "D52 norm unknown-provider"
    (norm52 "unknown-provider" = "provider.unknown");
  check "D52 norm invalid-output"
    (norm52 "invalid-output" = "provider.invalid-output");
  check "D52 norm incomplete-stream"
    (norm52 "incomplete-stream" = "provider.invalid-output");
  check "D52 norm timeout" (norm52 "timeout" = "provider.transport");
  check "D52 norm network" (norm52 "network" = "provider.transport");
  check "D52 norm unsupported"
    (norm52 "unsupported" = "provider.unsupported-operation");
  check "D52 norm provider-configuration"
    (norm52 "provider-configuration" = "unknown");
  check "D52 norm other prefixed" (norm52 "weird-kind" = "provider.weird-kind");
  let kept52 = Message.normalize_error (err52 "quota") in
  check "D52 norm keeps fields"
    (kept52.message = "m52" && kept52.status = Some 429
     && kept52.retryAfterMs = Some 5);


  (* D53 (muse 90980 self-select): display/search text and
     llm user-role notice text remainder, plus bare-message
     error classification. text_of feeds search/display;
     llm_user_text feeds provider history for location/skill/
     shell notices. Pin every variant leg. *)
  let model53 : Message.model_ref =
    { providerID = "p53"; id = "m53"; variant = None }
  in
  check "D53 text_of user"
    (Message.text_of (Message.user "u53") = "u53");
  check "D53 text_of system"
    (Message.text_of (Message.system "s53") = "s53");
  check "D53 text_of synthetic"
    (Message.text_of (Message.synthetic "y53") = "y53");
  check "D53 text_of skill"
    (Message.text_of
       (Message.skill ~skill:"sk53" ~name:"Skill53" "skill text53")
     = "skill text53");
  let assistant53 =
    Message.assistant ~agent:"a53" ~model:model53
      [
        Message.Text { text = "one53"; native = None };
        Message.Reasoning
          {
            text = "hidden53";
            native = None;
            time_created = None;
            time_completed = None;
          };
        Message.Compaction_part
          {
            provider = "p53";
            id = Some "c53";
            encrypted = None;
            text = Some "sum53";
          };
        Message.Text { text = "-two53"; native = None };
      ]
  in
  check "D53 text_of assistant joins text only"
    (Message.text_of assistant53 = "one53-two53");
  check "D53 text_of assistant empty"
    (Message.text_of
       (Message.assistant ~agent:"a53" ~model:model53 [])
     = "");
  check "D53 text_of idle empty"
    (Message.text_of (Message.idle "completed") = "");
  check "D53 text_of model empty"
    (Message.text_of (Message.model_selected model53) = "");
  let location53 : Message.location_ref =
    { directory = "/work53"; workspaceID = None }
  in
  check "D53 text_of location empty"
    (Message.text_of (Message.location_switched location53) = "");
  let shell53 =
    Message.shell ~shellID:"sh53" ~command:"echo hi53"
      ~status:"exited" ~exit:0.
      ~output:
        {
          Message.output = "hi53\n";
          cursor = 5;
          size = 5;
          truncated = false;
        }
      ()
  in
  check "D53 text_of shell empty" (Message.text_of shell53 = "");
  check "D53 llm location"
    (Message.llm_user_text (Message.location_switched location53)
     = Some "The working directory has been changed to /work53.");
  check "D53 llm skill"
    (Message.llm_user_text
       (Message.skill ~skill:"sk53" ~name:"Skill53" "skill text53")
     = Some "skill text53");
  check "D53 llm shell foreground"
    (Message.llm_user_text shell53
     = Some
         "The following shell command was executed by the user:\n\n\
          Command:\necho hi53\n\nOutput:\nhi53\n");
  let shell53_no_output =
    Message.shell ~shellID:"sh53b" ~command:"true53"
      ~status:"exited" ~exit:0. ()
  in
  check "D53 llm shell no output"
    (Message.llm_user_text shell53_no_output
     = Some
         "The following shell command was executed by the user:\n\n\
          Command:\ntrue53\n\nOutput:\n");
  let shell53_background =
    Message.shell
      ~metadata:[ ("background", Message.Bool true) ]
      ~shellID:"sh53c" ~command:"sleep53" ~status:"running" ()
  in
  check "D53 llm shell background none"
    (Message.llm_user_text shell53_background = None);
  let shell53_bg_false =
    Message.shell
      ~metadata:[ ("background", Message.Bool false) ]
      ~shellID:"sh53d" ~command:"pwd53" ~status:"exited" ~exit:0.
      ~output:
        {
          Message.output = "/work53\n";
          cursor = 8;
          size = 8;
          truncated = false;
        }
      ()
  in
  check "D53 llm shell background false foreground"
    (match Message.llm_user_text shell53_bg_false with
     | Some text -> contains text "pwd53" && contains text "/work53"
     | None -> false);
  check "D53 llm user none"
    (Message.llm_user_text (Message.user "u53") = None);
  check "D53 llm system none"
    (Message.llm_user_text (Message.system "s53") = None);
  check "D53 llm synthetic none"
    (Message.llm_user_text (Message.synthetic "y53") = None);
  check "D53 llm assistant none"
    (Message.llm_user_text assistant53 = None);
  check "D53 llm idle none"
    (Message.llm_user_text (Message.idle "completed") = None);
  check "D53 llm model none"
    (Message.llm_user_text (Message.model_selected model53) = None);
  let free53 = Message.error_of_message "429 FreeUsageLimitError: x53" in
  check "D53 error free-limit class"
    (free53.type_ = "provider.free-limit"
     && free53.message = "429 FreeUsageLimitError: x53"
     && free53.status = None && free53.retryAfterMs = None);
  check "D53 error free usage wording"
    ((Message.error_of_message "Free usage limit reached for today53")
       .type_
     = "provider.free-limit");
  check "D53 error unknown"
    ((Message.error_of_message "boom53").type_ = "unknown");
  check "D53 error empty unknown"
    ((Message.error_of_message "").type_ = "unknown");
  check "D53 error case sensitive"
    ((Message.error_of_message "freeusagelimiterror53").type_
     = "unknown");

  (* D54 (muse 90983 self-select): identifier shape/order, base
     defaults, base_of/id/time_created across variants, and
     constructor optional-field defaults. Random suffix is pinned
     by length/charset only, never by value. *)
  let is_hex54 c =
    (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')
  in
  let is_b62_54 c =
    (c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z')
    || (c >= 'a' && c <= 'z')
  in
  let shape54 s =
    String.length s = 26
    && String.for_all is_hex54 (String.sub s 0 12)
    && String.for_all is_b62_54 (String.sub s 12 14)
  in
  let asc54a = Message.Identifier.ascending () in
  let asc54b = Message.Identifier.ascending () in
  check "D54 ascending shape" (shape54 asc54a && shape54 asc54b);
  check "D54 ascending prefix non-decreasing"
    (String.sub asc54a 0 12 <= String.sub asc54b 0 12);
  let desc54a = Message.Identifier.descending () in
  let desc54b = Message.Identifier.descending () in
  check "D54 descending shape" (shape54 desc54a && shape54 desc54b);
  check "D54 descending prefix non-increasing"
    (String.sub desc54a 0 12 >= String.sub desc54b 0 12);
  let mid54 = Message.create_id () in
  check "D54 create_id prefix and shape"
    (String.length mid54 = 30 && String.sub mid54 0 4 = "msg_"
     && shape54 (String.sub mid54 4 26));
  let sid54 = Message.create_session_id () in
  check "D54 create_session_id prefix and shape"
    (String.length sid54 = 30 && String.sub sid54 0 4 = "ses_"
     && shape54 (String.sub sid54 4 26));
  let before54 = Message.now_ms () in
  let base54 = Message.base () in
  let after54 = Message.now_ms () in
  check "D54 base default id"
    (String.sub base54.id 0 4 = "msg_" && base54.metadata = None);
  check "D54 base default time in window"
    (base54.time_created >= before54 && base54.time_created <= after54);
  let base54x =
    Message.base ~id:"msg_fixed54"
      ~metadata:[ ("k54", Message.Int 54) ] ~time_created:54000L ()
  in
  check "D54 base explicit fields"
    (base54x.id = "msg_fixed54" && base54x.time_created = 54000L
     && base54x.metadata = Some [ ("k54", Message.Int 54) ]);
  let user54 =
    Message.user ~id:"msg_u54" ~time_created:54111L "hello54"
  in
  check "D54 user defaults"
    (match user54 with
     | Message.User m ->
         m.text = "hello54" && m.files = None && m.agents = None
         && m.skills = None && m.base.metadata = None
     | _ -> false);
  check "D54 id/time_created user"
    (Message.id user54 = "msg_u54"
     && Message.time_created user54 = 54111L
     && (Message.base_of user54).id = "msg_u54");
  let model54 : Message.model_ref =
    { id = "m54"; providerID = "p54"; variant = None }
  in
  let variants54 =
    [
      Message.system "sys54";
      Message.synthetic "syn54";
      Message.model_selected model54;
      Message.idle "completed";
      Message.skill ~skill:"sk54" ~name:"n54" "body54";
      Message.location_switched
        { Message.directory = "/tmp54"; workspaceID = None };
      Message.shell ~shellID:"sh54" ~command:"true54"
        ~status:"running" ();
      Message.assistant_text ~agent:"a54" ~model:model54 "hi54";
    ]
  in
  check "D54 base_of all variants msg id"
    (List.for_all
       (fun m ->
         String.sub (Message.id m) 0 4 = "msg_"
         && (Message.base_of m).time_created > 0L)
       variants54);
  check "D54 system/synthetic defaults"
    (match (Message.system "s54", Message.synthetic "y54") with
     | Message.System a, Message.Synthetic b ->
         a.description = None && b.description = None
         && a.text = "s54" && b.text = "y54"
     | _ -> false);
  check "D54 model_selected previous default"
    (match Message.model_selected model54 with
     | Message.ModelSelected m -> m.previous = None && m.model = model54
     | _ -> false);
  check "D54 idle error default"
    (match Message.idle "failed" with
     | Message.Idle m -> m.outcome = "failed" && m.error = None
     | _ -> false);
  check "D54 location defaults"
    (match
       Message.location_switched
         { Message.directory = "/d54"; workspaceID = Some "w54" }
     with
     | Message.LocationSwitched m ->
         m.projectID = None && m.subpath = None && m.previous = None
         && m.location.workspaceID = Some "w54"
     | _ -> false);
  check "D54 shell defaults"
    (match
       Message.shell ~id:"msg_sh54" ~time_created:54222L
         ~shellID:"sh54" ~command:"ls54" ~status:"exited" ()
     with
     | Message.Shell m ->
         m.exit = None && m.output = None && m.time_completed = None
         && Message.id (Message.Shell m) = "msg_sh54"
     | _ -> false);
  check "D54 assistant_text defaults"
    (match Message.assistant_text ~agent:"a54" ~model:model54 "t54" with
     | Message.Assistant m ->
         m.credentialID = None && m.finish = None && m.cost = None
         && m.tokens = None && m.error = None && m.retry = None
         && m.content = [ Message.Text { text = "t54"; native = None } ]
     | _ -> false);

  (* D55 (muse 91032 self-select): type_name across all variants,
     tool_state_status across all states, interrupted-tools error
     and empty-response continuation constants, and assistant
     explicit optional fields. *)
  let model55 : Message.model_ref =
    { id = "m55"; providerID = "p55"; variant = Some "v55" }
  in
  let base55 = Message.base ~id:"msg_b55" ~time_created:55000L () in
  let names55 =
    List.map Message.type_name
      [
        Message.user "u55";
        Message.assistant_text ~agent:"a55" ~model:model55 "t55";
        Message.system "s55";
        Message.synthetic "y55";
        Message.AgentSelected
          { base = base55; agent = "a55"; previous = Some "a54" };
        Message.model_selected model55;
        Message.idle "completed";
        Message.Compaction
          {
            base = base55;
            reason = "manual";
            status = Message.Compaction_running { summary = "sum55" };
          };
        Message.location_switched
          { Message.directory = "/d55"; workspaceID = None };
        Message.skill ~skill:"sk55" ~name:"n55" "body55";
        Message.shell ~shellID:"sh55" ~command:"true55"
          ~status:"running" ();
      ]
  in
  check "D55 type_name all variants"
    (names55
     = [
         "user";
         "assistant";
         "system";
         "synthetic";
         "agent-switched";
         "model-switched";
         "idle";
         "compaction";
         "location-switched";
         "skill";
         "shell";
       ]);
  check "D55 tool_state_status streaming"
    (Message.tool_state_status (Message.Streaming { input = "i55" })
     = "streaming");
  check "D55 tool_state_status running"
    (Message.tool_state_status
       (Message.Running { input = []; metadata = []; data = None })
     = "running");
  check "D55 tool_state_status completed"
    (Message.tool_state_status
       (Message.Completed
          {
            input = [];
            content = [ Message.ToolText { text = "ok55" } ];
            metadata = None;
          })
     = "completed");
  check "D55 tool_state_status error"
    (Message.tool_state_status
       (Message.Error
          {
            input = [];
            error = Message.tools_interrupted_error;
            content = None;
            metadata = None;
          })
     = "error");
  check "D55 tools_interrupted_error fields"
    (Message.tools_interrupted_error.type_ = "aborted"
     && Message.tools_interrupted_error.message
        = "Tool execution interrupted"
     && Message.tools_interrupted_error.status = None
     && Message.tools_interrupted_error.retryAfterMs = None);
  check "D55 empty_response_continuation exact"
    (Message.empty_response_continuation
     = "Your last response was empty. Do not apologize or recap. \
        Provide the response now.");
  let retry55 : Message.assistant_retry =
    { attempt = 2; at = 55123L; error = Message.tools_interrupted_error }
  in
  let snap55 : Message.assistant_snapshot =
    { start = Some "st55"; end_ = Some "en55"; files = Some [ "f55" ] }
  in
  let tokens55 : Message.tokens =
    {
      input = 1.5;
      output = 2.5;
      reasoning = 0.5;
      cache_read = 3.5;
      cache_write = 4.5;
    }
  in
  check "D55 assistant explicit fields"
    (match
       Message.assistant ~id:"msg_a55" ~time_created:55222L
         ~credentialID:"cred55" ~snapshot:snap55 ~finish:"stop"
         ~rawFinish:"end_turn" ~cost:0.25 ~tokens:tokens55
         ~retry:retry55 ~time_streamed:55333L ~time_completed:55444L
         ~agent:"a55" ~model:model55
         [ Message.Text { text = "hi55"; native = None } ]
     with
     | Message.Assistant m ->
         m.base.id = "msg_a55" && m.agent = "a55" && m.model = model55
         && m.credentialID = Some "cred55" && m.snapshot = Some snap55
         && m.finish = Some "stop" && m.rawFinish = Some "end_turn"
         && m.native = None && m.cost = Some 0.25
         && m.tokens = Some tokens55 && m.error = None
         && m.retry = Some retry55 && m.time_streamed = Some 55333L
         && m.time_completed = Some 55444L
     | _ -> false);
  check "D55 assistant defaults remainder"
    (match
       Message.assistant ~agent:"a55" ~model:model55 []
     with
     | Message.Assistant m ->
         m.snapshot = None && m.rawFinish = None && m.native = None
         && m.time_streamed = None && m.time_completed = None
         && m.content = []
     | _ -> false);
  check "D55 agent/compaction base_of"
    (Message.id
       (Message.AgentSelected
          { base = base55; agent = "a55"; previous = None })
     = "msg_b55"
     && Message.time_created
          (Message.Compaction
             {
               base = base55;
               reason = "auto";
               status =
                 Message.Compaction_failed
                   {
                     error = Message.tools_interrupted_error;
                     cost = None;
                     tokens = None;
                   };
             })
        = 55000L);

  (* D56 (muse 91076 self-select, D20 rerun PASS merged):
     Message_json sub-record codecs remainder -- model_ref, error,
     snapshot, retry, tokens and tool_content roundtrips, optional
     field omission, and their decode error arms. *)
  let model56 : Message.model_ref =
    { id = "m56"; providerID = "p56"; variant = Some "v56" }
  in
  check "D56 model_ref roundtrip variant"
    (Message_json.model_ref_of_json
       (Message_json.model_ref_to_json model56)
     = Ok model56);
  check "D56 model_ref variant omitted"
    (Message_json.model_ref_to_json
       { model56 with variant = None }
     = Message.Object
         [ ("id", Message.String "m56");
           ("providerID", Message.String "p56") ]
     && Message_json.model_ref_of_json
          (Message.Object
             [ ("id", Message.String "m56");
               ("providerID", Message.String "p56") ])
        = Ok { model56 with variant = None });
  check "D56 model_ref missing id error"
    (Message_json.model_ref_of_json
       (Message.Object [ ("providerID", Message.String "p56") ])
     = Error "missing field: id"
     && Message_json.model_ref_of_json (Message.String "m56")
        = Error "expected object");
  let error56 : Message.error =
    { type_ = "provider.rate-limit"; message = "slow56";
      status = Some 429; retryAfterMs = Some 1500 }
  in
  check "D56 error roundtrip explicit"
    (Message_json.error_of_json (Message_json.error_to_json error56)
     = Ok error56);
  check "D56 error optionals omitted"
    (Message_json.error_to_json
       { error56 with status = None; retryAfterMs = None }
     = Message.Object
         [ ("type", Message.String "provider.rate-limit");
           ("message", Message.String "slow56") ]);
  check "D56 error bad status type"
    (Message_json.error_of_json
       (Message.Object
          [ ("type", Message.String "x56");
            ("message", Message.String "y56");
            ("status", Message.String "429") ])
     = Error "expected integer");
  let snap56 : Message.assistant_snapshot =
    { start = Some "st56"; end_ = Some "en56";
      files = Some [ "a56"; "b56" ] }
  in
  check "D56 snapshot roundtrip full"
    (Message_json.snapshot_of_json
       (Message_json.snapshot_to_json snap56)
     = Ok snap56);
  check "D56 snapshot empty object"
    (Message_json.snapshot_to_json
       { start = None; end_ = None; files = None }
     = Message.Object []
     && Message_json.snapshot_of_json (Message.Object [])
        = Ok { Message.start = None; end_ = None; files = None });
  check "D56 snapshot files non-array error"
    (Message_json.snapshot_of_json
       (Message.Object [ ("files", Message.String "a56") ])
     = Error "expected snapshot.files array"
     && Message_json.snapshot_of_json
          (Message.Object
             [ ("files", Message.Array [ Message.Int 56 ]) ])
        = Error "expected string");
  let retry56 : Message.assistant_retry =
    { attempt = 3; at = 56123L; error = error56 }
  in
  check "D56 retry roundtrip"
    (Message_json.retry_of_json (Message_json.retry_to_json retry56)
     = Ok retry56);
  check "D56 retry non-positive attempt error"
    (Message_json.retry_of_json
       (Message.Object
          [ ("attempt", Message.Int 0);
            ("at", Message.Int 56123);
            ("error", Message_json.error_to_json error56) ])
     = Error "expected positive retry.attempt"
     && Message_json.retry_of_json
          (Message.Object
             [ ("attempt", Message.Int 1);
               ("at", Message.Int 56123) ])
        = Error "missing field: error");
  let tokens56 : Message.tokens =
    { input = 1.5; output = 2.5; reasoning = 0.5;
      cache_read = 3.5; cache_write = 4.5 }
  in
  check "D56 tokens roundtrip cache nesting"
    (Message_json.tokens_of_json (Message_json.tokens_to_json tokens56)
     = Ok tokens56
     && Message_json.tokens_to_json tokens56
        = Message.Object
            [ ("input", Message.Float 1.5);
              ("output", Message.Float 2.5);
              ("reasoning", Message.Float 0.5);
              ( "cache",
                Message.Object
                  [ ("read", Message.Float 3.5);
                    ("write", Message.Float 4.5) ] ) ]);
  check "D56 tokens int decodes as float"
    (Message_json.tokens_of_json
       (Message.Object
          [ ("input", Message.Int 2); ("output", Message.Int 3);
            ("reasoning", Message.Int 0);
            ( "cache",
              Message.Object
                [ ("read", Message.Int 1);
                  ("write", Message.Int 0) ] ) ])
     = Ok
         { Message.input = 2.; output = 3.; reasoning = 0.;
           cache_read = 1.; cache_write = 0. }
     && Message_json.tokens_of_json
          (Message.Object
             [ ("input", Message.Int 2);
               ("output", Message.Int 3);
               ("reasoning", Message.Int 0) ])
        = Error "missing field: cache");
  check "D56 tool_content text/file roundtrip"
    (Message_json.tool_content_of_json
       (Message_json.tool_content_to_json
          (Message.ToolText { text = "ok56" }))
     = Ok (Message.ToolText { text = "ok56" })
     && Message_json.tool_content_of_json
          (Message_json.tool_content_to_json
             (Message.ToolFile
                { uri = "file:///f56"; mime = "text/plain";
                  name = Some "f56" }))
        = Ok
            (Message.ToolFile
               { uri = "file:///f56"; mime = "text/plain";
                 name = Some "f56" }));
  check "D56 tool_content file name omitted"
    (Message_json.tool_content_to_json
       (Message.ToolFile
          { uri = "file:///g56"; mime = "image/png"; name = None })
     = Message.Object
         [ ("type", Message.String "file");
           ("uri", Message.String "file:///g56");
           ("mime", Message.String "image/png") ]);
  check "D56 tool_content unknown type error"
    (Message_json.tool_content_of_json
       (Message.Object [ ("type", Message.String "audio56") ])
     = Error "unknown tool content type: audio56"
     && Message_json.tool_contents_of_json
          (Message_json.tool_contents_to_json
             [ Message.ToolText { text = "a56" };
               Message.ToolText { text = "b56" } ])
        = Ok
            [ Message.ToolText { text = "a56" };
              Message.ToolText { text = "b56" } ]);

  (* D57 (muse 91101, D56 rerun PASS merged): Message_json
     tool_state and assistant_content codecs remainder -- all
     status/type arms, optional field omission, compaction
     encrypted-over-text precedence, decode error arms. *)
  check "D57 tool_state streaming roundtrip"
    (Message_json.tool_state_of_json
       (Message_json.tool_state_to_json
          (Message.Streaming { input = "in57" }))
     = Ok (Message.Streaming { input = "in57" }));
  let running57 =
    Message.Running
      { input = [ ("k57", Message.Int 57) ];
        metadata = [ ("m57", Message.Bool true) ];
        data = Some (Message.String "d57") }
  in
  check "D57 tool_state running roundtrip data"
    (Message_json.tool_state_of_json
       (Message_json.tool_state_to_json running57)
     = Ok running57);
  check "D57 tool_state running data omitted"
    (Message_json.tool_state_to_json
       (Message.Running
          { input = []; metadata = []; data = None })
     = Message.Object
         [ ("status", Message.String "running");
           ("input", Message.Object []);
           ("metadata", Message.Object []) ]);
  let completed57 =
    Message.Completed
      { input = [ ("k57", Message.String "v57") ];
        content = [ Message.ToolText { text = "ok57" } ];
        metadata = Some [ ("m57", Message.Int 1) ] }
  in
  check "D57 tool_state completed roundtrip"
    (Message_json.tool_state_of_json
       (Message_json.tool_state_to_json completed57)
     = Ok completed57
     && Message_json.tool_state_of_json
          (Message_json.tool_state_to_json
             (Message.Completed
                { input = []; content = []; metadata = None }))
        = Ok
            (Message.Completed
               { input = []; content = []; metadata = None }));
  let error57 : Message.error =
    { type_ = "x57"; message = "y57"; status = None;
      retryAfterMs = None }
  in
  let terror57 =
    Message.Error
      { input = []; error = error57;
        content = Some [ Message.ToolText { text = "e57" } ];
        metadata = Some [] }
  in
  check "D57 tool_state error roundtrip optionals"
    (Message_json.tool_state_of_json
       (Message_json.tool_state_to_json terror57)
     = Ok terror57
     && Message_json.tool_state_of_json
          (Message_json.tool_state_to_json
             (Message.Error
                { input = []; error = error57; content = None;
                  metadata = None }))
        = Ok
            (Message.Error
               { input = []; error = error57; content = None;
                 metadata = None }));
  check "D57 tool_state unknown/missing status error"
    (Message_json.tool_state_of_json
       (Message.Object [ ("status", Message.String "paused57") ])
     = Error "unknown tool state status: paused57"
     && Message_json.tool_state_of_json (Message.Object [])
        = Error "missing field: status");
  check "D57 assistant text roundtrip native"
    (Message_json.assistant_content_of_json
       (Message_json.assistant_content_to_json
          (Message.Text
             { text = "t57";
               native = Some [ ("n57", Message.Int 57) ] }))
     = Ok
         (Message.Text
            { text = "t57";
              native = Some [ ("n57", Message.Int 57) ] })
     && Message_json.assistant_content_to_json
          (Message.Text { text = "t57"; native = None })
        = Message.Object
            [ ("type", Message.String "text");
              ("text", Message.String "t57") ]);
  let reasoning57 =
    Message.Reasoning
      { text = "r57"; native = None;
        time_created = Some 57001L; time_completed = Some 57002L }
  in
  check "D57 assistant reasoning roundtrip time"
    (Message_json.assistant_content_of_json
       (Message_json.assistant_content_to_json reasoning57)
     = Ok reasoning57);
  check "D57 assistant reasoning no time omitted"
    (Message_json.assistant_content_of_json
       (Message_json.assistant_content_to_json
          (Message.Reasoning
             { text = "r57"; native = None; time_created = None;
               time_completed = None }))
     = Ok
         (Message.Reasoning
            { text = "r57"; native = None; time_created = None;
              time_completed = None }));
  check "D57 compaction encrypted wins over text"
    (Message_json.assistant_content_to_json
       (Message.Compaction_part
          { provider = "p57"; id = Some "c57";
            encrypted = Some "enc57"; text = Some "plain57" })
     = Message.Object
         [ ("type", Message.String "compaction");
           ("provider", Message.String "p57");
           ("id", Message.String "c57");
           ("encrypted", Message.String "enc57") ]);
  check "D57 compaction text null roundtrip"
    (Message_json.assistant_content_of_json
       (Message_json.assistant_content_to_json
          (Message.Compaction_part
             { provider = "p57"; id = None; encrypted = None;
               text = None }))
     = Ok
         (Message.Compaction_part
            { provider = "p57"; id = None; encrypted = None;
              text = None }));
  let tool57 =
    Message.Tool
      { id = "call57"; name = "bash57"; executed = Some true;
        native = None; state = completed57;
        time_created = 57003L; time_ran = Some 57004L;
        time_completed = Some 57005L }
  in
  check "D57 assistant tool roundtrip"
    (Message_json.assistant_content_of_json
       (Message_json.assistant_content_to_json tool57)
     = Ok tool57);
  check "D57 assistant unknown type error"
    (Message_json.assistant_content_of_json
       (Message.Object [ ("type", Message.String "audio57") ])
     = Error "unknown assistant content type: audio57");
  check "D57 assistant tool bad executed error"
    (Message_json.assistant_content_of_json
       (Message.Object
          [ ("type", Message.String "tool");
            ("id", Message.String "call57");
            ("name", Message.String "bash57");
            ("executed", Message.String "yes57");
            ( "state",
              Message_json.tool_state_to_json
                (Message.Streaming { input = "" }) );
            ( "time",
              Message.Object [ ("created", Message.Int 57003) ] ) ])
     = Error "expected boolean");

  (* D58 (muse 91111, D57 rerun PASS merged): Message_json
     location_ref/shell_output codecs and top-level to_json/of_json
     remainder -- all eleven message variants roundtrip, optional
     omission, compaction three statuses with native split, and
     decode validation error arms. *)
  let base58 : Message.base =
    { id = "msg_58"; metadata = Some [ ("k58", Message.Int 58) ];
      time_created = 58001L }
  in
  let rt58 name msg =
    check name (Message_json.of_json (Message_json.to_json msg) = Ok msg)
  in
  check "D58 location_ref roundtrip workspace omitted"
    (Message_json.location_ref_of_json
       (Message_json.location_ref_to_json
          { Message.directory = "/d58"; workspaceID = Some "w58" })
     = Ok { Message.directory = "/d58"; workspaceID = Some "w58" }
     && Message_json.location_ref_to_json
          { Message.directory = "/d58"; workspaceID = None }
        = Message.Object [ ("directory", Message.String "/d58") ]);
  let shell58 : Message.shell_output =
    { output = "o58"; cursor = 3; size = 58; truncated = true }
  in
  check "D58 shell_output roundtrip"
    (Message_json.shell_output_of_json
       (Message_json.shell_output_to_json shell58)
     = Ok shell58);
  rt58 "D58 user roundtrip optionals"
    (Message.User
       { base = base58; text = "u58";
         files = Some [ Message.String "f58" ]; agents = None;
         skills = Some [] });
  rt58 "D58 assistant roundtrip optionals time"
    (Message.Assistant
       { base = base58; agent = "a58";
         model =
           { Message.id = "m58"; providerID = "p58";
             variant = Some "v58" };
         credentialID = Some "c58";
         content =
           [ Message.Text { text = "t58"; native = None } ];
         snapshot = None; finish = Some "stop"; rawFinish = None;
         native = Some [ ("n58", Message.Bool true) ];
         cost = Some 1.5; tokens = None; error = None; retry = None;
         time_first_token = Some 58002L; time_streamed = None;
         time_completed = Some 58003L });
  rt58 "D58 system synthetic roundtrip"
    (Message.System
       { base = base58; text = "s58"; description = Some "d58" });
  rt58 "D58 synthetic roundtrip no description"
    (Message.Synthetic
       { base = base58; text = "y58"; description = None });
  rt58 "D58 agent-switched roundtrip"
    (Message.AgentSelected
       { base = base58; agent = "a58"; previous = Some "old58" });
  rt58 "D58 model-switched roundtrip previous"
    (Message.ModelSelected
       { base = base58;
         model =
           { Message.id = "m58"; providerID = "p58"; variant = None };
         previous =
           Some
             { Message.id = "m57"; providerID = "p58";
               variant = None } });
  let err58 : Message.error =
    { type_ = "x58"; message = "y58"; status = Some 500;
      retryAfterMs = None }
  in
  rt58 "D58 idle roundtrip error"
    (Message.Idle
       { base = base58; outcome = "failed"; error = Some err58 });
  rt58 "D58 compaction running roundtrip"
    (Message.Compaction
       { base = base58; reason = "auto";
         status = Message.Compaction_running { summary = "sum58" } });
  rt58 "D58 compaction completed native split roundtrip"
    (Message.Compaction
       { base = base58; reason = "manual";
         status =
           Message.Compaction_completed
             { model = None; credentialID = Some "c58";
               native_messages = Some [ Message.String "nm58" ];
               native_extra = [ ("extra58", Message.Int 58) ];
               summary = "sum58"; cost = Some 2.5; tokens = None } });
  rt58 "D58 compaction failed roundtrip"
    (Message.Compaction
       { base = base58; reason = "auto";
         status =
           Message.Compaction_failed
             { error = err58; cost = None; tokens = None } });
  rt58 "D58 location-switched roundtrip previous"
    (Message.LocationSwitched
       { base = base58;
         location =
           { Message.directory = "/d58"; workspaceID = Some "w58" };
         projectID = Some "pr58"; subpath = Some "sub58";
         previous =
           Some
             ( { Message.directory = "/old58"; workspaceID = None },
               None, Some "osub58" ) });
  rt58 "D58 skill roundtrip"
    (Message.Skill
       { base = base58; skill = "sk58"; name = "n58"; text = "t58" });
  rt58 "D58 shell roundtrip output exit time"
    (Message.Shell
       { base = base58; shellID = "sh58"; command = "ls58";
         status = "exited"; exit = Some 0.; output = Some shell58;
         time_completed = Some 58004L });
  let bad58 fields = Message_json.of_json (Message.Object fields) in
  let head58 =
    [ ("id", Message.String "msg_58");
      ("time", Message.Object [ ("created", Message.Int 58001) ]) ]
  in
  check "D58 decode invalid id and unknown type errors"
    (bad58
       [ ("id", Message.String "bad58");
         ("type", Message.String "system");
         ("text", Message.String "s58");
         ("time", Message.Object [ ("created", Message.Int 58001) ]) ]
     = Error "invalid message id: bad58"
     && bad58 (head58 @ [ ("type", Message.String "audio58") ])
        = Error "unknown message type: audio58");
  check "D58 decode idle compaction shell validation errors"
    (bad58
       (head58
        @ [ ("type", Message.String "idle");
            ("outcome", Message.String "paused58") ])
     = Error "invalid idle outcome: paused58"
     && bad58
          (head58
           @ [ ("type", Message.String "compaction");
               ("status", Message.String "running");
               ("reason", Message.String "weekly58");
               ("summary", Message.String "sum58") ])
        = Error "invalid compaction reason: weekly58"
     && bad58
          (head58
           @ [ ("type", Message.String "compaction");
               ("status", Message.String "paused58");
               ("reason", Message.String "auto") ])
        = Error "invalid compaction status: paused58"
     && bad58
          (head58
           @ [ ("type", Message.String "shell");
               ("shellID", Message.String "sh58");
               ("command", Message.String "ls58");
               ("status", Message.String "paused58") ])
        = Error "invalid shell status: paused58");
  check "D58 decode compaction native messages non-array error"
    (bad58
       (head58
        @ [ ("type", Message.String "compaction");
            ("status", Message.String "completed");
            ("reason", Message.String "auto");
            ("summary", Message.String "sum58");
            ( "native",
              Message.Object
                [ ("messages", Message.String "nm58") ] ) ])
     = Error "expected native.messages array");

  (* D59 (muse 91141, D58 rerun PASS merged): Message_json JSON-text
     remainder -- json_to_string/to_string writers (scalar float
     arms, string/key escaping incl control chars), json_of_string
     parser (whitespace, literals, int/float/exponent/big-int
     fallback, string and unicode escapes, nesting) and its error
     arms, plus of_string roundtrip and error propagation. *)
  check "D59 json_to_string scalars and float arms"
    (Message_json.json_to_string Message.Null = "null"
     && Message_json.json_to_string (Message.Bool true) = "true"
     && Message_json.json_to_string (Message.Bool false) = "false"
     && Message_json.json_to_string (Message.Int (-59)) = "-59"
     && Message_json.json_to_string (Message.Float 2.) = "2.0"
     && Message_json.json_to_string (Message.Float 1.5) = "1.5"
     && Message_json.json_to_string (Message.Float 1e15)
        = "1000000000000000");
  check "D59 json_to_string string escaping control chars"
    (Message_json.json_to_string
       (Message.String "a\"b\\c\nd\re\tf\bg\012h\001i")
     = "\"a\\\"b\\\\c\\nd\\re\\tf\\bg\\fh\\u0001i\"");
  check "D59 json_to_string nested array object key escape empty"
    (Message_json.json_to_string
       (Message.Object
          [ ("k\"59", Message.Array [ Message.Int 1; Message.String "s59" ]);
            ("empty59", Message.Object []); ("arr59", Message.Array []) ])
     = "{\"k\\\"59\":[1,\"s59\"],\"empty59\":{},\"arr59\":[]}");
  check "D59 json_of_string whitespace literals nesting"
    (Message_json.json_of_string
       " \n\t { \"a59\" : [ true , false , null ] , \"b59\" : { } } "
     = Ok
         (Message.Object
            [ ( "a59",
                Message.Array
                  [ Message.Bool true; Message.Bool false; Message.Null ] );
              ("b59", Message.Object []) ]));
  check "D59 json_of_string number arms int float exponent big"
    (Message_json.json_of_string "-59" = Ok (Message.Int (-59))
     && Message_json.json_of_string "1.5" = Ok (Message.Float 1.5)
     && Message_json.json_of_string "1e3" = Ok (Message.Float 1000.)
     && Message_json.json_of_string "9999999999999999999999"
        = Ok (Message.Float 1e22));
  check "D59 json_of_string string escapes"
    (Message_json.json_of_string "\"a\\\"b\\\\c\\/d\\ne\\rf\\tg\\bh\\fi\""
     = Ok (Message.String "a\"b\\c/d\ne\rf\tg\bh\012i"));
  check "D59 json_of_string unicode escapes utf8 widths"
    (Message_json.json_of_string "\"\\u0041\\u00e9\\u4e2d\""
     = Ok (Message.String "A\195\169\228\184\173"));
  check "D59 json_of_string trailing and literal errors"
    (Message_json.json_of_string "1 2"
     = Error "trailing characters after JSON value"
     && Message_json.json_of_string "tru" = Error "expected true at 0"
     && Message_json.json_of_string "" = Error "unexpected end at 0");
  check "D59 json_of_string string escape errors"
    (Message_json.json_of_string "\"abc"
     = Error "unterminated string at 4"
     && Message_json.json_of_string "\"a\\q\""
     = Error "bad escape at 4"
     && Message_json.json_of_string "\"\\u12\""
     = Error "short unicode escape at 3"
     && Message_json.json_of_string "\"\\uzzzz\""
     = Error "bad unicode escape at 7");
  check "D59 json_of_string structure and number errors"
    (Message_json.json_of_string "[1 2]" = Error "expected , or ] at 3"
     && Message_json.json_of_string "{\"a59\" 1}"
        = Error "expected : at 7"
     && Message_json.json_of_string "-" = Error "bad number at 1");
  let msg59 =
    Message.System
      { base =
          { id = "msg_59"; metadata = None; time_created = 59001L };
        text = "s59\n\"quoted\""; description = Some "d59" }
  in
  check "D59 to_string of_string roundtrip escaped text"
    (Message_json.of_string (Message_json.to_string msg59) = Ok msg59);
  check "D59 of_string error propagation parse and decode"
    (Message_json.of_string "not-json59" = Error "expected null at 0"
     && Message_json.of_string
          "{\"id\":\"msg_59\",\"type\":\"audio59\",\"time\":{\"created\":59001}}"
        = Error "unknown message type: audio59");

  (* D60 (muse 91175, D59 rerun PASS merged): Unicode_norm remainder
     -- decompose/combining_class had zero direct test coverage
     (only reached via tool_patch/tool_read). Pin table lookup,
     recursive decomposition, canonical ordering of combining
     marks, starter barrier, and class defaults. *)
  check "D60 combining_class marks and defaults"
    (Unicode_norm.combining_class 769 = 230
     && Unicode_norm.combining_class 807 = 202
     && Unicode_norm.combining_class 97 = 0
     && Unicode_norm.combining_class 1114111 = 0);
  check "D60 decompose empty and ascii identity"
    (Unicode_norm.decompose [] = []
     && Unicode_norm.decompose [ 97; 98; 99 ] = [ 97; 98; 99 ]);
  check "D60 decompose latin1 precomposed"
    (Unicode_norm.decompose [ 192 ] = [ 65; 768 ]
     && Unicode_norm.decompose [ 233 ] = [ 101; 769 ]);
  check "D60 decompose recursive two levels"
    (Unicode_norm.decompose [ 469 ] = [ 85; 776; 772 ]
     && Unicode_norm.decompose [ 506 ] = [ 65; 778; 769 ]);
  check "D60 decompose canonical ordering cedilla before acute"
    (Unicode_norm.decompose [ 97; 769; 807 ] = [ 97; 807; 769 ]);
  check "D60 decompose ordering stable equal class"
    (Unicode_norm.decompose [ 97; 769; 768 ] = [ 97; 769; 768 ]);
  check "D60 decompose ordering never crosses starter"
    (Unicode_norm.decompose [ 97; 769; 98; 807 ]
     = [ 97; 769; 98; 807 ]);
  check "D60 decompose mixed word nfc nfd equivalence"
    (Unicode_norm.decompose [ 99; 97; 102; 233 ]
     = Unicode_norm.decompose [ 99; 97; 102; 101; 769 ]);
  check "D60 decompose unknown codepoint passthrough"
    (Unicode_norm.decompose [ 1114111; 233 ] = [ 1114111; 101; 769 ]);
  check "D60 decompose idempotent"
    (let once = Unicode_norm.decompose [ 469; 231; 506 ] in
     Unicode_norm.decompose once = once);

  (* D61 (muse 91200, D60 rerun PASS merged): Generation remainder
     -- zero direct test coverage. Pin status naming/terminality,
     running defaults, duration parsing, duration formatting,
     polling defaults/errors, and the timeout error shape. *)
  check "D61 status_name all variants"
    (Generation.status_name (Generation.Running (Generation.running ()))
     = "running"
     && Generation.status_name Generation.Completed = "completed"
     && Generation.status_name
          (Generation.Failed
             (Generation.make_error ~tag:"T" ~message:"m" ()))
        = "failed"
     && Generation.status_name Generation.Cancelled = "cancelled"
     && Generation.status_name Generation.Expired = "expired");
  check "D61 is_terminal only running is not"
    (not
       (Generation.is_terminal
          (Generation.Running (Generation.running ())))
     && Generation.is_terminal Generation.Completed
     && Generation.is_terminal Generation.Cancelled
     && Generation.is_terminal Generation.Expired);
  check "D61 running defaults none and fields kept"
    (let r = Generation.running () in
     r.Generation.progress = None && r.Generation.phase = None
     && r.Generation.preview_urls = None
     && (Generation.running ~progress:0.5 ~phase:"render" ())
          .Generation.progress
        = Some 0.5);
  check "D61 duration bare number is millis"
    (Generation.duration_of_string "250" = Some 250.
     && Generation.duration_of_string " 1.5 " = Some 1.5);
  check "D61 duration units"
    (Generation.duration_of_string "2 s" = Some 2000.
     && Generation.duration_of_string "3 minutes" = Some 180_000.
     && Generation.duration_of_string "1 h" = Some 3_600_000.
     && Generation.duration_of_string "1 weeks" = Some 604_800_000.
     && Generation.duration_of_string "500 ms" = Some 500.);
  check "D61 duration invalid rejected"
    (Generation.duration_of_string "" = None
     && Generation.duration_of_string "abc" = None
     && Generation.duration_of_string "5 parsecs" = None
     && Generation.duration_of_string "1 2 3" = None);
  check "D61 format_duration boundaries"
    (Generation.format_duration 0. = "0"
     && Generation.format_duration 1. = "1ms"
     && Generation.format_duration 1500. = "1.5s"
     && Generation.format_duration 90_000. = "1.5m"
     && Generation.format_duration 3_600_000. = "1h"
     && Generation.format_duration 86_400_000. = "1d");
  check "D61 polling defaults and custom"
    (match Generation.polling () with
     | Ok p ->
         p.Generation.interval_ms = 5000.
         && p.Generation.timeout_ms = 600_000.
     | Error _ -> false);
  check "D61 polling custom durations"
    (match Generation.polling ~interval:"2 s" ~timeout:"3 m" () with
     | Ok p ->
         p.Generation.interval_ms = 2000.
         && p.Generation.timeout_ms = 180_000.
     | Error _ -> false);
  check "D61 polling invalid names field"
    (match Generation.polling ~interval:"soon" () with
     | Error e ->
         e.Generation.tag = "InvalidRequest"
         && e.Generation.message
            = "poll.interval is not a valid duration: soon"
     | Ok _ -> false);
  check "D61 timeout_error shape"
    (let e = Generation.timeout_error "gen1" 90_000. in
     e.Generation.tag = "Timeout"
     && e.Generation.message
        = "Generation gen1 did not finish within 1.5m"
     && e.Generation.scope = Some "poll"
     && e.Generation.timeout_ms = Some 90_000
     && not e.Generation.retryable);

  (* D62 (muse 91239, D61 rerun PASS merged): Ai_request_transport
     remainder -- zero direct test coverage. Pin fetch choice,
     header/query merge precedence, URL rendering, api_with /
     resolve_api layering, and embedding chunking. *)
  check "D62 choose_fetch both ways"
    (Ai_request_transport.choose_fetch ~call_fetch:true
     = Ai_request_transport.Call_fetch
     && Ai_request_transport.choose_fetch ~call_fetch:false
        = Ai_request_transport.Client_fetch);
  check "D62 merge_headers call wins case-insensitive spelling kept"
    (Ai_request_transport.merge_headers
       [ ("Authorization", "base"); ("X-Trace", "1") ]
       [ ("authorization", "call") ]
     = [ ("X-Trace", "1"); ("authorization", "call") ]);
  check "D62 merge_headers empty overlay keeps base order"
    (Ai_request_transport.merge_headers [ ("A", "1"); ("B", "2") ] []
     = [ ("A", "1"); ("B", "2") ]
     && Ai_request_transport.merge_headers [] [ ("A", "1") ]
        = [ ("A", "1") ]);
  check "D62 header lookup case-insensitive first wins missing none"
    (Ai_request_transport.header [ ("X-A", "1"); ("x-a", "2") ] "X-a"
     = Some "1"
     && Ai_request_transport.header [ ("X-A", "1") ] "x-b" = None);
  check "D62 render_url trims base slash and encodes query"
    (Ai_request_transport.render_url ~base_url:"https://api.example.com/"
       ~path:"/v1/x" ~query:[ ("a", [ "1" ]); ("b", [ "x y" ]) ]
     = Ok "https://api.example.com/v1/x?a=1&b=x%20y");
  check "D62 render_url_opt no base invalid url error"
    (Ai_request_transport.render_url_opt ~path:"/v1/x" ()
     = Error "InvalidRequest: Invalid request URL: /v1/x");
  check "D62 merge_query later wins case-sensitive keys"
    (Ai_request_transport.merge_query
       [ ("a", [ "1" ]); ("A", [ "keep" ]) ]
       [ ("a", [ "2" ]) ]
     = [ ("A", [ "keep" ]); ("a", [ "2" ]) ]);
  check "D62 api_with merges and undefined fields ignored"
    (let api =
       Ai_request_transport.api_with Ai_request_transport.empty_api
         ~query:[ ("a", [ "1" ]) ] ~headers:[ ("X-A", "1") ] ()
     in
     let api2 =
       Ai_request_transport.api_with api ~query:[ ("a", [ "2" ]) ] ()
     in
     api2.Ai_request_transport.query = [ ("a", [ "2" ]) ]
     && api2.Ai_request_transport.headers = [ ("X-A", "1") ]
     && api2.Ai_request_transport.base_url = None
     && api2.Ai_request_transport.max_values = None);
  check "D62 resolve_api thunk base api under call"
    (let api =
       Ai_request_transport.api_with Ai_request_transport.empty_api
         ~base_url:(fun () -> "https://api.example.com")
         ~query:[ ("a", [ "api" ]); ("keep", [ "1" ]) ]
         ~headers:[ ("X-A", "api"); ("X-Keep", "1") ] ()
     in
     Ai_request_transport.resolve_api api ~path:"/v1/x"
       ~query:[ ("a", [ "call" ]) ] ~headers:[ ("x-a", "call") ] ()
     = ( Ok "https://api.example.com/v1/x?keep=1&a=call",
         [ ("X-Keep", "1"); ("x-a", "call") ] ));
  check "D62 embedding_chunks no cap single chunk"
    (Ai_request_transport.embedding_chunks ~max_values:None
       ~model_id:"m" [ 1; 2; 3 ]
     = [ [ 1; 2; 3 ] ]
     && Ai_request_transport.embedding_chunks
          ~max_values:(Some (fun _ -> None)) ~model_id:"m" [ 1 ]
        = [ [ 1 ] ]
     && Ai_request_transport.embedding_chunks
          ~max_values:(Some (fun _ -> Some 0)) ~model_id:"m" [ 1; 2 ]
        = [ [ 1; 2 ] ]);
  check "D62 embedding_chunks cap splits remainder empty"
    (Ai_request_transport.embedding_chunks
       ~max_values:(Some (fun id -> if id = "m" then Some 2 else Some 9))
       ~model_id:"m" [ 1; 2; 3; 4; 5 ]
     = [ [ 1; 2 ]; [ 3; 4 ]; [ 5 ] ]
     && Ai_request_transport.embedding_chunks
          ~max_values:(Some (fun _ -> Some 2)) ~model_id:"m" []
        = []);

  (* D63 (muse 91273, D62 rerun PASS merged): Ai_llm_request
     remainder -- zero direct test coverage. Pin recursive tool
     entry codec, tool-choice modes, tool-result typing, message
     constructors, and make_request normalization. *)
  check "D63 tool entry json async present and absent"
    (Ai_llm_request.tool_entry_to_json
       (Ai_llm_request.Tool
          { name = "read"; description = "Read file";
            input_schema = Json.Object [ ("type", Json.String "object") ];
            async_ = Some true })
     = Json.Object
         [ ("type", Json.String "tool"); ("name", Json.String "read");
           ("description", Json.String "Read file");
           ("inputSchema", Json.Object [ ("type", Json.String "object") ]);
           ("async", Json.Bool true) ]
     && Ai_llm_request.tool_entry_to_json
          (Ai_llm_request.Tool
             { name = "x"; description = ""; input_schema = Json.Object [];
               async_ = None })
        = Json.Object
            [ ("type", Json.String "tool"); ("name", Json.String "x");
              ("description", Json.String "");
              ("inputSchema", Json.Object []) ]);
  check "D63 namespace entry json recursive description optional"
    (Ai_llm_request.tool_entry_to_json
       (Ai_llm_request.Namespace
          { name = "fs"; description = None;
            tools =
              [ Ai_llm_request.Tool
                  { name = "read"; description = "r";
                    input_schema = Json.Object []; async_ = Some false } ] })
     = Json.Object
         [ ("type", Json.String "namespace"); ("name", Json.String "fs");
           ( "tools",
             Json.Array
               [ Json.Object
                   [ ("type", Json.String "tool");
                     ("name", Json.String "read");
                     ("description", Json.String "r");
                     ("inputSchema", Json.Object []);
                     ("async", Json.Bool false) ] ] ) ]);
  check "D63 tool entry roundtrip namespace nested"
    (let e =
       Ai_llm_request.Namespace
         { name = "outer"; description = Some "d";
           tools =
             [ Ai_llm_request.Namespace
                 { name = "inner"; description = None; tools = [] };
               Ai_llm_request.Tool
                 { name = "t"; description = "td";
                   input_schema = Json.Object [ ("k", Json.Number "1") ];
                   async_ = None } ] }
     in
     Ai_llm_request.tool_entry_of_json
       (Ai_llm_request.tool_entry_to_json e)
     = e);
  check "D63 tool entry of_json defaults missing and non-object"
    (Ai_llm_request.tool_entry_of_json (Json.Object [])
     = Ai_llm_request.Tool
         { name = ""; description = ""; input_schema = Json.Object [];
           async_ = None }
     && Ai_llm_request.tool_entry_of_json (Json.String "junk")
        = Ai_llm_request.Tool
            { name = ""; description = ""; input_schema = Json.Object [];
              async_ = None }
     && Ai_llm_request.tool_entry_of_json
          (Json.Object [ ("type", Json.String "namespace") ])
        = Ai_llm_request.Namespace
            { name = ""; description = None; tools = [] });
  check "D63 generation option fields schema order"
    (Ai_llm_request.generation_option_fields
     = [ "maxTokens"; "temperature"; "topP"; "topK"; "frequencyPenalty";
         "presencePenalty"; "seed"; "stop" ]);
  check "D63 tool choice string modes and named rejected"
    (Ai_llm_request.tool_choice_of_string "auto" = Ok Ai_llm_request.Auto
     && Ai_llm_request.tool_choice_of_string "none"
        = Ok Ai_llm_request.None_choice
     && Ai_llm_request.tool_choice_of_string "required"
        = Ok Ai_llm_request.Required
     && Ai_llm_request.tool_choice_of_string "read"
        = Error "force a tool with { type: \"tool\", name: \"read\" }");
  check "D63 tool choice to json all modes"
    (Ai_llm_request.tool_choice_to_json Ai_llm_request.Auto
     = Json.Object [ ("type", Json.String "auto") ]
     && Ai_llm_request.tool_choice_to_json Ai_llm_request.None_choice
        = Json.Object [ ("type", Json.String "none") ]
     && Ai_llm_request.tool_choice_to_json Ai_llm_request.Required
        = Json.Object [ ("type", Json.String "required") ]
     && Ai_llm_request.tool_choice_to_json
          (Ai_llm_request.Tool_named "read")
        = Json.Object
            [ ("type", Json.String "tool"); ("name", Json.String "read") ]);
  check "D63 tool result value typed by shape explicit wins"
    (Ai_llm_request.tool_result_value (Json.String "hi")
     = Json.Object [ ("type", Json.String "text"); ("value", Json.String "hi") ]
     && Ai_llm_request.tool_result_value (Json.Object [])
        = Json.Object [ ("type", Json.String "json"); ("value", Json.Object []) ]
     && Ai_llm_request.tool_result_value ~result_type:"json" (Json.String "hi")
        = Json.Object
            [ ("type", Json.String "json"); ("value", Json.String "hi") ]);
  check "D63 tool result part shape"
    (Ai_llm_request.tool_result_part ~id:"c1" ~name:"read" (Json.String "ok")
     = Json.Object
         [ ("type", Json.String "tool-result"); ("id", Json.String "c1");
           ("name", Json.String "read");
           ( "result",
             Json.Object
               [ ("type", Json.String "text"); ("value", Json.String "ok") ] ) ]);
  check "D63 text part cache and message roles"
    (Ai_llm_request.text_part ~cache:"ephemeral" "sys"
     = Json.Object
         [ ("type", Json.String "text"); ("text", Json.String "sys");
           ("cache", Json.Object [ ("type", Json.String "ephemeral") ]) ]
     && (Ai_llm_request.user_message "u").Ai_llm_request.role = "user"
     && (Ai_llm_request.assistant_message "a").Ai_llm_request.content
        = [ Ai_llm_request.text_part "a" ]
     && (Ai_llm_request.system_message []).Ai_llm_request.role = "system"
     && (Ai_llm_request.tool_message []).Ai_llm_request.role = "tool");
  check "D63 make_request prompt appended system part defaults"
    (let r =
       Ai_llm_request.make_request ~model_id:"m1" ~provider:"p1"
         ~system:"be terse" ~prompt:"hello"
         ~messages:[ Ai_llm_request.assistant_message "prev" ] ()
     in
     r.Ai_llm_request.kind = "language"
     && r.Ai_llm_request.system = [ Ai_llm_request.text_part "be terse" ]
     && List.map (fun m -> m.Ai_llm_request.role) r.Ai_llm_request.messages
        = [ "assistant"; "user" ]
     && r.Ai_llm_request.tools = []
     && r.Ai_llm_request.tool_choice = None
     && r.Ai_llm_request.max_tokens = None
     && r.Ai_llm_request.temperature = None
     && r.Ai_llm_request.native = None && r.Ai_llm_request.http = None
     && r.Ai_llm_request.model_options = None
     && r.Ai_llm_request.model_compatibility = None);
  check "D63 make_request options carried not defaulted"
    (let r =
       Ai_llm_request.make_request ~model_id:"m" ~provider:"p"
         ~tool_choice:Ai_llm_request.Required ~max_tokens:128
         ~temperature:0.5 ~native:(Json.Object [ ("n", Json.Bool true) ])
         ~model_options:(Json.Object [ ("o", Json.Number "2") ]) ()
     in
     r.Ai_llm_request.system = [] && r.Ai_llm_request.messages = []
     && r.Ai_llm_request.tool_choice = Some Ai_llm_request.Required
     && r.Ai_llm_request.max_tokens = Some 128
     && r.Ai_llm_request.temperature = Some 0.5
     && r.Ai_llm_request.native
        = Some (Json.Object [ ("n", Json.Bool true) ])
     && r.Ai_llm_request.model_options
        = Some (Json.Object [ ("o", Json.Number "2") ]));

  (* D64 (muse 91285, D63 rerun PASS merged): Verbosity remainder
     -- zero direct test coverage. Pin package gating, model-id
     normalization, supports_verbosity boundaries, and the
     textVerbosity precedence in default. *)
  check "D64 openai_model_id direct packages lowercase any id"
    (Verbosity.openai_model_id
       ~package:"@opencode/ai/providers/openai" ~model_id:"GPT-5.2"
     = Some "gpt-5.2"
     && Verbosity.openai_model_id
          ~package:"@opencode/ai/providers/azure/responses"
          ~model_id:"Custom-1"
        = Some "custom-1"
     && Verbosity.openai_model_id
          ~package:"@opencode/ai/providers/openai/responses" ~model_id:""
        = Some "");
  check "D64 openai_model_id bedrock mantle strips openai prefix only"
    (Verbosity.openai_model_id
       ~package:"@opencode/ai/providers/amazon-bedrock/mantle/responses"
       ~model_id:"OpenAI.GPT-5"
     = Some "gpt-5"
     && Verbosity.openai_model_id
          ~package:"@opencode/ai/providers/amazon-bedrock/mantle/responses"
          ~model_id:"anthropic.claude"
        = None
     && Verbosity.openai_model_id
          ~package:"@opencode/ai/providers/amazon-bedrock"
          ~model_id:"openai.gpt-5"
        = None);
  check "D64 openai_model_id gateways strip openai slash only"
    (Verbosity.openai_model_id
       ~package:"@opencode/ai/providers/vercel-ai-gateway"
       ~model_id:"openai/gpt-5-mini"
     = Some "gpt-5-mini"
     && Verbosity.openai_model_id
          ~package:"@opencode/ai/providers/cloudflare-ai-gateway"
          ~model_id:"anthropic/claude"
        = None
     && Verbosity.openai_model_id ~package:"aisdk:@ai-sdk/gateway"
          ~model_id:"openai/gpt-6"
        = Some "gpt-6"
     && Verbosity.openai_model_id ~package:"aisdk:@ai-sdk/openai"
          ~model_id:"gpt-5"
        = None);
  check "D64 supports gpt-6 wins over chat and image"
    (Verbosity.supports_verbosity "gpt-6"
     && Verbosity.supports_verbosity "gpt-6-chat"
     && Verbosity.supports_verbosity "prefix-gpt-6-image"
     && not (Verbosity.supports_verbosity "gpt-5-chat")
     && not (Verbosity.supports_verbosity "gpt-5.2-image"));
  check "D64 supports gpt-5 minors 1 to 6 with boundary after"
    (Verbosity.supports_verbosity "gpt-5.1"
     && Verbosity.supports_verbosity "gpt-5.6-preview"
     && Verbosity.supports_verbosity "gpt-5.2:2026"
     && Verbosity.supports_verbosity "gpt-5.3."
     && not (Verbosity.supports_verbosity "gpt-5.0")
     && not (Verbosity.supports_verbosity "gpt-5.7")
     && not (Verbosity.supports_verbosity "gpt-5.10"));
  check "D64 supports bare mini nano gpt-5 exact forms"
    (Verbosity.supports_verbosity "gpt-5"
     && Verbosity.supports_verbosity "gpt-5-mini"
     && Verbosity.supports_verbosity "gpt-5-nano-2026"
     && Verbosity.supports_verbosity "gpt-5-mini:fast"
     && not (Verbosity.supports_verbosity "gpt-5-pro")
     && not (Verbosity.supports_verbosity "gpt-5-minix")
     && not (Verbosity.supports_verbosity "gpt-5:2026"));
  check "D64 supports boundary before slash dot start only"
    (Verbosity.supports_verbosity "foo/gpt-5"
     && Verbosity.supports_verbosity "foo.gpt-5.2"
     && Verbosity.supports_verbosity "xgpt-5/gpt-5"
     && not (Verbosity.supports_verbosity "xgpt-5")
     && not (Verbosity.supports_verbosity "foo-gpt-5")
     && not (Verbosity.supports_verbosity "gpt-4o")
     && not (Verbosity.supports_verbosity ""));
  check "D64 has_text_verbosity null counts present non-object absent"
    (Verbosity.has_text_verbosity None = false
     && Verbosity.has_text_verbosity
          (Some (Json.Object [ ("textVerbosity", Json.Null) ]))
     && Verbosity.has_text_verbosity
          (Some (Json.Object [ ("textVerbosity", Json.String "high") ]))
     && not
          (Verbosity.has_text_verbosity
             (Some (Json.Object [ ("verbosity", Json.String "low") ])))
     && not (Verbosity.has_text_verbosity (Some (Json.String "x"))));
  check "D64 default low for known model nothing set"
    (Verbosity.default ~package:"@opencode/ai/providers/openai"
       ~model_id:"gpt-5.2" ~options:None ~settings:None
       ~variant_settings:None
     = Some "low"
     && Verbosity.default
          ~package:"@opencode/ai/providers/vercel-ai-gateway"
          ~model_id:"openai/gpt-5" ~options:(Some (Json.Object []))
          ~settings:(Some (Json.Object [ ("temperature", Json.Number "1") ]))
          ~variant_settings:None
        = Some "low");
  check "D64 default suppressed by options settings variant in turn"
    (let pkg = "@opencode/ai/providers/openai" in
     let set = Some (Json.Object [ ("textVerbosity", Json.Null) ]) in
     Verbosity.default ~package:pkg ~model_id:"gpt-5" ~options:set
       ~settings:None ~variant_settings:None
     = None
     && Verbosity.default ~package:pkg ~model_id:"gpt-5" ~options:None
          ~settings:set ~variant_settings:None
        = None
     && Verbosity.default ~package:pkg ~model_id:"gpt-5" ~options:None
          ~settings:None ~variant_settings:set
        = None);
  check "D64 default none for unknown package or unsupported model"
    (Verbosity.default ~package:"@opencode/ai/providers/anthropic"
       ~model_id:"gpt-5" ~options:None ~settings:None
       ~variant_settings:None
     = None
     && Verbosity.default ~package:"@opencode/ai/providers/openai"
          ~model_id:"gpt-5.7" ~options:None ~settings:None
          ~variant_settings:None
        = None
     && Verbosity.default ~package:"@opencode/ai/providers/openai"
          ~model_id:"o3" ~options:None ~settings:None
          ~variant_settings:None
        = None);
  check "D64 default case-insensitive id through gateway and bedrock"
    (Verbosity.default
       ~package:"@opencode/ai/providers/amazon-bedrock/mantle/responses"
       ~model_id:"OPENAI.GPT-5.4" ~options:None ~settings:None
       ~variant_settings:None
     = Some "low"
     && Verbosity.default ~package:"aisdk:@ai-sdk/gateway"
          ~model_id:"OpenAI/GPT-6" ~options:None ~settings:None
          ~variant_settings:None
        = Some "low");

  (* D65 (muse 91320, D64 rerun PASS merged): Tool_model_policy
     remainder -- zero direct test coverage. Pin contains,
     uses_patch gating, and model_tools hidden ordering. *)
  check "D65 full_codemode_hidden exact list and order"
    (Tool_model_policy.full_codemode_hidden
     = [ "glob"; "grep"; "webfetch" ]);
  check "D65 contains empty needle and exact match"
    (Tool_model_policy.contains "gpt-5" ""
     && Tool_model_policy.contains "" ""
     && Tool_model_policy.contains "gpt-5" "gpt-5"
     && Tool_model_policy.contains "gpt-5" "pt-"
     && not (Tool_model_policy.contains "gpt-5" "gpt-55")
     && not (Tool_model_policy.contains "" "x")
     && not (Tool_model_policy.contains "GPT-5" "gpt-"));
  check "D65 uses_patch gpt dash in either field case-insensitive"
    (let m id model_id = { Tool_model_policy.id; model_id } in
     Tool_model_policy.uses_patch (m "gpt-5" "")
     && Tool_model_policy.uses_patch (m "custom" "GPT-5.2")
     && Tool_model_policy.uses_patch (m "provider/Gpt-6" "x")
     && Tool_model_policy.uses_patch (m "xgpt-5" ""));
  check "D65 uses_patch requires dash and rejects empty"
    (let m id model_id = { Tool_model_policy.id; model_id } in
     not (Tool_model_policy.uses_patch (m "gpt5" "gpt"))
     && not (Tool_model_policy.uses_patch (m "" ""))
     && not (Tool_model_policy.uses_patch (m "claude-sonnet" "claude"))
     && not (Tool_model_policy.uses_patch (m "gpt" "5")));
  check "D65 uses_patch oss in either field vetoes"
    (let m id model_id = { Tool_model_policy.id; model_id } in
     not (Tool_model_policy.uses_patch (m "gpt-oss-120b" "gpt-5"))
     && not (Tool_model_policy.uses_patch (m "gpt-5" "gpt-oss"))
     && not (Tool_model_policy.uses_patch (m "oss/gpt-5" ""))
     && not (Tool_model_policy.uses_patch (m "GPT-5" "OSS")));
  check "D65 uses_patch gpt-4 in either field vetoes"
    (let m id model_id = { Tool_model_policy.id; model_id } in
     not (Tool_model_policy.uses_patch (m "gpt-4o" "gpt-5"))
     && not (Tool_model_policy.uses_patch (m "gpt-5" "gpt-4.1"))
     && not (Tool_model_policy.uses_patch (m "GPT-4" ""))
     && not (Tool_model_policy.uses_patch (m "gpt-40" "")));
  check "D65 model_tools nothing hidden without model or flags"
    (let r =
       Tool_model_policy.model_tools ~websearch:true
         ~full_codemode:false ()
     in
     r.Tool_model_policy.hidden = [] && r.Tool_model_policy.direct = []);
  check "D65 model_tools websearch off hides websearch only"
    ((Tool_model_policy.model_tools ~websearch:false
        ~full_codemode:false ())
       .Tool_model_policy.hidden
     = [ "websearch" ]);
  check "D65 model_tools full codemode hides search trio in order"
    ((Tool_model_policy.model_tools ~websearch:true ~full_codemode:true
        ())
       .Tool_model_policy.hidden
     = [ "glob"; "grep"; "webfetch" ]
     && (Tool_model_policy.model_tools ~websearch:false
           ~full_codemode:true ())
          .Tool_model_policy.hidden
        = [ "websearch"; "glob"; "grep"; "webfetch" ]);
  check "D65 model_tools patch model hides edit and write last"
    (let model =
       { Tool_model_policy.id = "gpt-5"; model_id = "gpt-5" }
     in
     (Tool_model_policy.model_tools ~model ~websearch:true
        ~full_codemode:false ())
       .Tool_model_policy.hidden
     = [ "edit"; "write" ]
     && (Tool_model_policy.model_tools ~model ~websearch:false
           ~full_codemode:true ())
          .Tool_model_policy.hidden
        = [ "websearch"; "glob"; "grep"; "webfetch"; "edit"; "write" ]);
  check "D65 model_tools non-patch model hides patch last"
    (let model =
       { Tool_model_policy.id = "claude-sonnet"; model_id = "claude" }
     in
     (Tool_model_policy.model_tools ~model ~websearch:true
        ~full_codemode:false ())
       .Tool_model_policy.hidden
     = [ "patch" ]
     && (Tool_model_policy.model_tools ~model ~websearch:false
           ~full_codemode:true ())
          .Tool_model_policy.hidden
        = [ "websearch"; "glob"; "grep"; "webfetch"; "patch" ]);
  check "D65 model_tools oss and gpt-4 models hide patch direct empty"
    (let oss = { Tool_model_policy.id = "gpt-oss"; model_id = "gpt-oss" } in
     let g4 = { Tool_model_policy.id = "gpt-4o"; model_id = "gpt-4o" } in
     let r1 =
       Tool_model_policy.model_tools ~model:oss ~websearch:true
         ~full_codemode:false ()
     in
     let r2 =
       Tool_model_policy.model_tools ~model:g4 ~websearch:true
         ~full_codemode:false ()
     in
     r1.Tool_model_policy.hidden = [ "patch" ]
     && r2.Tool_model_policy.hidden = [ "patch" ]
     && r1.Tool_model_policy.direct = []
     && r2.Tool_model_policy.direct = []);


  (* D66 (muse 91335): Fuzzy_accents fold table -- zero direct
     test references before this face. The table is consumed by
     binary search in Fuzzy.remove_accents, so key order is a
     load-bearing invariant, not cosmetics. *)
  check "D66 fold table length and endpoints"
    (Array.length Fuzzy_accents.fold = 611
     && Fuzzy_accents.fold.(0) = (0xc0, "A")
     && Fuzzy_accents.fold.(609) = (0x212a, "K")
     && Fuzzy_accents.fold.(610) = (0x212b, "A"));
  check "D66 fold keys strictly increasing for binary search"
    (let ok = ref true in
     for i = 0 to Array.length Fuzzy_accents.fold - 2 do
       if fst Fuzzy_accents.fold.(i) >= fst Fuzzy_accents.fold.(i + 1)
       then ok := false
     done;
     !ok);
  check "D66 combining marks 0300-036f all present and dropped"
    (let lookup cp =
       Array.find_opt (fun (k, _) -> k = cp) Fuzzy_accents.fold
     in
     let ok = ref true in
     for cp = 0x300 to 0x36f do
       match lookup cp with
       | Some (_, "") -> ()
       | _ -> ok := false
     done;
     !ok
     && Array.fold_left
          (fun n (_, v) -> if v = "" then n + 1 else n)
          0 Fuzzy_accents.fold
        = 112);
  check "D66 non-decomposing letters absent from fold"
    (List.for_all
       (fun cp ->
         not (Array.exists (fun (k, _) -> k = cp) Fuzzy_accents.fold))
       [ 0xc6; 0xd0; 0xd7; 0xd8; 0xde; 0xdf; 0xe6; 0xf0; 0xf7; 0xf8;
         0xfe; 0x131; 0x152; 0x153; 0x141; 0x142; 0x370 ]);
  check "D66 spot folds latin extended and vietnamese"
    (let lookup cp =
       Option.map snd
         (Array.find_opt (fun (k, _) -> k = cp) Fuzzy_accents.fold)
     in
     lookup 0xc7 = Some "C" && lookup 0xd1 = Some "N"
     && lookup 0xff = Some "y" && lookup 0x130 = Some "I"
     && lookup 0x178 = Some "Y" && lookup 0x1edf = Some "o"
     && lookup 0x1ee0 = Some "O" && lookup 0x1ef8 = Some "Y");
  check "D66 escape folds keep the undecomposed letter"
    (let lookup cp =
       Option.map snd
         (Array.find_opt (fun (k, _) -> k = cp) Fuzzy_accents.fold)
     in
     lookup 0x1e2 = Some "\u{c6}" && lookup 0x1e3 = Some "\u{e6}"
     && lookup 0x1fe = Some "\u{d8}" && lookup 0x1ff = Some "\u{f8}");


  (* D67 (muse 91382): Tool_schema_projection -- zero direct
     test references before this face. Pins gemini/moonshot
     projection, object-root, sanitizer selection precedence
     (explicit > protocol > model name; unknown name falls
     back to root only; object_root pre-empts moonshot enum
     type derivation), empty-input gate and issue rendering. *)
  (let module T = Tool_schema_projection in
   let j = Json.parse_exn in
   let s v = Json.to_string v in
   check "D67 sanitizer names and ci contains"
     (T.sanitizer_of_name "gemini" = Some T.Gemini
      && T.sanitizer_of_name "moonshot" = Some T.Moonshot
      && T.sanitizer_of_name "none" = Some T.No_sanitizer
      && T.sanitizer_of_name "Gemini" = None
      && T.contains_ci "Google-GEMINI-2" "gemini"
      && T.contains_ci "abc" "" && not (T.contains_ci "abc" "abcd"));
   check "D67 object_root branches"
     (s (T.object_root (j "{}")) = {|{"type":"object"}|}
      && s (T.object_root (j {|{"type":"string"}|}))
         = {|{"type":"string"}|}
      && s (T.object_root (j {|{"not":{"type":"null"},"title":"x"}|}))
         = {|{"type":"object","title":"x"}|}
      && s (T.object_root (j {|{"anyOf":[{"type":"object"}],"title":"y"}|}))
         = {|{"type":"object","title":"y"}|});
   check "D67 gemini required filter and exclusive bounds"
     (s
        (T.gemini
           (j
              {|{"type":"object","properties":{"a":{"type":"string"}},"required":["a","b",1],"minimum":5,"exclusiveMinimum":true,"maximum":9,"exclusiveMaximum":false}|}))
      = {|{"type":"object","properties":{"a":{"type":"string"}},"required":["a"],"exclusiveMinimum":5,"maximum":9}|});
   check "D67 gemini tuple items and value keywords untouched"
     (s
        (T.gemini
           (j {|{"items":[{"type":"string"}],"default":{"items":[1]}}|}))
      = {|{"prefixItems":[{"type":"string"}],"default":{"items":[1]}}|});
   check "D67 gemini cuts required self ref keeps optional"
     (let def req =
        Printf.sprintf
          {|{"$defs":{"Node":{"properties":{"next":{"$ref":"#/$defs/Node"}},"required":%s}}}|}
          req
      in
      s (T.gemini (j (def {|["next"]|})))
      = {|{"$defs":{"Node":{"properties":{"next":{}},"required":["next"]}}}|}
      && s (T.gemini (j (def "[]"))) = def "[]");
   check "D67 moonshot enum derived type and ref collapse"
     (s (T.moonshot (j {|{"enum":["a",null]}|}))
      = {|{"type":["string","null"],"enum":["a",null]}|}
      && s (T.moonshot (j {|{"enum":[1,2]}|}))
         = {|{"type":"number","enum":[1,2]}|}
      && s (T.moonshot (j {|{"enum":[1,"a",null]}|}))
         = {|{"enum":[1,"a",null]}|}
      && s (T.moonshot (j {|{"$ref":"#/x","description":"dropped"}|}))
         = {|{"$ref":"#/x"}|});
   check "D67 moonshot tuple merge and unevaluated drop"
     (s
        (T.moonshot
           (j
              {|{"prefixItems":[{"type":"string"}],"items":{"type":"number"},"unevaluatedItems":false}|}))
      = {|{"items":{"anyOf":[{"type":"string"},{"type":"number"}]}}|});
   check "D67 model compatibility selection precedence"
     (let schema = j {|{"properties":{"a":{}},"required":["a","b"]}|} in
      let req v = Json.find "required" v in
      req (T.model_compatibility ~model_id:"gemini-x" schema)
      = Some (j {|["a"]|})
      && req
           (T.model_compatibility ~sanitizer:"none" ~model_id:"gemini-x"
              schema)
         = Some (j {|["a","b"]|})
      && req
           (T.model_compatibility ~sanitizer:"bogus" ~model_id:"gemini-x"
              schema)
         = Some (j {|["a","b"]|})
      && Json.find "type"
           (T.model_compatibility ~model_id:"KIMI-k2" (j {|{"enum":["a"]}|}))
         = Some (Json.String "object")
      && s (T.model_compatibility ~model_id:"plain" (j "{}"))
         = {|{"type":"object"}|});
   check "D67 empty input schema gate"
     (Option.map s
        (T.empty_input_json_schema
           (j {|{"not":{"type":"null"},"title":"t"}|}))
      = Some
          {|{"title":"t","type":"object","properties":{},"additionalProperties":false}|}
      && T.empty_input_json_schema
           (j {|{"not":{"type":"null"},"minProperties":1}|})
         = None
      && T.empty_input_json_schema (j "{}") = None);
   check "D67 issue rendering validate and strip"
     (T.issue_to_string { T.message = "bad"; path = [ "a"; "b" ] }
      = "bad\n  at [\"a\", \"b\"]"
      && T.validate_standard
           ~validate:(fun _ -> Error [ { T.message = "no"; path = [ "x" ] } ])
           ()
         = Error "no\n  at [\"x\"]"
      && s (T.strip_schema_key (j {|{"$schema":"u","type":"object"}|}))
         = {|{"type":"object"}|}
      && T.invalid_tool_input "m" = "Invalid tool input: m");
   check "D67 tools namespace recursion"
     (match
        T.tools ~model_id:"gemini-x"
          [
            T.Namespace
              {
                name = "ns";
                tools =
                  [
                    T.Tool
                      {
                        name = "t";
                        input_schema =
                          j {|{"properties":{"a":{}},"required":["a","b"]}|};
                      };
                  ];
              };
          ]
      with
      | [ T.Namespace { tools = [ T.Tool t ]; _ } ] ->
          Json.find "required" t.input_schema = Some (j {|["a"]|})
      | _ -> false));


  (* D68 (muse 91402): Js_subset -- zero direct test references
     before this face (sole lib module with none). Pins the
     automation-code evaluator: input binding, optional chain
     vs loud null deref, decl/compound-assign/if, precedence,
     value-semantics logic, typeof/unary, templates, literals,
     Math/JSON/String/Number/Boolean builtins, and loud errors
     for anything outside the subset. *)
  (let module J = Js_subset in
   let input =
     Message.Object
       [
         ("name", Message.String "x");
         ("state", Message.Object [ ("count", Message.Int 3) ]);
       ]
   in
   let run code = J.eval_program ~input code in
   let ok code v = run code = Ok v in
   let err code frag =
     match run code with
     | Error m ->
         let rec go i =
           i + String.length frag <= String.length m
           && (String.sub m i (String.length frag) = frag || go (i + 1))
         in
         go 0
     | Ok _ -> false
   in
   check "D68 input binding member and optional chain"
     (ok "return input.state.count + 1" (Message.Int 4)
      && ok {|return input.missing?.deep ?? "dflt"|}
           (Message.String "dflt")
      && ok "return input.missing" Message.Null
      && err "return input.missing.deep" "TypeError");
   check "D68 decl compound assign and if else"
     (ok "let x = 2; x += 3; x *= 2; if (x > 9) return x; else return 0"
        (Message.Int 10)
      && ok "const y = 5; if (y < 0) { return 1; } return 2"
           (Message.Int 2));
   check "D68 arithmetic precedence concat modulo division"
     (ok "return 1 + 2 * 3" (Message.Int 7)
      && ok {|return "a" + 1 + true|} (Message.String "a1true")
      && ok "return 7 % 3" (Message.Int 1)
      && ok "return 7 / 2" (Message.Float 3.5));
   check "D68 equality and comparison"
     (ok {|return 1 === "1"|} (Message.Bool false)
      && ok "return null == undefined" (Message.Bool true)
      && ok "return 2 <= 2 && 3 > 2" (Message.Bool true));
   check "D68 logic value semantics and nullish"
     (ok {|return 0 || "x"|} (Message.String "x")
      && ok {|return "a" && "b"|} (Message.String "b")
      && ok {|return "" ?? "y"|} (Message.String "")
      && ok "return null ?? 7" (Message.Int 7));
   check "D68 ternary typeof and unary"
     (ok {|return true ? "yes" : "no"|} (Message.String "yes")
      && ok "return typeof null" (Message.String "object")
      && ok "return typeof [1]" (Message.String "object")
      && ok {|return !""|} (Message.Bool true)
      && ok {|return -"3"|} (Message.Int (-3))
      && ok {|return +"2.5"|} (Message.Float 2.5));
   check "D68 template literal interpolation"
     (ok "return `hi ${input.name} ${1 + 2}`" (Message.String "hi x 3"));
   check "D68 object array literals index and length"
     (ok
        "const a = [10, 20]; const o = {a, n: a.length}; return o.a[1] + o.n"
        (Message.Int 22)
      && ok {|return "abc"[1]|} (Message.String "b")
      && ok {|return "abc".length|} (Message.Int 3)
      && ok "return [1,2][5]" Message.Null);
   check "D68 Math JSON and coercion builtins"
     (ok "return Math.max(1, 9, 3)" (Message.Int 9)
      && ok "return Math.floor(2.7)" (Message.Int 2)
      && ok "return JSON.stringify({a: 1})" (Message.String {|{"a":1}|})
      && ok {|return JSON.parse('{"a": 2.5}').a|} (Message.Float 2.5)
      && ok {|return Number("42")|} (Message.Int 42)
      && ok "return String(null)" (Message.String "null")
      && ok {|return Boolean("")|} (Message.Bool false));
   check "D68 lex comments escapes and number forms"
     (ok {|/* c */ return "a\nbé" // tail|} (Message.String "a\nb\xc3\xa9")
      && ok "return 1e3" (Message.Int 1000)
      && ok "return .5" (Message.Float 0.5));
   check "D68 loud errors and empty return"
     (err "return nope" "ReferenceError"
      && err "return foo()" "not supported"
      && err "return Math.random()" "not supported"
      && err {|return "unterminated|} "unterminated"
      && ok "return;" Message.Null
      && ok "const z = 1;" Message.Null));


  (* D69 (muse 91474): Shell_cleanup -- one direct test call before
     this face (expired-across-projects in test_ut_core8). Pins the
     remainder: output-file pattern edges, strict retention
     boundary, running-process file protection, the terminate
     matrix (stale/gone/fresh, exited_at fallback), and no-op
     shapes (missing root, non-project entries, named subdirs). *)
  (let module SC = Shell_cleanup in
   let now = 1_800_000_000. in
   let cutoff = now -. SC.retention_seconds in
   check "D69 retention is seven days"
     (SC.directory = "shell" && SC.retention_seconds = 604_800.);
   check "D69 output file pattern accepts"
     (SC.is_output_file "sh_0123456789ab.out"
      && SC.is_output_file "sh_0123456789abXYZ.out"
      && SC.is_output_file "sh_ffffffffffff.out");
   check "D69 output file pattern rejects"
     (not (SC.is_output_file "sh_0123456789a.out")
      && not (SC.is_output_file "sh_0123456789AB.out")
      && not (SC.is_output_file "sh_0123456789ag.out")
      && not (SC.is_output_file "sh_0123456789ab.out.bak")
      && not (SC.is_output_file "sh_0123456789ab")
      && not (SC.is_output_file "xh_0123456789ab.out"));
   let root =
     Filename.concat (Filename.get_temp_dir_name ())
       (Printf.sprintf "ocaml-d69-%d-%d" (Unix.getpid ())
          (Random.int 1_000_000))
   in
   let write path mtime =
     Tool_output.ensure_dir (Filename.dirname path);
     Tool_output.write_file path "x";
     Unix.utimes path now mtime;
     path
   in
   let proj = Filename.concat root "shell/proj" in
   let at name = Filename.concat proj name in
   let boundary = write (at "sh_aaaaaaaaaaaa.out") cutoff in
   let just_old = write (at "sh_bbbbbbbbbbbb.out") (cutoff -. 1.) in
   let running_file = write (at "sh_cccccccccccc.out") (cutoff -. 100.) in
   let fresh_file = write (at "sh_dddddddddddd.out") now in
   let stale_file = write (at "sh_eeeeeeeeeeee.out") now in
   let started_file = write (at "sh_ffffffffffff.out") now in
   let loose =
     write
       (Filename.concat root "shell/sh_999999999999.out")
       (cutoff -. 100.)
   in
   Tool_output.ensure_dir (at "sh_111111111111.out");
   let terminated = ref [] in
   let proc id output_path running started_at exited_at : SC.process =
     { id; output_path; running; started_at; exited_at }
   in
   SC.cleanup ~data_dir:root ~now
     ~processes:
       [
         proc "run" running_file true (cutoff -. 100.) None;
         proc "stale" stale_file false (cutoff -. 200.)
           (Some (cutoff -. 1.));
         proc "gone" (at "sh_222222222222.out") false now (Some now);
         proc "fresh" fresh_file false now (Some now);
         proc "started" started_file false (cutoff -. 1.) None;
         proc "run-gone" (at "sh_333333333333.out") true
           (cutoff -. 100.) None;
       ]
     ~terminate:(fun id -> terminated := id :: !terminated)
     ();
   check "D69 strict boundary kept just-old removed"
     (Sys.file_exists boundary && not (Sys.file_exists just_old));
   check "D69 running file protected fresh kept"
     (Sys.file_exists running_file && Sys.file_exists fresh_file);
   check "D69 loose file and named subdir untouched"
     (Sys.file_exists loose
      && Sys.file_exists (at "sh_111111111111.out"));
   check "D69 terminate stale gone and started-fallback only"
     (List.sort compare !terminated = [ "gone"; "stale"; "started" ]);
   let direct_old = write (at "anything.txt") (cutoff -. 5.) in
   let direct_fresh = write (at "keep.txt") now in
   SC.cleanup_files ~now
     [ direct_old; direct_fresh; at "missing.txt" ];
   check "D69 cleanup_files direct and missing ignored"
     (not (Sys.file_exists direct_old) && Sys.file_exists direct_fresh);
   SC.cleanup ~data_dir:(Filename.concat root "nope") ~now ();
   check "D69 missing data dir is a no-op" true);

  (* D70 (muse 91493): Ai_speech -- only three direct test calls
     before this face (check_unsupported_full in test_par53). Pins
     the remainder: describe/mime tables, sample-rate parsing,
     provider/gemini-3.8 routing, speed/usage validation, the
     unsupported matrix, stream-frame classification, and NDJSON
     timestamp records across chunk splits. *)
  (let module S = Ai_speech in
   check "D70 mime_of_format table"
     (S.mime_of_format "wav" = "audio/wav"
      && S.mime_of_format "pcm" = "audio/pcm"
      && S.mime_of_format "opus" = "audio/ogg"
      && S.mime_of_format "aac" = "audio/aac"
      && S.mime_of_format "flac" = "audio/flac"
      && S.mime_of_format "mp3" = "audio/mpeg"
      && S.mime_of_format "ogg" = "application/octet-stream");
   let info d =
     match d.S.info with
     | Some i -> (i.S.format, i.S.encoding, i.S.sample_rate, i.S.channels)
     | None -> ("", None, None, None)
   in
   check "D70 describe_openai native wins and pcm info"
     (let d =
        S.describe_openai ~format:(Some "mp3") ~native_format:(Some "pcm")
      in
      d.S.media_type = "audio/pcm"
      && info d = ("pcm", Some "pcm_s16le", Some 24000, Some 1));
   check "D70 describe_openai defaults mp3"
     (let d = S.describe_openai ~format:None ~native_format:None in
      d.S.media_type = "audio/mpeg" && info d = ("mp3", None, None, None));
   check "D70 describe_deepgram headerless none container"
     (let d =
        S.describe_deepgram ~encoding:(Some "linear16")
          ~container:(Some "none") ~sample_rate:None
      in
      d.S.media_type = "audio/pcm"
      && info d = ("pcm", Some "pcm_s16le", Some 24000, Some 1));
   check "D70 describe_deepgram mulaw rate and wav default"
     (let d =
        S.describe_deepgram ~encoding:(Some "mulaw")
          ~container:(Some "none") ~sample_rate:(Some 16000)
      in
      d.S.media_type = "audio/mulaw"
      && info d = ("pcm", Some "pcm_mulaw", Some 16000, Some 1)
      && (let d2 =
            S.describe_deepgram ~encoding:(Some "alaw") ~container:None
              ~sample_rate:None
          in
          d2.S.media_type = "audio/wav"
          && info d2 = ("wav", None, None, None)));
   check "D70 describe_deepgram default mp3"
     (let d =
        S.describe_deepgram ~encoding:None ~container:None ~sample_rate:None
      in
      d.S.media_type = "audio/mpeg" && info d = ("mp3", None, None, None));
   check "D70 sample_rate_of_mime"
     (S.sample_rate_of_mime (Some "audio/L16;rate=16000") = Some 16000
      && S.sample_rate_of_mime (Some "audio/L16;RATE=8000;x=1") = Some 8000
      && S.sample_rate_of_mime (Some "audio/wav") = None
      && S.sample_rate_of_mime (Some "audio/L16;rate=abc") = None
      && S.sample_rate_of_mime None = None);
   check "D70 describe_google wav and pcm"
     (let d = S.describe_google ~mime_type:(Some "Audio/WAV;rate=22050") in
      d.S.media_type = "audio/wav"
      && info d = ("wav", None, Some 22050, None)
      && (let d2 = S.describe_google ~mime_type:None in
          d2.S.media_type = "audio/L16;codec=pcm;rate=24000"
          && info d2 = ("pcm", Some "pcm_s16le", Some 24000, Some 1)));
   check "D70 provider_of_route and gemini38 boundaries"
     (S.provider_of_route "openai-speech" = "openai"
      && S.provider_of_route "xai-speech" = "xai"
      && S.provider_of_route "other-route" = "other-route"
      && S.is_gemini_38_tts "gemini-3.8-flash-tts"
      && S.is_gemini_38_tts "gemini-3.8-flash-tts-hd"
      && not (S.is_gemini_38_tts "gemini-3.8-flash-ttsx")
      && not (S.is_gemini_38_tts "gemini-3.8-tts")
      && not (S.is_gemini_38_tts "gemini-3.9-flash-tts"));
   check "D70 valid_speed and usage header"
     (S.valid_speed None && S.valid_speed (Some 1.5)
      && not (S.valid_speed (Some 0.))
      && not (S.valid_speed (Some (-1.)))
      && not (S.valid_speed (Some Float.nan))
      && not (S.valid_speed (Some Float.infinity))
      && S.parse_usage_header (Some " 12.5 ") = Some 12.5
      && S.parse_usage_header (Some "0") = Some 0.
      && S.parse_usage_header (Some "-1") = None
      && S.parse_usage_header (Some "inf") = None
      && S.parse_usage_header (Some "  ") = None
      && S.parse_usage_header None = None);
   let op ?speed ?language ?(language_allowed = false) ~route ~model ~format
       ~timestamps ~instructions ~voice ~stream () =
     match
       S.check_unsupported_full ?speed ?language ~language_allowed ~route
         ~model ~format ~timestamps ~instructions ~voice ~stream ()
     with
     | Some u -> Some (u.S.operation, u.S.provider)
     | None -> None
   in
   check "D70 unsupported openai order and language_allowed"
     (op ~language:(Some (Some "en")) ~route:"openai-speech" ~model:"tts-1"
        ~format:(Some "ogg") ~timestamps:true ~instructions:None ~voice:None
        ~stream:false ()
      = Some ("media.language", "openai")
      && op ~language:(Some (Some "en")) ~language_allowed:true
           ~route:"openai-speech" ~model:"tts-1" ~format:(Some "mp3")
           ~timestamps:false ~instructions:None ~voice:None ~stream:false ()
         = None
      && op ~route:"openai-speech" ~model:"tts-1" ~format:(Some "ogg")
           ~timestamps:true ~instructions:None ~voice:None ~stream:false ()
         = Some ("media.timestamps", "openai"));
   check "D70 unsupported google gemini38 pcm stream gate"
     (op ~route:"google-speech" ~model:"gemini-3.8-flash-tts"
        ~format:(Some "pcm") ~timestamps:false ~instructions:None
        ~voice:None ~stream:false ()
      = Some ("media.format", "google")
      && op ~route:"google-speech" ~model:"gemini-3.8-flash-tts"
           ~format:(Some "pcm") ~timestamps:false ~instructions:None
           ~voice:None ~stream:true ()
         = None);
   check "D70 unsupported elevenlabs cartesia deepgram xai unknown"
     (op ~route:"elevenlabs-speech" ~model:"m" ~format:(Some "wav")
        ~timestamps:false ~instructions:None ~voice:None ~stream:true ()
      = Some ("media.format", "elevenlabs")
      && op ~route:"cartesia-speech" ~model:"m" ~format:(Some "wav")
           ~timestamps:false ~instructions:None ~voice:None ~stream:true ()
         = Some ("media.format", "cartesia")
      && op ~route:"deepgram-speech" ~model:"m" ~format:None
           ~timestamps:true ~instructions:(Some "x") ~voice:(Some "v")
           ~stream:false ()
         = Some ("media.voice", "deepgram")
      && op ~route:"xai-speech" ~model:"m" ~format:(Some "opus")
           ~timestamps:false ~instructions:None ~voice:None ~stream:false ()
         = Some ("media.format", "xai")
      && op ~route:"nope-speech" ~model:"m" ~format:(Some "opus")
           ~timestamps:true ~instructions:(Some "x") ~voice:(Some "v")
           ~stream:true ()
         = None);
   check "D70 classify_openai_frame"
     (S.classify_openai_frame
        {|{"type":"speech.audio.delta","audio":"aGVsbG8="}|}
      = None
      && (match
            S.classify_openai_frame
              {|{"type":"speech.audio.delta","audio":"not b64!"}|}
          with
          | Some (S.Invalid_output _) -> true
          | _ -> false)
      && (match S.classify_openai_frame {|{"type":"speech.audio.delta"}|} with
          | Some (S.Invalid_output _) -> true
          | _ -> false)
      && S.classify_openai_frame {|{"type":"speech.audio.done"}|} = None
      && (match S.classify_openai_frame "not json" with
          | Some (S.Invalid_output "not json") -> true
          | _ -> false));
   check "D70 classify_cartesia and google"
     ((match
         S.classify_cartesia_frame
           {|{"type":"error","title":"bad","message":"nope"}|}
       with
       | Some (S.Invalid_request "Cartesia stream failed (bad): nope") ->
           true
       | _ -> false)
      && (match S.classify_cartesia_frame {|{"type":"error"}|} with
          | Some (S.Invalid_request "Cartesia stream failed (error): ") ->
              true
          | _ -> false)
      && S.classify_cartesia_frame {|{"type":"chunk"}|} = None
      && (match
            S.classify_google_body
              {|{"promptFeedback":{"blockReason":"SAFETY"}}|}
          with
          | Some (S.Content_filter _) -> true
          | _ -> false)
      && S.classify_google_body {|{"candidates":[]}|} = None
      && S.classify_google_body "not json" = None);
   check "D70 records_of_chunks split and events"
     (let line1 =
        {|{"audio_base64":"AAA","alignment":{"characters":["h","i"],"character_start_times_seconds":[0,0.5],"character_end_times_seconds":[0.5]}}|}
      in
      let records =
        S.records_of_chunks
          [ String.sub line1 0 20; String.sub line1 20 (String.length line1 - 20) ^ "\nnot json\n"; {|{"audio_base64":"BBB"}|} ^ "\n" ]
      in
      List.length records = 2
      && (match records with
          | [ r1; r2 ] ->
              r1.S.audio_base64 = "AAA" && r2.S.audio_base64 = "BBB"
              && r2.S.items = []
              && (match r1.S.items with
                  | [ a; b ] ->
                      a.S.text = "h" && a.S.start_seconds = 0.
                      && a.S.end_seconds = 0.5 && b.S.text = "i"
                      && b.S.start_seconds = 0.5 && b.S.end_seconds = 0.
                  | _ -> false)
          | _ -> false)
      && S.event_types_of_records records
         = [ "audio-delta"; "timestamps"; "audio-delta"; "timestamps"; "finish" ]
      && S.parse_record "not json" = None));

  (* D71 (muse 91504): Pty_info -- only pid 0 / pid -1 were pinned
     before this face (test_ut_core8/core14). Pins the remainder of
     decode: full record, id prefix boundary, status set, args and
     exitCode validation with its distinct error, missing/wrong-typed
     fields, extra fields, duplicate-field first-wins, non-object
     input, and the info_json roundtrip. *)
  (let base =
     [
       ("id", Json.String "pty_01J");
       ("title", Json.String "demo");
       ("command", Json.String "/bin/sh");
       ("args", Json.Array [ Json.String "-l"; Json.String "-i" ]);
       ("cwd", Json.String "/tmp");
       ("status", Json.String "exited");
       ("pid", Json.Number "4242");
       ("exitCode", Json.Number "3");
     ]
   in
   let set key value fields =
     List.map (fun (k, v) -> if k = key then (k, value) else (k, v)) fields
   in
   let drop key fields = List.filter (fun (k, _) -> k <> key) fields in
   let dec fields = Pty_info.decode (Json.Object fields) in
   check "D71 full record decodes"
     (match dec base with
      | Ok i ->
          i.Pty.id = "pty_01J" && i.Pty.title = "demo"
          && i.Pty.command = "/bin/sh" && i.Pty.args = [ "-l"; "-i" ]
          && i.Pty.cwd = "/tmp" && i.Pty.status = "exited"
          && i.Pty.pid = 4242 && i.Pty.exit_code = Some 3
      | Error _ -> false);
   check "D71 exitCode absent is None and zero is Some 0"
     ((match dec (drop "exitCode" base) with
       | Ok i -> i.Pty.exit_code = None
       | Error _ -> false)
      && (match dec (set "exitCode" (Json.Number "0") base) with
          | Ok i -> i.Pty.exit_code = Some 0
          | Error _ -> false));
   check "D71 id prefix boundary"
     (Result.is_ok (dec (set "id" (Json.String "pty") base))
      && Result.is_ok (dec (set "id" (Json.String "ptyx") base))
      && dec (set "id" (Json.String "pt") base)
         = Error "Pty.Info: invalid info"
      && dec (set "id" (Json.String "PTY_01J") base)
         = Error "Pty.Info: invalid info"
      && dec (set "id" (Json.String "") base)
         = Error "Pty.Info: invalid info");
   check "D71 status set is running or exited only"
     (Result.is_ok (dec (set "status" (Json.String "running") base))
      && dec (set "status" (Json.String "Running") base)
         = Error "Pty.Info: invalid info"
      && dec (set "status" (Json.String "done") base)
         = Error "Pty.Info: invalid info");
   check "D71 args element type and exitCode use distinct error"
     (dec (set "args" (Json.Array [ Json.String "-l"; Json.Number "1" ]) base)
      = Error "Pty.Info: invalid args or exitCode"
      && dec (set "exitCode" (Json.Number "-1") base)
         = Error "Pty.Info: invalid args or exitCode"
      && dec (set "exitCode" (Json.Number "1.5") base)
         = Error "Pty.Info: invalid args or exitCode"
      && dec (set "exitCode" (Json.String "3") base)
         = Error "Pty.Info: invalid args or exitCode"
      && dec (set "exitCode" Json.Null base)
         = Error "Pty.Info: invalid args or exitCode");
   check "D71 args not array and empty args"
     (dec (set "args" (Json.String "-l") base)
      = Error "Pty.Info: invalid info"
      && (match dec (set "args" (Json.Array []) base) with
          | Ok i -> i.Pty.args = []
          | Error _ -> false));
   check "D71 pid must be a non-negative integer number"
     (dec (set "pid" (Json.Number "1.5") base)
      = Error "Pty.Info: invalid info"
      && dec (set "pid" (Json.String "4242") base)
         = Error "Pty.Info: invalid info"
      && dec (drop "pid" base) = Error "Pty.Info: invalid info"
      && Result.is_ok (dec (set "pid" (Json.Number "0") base)));
   check "D71 missing and wrong-typed string fields"
     (List.for_all
        (fun key -> dec (drop key base) = Error "Pty.Info: invalid info")
        [ "id"; "title"; "command"; "args"; "cwd"; "status" ]
      && dec (set "title" (Json.Number "1") base)
         = Error "Pty.Info: invalid info"
      && dec (set "cwd" Json.Null base) = Error "Pty.Info: invalid info");
   check "D71 extra fields ignored, duplicate field first wins"
     ((match dec (("extra", Json.Bool true) :: base) with
       | Ok i -> i.Pty.id = "pty_01J"
       | Error _ -> false)
      && (match dec (("title", Json.String "first") :: base) with
          | Ok i -> i.Pty.title = "first"
          | Error _ -> false));
   check "D71 non-object input rejected"
     (Pty_info.decode (Json.Array []) = Error "Pty.Info: invalid info"
      && Pty_info.decode Json.Null = Error "Pty.Info: invalid info"
      && Pty_info.decode (Json.String "pty") = Error "Pty.Info: invalid info");
   check "D71 info_json roundtrip"
     (match dec base with
      | Ok i -> (
          match Pty_info.decode (Pty.info_json i) with
          | Ok j ->
              j.Pty.id = i.Pty.id && j.Pty.args = i.Pty.args
              && j.Pty.pid = i.Pty.pid && j.Pty.exit_code = i.Pty.exit_code
              && j.Pty.status = i.Pty.status
          | Error _ -> false)
      | Error _ -> false));

  (* D72 (muse 91508): Network_guard -- only refuse non-loopback,
     loopback/localhost/[::1] pass were pinned before this face
     (test_ut_core25). Pins the remainder: exact host set, scheme
     stripping, userinfo last-@ wins, case/trailing-dot/short-form
     rejection, bracket handling, query-without-slash, empty
     authority, and refuse_network fetch/violation semantics. *)
  check "D72 loopback host set is exact"
    (Network_guard.loopback_hosts = [ "localhost"; "127.0.0.1"; "::1" ]);
  check "D72 scheme optional, scheme-relative is not loopback"
    (Network_guard.is_loopback_url "localhost:4096/x"
     && Network_guard.is_loopback_url "localhost/x"
     && Network_guard.is_loopback_url "ftp://localhost/"
     && not (Network_guard.is_loopback_url "//localhost/x")
     && not (Network_guard.is_loopback_url "http:/localhost/"));
  check "D72 userinfo stripped, last at-sign wins"
    (Network_guard.is_loopback_url "http://user:pass@localhost:4096/"
     && Network_guard.is_loopback_url "http://a@b@localhost/"
     && not (Network_guard.is_loopback_url "http://localhost@evil.com/"));
  check "D72 host match is case and form exact"
    (not (Network_guard.is_loopback_url "http://LOCALHOST/")
     && not (Network_guard.is_loopback_url "http://localhost./")
     && not (Network_guard.is_loopback_url "http://127.0.0.1./")
     && not (Network_guard.is_loopback_url "http://127.1/")
     && not (Network_guard.is_loopback_url "http://0.0.0.0/"));
  check "D72 bracketed ipv6 handling"
    (Network_guard.is_loopback_url "http://[::1]/"
     && Network_guard.is_loopback_url "http://[::1]:4096/x"
     && not (Network_guard.is_loopback_url "http://[::1/")
     && not (Network_guard.is_loopback_url "http://[]/"));
  check "D72 query without slash stays in authority"
    (Network_guard.hostname_of_url "http://localhost?x=1" = "localhost?x=1"
     && not (Network_guard.is_loopback_url "http://localhost?x=1"));
  check "D72 empty authority is not loopback"
    (not (Network_guard.is_loopback_url "")
     && not (Network_guard.is_loopback_url "http://")
     && not (Network_guard.is_loopback_url "http://:4096/"));
  check "D72 hostname extraction"
    (Network_guard.hostname_of_url "https://user@Example.COM:8443/p"
     = "Example.COM"
     && Network_guard.hostname_of_url "http://[::1]:4096/x" = "::1"
     && Network_guard.hostname_of_url "http:/localhost/" = "http");
  (let violations = ref [ "earlier" ] in
   let calls = ref [] in
   let fetch ~method_ url =
     calls := (method_, url) :: !calls;
     if url = "http://localhost/fail" then Error "transport down"
     else Ok ("real:" ^ method_ ^ " " ^ url)
   in
   check "D72 loopback fetch receives method and url, no violation"
     (Network_guard.refuse_network ~violations ~fetch ~method_:"PUT"
        "http://localhost/ok"
      = Ok "real:PUT http://localhost/ok"
      && !violations = [ "earlier" ]);
   check "D72 loopback fetch error propagates unchanged"
     (Network_guard.refuse_network ~violations ~fetch ~method_:"GET"
        "http://localhost/fail"
      = Error "transport down"
      && !violations = [ "earlier" ]);
   let before = List.length !calls in
   check "D72 refusal never reaches fetch and appends in order"
     (match
        Network_guard.refuse_network ~violations ~fetch ~method_:"DELETE"
          "https://evil.example/x"
      with
      | Error message ->
          List.length !calls = before
          && !violations = [ "earlier"; message ]
          && message
             = "test attempted network request: DELETE \
                https://evil.example/x \xe2\x80\x94 provide an explicit \
                HttpClient or disable the fetch"
      | Ok _ -> false));

  (* D73 (muse 91518): Which_util -- missing command, first PATH
     match, non-executable null and bin appended after PATH were
     pinned before this face (test_ut_core4/core16). Pins the
     remainder: app-execution-alias always false on this platform,
     is_executable kind/permission/symlink rules, slash commands
     taken verbatim, Path casing fallback vs present-but-empty
     PATH, empty PATH segments meaning dot, empty bin ignored,
     directory candidates skipped, duplicate env first wins, and
     empty command. *)
  check "D73 app execution alias always false"
    (not (Which_util.is_app_execution_alias "anything.exe")
     && not (Which_util.is_app_execution_alias ""));
  (let root = Filename.temp_file "d73-which" "" in
   Sys.remove root;
   Unix.mkdir root 0o755;
   let mk dir name exec =
     let path = Filename.concat dir name in
     let oc = open_out path in
     output_string oc "#!/bin/sh\n";
     close_out oc;
     Unix.chmod path (if exec then 0o755 else 0o644);
     path
   in
   let a = Filename.concat root "a" in
   let b = Filename.concat root "b" in
   Unix.mkdir a 0o755;
   Unix.mkdir b 0o755;
   let dupe_a = mk a "dupe" true in
   let dupe_b = mk b "dupe" true in
   let noexec = mk a "noexec" false in
   check "D73 is_executable kind and permission"
     (Which_util.is_executable dupe_a
      && not (Which_util.is_executable noexec)
      && not (Which_util.is_executable a)
      && not (Which_util.is_executable (Filename.concat a "missing")));
   Unix.symlink dupe_a (Filename.concat b "linkok");
   Unix.symlink (Filename.concat a "missing") (Filename.concat b "linkbad");
   check "D73 is_executable follows symlinks"
     (Which_util.is_executable (Filename.concat b "linkok")
      && not (Which_util.is_executable (Filename.concat b "linkbad")));
   check "D73 slash command taken verbatim, never PATH searched"
     (Which_util.which ~env:[ ("PATH", b) ] dupe_a = Some dupe_a
      && Which_util.which ~env:[ ("PATH", b) ] noexec = None
      && Which_util.which ~env:[ ("PATH", b) ]
           (Filename.concat a "missing")
         = None);
   check "D73 Path casing fallback when PATH absent"
     (Which_util.which ~env:[ ("Path", a) ] "dupe" = Some dupe_a);
   check "D73 duplicate env entry first wins"
     (Which_util.which ~env:[ ("PATH", b); ("PATH", a) ] "dupe"
      = Some dupe_b);
   Unix.mkdir (Filename.concat a "dircmd") 0o755;
   let dircmd_b = mk b "dircmd" true in
   check "D73 directory candidate skipped for later match"
     (Which_util.which ~env:[ ("PATH", a ^ ":" ^ b) ] "dircmd"
      = Some dircmd_b);
   check "D73 empty command never matches"
     (Which_util.which ~env:[ ("PATH", a) ] "" = None);
   ignore (mk a "onlyhere" true);
   let cwd = Sys.getcwd () in
   Sys.chdir a;
   let empty_segment =
     Which_util.which ~env:[ ("PATH", b ^ ":") ] "onlyhere"
   in
   let empty_path =
     Which_util.which ~env:[ ("PATH", ""); ("Path", b) ] "onlyhere"
   in
   let empty_bin =
     Which_util.which ~env:[ ("PATH", b) ] ~bin:"" "onlyhere"
   in
   Sys.chdir cwd;
   check "D73 empty PATH segment means dot"
     (empty_segment = Some (Filename.concat "." "onlyhere"));
   check "D73 present-but-empty PATH blocks Path fallback, dot searched"
     (empty_path = Some (Filename.concat "." "onlyhere"));
   check "D73 empty bin ignored, no dot segment appended"
     (empty_bin = None));

  (* D74 (muse 91521, D73 PASS merged): Bun_path -- PATH-first,
     ~/.bun/bin, BUN_INSTALL and non-executable rejection were
     pinned before this face (test_bun_path). Pins the remainder:
     common_dirs exact order and empty HOME/BUN_INSTALL handling,
     path_dirs splitting, empty PATH segment meaning dot,
     first PATH match wins, non-executable PATH entry skipped for
     a later match, .bun/bin before .local/bin before
     .opencode/bin, BUN_INSTALL before home locations, symlink
     following, a directory named bun counting as executable
     (access X_OK), and present false when nothing matches. *)
  check "D74 common_dirs exact order"
    (Bun_path.common_dirs
       ~getenv:(function
         | "HOME" -> Some "/h"
         | "BUN_INSTALL" -> Some "/opt/bun"
         | _ -> None)
       ()
     = [ "/opt/bun/bin"; "/h/.bun/bin"; "/h/.local/bin";
         "/usr/local/bin"; "/opt/homebrew/bin"; "/h/.opencode/bin" ]);
  check "D74 common_dirs empty HOME and BUN_INSTALL ignored"
    (Bun_path.common_dirs
       ~getenv:(function "HOME" -> Some "" | "BUN_INSTALL" -> Some "" | _ -> None)
       ()
     = [ "/usr/local/bin"; "/opt/homebrew/bin" ]
     && Bun_path.common_dirs ~getenv:(fun _ -> None) ()
        = [ "/usr/local/bin"; "/opt/homebrew/bin" ]);
  check "D74 path_dirs splitting"
    (Bun_path.path_dirs None = []
     && Bun_path.path_dirs (Some "") = [ "" ]
     && Bun_path.path_dirs (Some "/a::/b:") = [ "/a"; ""; "/b"; "" ]);
  (let root = Filename.temp_file "d74-bun" "" in
   Sys.remove root;
   Unix.mkdir root 0o755;
   let mkdir_p dir =
     let rec go d =
       if d <> "" && d <> "." && not (Sys.file_exists d) then begin
         go (Filename.dirname d);
         Unix.mkdir d 0o755
       end
     in
     go dir
   in
   let mk dir exec =
     mkdir_p dir;
     let path = Filename.concat dir "bun" in
     let oc = open_out path in
     output_string oc "#!/bin/sh\n";
     close_out oc;
     Unix.chmod path (if exec then 0o755 else 0o644);
     path
   in
   let noenv _ = None in
   let a = Filename.concat root "a" in
   let b = Filename.concat root "b" in
   let bun_a = mk a true in
   let bun_b = mk b true in
   check "D74 first PATH match wins"
     (Bun_path.find ~path:(a ^ ":" ^ b) ~getenv:noenv () = Some bun_a);
   let c = Filename.concat root "c" in
   ignore (mk c false);
   check "D74 non-executable PATH entry skipped for later match"
     (Bun_path.find ~path:(c ^ ":" ^ b) ~getenv:noenv () = Some bun_b);
   check "D74 executable direct"
     (Bun_path.executable bun_a = Some bun_a
      && Bun_path.executable (Filename.concat c "bun") = None
      && Bun_path.executable (Filename.concat root "missing") = None);
   let linkdir = Filename.concat root "link" in
   mkdir_p linkdir;
   Unix.symlink bun_a (Filename.concat linkdir "bun");
   check "D74 symlink to executable counts"
     (Bun_path.find ~path:linkdir ~getenv:noenv ()
      = Some (Filename.concat linkdir "bun"));
   let badlink = Filename.concat root "badlink" in
   mkdir_p badlink;
   Unix.symlink (Filename.concat root "missing")
     (Filename.concat badlink "bun");
   check "D74 broken symlink skipped for later match"
     (Bun_path.find ~path:(badlink ^ ":" ^ b) ~getenv:noenv ()
      = Some bun_b);
   let dirdir = Filename.concat root "dirdir" in
   mkdir_p (Filename.concat dirdir "bun");
   check "D74 directory named bun counts as executable"
     (Bun_path.find ~path:dirdir ~getenv:noenv ()
      = Some (Filename.concat dirdir "bun"));
   let home = Filename.concat root "home" in
   let local_bun = mk (Filename.concat home ".local/bin") true in
   let opencode_bun = mk (Filename.concat home ".opencode/bin") true in
   let home_env = function "HOME" -> Some home | _ -> None in
   check "D74 .local/bin before .opencode/bin"
     (Bun_path.find ~path:"/nonexistent" ~getenv:home_env ()
      = Some local_bun);
   let dotbun = mk (Filename.concat home ".bun/bin") true in
   check "D74 .bun/bin before .local/bin"
     (Bun_path.find ~path:"/nonexistent" ~getenv:home_env ()
      = Some dotbun);
   ignore opencode_bun;
   let alt = Filename.concat root "alt" in
   let alt_bun = mk (Filename.concat alt "bin") true in
   check "D74 BUN_INSTALL before home locations"
     (Bun_path.find ~path:"/nonexistent"
        ~getenv:(function
          | "HOME" -> Some home
          | "BUN_INSTALL" -> Some alt
          | _ -> None)
        ()
      = Some alt_bun);
   let cwd = Sys.getcwd () in
   Sys.chdir a;
   let empty_seg = Bun_path.find ~path:"/nonexistent:" ~getenv:noenv () in
   let empty_path = Bun_path.find ~path:"" ~getenv:noenv () in
   Sys.chdir cwd;
   check "D74 empty PATH segment means dot, later segment"
     (empty_seg = Some (Filename.concat "." "bun"));
   check "D74 empty PATH searches dot only"
     (empty_path = Some (Filename.concat "." "bun"));
   check "D74 present false when nothing matches"
     (not
        (Bun_path.present ~path:"/nonexistent"
           ~getenv:(function
             | "HOME" -> Some (Filename.concat root "nohome")
             | _ -> None)
           ())));

  (* D75 (muse 91540, D74 PASS merged): Global_paths -- default
     XDG layout, XDG overrides, OPENCODE_CONFIG_DIR, empty XDG
     fallback and :memory: were pinned before this face
     (test_paths). Pins the remainder: join/join_all and env_or
     edges, resolve_path absolute-wins and dot/dotdot collapse
     (including .. past root and a relative base resolving
     against cwd), database_path empty OPENCODE_DB resolving
     to the data directory itself plus subdir/absolute/dotdot
     names, OPENCODE_TEST_HOME overriding only the reported
     home (empty value kept) while XDG roots stay on os home,
     empty HOME falling back to the passwd entry, trailing
     slash and empty TMPDIR/config-dir fallbacks, root HOME,
     relative XDG kept verbatim with db resolved against cwd,
     names order (db first, unlike entries) and get
     case-sensitivity, and ensure_dirs/ensure_directories
     creating exactly data/config/state/tmp/bin/log/repos
     idempotently with mkdir_p no-ops. *)
  check "D75 join and join_all edges"
    (Global_paths.join "" "x" = "x"
     && Global_paths.join "/a/" "x" = "/a/x"
     && Global_paths.join "/a" "x" = "/a/x"
     && Global_paths.join_all "/a" [] = "/a"
     && Global_paths.join_all "/a" [ "b"; "c" ] = "/a/b/c"
     && Global_paths.join_all "" [ "b" ] = "b");
  check "D75 env_or empty and missing fall back"
    (Global_paths.env_or (fun n -> List.assoc_opt n [ ("A", "v") ]) "A" "fb"
     = "v"
     && Global_paths.env_or (fun n -> List.assoc_opt n [ ("A", "") ]) "A" "fb"
        = "fb"
     && Global_paths.env_or (fun _ -> None) "A" "fb" = "fb");
  check "D75 resolve_path absolute wins and collapses"
    (Global_paths.resolve_path "/data" "/abs/./x/../y.db" = "/abs/y.db"
     && Global_paths.resolve_path "/data" "//a//b" = "/a/b"
     && Global_paths.resolve_path "/data" "/../../x" = "/x");
  check "D75 resolve_path relative base against cwd"
    (Global_paths.resolve_path "rel" "f.db"
     = Sys.getcwd () ^ "/rel/f.db"
     && Global_paths.resolve_path "" "f.db" = Sys.getcwd () ^ "/f.db"
     && Global_paths.resolve_path "/a/b" "../c.db" = "/a/c.db"
     && Global_paths.resolve_path "/a/b" "./c.db" = "/a/b/c.db");
  check "D75 database_path remainder"
    (Global_paths.database_path (fun _ -> None) "/d" = "/d/opencode.db"
     && Global_paths.database_path
          (fun n -> List.assoc_opt n [ ("OPENCODE_DB", "") ])
          "/d"
        = "/d"
     && Global_paths.database_path
          (fun n -> List.assoc_opt n [ ("OPENCODE_DB", "sub/x.db") ])
          "/d"
        = "/d/sub/x.db"
     && Global_paths.database_path
          (fun n -> List.assoc_opt n [ ("OPENCODE_DB", "/abs/x.db") ])
          "/d"
        = "/abs/x.db"
     && Global_paths.database_path
          (fun n -> List.assoc_opt n [ ("OPENCODE_DB", "..") ])
          "/a/b"
        = "/a"
     && Global_paths.database_path
          (fun n -> List.assoc_opt n [ ("OPENCODE_DB", ".") ])
          "/a/b"
        = "/a/b");
  (let env_of pairs name = List.assoc_opt name pairs in
   let p =
     Global_paths.of_env
       (env_of [ ("HOME", "/home/u"); ("OPENCODE_TEST_HOME", "/test") ])
   in
   check "D75 TEST_HOME overrides only reported home"
     (p.home = "/test" && p.data = "/home/u/.local/share/opencode"
      && p.config = "/home/u/.config/opencode");
   let p =
     Global_paths.of_env
       (env_of [ ("HOME", "/home/u"); ("OPENCODE_TEST_HOME", "") ])
   in
   check "D75 empty TEST_HOME kept"
     (p.home = "" && p.data = "/home/u/.local/share/opencode");
   let pw = (Unix.getpwuid (Unix.getuid ())).Unix.pw_dir in
   let p = Global_paths.of_env (env_of [ ("HOME", "") ]) in
   check "D75 empty HOME falls back to passwd"
     (p.home = pw
      && p.cache
         = Global_paths.join (Global_paths.join pw ".cache") "opencode");
   let p =
     Global_paths.of_env
       (env_of
          [
            ("HOME", "/home/u");
            ("XDG_DATA_HOME", "/x/data/");
            ("XDG_CACHE_HOME", "");
            ("XDG_STATE_HOME", "");
            ("TMPDIR", "");
            ("OPENCODE_CONFIG_DIR", "");
          ])
   in
   check "D75 trailing slash and empty fallbacks"
     (p.data = "/x/data/opencode" && p.cache = "/home/u/.cache/opencode"
      && p.state = "/home/u/.local/state/opencode" && p.tmp = "/tmp/opencode"
      && p.config = "/home/u/.config/opencode"
      && p.bin = "/home/u/.cache/opencode/bin");
   let p = Global_paths.of_env (env_of [ ("HOME", "/") ]) in
   check "D75 root HOME"
     (p.data = "/.local/share/opencode" && p.cache = "/.cache/opencode");
   let p =
     Global_paths.of_env
       (env_of [ ("HOME", "/home/u"); ("XDG_DATA_HOME", "rel") ])
   in
   check "D75 relative XDG verbatim, db against cwd"
     (p.data = "rel/opencode"
      && p.db = Sys.getcwd () ^ "/rel/opencode/opencode.db");
   check "D75 names order and get"
     (Global_paths.names
      = [ "db"; "home"; "data"; "config"; "cache"; "state"; "tmp"; "bin";
          "log"; "repos" ]
      && Global_paths.get p "data" = Some "rel/opencode"
      && Global_paths.get p "nope" = None
      && Global_paths.get p "Data" = None));
  (let root = Filename.temp_file "d75-gp" "" in
   Sys.remove root;
   Unix.mkdir root 0o755;
   let mk suffix : Global_paths.t =
     {
       home = root ^ suffix ^ "/home";
       data = root ^ suffix ^ "/data";
       cache = root ^ suffix ^ "/cache";
       config = root ^ suffix ^ "/config";
       state = root ^ suffix ^ "/state";
       tmp = root ^ suffix ^ "/tmp";
       bin = root ^ suffix ^ "/cache/bin";
       log = root ^ suffix ^ "/data/log";
       repos = root ^ suffix ^ "/data/repos";
       db = root ^ suffix ^ "/data/opencode.db";
     }
   in
   let p1 = mk "/a" in
   Global_paths.ensure_dirs p1;
   Global_paths.ensure_dirs p1;
   check "D75 ensure_dirs exact set idempotent"
     (List.for_all Sys.file_exists
        [ p1.data; p1.config; p1.state; p1.tmp; p1.bin; p1.log; p1.repos ]
      && not (Sys.file_exists p1.home));
   let p2 = mk "/b" in
   Global_paths.ensure_directories p2;
   check "D75 ensure_directories exact set"
     (List.for_all Sys.file_exists
        [ p2.data; p2.config; p2.state; p2.tmp; p2.bin; p2.log; p2.repos ]);
   Global_paths.mkdir_p "";
   Global_paths.mkdir_p "/";
   Global_paths.mkdir_p ".";
   let f = root ^ "/afile" in
   let oc = open_out f in
   close_out oc;
   Global_paths.mkdir_p f;
   check "D75 mkdir_p no-ops" (Sys.file_exists f && not (Sys.is_directory f)));


  (* D76 (muse 91547, D75 PASS merged): Error_summary -- two-level
     name/message/string-code/errno chain, empty message omitted
     and no-stack json were pinned before this face
     (test_ut_core14). Pins the remainder: tag wins over name,
     unknown fallback, empty tag/name kept verbatim, whitespace
     message kept, numeric code and zero errno, json field
     order type/message/code/errno, None input, and the
     eight-entry cause cap. *)
  check "D76 tag wins over name, unknown fallback"
    (match
       Error_summary.from
         (Some
            (Error_summary.make ~tag:"Tagged" ~name:"Named" ~message:"m"
               ~cause:(Error_summary.make ~message:"inner" ()) ()))
     with
     | [ a; b ] ->
         a.Error_summary.type_ = "Tagged" && b.type_ = "unknown"
         && b.message = Some "inner"
     | _ -> false);
  check "D76 empty tag and name kept verbatim"
    (match
       Error_summary.from
         (Some
            (Error_summary.make ~tag:"" ~name:"Named"
               ~cause:(Error_summary.make ~name:"" ()) ()))
     with
     | [ a; b ] -> a.Error_summary.type_ = "" && b.type_ = ""
     | _ -> false);
  check "D76 whitespace message kept, numeric code, zero errno"
    (match
       Error_summary.from
         (Some
            (Error_summary.make ~name:"E" ~message:" "
               ~code:(`Number 42.) ~errno:0. ()))
     with
     | [ a ] ->
         a.Error_summary.message = Some " "
         && a.code = Some (`Number 42.) && a.errno = Some 0.
     | _ -> false);
  check "D76 json field order"
    (Error_summary.to_json
       (Some
          (Error_summary.make ~name:"E" ~message:"m"
             ~code:(`Number 7.) ~errno:(-1.) ()))
     = Message.Array
         [
           Message.Object
             [
               ("type", Message.String "E");
               ("message", Message.String "m");
               ("code", Message.Float 7.);
               ("errno", Message.Float (-1.));
             ];
         ]);
  check "D76 none input"
    (Error_summary.from None = []
     && Error_summary.to_json None = Message.Array []);
  check "D76 eight entry cap"
    (let rec chain n =
       if n = 0 then Error_summary.make ~name:"leaf" ()
       else
         Error_summary.make
           ~name:("n" ^ string_of_int n)
           ~cause:(chain (n - 1)) ()
     in
     let entries = Error_summary.from (Some (chain 12)) in
     List.length entries = 8
     && (List.hd entries).Error_summary.type_ = "n12"
     && (List.nth entries 7).type_ = "n5");
  check "D76 is_error does not filter"
    (match
       Error_summary.from
         (Some (Error_summary.make ~name:"E" ~is_error:false ()))
     with
     | [ a ] -> a.Error_summary.type_ = "E"
     | _ -> false);


  (* D77 (muse 91555, D76 PASS merged): Event_logger -- the five
     listed updated events passing attach and two unlisted being
     dropped were pinned before this face (test_ut_core7/13).
     Pins the remainder: exact event_types order, is_logged
     exact-match only, log_entry structure with data passthrough,
     listen order, unsubscribe scope, attach filtering after
     unsubscribe, and publish snapshot semantics. *)
  check "D77 event_types exact order"
    (Event_logger.event_types
     = [
         "agent.updated";
         "provider.updated";
         "model.updated";
         "command.updated";
         "config.updated";
       ]);
  check "D77 is_logged exact match only"
    (Event_logger.is_logged "agent.updated"
     && not (Event_logger.is_logged "Agent.updated")
     && not (Event_logger.is_logged " agent.updated")
     && not (Event_logger.is_logged "agent.updated ")
     && not (Event_logger.is_logged "agent")
     && not (Event_logger.is_logged "agent.updated.extra")
     && not (Event_logger.is_logged ""));
  check "D77 log_entry structure and data passthrough"
    (let data =
       Json.Object
         [ ("id", Json.String "x"); ("n", Json.Number "3") ]
     in
     Event_logger.log_entry
       { Event_logger.type_ = "model.updated"; data }
     = Some
         (Json.Array
            [
              Json.String "event";
              Json.Object
                [
                  ( "event",
                    Json.Object
                      [
                        ("type", Json.String "model.updated");
                        ("data", data);
                      ] );
                ];
            ]));
  check "D77 log_entry unlisted is none"
    (Event_logger.log_entry
       { Event_logger.type_ = "mcp.status.changed"; data = Json.Null }
     = None
     && Event_logger.log_entry
          { Event_logger.type_ = "Agent.updated"; data = Json.Null }
        = None);
  check "D77 listen order and verbatim event"
    (let bus = Event_logger.create () in
     let seen = ref [] in
     let _u1 =
       Event_logger.listen bus (fun e -> seen := ("a", e) :: !seen)
     in
     let _u2 =
       Event_logger.listen bus (fun e -> seen := ("b", e) :: !seen)
     in
     let event =
       {
         Event_logger.type_ = "anything";
         data = Json.Array [ Json.Bool true ];
       }
     in
     Event_logger.publish bus event;
     List.rev !seen = [ ("a", event); ("b", event) ]);
  check "D77 unsubscribe scope and double unsubscribe"
    (let bus = Event_logger.create () in
     let hits = ref [] in
     let listener tag _ = hits := tag :: !hits in
     let shared = listener "shared" in
     let u_shared1 = Event_logger.listen bus shared in
     let _u_shared2 = Event_logger.listen bus shared in
     let _u_other = Event_logger.listen bus (listener "other") in
     u_shared1 ();
     u_shared1 ();
     Event_logger.publish bus
       { Event_logger.type_ = "x"; data = Json.Null };
     !hits = [ "other" ]);
  check "D77 attach filters and unsubscribe stops logging"
    (let bus = Event_logger.create () in
     let logged = ref 0 in
     let unsubscribe =
       Event_logger.attach ~bus ~log:(fun _ -> incr logged)
     in
     let publish type_ =
       Event_logger.publish bus
         { Event_logger.type_; data = Json.Object [] }
     in
     publish "config.updated";
     publish "session.updated";
     unsubscribe ();
     publish "config.updated";
     !logged = 1);
  check "D77 publish snapshot semantics"
    (let bus = Event_logger.create () in
     let hits = ref [] in
     let u_second = ref (fun () -> ()) in
     let added = ref false in
     let _u_first =
       Event_logger.listen bus (fun _ ->
           hits := "first" :: !hits;
           !u_second ();
           if not !added then (
             added := true;
             let _u_late =
               Event_logger.listen bus (fun _ ->
                   hits := "late" :: !hits)
             in
             ()))
     in
     u_second :=
       Event_logger.listen bus (fun _ -> hits := "second" :: !hits);
     let event =
       { Event_logger.type_ = "x"; data = Json.Null }
     in
     Event_logger.publish bus event;
     let first_round = List.rev !hits in
     hits := [];
     Event_logger.publish bus event;
     first_round = [ "first"; "second" ]
     && List.rev !hits = [ "first"; "late" ]);

  (* D78 (muse 91572, D77 PASS merged): Pty_protocol -- basic
     decode/meta/chunks were pinned before this face
     (test_ut_core5/14). Pins the remainder: replay_chunk value,
     meta_frame exact bytes at 0/negative/large cursor, chunks at
     exact multiples with content order, Text passthrough without
     validation, and the strict UTF-8 boundary table (overlong,
     surrogate, past U+10FFFF, truncated, lone continuation). *)
  check "D78 replay_chunk value" (Pty_protocol.replay_chunk = 65536);
  check "D78 meta_frame exact bytes"
    (Pty_protocol.meta_frame 0 = "\000{\"cursor\":0}"
     && Pty_protocol.meta_frame (-1) = "\000{\"cursor\":-1}"
     && Pty_protocol.meta_frame 123456789
        = "\000{\"cursor\":123456789}");
  check "D78 chunks exact multiple"
    (let data = String.make (2 * Pty_protocol.replay_chunk) 'y' in
     match Pty_protocol.chunks data with
     | [ a; b ] ->
         String.length a = Pty_protocol.replay_chunk
         && String.length b = Pty_protocol.replay_chunk
         && a ^ b = data
     | _ -> false);
  check "D78 chunks content order across boundary"
    (let data =
       String.make Pty_protocol.replay_chunk 'a' ^ "bc"
     in
     match Pty_protocol.chunks data with
     | [ a; b ] ->
         a = String.make Pty_protocol.replay_chunk 'a' && b = "bc"
     | _ -> false);
  check "D78 decode text not validated"
    (Pty_protocol.decode_input (Pty_protocol.Text "\xff\xfe")
     = Some "\xff\xfe"
     && Pty_protocol.decode_input (Pty_protocol.Text "") = Some "");
  check "D78 decode binary empty and multibyte"
    (Pty_protocol.decode_input (Pty_protocol.Binary "") = Some ""
     && Pty_protocol.decode_input
          (Pty_protocol.Binary "\xc3\xa9\xe2\x82\xac\xf0\x9f\x98\x80")
        = Some "\xc3\xa9\xe2\x82\xac\xf0\x9f\x98\x80");
  check "D78 utf8 valid extremes"
    (Pty_protocol.valid_utf8 ""
     && Pty_protocol.valid_utf8 "\x7f"
     && Pty_protocol.valid_utf8 "\xc2\x80"
     && Pty_protocol.valid_utf8 "\xdf\xbf"
     && Pty_protocol.valid_utf8 "\xe0\xa0\x80"
     && Pty_protocol.valid_utf8 "\xed\x9f\xbf"
     && Pty_protocol.valid_utf8 "\xee\x80\x80"
     && Pty_protocol.valid_utf8 "\xef\xbf\xbf"
     && Pty_protocol.valid_utf8 "\xf0\x90\x80\x80"
     && Pty_protocol.valid_utf8 "\xf4\x8f\xbf\xbf");
  check "D78 utf8 overlong rejected"
    (not (Pty_protocol.valid_utf8 "\xc0\x80")
     && not (Pty_protocol.valid_utf8 "\xc1\xbf")
     && not (Pty_protocol.valid_utf8 "\xe0\x80\x80")
     && not (Pty_protocol.valid_utf8 "\xe0\x9f\xbf")
     && not (Pty_protocol.valid_utf8 "\xf0\x80\x80\x80")
     && not (Pty_protocol.valid_utf8 "\xf0\x8f\xbf\xbf"));
  check "D78 utf8 surrogate and past-max rejected"
    (not (Pty_protocol.valid_utf8 "\xed\xa0\x80")
     && not (Pty_protocol.valid_utf8 "\xed\xbf\xbf")
     && not (Pty_protocol.valid_utf8 "\xf4\x90\x80\x80")
     && not (Pty_protocol.valid_utf8 "\xf5\x80\x80\x80")
     && not (Pty_protocol.valid_utf8 "\xfe"));
  check "D78 utf8 truncated and lone continuation rejected"
    (not (Pty_protocol.valid_utf8 "\x80")
     && not (Pty_protocol.valid_utf8 "a\xbfb")
     && not (Pty_protocol.valid_utf8 "\xc3")
     && not (Pty_protocol.valid_utf8 "\xe2\x82")
     && not (Pty_protocol.valid_utf8 "\xf0\x9f\x98")
     && not (Pty_protocol.valid_utf8 "\xc3\x28")
     && not (Pty_protocol.valid_utf8 "\xe2\x28\xac"));

  (* D79 (muse 91580, D78 PASS merged): Provider_options_v1 --
     basic provider/compatible splits were pinned before this
     face (test_ut_core5). Pins the remainder: non-object and
     empty inputs, duplicate headers/body keys (first overlay
     wins, every copy leaves settings), non-object overlays,
     empty overlays staying Some [], header values filtered to
     strings only with order kept, model identity, the exact
     compatible_keys table, and case-sensitive compatible
     classification with duplicates preserved. *)
  check "D79 provider non-object empty"
    (let r = Provider_options_v1.provider (Json.Array []) in
     r.Provider_options_v1.settings = []
     && r.Provider_options_v1.headers = None
     && r.Provider_options_v1.body = None
     && (Provider_options_v1.provider Json.Null).Provider_options_v1.settings
        = []
     && (Provider_options_v1.provider (Json.Object []))
          .Provider_options_v1.headers
        = None);
  check "D79 provider duplicate overlays first wins"
    (let r =
       Provider_options_v1.provider
         (Json.Object
            [
              ("headers", Json.Object [ ("a", Json.String "1") ]);
              ("keep", Json.Bool true);
              ("headers", Json.Object [ ("b", Json.String "2") ]);
              ("body", Json.Object [ ("x", Json.Number "1") ]);
              ("body", Json.Object [ ("y", Json.Number "2") ]);
            ])
     in
     r.Provider_options_v1.settings = [ ("keep", Json.Bool true) ]
     && r.Provider_options_v1.headers = Some [ ("a", "1") ]
     && r.Provider_options_v1.body = Some [ ("x", Json.Number "1") ]);
  check "D79 provider non-object overlays dropped"
    (let r =
       Provider_options_v1.provider
         (Json.Object
            [
              ("headers", Json.String "nope");
              ("body", Json.Array [ Json.Bool true ]);
              ("keep", Json.Null);
            ])
     in
     r.Provider_options_v1.settings = [ ("keep", Json.Null) ]
     && r.Provider_options_v1.headers = None
     && r.Provider_options_v1.body = None);
  check "D79 provider empty overlays stay some"
    (let r =
       Provider_options_v1.provider
         (Json.Object
            [ ("headers", Json.Object []); ("body", Json.Object []) ])
     in
     r.Provider_options_v1.settings = []
     && r.Provider_options_v1.headers = Some []
     && r.Provider_options_v1.body = Some []);
  check "D79 headers string-only order kept"
    (let r =
       Provider_options_v1.provider
         (Json.Object
            [
              ( "headers",
                Json.Object
                  [
                    ("z", Json.String "last-alpha");
                    ("n", Json.Number "3");
                    ("a", Json.String "");
                    ("o", Json.Object []);
                    ("z", Json.String "dup");
                  ] );
            ])
     in
     r.Provider_options_v1.headers
     = Some [ ("z", "last-alpha"); ("a", ""); ("z", "dup") ]);
  check "D79 model identity and is_record"
    (Provider_options_v1.model (Json.Object [ ("a", Json.Bool true) ])
     = Json.Object [ ("a", Json.Bool true) ]
     && Provider_options_v1.model Json.Null = Json.Null
     && Provider_options_v1.is_record (Json.Object [])
     && not (Provider_options_v1.is_record (Json.Array []))
     && not (Provider_options_v1.is_record (Json.String "x")));
  check "D79 compatible_keys exact table"
    (Provider_options_v1.compatible_keys
     = [
         "apiKey"; "baseURL"; "headers"; "body"; "extraBody";
         "timeout"; "chunkTimeout"; "headerTimeout"; "disabled";
         "reasoningEffort"; "textVerbosity"; "user";
         "strictJsonSchema";
       ]);
  check "D79 compatible case-sensitive duplicates kept"
    (let r =
       Provider_options_v1.compatible_model
         (Json.Object
            [
              ("Timeout", Json.Number "1");
              ("timeout", Json.Number "2");
              ("timeout", Json.Number "3");
              ("custom", Json.Bool true);
              ("custom", Json.Bool false);
            ])
     in
     r.Provider_options_v1.compatible_settings
     = [ ("timeout", Json.Number "2"); ("timeout", Json.Number "3") ]
     && r.Provider_options_v1.compatible_body
        = Some
            [
              ("Timeout", Json.Number "1");
              ("custom", Json.Bool true);
              ("custom", Json.Bool false);
            ]);
  check "D79 compatible non-object and all-known"
    (let r = Provider_options_v1.compatible_model (Json.String "x") in
     r.Provider_options_v1.compatible_settings = []
     && r.Provider_options_v1.compatible_body = None
     && (Provider_options_v1.compatible_model
           (Json.Object
              [
                ("apiKey", Json.String "k");
                ("strictJsonSchema", Json.Bool true);
              ]))
          .Provider_options_v1.compatible_body
        = None);


  (* D80 (muse 91591, D79 PASS merged): Fs_util -- denied/Unknown-EIO
     resolve+read legs were pinned before this face (test_ut_core5,
     test_ut_core16). Pins the remainder: the access-denied and
     recoverable tables, path_resolve normalization (absolute and
     relative), resolve Ok / win32 case-only spelling, NotFound
     fallback on a normalized path, the exact fatal message with
     and without a code, read_file_string_safe propagation, and
     exists_safe / is_dir / is_file failure and case behavior. *)
  let d80_failure tag code : Fs_util.failure =
    { Fs_util.tag; code; method_ = "realPath"; path = "/x" }
  in
  check "D80 access-denied table"
    (Fs_util.is_access_denied (d80_failure "PermissionDenied" None)
     && Fs_util.is_access_denied (d80_failure "PermissionDenied" (Some "EIO"))
     && Fs_util.is_access_denied (d80_failure "Unknown" (Some "EPERM"))
     && not (Fs_util.is_access_denied (d80_failure "Unknown" (Some "EACCES")))
     && not (Fs_util.is_access_denied (d80_failure "Unknown" None))
     && not (Fs_util.is_access_denied (d80_failure "NotFound" (Some "EPERM"))));
  check "D80 recoverable table"
    (Fs_util.recoverable (d80_failure "NotFound" None)
     && Fs_util.recoverable (d80_failure "PermissionDenied" None)
     && not (Fs_util.recoverable (d80_failure "Unknown" (Some "EIO")))
     && not (Fs_util.recoverable (d80_failure "AlreadyExists" (Some "EEXIST"))));
  check "D80 path-resolve absolute"
    (Fs_util.path_resolve "/a//b/./c/../d" = "/a/b/d"
     && Fs_util.path_resolve "/../a" = "/a"
     && Fs_util.path_resolve "/" = "/"
     && Fs_util.path_resolve "/a/../../b" = "/b"
     && Fs_util.path_resolve "/a/b/" = "/a/b");
  check "D80 path-resolve relative"
    (Fs_util.path_resolve "." = Sys.getcwd ()
     && Fs_util.path_resolve "" = Sys.getcwd ()
     && Fs_util.path_resolve "x/../y" = Sys.getcwd () ^ "/y");
  check "D80 resolve ok and win32 case"
    (Fs_util.resolve ~real_path:(fun _ -> Fs_util.Ok "/real/target") "/a/b"
     = "/real/target"
     && Fs_util.resolve ~platform:"win32"
          ~real_path:(fun _ -> Fs_util.Ok "/A/B") "/a/b"
        = "/a/b"
     && Fs_util.resolve ~platform:"win32"
          ~real_path:(fun _ -> Fs_util.Ok "/a/c") "/a/b"
        = "/a/c"
     && Fs_util.resolve ~real_path:(fun _ -> Fs_util.Ok "/A/B") "/a/b" = "/A/B");
  check "D80 resolve notfound fallback normalized"
    (Fs_util.resolve
       ~real_path:(fun _ -> Fs_util.Failed (d80_failure "NotFound" (Some "ENOENT")))
       "/a/./b/../c"
     = "/a/c");
  check "D80 resolve fatal message with code"
    ((try
        ignore
          (Fs_util.resolve
             ~real_path:(fun _ -> Fs_util.Failed (d80_failure "Unknown" (Some "EIO")))
             "/x");
        "no"
      with Failure m -> m)
     = "Filesystem operation failed: realPath: EIO");
  check "D80 resolve fatal message without code"
    ((try
        ignore
          (Fs_util.resolve
             ~real_path:(fun _ -> Fs_util.Failed (d80_failure "Unknown" None))
             "/x");
        "no"
      with Failure m -> m)
     = "Filesystem operation failed: realPath");
  check "D80 read safe"
    (Fs_util.read_file_string_safe ~read_file:(fun _ -> Fs_util.Ok "hi") "/x"
     = Some "hi"
     && Fs_util.read_file_string_safe
          ~read_file:(fun _ -> Fs_util.Failed (d80_failure "NotFound" None))
          "/x"
        = None
     && (try
           ignore
             (Fs_util.read_file_string_safe
                ~read_file:(fun _ -> Fs_util.Failed (d80_failure "Unknown" (Some "EIO")))
                "/x");
           "no"
         with Failure m -> m)
        = "Unknown");
  check "D80 exists dir file safe"
    (Fs_util.exists_safe ~exists:(fun _ -> Fs_util.Ok true) "/x"
     && not (Fs_util.exists_safe ~exists:(fun _ -> Fs_util.Ok false) "/x")
     && not
          (Fs_util.exists_safe
             ~exists:(fun _ -> Fs_util.Failed (d80_failure "Unknown" None))
             "/x")
     && Fs_util.is_dir ~stat:(fun _ -> Fs_util.Ok "Directory") "/x"
     && not (Fs_util.is_dir ~stat:(fun _ -> Fs_util.Ok "directory") "/x")
     && not
          (Fs_util.is_dir
             ~stat:(fun _ -> Fs_util.Failed (d80_failure "NotFound" None))
             "/x")
     && Fs_util.is_file ~stat:(fun _ -> Fs_util.Ok "File") "/x"
     && not (Fs_util.is_file ~stat:(fun _ -> Fs_util.Ok "Directory") "/x")
     && not
          (Fs_util.is_file
             ~stat:(fun _ -> Fs_util.Failed (d80_failure "PermissionDenied" None))
             "/x"));

  (* D81 (muse 91595, D80 PASS merged): Location_watcher_policy --
     batched registration/disposal and reentrant-transform latest
     value were pinned before this face (test_ut_core8). Pins the
     remainder: initial empty with no immediate observer call,
     add order/duplicates with editor.list mid-transform, empty
     add still notifying, transform dispose removing only its
     patterns (double dispose silent), reload replaying transforms
     and notifying, observer dispose idempotent and scoped,
     disposing one registration of a twice-registered listener
     removing both (physical-equality filter), late observer
     getting no replay but the full current on next transform,
     policy independence, and a raising listener propagating
     after the transform has landed. *)
  let d81_p = Location_watcher_policy.create () in
  let d81_seen = ref [] in
  let _d81_obs =
    Location_watcher_policy.observe d81_p (fun v -> d81_seen := v :: !d81_seen)
  in
  check "D81 initial empty no immediate notify"
    (Location_watcher_policy.current d81_p = [] && !d81_seen = []);
  let d81_lists = ref [] in
  let _d81_t1 =
    Location_watcher_policy.transform d81_p (fun editor ->
        editor.Location_watcher_policy.add [ "a"; "b" ];
        d81_lists := editor.Location_watcher_policy.list () :: !d81_lists;
        editor.Location_watcher_policy.add [ "a" ])
  in
  check "D81 add order duplicates list notify"
    (Location_watcher_policy.current d81_p = [ "a"; "b"; "a" ]
     && List.rev !d81_seen = [ [ "a"; "b"; "a" ] ]
     && !d81_lists = [ [ "a"; "b" ] ]);
  let d81_before = List.length !d81_seen in
  let _d81_t2 =
    Location_watcher_policy.transform d81_p (fun editor ->
        editor.Location_watcher_policy.add [])
  in
  check "D81 empty add still notifies"
    (List.length !d81_seen = d81_before + 1
     && Location_watcher_policy.current d81_p = [ "a"; "b"; "a" ]);
  let d81_t3 =
    Location_watcher_policy.transform d81_p (fun editor ->
        editor.Location_watcher_policy.add [ "c" ])
  in
  d81_t3 ();
  let d81_before = List.length !d81_seen in
  d81_t3 ();
  check "D81 transform dispose scoped double silent"
    (Location_watcher_policy.current d81_p = [ "a"; "b"; "a" ]
     && List.length !d81_seen = d81_before);
  let d81_before = List.length !d81_seen in
  Location_watcher_policy.reload d81_p;
  check "D81 reload replays and notifies"
    (Location_watcher_policy.current d81_p = [ "a"; "b"; "a" ]
     && List.length !d81_seen = d81_before + 1
     && List.hd !d81_seen = [ "a"; "b"; "a" ]);
  let d81_p2 = Location_watcher_policy.create () in
  let d81_s1 = ref [] in
  let d81_s2 = ref [] in
  let d81_d1 =
    Location_watcher_policy.observe d81_p2 (fun v -> d81_s1 := v :: !d81_s1)
  in
  let _d81_d2 =
    Location_watcher_policy.observe d81_p2 (fun v -> d81_s2 := v :: !d81_s2)
  in
  d81_d1 ();
  d81_d1 ();
  let _d81_t =
    Location_watcher_policy.transform d81_p2 (fun editor ->
        editor.Location_watcher_policy.add [ "x" ])
  in
  check "D81 observer dispose idempotent scoped"
    (!d81_s1 = [] && !d81_s2 = [ [ "x" ] ]);
  let d81_p3 = Location_watcher_policy.create () in
  let d81_calls = ref 0 in
  let d81_listener _ = incr d81_calls in
  let d81_da = Location_watcher_policy.observe d81_p3 d81_listener in
  let _d81_db = Location_watcher_policy.observe d81_p3 d81_listener in
  d81_da ();
  let _d81_t =
    Location_watcher_policy.transform d81_p3 (fun editor ->
        editor.Location_watcher_policy.add [ "y" ])
  in
  check "D81 same listener dispose removes both" (!d81_calls = 0);
  let d81_p4 = Location_watcher_policy.create () in
  let _d81_t =
    Location_watcher_policy.transform d81_p4 (fun editor ->
        editor.Location_watcher_policy.add [ "m" ])
  in
  let d81_s4 = ref [] in
  let _d81_d =
    Location_watcher_policy.observe d81_p4 (fun v -> d81_s4 := v :: !d81_s4)
  in
  let d81_no_replay = !d81_s4 = [] in
  let _d81_t =
    Location_watcher_policy.transform d81_p4 (fun editor ->
        editor.Location_watcher_policy.add [ "n" ])
  in
  check "D81 late observer no replay then full current"
    (d81_no_replay && !d81_s4 = [ [ "m"; "n" ] ]);
  check "D81 policies independent"
    (Location_watcher_policy.current d81_p = [ "a"; "b"; "a" ]
     && Location_watcher_policy.current d81_p2 = [ "x" ]
     && Location_watcher_policy.current d81_p4 = [ "m"; "n" ]);
  let d81_p5 = Location_watcher_policy.create () in
  let _d81_d =
    Location_watcher_policy.observe d81_p5 (fun _ -> failwith "boom")
  in
  check "D81 raising listener propagates transform landed"
    ((try
        let _dispose =
          Location_watcher_policy.transform d81_p5 (fun editor ->
              editor.Location_watcher_policy.add [ "z" ])
        in
        "no"
      with Failure message -> message)
     = "boom"
     && Location_watcher_policy.current d81_p5 = [ "z" ]);

  (* D82 (muse 91610, D81 PASS merged): Instruction_builtins --
     local initial render and date-only update were pinned before
     this face (test_ut_core10). Pins the remainder: environment
     branches (no cwd, same-directory cwd, paired-machine cwd
     leaving local facts out, other-directory cwd), git-no local
     box, load key order with value/initial/changed forms,
     render_initial empty/single joins, and render_update with
     no previous, identical previous, environment-only change,
     both changed in entry order, and duplicate previous keys
     resolved by the first match. *)
  let d82_local =
    {
      Instruction_builtins.directory = "/repo/pkg";
      project_directory = "/repo";
      git = false;
      platform = "linux";
      temporary = "/tmp/xhj";
    }
  in
  let d82_local_box =
    String.concat "\n"
      [
        "<env>";
        "  Working directory: /repo/pkg";
        "  Workspace root folder: /repo";
        "  Is directory a git repo: no";
        "  Platform: linux";
        "  Prefer /tmp/xhj over generic system temporary directories \
         such as /tmp; it is pre-created and approved for external \
         access.";
        "</env>";
      ]
  in
  check "D82 environment none is local box git-no"
    (Instruction_builtins.environment None d82_local = d82_local_box);
  check "D82 environment same directory is local box"
    (Instruction_builtins.environment
       (Some { Instruction_builtins.path = "/repo/pkg"; machine = None })
       d82_local
     = d82_local_box);
  check "D82 environment paired machine omits local facts"
    (Instruction_builtins.environment
       (Some
          {
            Instruction_builtins.path = "/srv/work";
            machine = Some "box2";
          })
       d82_local
     = String.concat "\n"
         [
           "<env>";
           "  Working directory: /srv/work";
           "  Machine: box2";
           "  Commands and relative paths run on box2, not on this \
            server.";
           "</env>";
         ]);
  check "D82 environment other directory keeps platform temporary"
    (Instruction_builtins.environment
       (Some { Instruction_builtins.path = "/else"; machine = None })
       d82_local
     = String.concat "\n"
         [
           "<env>";
           "  Working directory: /else";
           "  Platform: linux";
           "  Prefer /tmp/xhj over generic system temporary \
            directories such as /tmp; it is pre-created and approved \
            for external access.";
           "</env>";
         ]);
  let d82_now = 1780488000. in
  let d82_entries = Instruction_builtins.load ~now:d82_now d82_local in
  let d82_date = Instruction_builtins.date_string d82_now in
  check "D82 load keys values initials changed forms"
    (List.map (fun e -> e.Instruction_builtins.key) d82_entries
     = [ "core/date"; "core/environment" ]
     && (List.nth d82_entries 0).Instruction_builtins.value = d82_date
     && (List.nth d82_entries 0).Instruction_builtins.initial
        = "Today's date: " ^ d82_date
     && (List.nth d82_entries 0).Instruction_builtins.changed "X"
        = "Today's date is now: X"
     && (List.nth d82_entries 1).Instruction_builtins.value = d82_local_box
     && (List.nth d82_entries 1).Instruction_builtins.changed "Y"
        = "The environment you are running in is now:\nY");
  check "D82 load cwd machine flows into environment value"
    ((List.nth
        (Instruction_builtins.load
           ~cwd:
             {
               Instruction_builtins.path = "/srv/work";
               machine = Some "box2";
             }
           ~now:d82_now d82_local)
        1)
       .Instruction_builtins.value
     = Instruction_builtins.environment
         (Some
            {
              Instruction_builtins.path = "/srv/work";
              machine = Some "box2";
            })
         d82_local);
  check "D82 render initial empty and single"
    (Instruction_builtins.render_initial [] = ""
     && Instruction_builtins.render_initial [ List.hd d82_entries ]
        = "Today's date: " ^ d82_date);
  check "D82 render update no previous both changed in order"
    (Instruction_builtins.render_update ~previous:[] d82_entries
     = ( true,
         "Today's date is now: " ^ d82_date
         ^ "\n\nThe environment you are running in is now:\n"
         ^ d82_local_box ));
  check "D82 render update identical previous unchanged"
    (Instruction_builtins.render_update ~previous:d82_entries d82_entries
     = (false, ""));
  let d82_moved =
    Instruction_builtins.load
      ~cwd:{ Instruction_builtins.path = "/else"; machine = None }
      ~now:d82_now d82_local
  in
  check "D82 render update environment only"
    (Instruction_builtins.render_update ~previous:d82_entries d82_moved
     = ( true,
         "The environment you are running in is now:\n"
         ^ (List.nth d82_moved 1).Instruction_builtins.value ));
  let d82_dup_same_first =
    List.hd d82_entries
    :: { (List.hd d82_entries) with Instruction_builtins.value = "stale" }
    :: List.tl d82_entries
  in
  let d82_dup_stale_first =
    { (List.hd d82_entries) with Instruction_builtins.value = "stale" }
    :: d82_entries
  in
  check "D82 render update duplicate previous first match wins"
    (Instruction_builtins.render_update ~previous:d82_dup_same_first
       d82_entries
     = (false, "")
     && Instruction_builtins.render_update ~previous:d82_dup_stale_first
          d82_entries
        = (true, "Today's date is now: " ^ d82_date));


  (* D83 (muse 91624, D82 PASS merged): Npm_config -- scoped
     registry, boolean, key[] list and registry slash forms were
     pinned before this face (test_ut_core3/13). Pins the
     remainder: missing file, comments and blanks, bare keys,
     false/null/trimmed/empty/equals-in-value parsing, camelCase
     edges, duplicate replacement order, scalar/array overwrite
     both ways, scoped keys staying verbatim, and registry
     fallback/strip-one-slash edges. *)
  (let root = Filename.temp_file "d83-npm" "" in
   Sys.remove root;
   Unix.mkdir root 0o755;
   let write content =
     let oc = open_out (Filename.concat root ".npmrc") in
     output_string oc content;
     close_out oc
   in
   check "D83 missing npmrc is empty with default registry"
     (Npm_config.load root = []
      && Npm_config.registry root = "https://registry.npmjs.org");
   write
     "# comment\n; semicolon comment\n\n  \nbare-flag\n\
      ignore-scripts = false \nempty=\nquoted=null\n\
      token=abc=def=ghi\n  padded-key  =  spaced value  \n";
   check "D83 comments blanks bare and value forms"
     (Npm_config.load root
      = [
          ("bareFlag", Json.Bool true);
          ("ignoreScripts", Json.Bool false);
          ("empty", Json.String "");
          ("quoted", Json.Null);
          ("token", Json.String "abc=def=ghi");
          ("paddedKey", Json.String "spaced value");
        ]);
   write "-lead=1\ntrail-=2\na--b=3\nx-1y=4\nUPPER-case=5\n";
   check "D83 camelCase hyphen edges"
     (Npm_config.load root
      = [
          ("Lead", Json.String "1");
          ("trail", Json.String "2");
          ("aB", Json.String "3");
          ("x1y", Json.String "4");
          ("UPPERCase", Json.String "5");
        ]);
   write "first=1\nsecond=2\nfirst=3\n";
   check "D83 duplicate replaces and moves last"
     (Npm_config.load root
      = [ ("second", Json.String "2"); ("first", Json.String "3") ]);
   write "omit=scalar\nomit[]=dev\nomit[]=true\n";
   check "D83 list after scalar starts fresh array"
     (Npm_config.load root
      = [
          ( "omit",
            Json.Array [ Json.String "dev"; Json.Bool true ] );
        ]);
   write "omit[]=dev\nomit=scalar\n";
   check "D83 scalar after list replaces array"
     (Npm_config.load root = [ ("omit", Json.String "scalar") ]);
   write "@acme:registry=https://npm.acme.test/\nfoo-bar:baz=qux\n";
   check "D83 scoped keys verbatim no camelCase"
     (Npm_config.load root
      = [
          ("@acme:registry", Json.String "https://npm.acme.test/");
          ("foo-bar:baz", Json.String "qux");
        ]);
   write "registry=true\n";
   check "D83 non-string registry falls back to default"
     (Npm_config.registry root = "https://registry.npmjs.org");
   write "registry=https://example.test//\n";
   check "D83 registry strips exactly one trailing slash"
     (Npm_config.registry root = "https://example.test/");
   write "registry=/\n";
   check "D83 registry lone slash strips to empty"
     (Npm_config.registry root = "");
   write "registry=\n";
   check "D83 registry empty stays empty"
     (Npm_config.registry root = "");
   Sys.remove (Filename.concat root ".npmrc");
   Unix.rmdir root);


  (* D84 (muse 91641, D83 PASS merged): Git_executable -- win32
     relative, darwin non-shim/shim resolve, relative-dir and
     root-dir fallback, custom/selected/default developer dirs,
     linux and win32-unresolved were pinned before this face
     (test_ut_core5/16). Pins the remainder: constants, posix
     normalize/join/is_absolute edges, host_resolve forms,
     disguised shim paths, candidate order and short-circuit,
     explicit-vs-env DEVELOPER_DIR trimming, xcode-select link
     reading, and git_executable laziness/platform case. *)
  check "D84 constants"
    (Git_executable.darwin_shim = "/usr/bin/git"
     && Git_executable.xcode_select_link = "/var/db/xcode_select_link"
     && Git_executable.default_developer_dirs
        = [ "/Applications/Xcode.app/Contents/Developer";
            "/Library/Developer/CommandLineTools" ]);
  check "D84 posix_normalize empty dot root"
    (Git_executable.posix_normalize "" = "."
     && Git_executable.posix_normalize "." = "."
     && Git_executable.posix_normalize "/" = "/"
     && Git_executable.posix_normalize "./" = ".");
  check "D84 posix_normalize collapses segments"
    (Git_executable.posix_normalize "/a//b/./c/../d" = "/a/b/d"
     && Git_executable.posix_normalize "a/b/../../c" = "c"
     && Git_executable.posix_normalize "/../a" = "/a"
     && Git_executable.posix_normalize "a/../../b" = "b");
  check "D84 posix_is_absolute and join"
    (Git_executable.posix_is_absolute "/x"
     && not (Git_executable.posix_is_absolute "x")
     && not (Git_executable.posix_is_absolute "")
     && Git_executable.posix_join "/opt/dev/" "usr/bin/git"
        = "/opt/dev/usr/bin/git"
     && Git_executable.posix_join "/opt/dev" "../git" = "/opt/git"
     && Git_executable.posix_join "/" "usr/bin/git" = "/usr/bin/git");
  check "D84 host_resolve absolute and relative"
    (Git_executable.host_resolve "/opt/./bin/../bin/git" = "/opt/bin/git"
     && Git_executable.host_resolve "../git.exe"
        = Filename.dirname (Sys.getcwd ()) ^ "/git.exe"
     && Git_executable.host_resolve "" = Sys.getcwd ());
  check "D84 win32 absolute normalized empty is cwd"
    (Git_executable.resolve_git_executable "win32"
       (Some "/tools/./git/../git.exe")
     = "/tools/git.exe"
     && Git_executable.resolve_git_executable "win32" (Some "")
        = Sys.getcwd ());
  check "D84 darwin disguised shim resolves via developer dirs"
    (Git_executable.resolve_git_executable
       ~developer_dirs:[ "/Library/Developer/CommandLineTools" ]
       ~exists:(fun _ -> true) "darwin" (Some "/usr/./bin/git")
     = "/Library/Developer/CommandLineTools/usr/bin/git"
     && Git_executable.resolve_git_executable
          ~developer_dirs:[ "/Library/Developer/CommandLineTools" ]
          ~exists:(fun _ -> true) "darwin" (Some "/opt/../usr/bin/git")
        = "/Library/Developer/CommandLineTools/usr/bin/git");
  check "D84 darwin non-shim returned normalized"
    (Git_executable.resolve_git_executable "darwin"
       (Some "/opt/./homebrew/../homebrew/bin/git")
     = "/opt/homebrew/bin/git");
  (let seen = ref [] in
   check "D84 candidate order first existing short-circuits"
     (Git_executable.resolve_git_executable
        ~developer_dirs:[ ""; "/first"; "/second"; "/third" ]
        ~exists:(fun candidate ->
          seen := candidate :: !seen;
          candidate = "/second/usr/bin/git")
        "darwin" (Some "/usr/bin/git")
      = "/second/usr/bin/git"
      && List.rev !seen
         = [ "/first/usr/bin/git"; "/second/usr/bin/git" ]));
  check "D84 explicit developer_dir kept verbatim untrimmed"
    (Git_executable.darwin_developer_dirs
       ~developer_dir:"  /Custom/Developer  "
       ~read_link:(fun _ -> Some "/selected") ()
     = [ "  /Custom/Developer  " ]);
  (let saved = Sys.getenv_opt "DEVELOPER_DIR" in
   Unix.putenv "DEVELOPER_DIR" "  /Env/Developer  ";
   let from_env = Git_executable.darwin_developer_dirs () in
   Unix.putenv "DEVELOPER_DIR" "   ";
   let blank_env =
     Git_executable.darwin_developer_dirs
       ~read_link:(fun _ -> Some "/selected") ()
   in
   (match saved with
    | Some value -> Unix.putenv "DEVELOPER_DIR" value
    | None -> Unix.putenv "DEVELOPER_DIR" "");
   check "D84 env developer_dir trimmed blank falls through"
     (from_env = [ "/Env/Developer" ]
      && blank_env
         = "/selected" :: Git_executable.default_developer_dirs));
  (let root = Filename.temp_file "d84-git" "" in
   Sys.remove root;
   Unix.mkdir root 0o755;
   let target = Filename.concat root "developer" in
   Unix.mkdir target 0o755;
   let link = Filename.concat root "xcode_select_link" in
   check "D84 read link missing is none"
     (Git_executable.read_xcode_select_link link = None);
   Unix.symlink target link;
   check "D84 read link resolves symlink target"
     (Git_executable.read_xcode_select_link link
      = Some (Unix.realpath target));
   Sys.remove link;
   Unix.symlink (Filename.concat root "gone") link;
   check "D84 read link broken symlink is none"
     (Git_executable.read_xcode_select_link link = None);
   Sys.remove link;
   Unix.rmdir target;
   Unix.rmdir root);
  (let calls = ref 0 in
   let which () =
     incr calls;
     Some "/opt/homebrew/bin/git"
   in
   check "D84 git_executable lazy off win32 darwin"
     (Git_executable.git_executable "linux" which = "git"
      && Git_executable.git_executable "freebsd" which = "git"
      && Git_executable.git_executable "Darwin" which = "git"
      && Git_executable.git_executable "" which = "git"
      && !calls = 0);
   check "D84 git_executable consults which on darwin win32"
     (Git_executable.git_executable "darwin" which
      = "/opt/homebrew/bin/git"
      && Git_executable.git_executable "win32" (fun () -> None) = "git"
      && !calls = 1));

  (* D85 (muse 91680, D84 PASS): Plugin_ocaml -- only classify of a
     JS file was pinned before this face (test_plugin_js). Pins the
     remainder: extension table, case-insensitive JS suffix edges,
     classify precedence (JS and .ml before executable), executable
     file probing, migration/source error wording, and directory
     entry resolution order for server/tui. *)
  check "D85 js_extensions table"
    (Plugin_ocaml.js_extensions
     = [ ".js"; ".mjs"; ".cjs"; ".jsx"; ".ts"; ".tsx"; ".mts"; ".cts" ]);
  check "D85 has_js_extension case and suffix edges"
    (Plugin_ocaml.has_js_extension "plugin.JS"
     && Plugin_ocaml.has_js_extension "a/b/plugin.TsX"
     && Plugin_ocaml.has_js_extension ".js"
     && Plugin_ocaml.has_js_extension "x.y.mts"
     && not (Plugin_ocaml.has_js_extension "plugin.js.bak")
     && not (Plugin_ocaml.has_js_extension "pluginjs")
     && not (Plugin_ocaml.has_js_extension "plugin.mjsx")
     && not (Plugin_ocaml.has_js_extension "")
     && not (Plugin_ocaml.has_js_extension "plugin.ml"));
  (let root = Filename.temp_file "d85-plugin" "" in
   Sys.remove root;
   Unix.mkdir root 0o755;
   let write name mode =
     let path = Filename.concat root name in
     let oc = open_out path in
     output_string oc "x";
     close_out oc;
     Unix.chmod path mode;
     path
   in
   let plain = write "plain" 0o644 in
   let exe = write "server" 0o755 in
   let js_exe = write "hook.js" 0o755 in
   let ml_exe = write "main.ml" 0o755 in
   let upper_ml = write "Main.ML" 0o644 in
   check "D85 is_executable_file kinds"
     (Plugin_ocaml.is_executable_file exe
      && not (Plugin_ocaml.is_executable_file plain)
      && not (Plugin_ocaml.is_executable_file root)
      && not (Plugin_ocaml.is_executable_file (Filename.concat root "gone")));
   check "D85 classify precedence js ml executable other"
     (Plugin_ocaml.classify js_exe = Plugin_ocaml.Js_entry
      && Plugin_ocaml.classify ml_exe = Plugin_ocaml.Ocaml_source
      && Plugin_ocaml.classify exe = Plugin_ocaml.Ocaml_executable
      && Plugin_ocaml.classify plain = Plugin_ocaml.Other
      && Plugin_ocaml.classify root = Plugin_ocaml.Other
      && Plugin_ocaml.classify (Filename.concat root "gone")
         = Plugin_ocaml.Other);
   check "D85 classify ml suffix is case sensitive"
     (Plugin_ocaml.classify upper_ml = Plugin_ocaml.Other
      && Plugin_ocaml.classify "x.ML" = Plugin_ocaml.Other
      && Plugin_ocaml.classify "x.ml" = Plugin_ocaml.Ocaml_source);
   check "D85 resolve_entry order skips non-executable"
     (Plugin_ocaml.resolve_entry root [ "plain"; "server" ] = Some exe
      && Plugin_ocaml.resolve_entry root [ "server"; "plain" ] = Some exe
      && Plugin_ocaml.resolve_entry root [ "plain"; "gone" ] = None
      && Plugin_ocaml.resolve_entry root [] = None);
   check "D85 resolve_server_entry falls back index then plugin"
     (Plugin_ocaml.resolve_server_entry root = Some exe);
   Sys.remove exe;
   let index = write "index" 0o755 in
   let plugin = write "plugin" 0o755 in
   check "D85 resolve_server_entry index before plugin"
     (Plugin_ocaml.resolve_server_entry root = Some index);
   Sys.remove index;
   check "D85 resolve_server_entry plugin last"
     (Plugin_ocaml.resolve_server_entry root = Some plugin);
   Sys.remove plugin;
   check "D85 resolve_server_entry none when no executable"
     (Plugin_ocaml.resolve_server_entry root = None);
   check "D85 resolve_tui_entry only tui"
     (Plugin_ocaml.resolve_tui_entry root = None);
   let tui = write "tui" 0o755 in
   check "D85 resolve_tui_entry finds tui"
     (Plugin_ocaml.resolve_tui_entry root = Some tui);
   List.iter Sys.remove [ plain; js_exe; ml_exe; upper_ml; tui ];
   Unix.rmdir root);
  check "D85 migration_error wording"
    (let e = Plugin_ocaml.migration_error "/p/hook.js" in
     contains e "JS/TS plugin /p/hook.js is not supported"
     && contains e "removed the Bun/Node plugin runtime"
     && contains e "named \"server\" (and/or \"tui\")"
     && contains e "docs/PLUGIN-OCAML.md");
  check "D85 tui_migration_error wording no escape hatch"
    (let e = Plugin_ocaml.tui_migration_error "/p/view.tsx" in
     contains e "JS/TS TUI plugin /p/view.tsx is not supported"
     && contains e "named \"tui\""
     && contains e "NDJSON TUI plugin protocol"
     && not (contains e "OPENCODE_PLUGIN_RUNTIME"));
  check "D85 source_error wording"
    (let e = Plugin_ocaml.source_error "/p/main.ml" in
     contains e "OCaml plugin source /p/main.ml must be compiled first"
     && contains e "ship the executable as \"server\" (and/or \"tui\")"
     && contains e "docs/PLUGIN-OCAML.md");


  (* D86 (muse 91687, D85 PASS): Shell_result -- interrupted and
     killed/removed output were pinned before (test_ut_core5/14).
     Pins the remainder: no_output wording, unavailable cursor/size,
     signal table aliases, exit_code convention, notice timeout
     rendering and precedence, metadata order/omission, utf16
     length, background render/metadata, notification shape, and
     user_notification status/state/body composition. *)
  check "D86 no_output exit variants"
    (Shell_result.no_output (Some 0) = "(no output, exit code 0)"
     && Shell_result.no_output (Some 1) = "(no output)"
     && Shell_result.no_output None = "(no output)");
  check "D86 unavailable cursor size truncated"
    (Shell_result.unavailable.unavailable_output
     = "Shell command output is no longer available."
     && Shell_result.unavailable.cursor
        = String.length Shell_result.missing
     && Shell_result.unavailable.size = Shell_result.unavailable.cursor
     && not Shell_result.unavailable.unavailable_truncated);
  check "D86 signal_number table and aliases"
    (Shell_result.signal_number "SIGHUP" = Some 1
     && Shell_result.signal_number "SIGKILL" = Some 9
     && Shell_result.signal_number "SIGTERM" = Some 15
     && Shell_result.signal_number "SIGABRT" = Some 6
     && Shell_result.signal_number "SIGIOT" = Some 6
     && Shell_result.signal_number "SIGIO" = Some 29
     && Shell_result.signal_number "SIGPOLL" = Some 29
     && Shell_result.signal_number "SIGLOST" = Some 29
     && Shell_result.signal_number "SIGSYS" = Some 31
     && Shell_result.signal_number "SIGUNUSED" = Some 31
     && Shell_result.signal_number "sigterm" = None
     && Shell_result.signal_number "SIGFOO" = None
     && Shell_result.signal_number "" = None);
  (let out exit signal timeout killed : Shell_result.output =
     { output = ""; truncated = false; exit; signal; timeout; killed }
   in
   check "D86 exit_code exit signal unknown"
     (Shell_result.exit_code (out (Some 3) (Some "SIGKILL") false None) = "3"
      && Shell_result.exit_code (out None (Some "SIGTERM") false None)
         = "143 (SIGTERM)"
      && Shell_result.exit_code (out None (Some "SIGFOO") false None) = "unknown"
      && Shell_result.exit_code (out None None false None) = "unknown");
   check "D86 notice killed beats timeout"
     (Shell_result.notice ~timeout_ms:5000
        (out None None true (Some "killed-note"))
      = Some "killed-note");
   check "D86 notice timeout seconds rendering"
     (let n ms = Shell_result.notice ~timeout_ms:ms (out (Some 124) None true None) in
      (match n 5000 with
       | Some s -> contains s "Command timed out after 5 seconds."
       | None -> false)
      && (match n 1500 with
          | Some s -> contains s "after 1.5 seconds" && contains s "Exit code: 124"
          | None -> false)
      && (match n 0 with
          | Some s -> contains s "Command timed out. If it needs longer"
          | None -> false)
      && (match Shell_result.notice (out None (Some "SIGINT") true None) with
          | Some s -> contains s "Command timed out. If" && contains s "Exit code: 130 (SIGINT)"
          | None -> false));
   check "D86 notice signal and nonzero exit, none on success"
     (Shell_result.notice (out None (Some "SIGKILL") false None)
      = Some "Exit code: 137 (SIGKILL)"
      && Shell_result.notice (out (Some 2) None false None) = Some "Exit code: 2"
      && Shell_result.notice (out (Some 0) None false None) = None
      && Shell_result.notice (out None None false None) = None);
   check "D86 metadata order and omission"
     (Shell_result.metadata
        { output = "x"; truncated = true; exit = Some 2;
          signal = Some "SIGTERM"; timeout = true; killed = Some "k" }
      = [ ("truncated", Json.Bool true); ("exit", Json.Number "2");
          ("signal", Json.String "SIGTERM"); ("timeout", Json.Bool true);
          ("killed", Json.Bool true) ]
      && Shell_result.metadata (out (Some 0) None false None)
         = [ ("truncated", Json.Bool false); ("exit", Json.Number "0") ]);
   check "D86 utf16_length ascii bmp astral"
     (Shell_result.utf16_length "" = 0
      && Shell_result.utf16_length "abc" = 3
      && Shell_result.utf16_length "a\xc3\xa9b" = 3
      && Shell_result.utf16_length "\xf0\x9f\x98\x80" = 2
      && Shell_result.utf16_length "a\xf0\x9f\x98\x80\xc3\xa9" = 4);
   check "D86 background_metadata no_output fallback"
     (Shell_result.background_metadata
        { output = "hello"; truncated = false; exit = Some 0;
          signal = None; timeout = false; killed = None }
      = [ ("outputLength", Json.Number "5") ]
      && Shell_result.background_metadata (out (Some 0) None false None)
         = [ ("outputLength",
              Json.Number
                (string_of_int (String.length "(no output, exit code 0)"))) ]));
  check "D86 background_render shape"
    (Shell_result.background_render "kind=\"shell\"" "body"
     = "<background-result kind=\"shell\">\nbody\n</background-result>");
  (let n =
     Shell_result.notification ~shell_id:"sh1" ~job_id:"job1" ~command:"ls"
       ~state:"completed" ~text:"done"
       ~output:
         { output = "hi"; truncated = false; exit = Some 0; signal = None;
           timeout = false; killed = None }
       ()
   in
   check "D86 notification job id wins in attrs, metadata order"
     (contains n.text "id=\"job1\""
      && contains n.text "state=\"completed\" command=\"ls\""
      && List.map fst n.metadata
         = [ "source"; "shellID"; "jobID"; "state"; "truncated"; "exit";
             "outputLength" ]
      && List.assoc_opt "shellID" n.metadata = Some (Json.String "sh1")));
  (let n =
     Shell_result.notification ~shell_id:"sh2" ~command:"pwd"
       ~state:"running" ~text:"t" ()
   in
   check "D86 notification without job or output"
     (contains n.text "id=\"sh2\""
      && List.map fst n.metadata = [ "source"; "shellID"; "state" ]));
  (let info status exit : Shell_result.info =
     { id = "sh9"; status; command = "make"; cwd = "/tmp"; shell = "/bin/sh";
       file = "/tmp/sh9.out"; exit; signal = None }
   in
   let cap output : Shell_result.capture option =
     Some { output; truncated = false; killed = None }
   in
   let ok =
     Shell_result.user_notification
       { Shell_result.info = info "completed" (Some 0); capture = cap "hi" }
   in
   check "D86 user_notification success no status"
     (contains ok.text "The following shell command was executed by the user:\n"
      && contains ok.text "state=\"completed\""
      && contains ok.text "\nhi\n</background-result>"
      && not (contains ok.text "Exit code"));
   let killed =
     Shell_result.user_notification
       { Shell_result.info = info "killed" None; capture = cap "part" }
   in
   check "D86 user_notification killed cancelled"
     (contains killed.text "state=\"cancelled\""
      && contains killed.text "part\n\nCancelled");
   let failed =
     Shell_result.user_notification
       { Shell_result.info = info "completed" (Some 3); capture = cap "" }
   in
   check "D86 user_notification failed no output exit notice"
     (contains failed.text "(no output)\n\nExit code: 3"
      && contains failed.text "state=\"completed\""));


  (* D87 (muse 91705, D86 PASS): Config_model -- short/explicit happy
     paths and three rejects were pinned before (test_ut_core9/14).
     Pins the remainder: validator tables, short-form edges (no
     variant, model slashes, hash placement, empties) with error
     wording, explicit-object edges (extra keys, variant types,
     missing/non-string fields, reserved chars), and non-object
     inputs. *)
  (let module CM = Config_model in
   let sel p m v : CM.selection =
     { provider_id = p; model = m; variant = v }
   in
   check "D87 valid_provider_id table"
     (CM.valid_provider_id "openai"
      && not (CM.valid_provider_id "")
      && not (CM.valid_provider_id "a/b")
      && not (CM.valid_provider_id "a#b"));
   check "D87 valid_model and variant id tables"
     (CM.valid_model_id "openai/gpt-5"
      && not (CM.valid_model_id "")
      && not (CM.valid_model_id "gpt-5#high")
      && CM.valid_variant_id "high"
      && not (CM.valid_variant_id "")
      && not (CM.valid_variant_id "a#b"));
   check "D87 decode_short no variant"
     (CM.decode_short "openai/gpt-5" = Ok (sel "openai" "gpt-5" None));
   check "D87 decode_short model slashes preserved"
     (CM.decode_short "openrouter/openai/gpt-5#high"
      = Ok (sel "openrouter" "openai/gpt-5" (Some "high")));
   check "D87 decode_short rejects with input in message"
     (CM.decode_short "gpt-5" = Error "Invalid model selection: gpt-5"
      && CM.decode_short "/gpt-5" = Error "Invalid model selection: /gpt-5"
      && CM.decode_short "openai/" = Error "Invalid model selection: openai/"
      && CM.decode_short "openai/#high"
         = Error "Invalid model selection: openai/#high"
      && CM.decode_short "openai/gpt-5#"
         = Error "Invalid model selection: openai/gpt-5#"
      && CM.decode_short "openai/gpt-5#a#b"
         = Error "Invalid model selection: openai/gpt-5#a#b"
      && CM.decode_short "a#b/gpt-5"
         = Error "Invalid model selection: a#b/gpt-5"
      && CM.decode_short "" = Error "Invalid model selection: ");
   check "D87 decode string delegates to short"
     (CM.decode (Json.String "openai/gpt-5")
      = Ok (sel "openai" "gpt-5" None));
   let obj fields = CM.decode (Json.Object fields) in
   let base =
     [ ("providerID", Json.String "anthropic");
       ("model", Json.String "claude-sonnet") ]
   in
   check "D87 decode object no variant"
     (obj base = Ok (sel "anthropic" "claude-sonnet" None));
   check "D87 decode object extra keys ignored model slash ok"
     (obj
        [ ("providerID", Json.String "openrouter");
          ("model", Json.String "openai/gpt-5");
          ("variant", Json.String "high");
          ("extra", Json.Number "1") ]
      = Ok (sel "openrouter" "openai/gpt-5" (Some "high")));
   check "D87 decode object variant type and value rejects"
     (obj (base @ [ ("variant", Json.Null) ])
      = Error "Invalid model selection"
      && obj (base @ [ ("variant", Json.Number "1") ])
         = Error "Invalid model selection"
      && obj (base @ [ ("variant", Json.String "") ])
         = Error "Invalid model selection"
      && obj (base @ [ ("variant", Json.String "a#b") ])
         = Error "Invalid model selection");
   check "D87 decode object missing and non-string fields"
     (obj [ ("model", Json.String "m") ] = Error "Invalid model selection"
      && obj [ ("providerID", Json.String "p") ]
         = Error "Invalid model selection"
      && obj
           [ ("providerID", Json.Number "1"); ("model", Json.String "m") ]
         = Error "Invalid model selection"
      && obj
           [ ("providerID", Json.String "p"); ("model", Json.Bool true) ]
         = Error "Invalid model selection"
      && obj [] = Error "Invalid model selection");
   check "D87 decode object reserved and empty ids"
     (obj [ ("providerID", Json.String ""); ("model", Json.String "m") ]
      = Error "Invalid model selection"
      && obj [ ("providerID", Json.String "a/b"); ("model", Json.String "m") ]
         = Error "Invalid model selection"
      && obj [ ("providerID", Json.String "a#b"); ("model", Json.String "m") ]
         = Error "Invalid model selection"
      && obj [ ("providerID", Json.String "p"); ("model", Json.String "") ]
         = Error "Invalid model selection"
      && obj
           [ ("providerID", Json.String "p");
             ("model", Json.String "m#v") ]
         = Error "Invalid model selection");
   check "D87 decode non-object non-string rejects"
     (CM.decode Json.Null = Error "Invalid model selection"
      && CM.decode (Json.Bool true) = Error "Invalid model selection"
      && CM.decode (Json.Number "1") = Error "Invalid model selection"
      && CM.decode (Json.Array []) = Error "Invalid model selection"));

  (* D88 (muse 91712, D87 PASS): Provider_env -- anthropic/openai/
     google lists, configured replace, first-non-empty lookup,
     present_names, configured_model happy/None and azure credential
     override were pinned before (test_model_ref/test_par62). Pins
     the remainder: field-name constants, the rest of the known
     table with order, unknown/case/empty ids, configured empty list
     still replacing, credential fallback for unknown providers,
     lookup/present edges (empty list, all unset, duplicates kept,
     whitespace value counts present), and configured_model error
     passthrough with variant preserved. *)
  (let module PE = Provider_env in
   check "D88 field name constants"
     (PE.config_model_field = "model"
      && PE.config_providers_field = "providers"
      && PE.provider_env_field = "env"
      && PE.provider_settings_api_key_field = "settings.apiKey");
   check "D88 known table single-name providers"
     (PE.known_env_names "opencode" = Some [ "OPENCODE_API_KEY" ]
      && PE.known_env_names "google-vertex" = Some [ "GOOGLE_VERTEX_API_KEY" ]
      && PE.known_env_names "github-copilot" = Some [ "COPILOT_GITHUB_TOKEN" ]
      && PE.known_env_names "amazon-bedrock"
         = Some [ "AWS_BEARER_TOKEN_BEDROCK" ]
      && PE.known_env_names "openrouter" = Some [ "OPENROUTER_API_KEY" ]
      && PE.known_env_names "groq" = Some [ "GROQ_API_KEY" ]
      && PE.known_env_names "mistral" = Some [ "MISTRAL_API_KEY" ]
      && PE.known_env_names "xai" = Some [ "XAI_API_KEY" ]
      && PE.known_env_names "meta" = Some [ "META_API_KEY" ]
      && PE.known_env_names "deepseek" = Some [ "DEEPSEEK_API_KEY" ]
      && PE.known_env_names "bifrost" = Some [ "BIFROST_API_KEY" ]
      && PE.known_env_names "kong" = Some [ "KONG_API_KEY" ]
      && PE.known_env_names "portkey" = Some [ "PORTKEY_API_KEY" ]
      && PE.known_env_names "databricks" = Some [ "DATABRICKS_TOKEN" ]
      && PE.known_env_names "neon" = Some [ "NEON_AI_GATEWAY_TOKEN" ]);
   check "D88 known table multi-name order preserved"
     (PE.known_env_names "cloudflare-ai-gateway"
      = Some [ "CLOUDFLARE_API_TOKEN"; "CF_AIG_TOKEN" ]
      && PE.known_env_names "alibaba"
         = Some [ "DASHSCOPE_API_KEY"; "ALIBABA_API_KEY" ]
      && PE.known_env_names "litellm"
         = Some [ "LITELLM_API_KEY"; "LITELLM_PROXY_API_KEY" ]
      && PE.known_env_names "cloudflare-workers-ai"
         = Some
             [ "CLOUDFLARE_API_KEY"; "CLOUDFLARE_WORKERS_AI_TOKEN";
               "CLOUDFLARE_API_TOKEN" ]
      && PE.known_env_names "snowflake-cortex"
         = Some [ "SNOWFLAKE_CORTEX_TOKEN"; "SNOWFLAKE_CORTEX_PAT" ]);
   check "D88 unknown case and empty ids have no known names"
     (PE.known_env_names "no-such-provider" = None
      && PE.known_env_names "Anthropic" = None
      && PE.known_env_names "" = None
      && PE.env_names "Anthropic" = []
      && PE.env_names "" = []);
   check "D88 configured empty list still replaces builtin"
     (PE.env_names ~configured:[] "anthropic" = []
      && PE.env_names ~configured:[ "A"; "B" ] "no-such-provider"
         = [ "A"; "B" ]);
   check "D88 credential names fallback and known wins over catalog"
     (PE.credential_env_names "no-such-provider" [ "X"; "Y" ] = [ "X"; "Y" ]
      && PE.credential_env_names "no-such-provider" [] = []
      && PE.credential_env_names "groq" [ "CATALOG_ONLY" ]
         = [ "GROQ_API_KEY" ]);
   let getenv = function
     | "A" -> Some ""
     | "B" -> Some " "
     | "C" -> Some "v"
     | _ -> None
   in
   check "D88 lookup edges whitespace present duplicates first wins"
     (PE.lookup ~getenv [] = None
      && PE.lookup ~getenv [ "Z"; "A" ] = None
      && PE.lookup ~getenv [ "A"; "B"; "C" ] = Some ("B", " ")
      && PE.lookup ~getenv [ "C"; "C" ] = Some ("C", "v"));
   check "D88 present_names order duplicates kept empties dropped"
     (PE.present_names ~getenv [] = []
      && PE.present_names ~getenv [ "C"; "A"; "B"; "Z"; "C" ]
         = [ "C"; "B"; "C" ]);
   check "D88 configured_model variant preserved error passthrough"
     ((match PE.configured_model (Some "openrouter/openai/gpt-5#high") with
       | Ok (Some ref) ->
           ref.Model_ref.provider_id = "openrouter"
           && ref.Model_ref.model_id = "openai/gpt-5"
           && ref.Model_ref.variant = Some "high"
       | _ -> false)
      && PE.configured_model (Some "gpt-5")
         = Error "Invalid model reference: gpt-5"
      && PE.configured_model (Some "")
         = Error "Invalid model reference: "));


  (* D89 (muse 91726, D88 PASS): Handoff_signal -- custom-ttl
     begin/active/expire/clear, ttl_ms and refused wording were
     pinned before (test_ut_core5/test_cli_wire2). Pins the
     remainder: default ttl is the full 120s window, zero/negative
     ttl never activates, re-begin re-arms from the later clock,
     clock regression keeps a begun signal active, clear is
     idempotent, and instances are independent. *)
  (let module HS = Handoff_signal in
   let now = ref 5_000 in
   let clock () = !now in
   let h = HS.make ~now:clock () in
   check "D89 default ttl inactive before begin" (not (HS.active h));
   HS.begin_ h;
   now := 5_000 + 119_999;
   check "D89 default ttl active at 120s minus 1ms" (HS.active h);
   now := 5_000 + 120_000;
   check "D89 default ttl expires at exactly 120s" (not (HS.active h));
   let zero = HS.make ~ttl_ms:0 ~now:clock () in
   HS.begin_ zero;
   check "D89 zero ttl never active" (not (HS.active zero));
   let neg = HS.make ~ttl_ms:(-1) ~now:clock () in
   HS.begin_ neg;
   check "D89 negative ttl never active" (not (HS.active neg));
   now := 10_000;
   let rearm = HS.make ~ttl_ms:1_000 ~now:clock () in
   HS.begin_ rearm;
   now := 10_900;
   HS.begin_ rearm;
   now := 11_500;
   check "D89 re-begin re-arms past first expiry" (HS.active rearm);
   now := 11_900;
   check "D89 re-armed expiry is exact" (not (HS.active rearm));
   now := 20_000;
   let regress = HS.make ~ttl_ms:1_000 ~now:clock () in
   HS.begin_ regress;
   now := 0;
   check "D89 clock regression keeps begun signal active"
     (HS.active regress);
   HS.clear regress;
   HS.clear regress;
   check "D89 clear idempotent" (not (HS.active regress));
   now := 30_000;
   let a = HS.make ~ttl_ms:1_000 ~now:clock () in
   let b = HS.make ~ttl_ms:1_000 ~now:clock () in
   HS.begin_ a;
   check "D89 instances independent"
     (HS.active a && not (HS.active b));
   HS.clear a;
   HS.begin_ b;
   check "D89 clearing one leaves other begun"
     (not (HS.active a) && HS.active b));


  (* D90 (muse 91763): Keyed_mutex -- same-key serialization,
     different-key independence and cancel_waiter interrupting a
     waiter without dropping the holder were pinned before
     (test_ut_core11). Pins the remainder, all single-threaded
     and deterministic: fresh size, with_lock value, exception
     release and re-entry, release of an unknown key, cancel of
     an unknown key / non-waiter, direct acquire/release size
     accounting, two keys held at once, instance independence,
     and nested different-key with_lock. *)
  (let module KM = Keyed_mutex in
   let m = KM.make () in
   check "D90 fresh size 0" (KM.size m = 0);
   check "D90 with_lock returns value"
     (KM.with_lock m "a" (fun () -> 42) = 42);
   check "D90 size 0 after with_lock" (KM.size m = 0);
   let raised =
     try
       ignore (KM.with_lock m "a" (fun () -> failwith "boom"));
       false
     with Failure msg -> msg = "boom"
   in
   check "D90 with_lock exception propagates" raised;
   check "D90 size 0 after exception" (KM.size m = 0);
   check "D90 re-enter same key after exception"
     (KM.with_lock m "a" (fun () -> "again") = "again");
   KM.release m "never-held";
   check "D90 release unknown key is no-op" (KM.size m = 0);
   check "D90 cancel unknown key false"
     (not (KM.cancel_waiter m "never-held" 999999));
   KM.acquire m "held";
   check "D90 size 1 while held" (KM.size m = 1);
   check "D90 cancel non-waiter false"
     (not (KM.cancel_waiter m "held" 999999));
   check "D90 holder intact after failed cancel" (KM.size m = 1);
   KM.acquire m "other";
   check "D90 two keys held size 2" (KM.size m = 2);
   KM.release m "held";
   check "D90 size 1 after one release" (KM.size m = 1);
   KM.release m "other";
   check "D90 size 0 after both released" (KM.size m = 0);
   KM.acquire m "held";
   KM.release m "held";
   check "D90 sequential reacquire after release" (KM.size m = 0);
   let m2 = KM.make () in
   KM.acquire m "same";
   KM.acquire m2 "same";
   check "D90 instances independent same key"
     (KM.size m = 1 && KM.size m2 = 1);
   KM.release m "same";
   check "D90 releasing one instance leaves other"
     (KM.size m = 0 && KM.size m2 = 1);
   KM.release m2 "same";
   let nested =
     KM.with_lock m "outer" (fun () ->
         KM.with_lock m "inner" (fun () -> KM.size m))
   in
   check "D90 nested different keys size 2 inside" (nested = 2);
   check "D90 size 0 after nested" (KM.size m = 0));

  (* D91 (muse 91805 self-select): Debug_log pure remainder --
     args_enabled / redact / truncate had no test references.
     Pins only deterministic pure functions; global state, env
     and filesystem legs (init/enabled/path) are not touched. *)
  (let module DL = Debug_log in
   check "D91 args empty false" (not (DL.args_enabled []));
   check "D91 args space debug"
     (DL.args_enabled [ "--log-level"; "debug" ]);
   check "D91 args space DEBUG upper"
     (DL.args_enabled [ "--log-level"; "DEBUG" ]);
   check "D91 args eq all" (DL.args_enabled [ "--log-level=all" ]);
   check "D91 args eq trace" (DL.args_enabled [ "--log-level=trace" ]);
   check "D91 args space info false"
     (not (DL.args_enabled [ "--log-level"; "info" ]));
   check "D91 args bare flag false"
     (not (DL.args_enabled [ "--log-level" ]));
   check "D91 args eq empty false"
     (not (DL.args_enabled [ "--log-level=" ]));
   check "D91 args eq debugx false"
     (not (DL.args_enabled [ "--log-level=debugx" ]));
   check "D91 args later position"
     (DL.args_enabled [ "serve"; "--log-level"; "all" ]);
   check "D91 args first occurrence decides"
     (not
        (DL.args_enabled
           [ "--log-level"; "info"; "--log-level"; "debug" ]));
   check "D91 redact plain unchanged"
     (DL.redact "hello world" = "hello world");
   check "D91 redact empty" (DL.redact "" = "");
   check "D91 redact bearer"
     (DL.redact "Bearer abc123 rest" = "Bearer [redacted] rest");
   check "D91 redact sk dash"
     (DL.redact "sk-abc123 rest" = "sk-[redacted] rest");
   check "D91 redact ghp" (DL.redact "ghp_abc123" = "ghp_[redacted]");
   check "D91 redact akia case preserved"
     (DL.redact "AKIA1234XYZ" = "AKIA[redacted]");
   check "D91 redact token eq"
     (DL.redact "token=abc123" = "token=[redacted]");
   check "D91 redact api_key colon"
     (DL.redact "api_key: xyz789" = "api_key: [redacted]");
   check "D91 redact access_token spaced eq"
     (DL.redact "access_token = abc.def"
      = "access_token = [redacted]");
   check "D91 redact stops at comma"
     (DL.redact "token: abc, next" = "token: [redacted], next");
   check "D91 redact bare key no value"
     (DL.redact "password" = "password");
   check "D91 redact key separators only"
     (DL.redact "secret: " = "secret: ");
   check "D91 truncate short unchanged"
     (DL.truncate "abc" = "abc");
   check "D91 truncate empty" (DL.truncate "" = "");
   check "D91 truncate at default max unchanged"
     (DL.truncate (String.make 500 'a') = String.make 500 'a');
   check "D91 truncate over default max"
     (DL.truncate (String.make 501 'a')
      = String.make 500 'a' ^ "...[truncated]");
   check "D91 truncate custom max at limit"
     (DL.truncate ~max:3 "abc" = "abc");
   check "D91 truncate custom max over"
     (DL.truncate ~max:3 "abcdef" = "abc...[truncated]");
   check "D91 truncate max zero"
     (DL.truncate ~max:0 "a" = "...[truncated]"));

  (* D92 (muse 91824 self-select): Tool_updates fold_tools /
     tool_names pure remainder -- neither had test references
     (define/namespace/entry_name/flatten/withdrawn are pinned
     in test_ut_ai7/ai11). Pins removal-first, in-place replace,
     append order, later-addition-wins, namespace name matching,
     and flattened tool_names. *)
  (let module TU = Tool_updates in
   let def name desc = TU.define name desc (Json.Object []) in
   let names entries = List.map TU.entry_name entries in
   let desc_of entries name =
     List.find_map
       (function
         | TU.Definition d when d.TU.name = name -> Some d.TU.description
         | _ -> None)
       entries
   in
   check "D92 fold empty" (TU.fold_tools [] [] [] = []);
   check "D92 fold add to empty order"
     (names (TU.fold_tools [] [ def "a" "1"; def "b" "2" ] [])
      = [ "a"; "b" ]);
   check "D92 fold remove existing"
     (names
        (TU.fold_tools [ def "a" "1"; def "b" "2" ] [] [ "a" ])
      = [ "b" ]);
   check "D92 fold remove unknown no-op"
     (names (TU.fold_tools [ def "a" "1" ] [] [ "zzz" ]) = [ "a" ]);
   check "D92 fold remove all"
     (TU.fold_tools [ def "a" "1"; def "b" "2" ] [] [ "b"; "a" ] = []);
   let replaced =
     TU.fold_tools
       [ def "a" "old"; def "b" "keep" ]
       [ def "a" "new" ] []
   in
   check "D92 fold replace in place position"
     (names replaced = [ "a"; "b" ]);
   check "D92 fold replace in place description"
     (desc_of replaced "a" = Some "new"
      && desc_of replaced "b" = Some "keep");
   check "D92 fold append new after kept"
     (names (TU.fold_tools [ def "a" "1" ] [ def "c" "3" ] [])
      = [ "a"; "c" ]);
   let later =
     TU.fold_tools [] [ def "a" "first"; def "a" "second" ] []
   in
   check "D92 fold later addition wins single entry"
     (names later = [ "a" ] && desc_of later "a" = Some "second");
   check "D92 fold removal first then re-add appends"
     (names
        (TU.fold_tools
           [ def "a" "old"; def "b" "keep" ]
           [ def "a" "new" ] [ "a" ])
      = [ "b"; "a" ]);
   check "D92 fold remove namespace by name"
     (names
        (TU.fold_tools
           [ TU.namespace "crm" [ def "lookup" "x" ]; def "b" "2" ]
           [] [ "crm" ])
      = [ "b" ]);
   check "D92 fold definition replaces namespace same name"
     (names
        (TU.fold_tools
           [ TU.namespace "crm" [ def "lookup" "x" ] ]
           [ def "crm" "flat" ] [])
      = [ "crm" ]
      && desc_of
           (TU.fold_tools
              [ TU.namespace "crm" [ def "lookup" "x" ] ]
              [ def "crm" "flat" ] [])
           "crm"
         = Some "flat");
   check "D92 tool_names empty" (TU.tool_names [] = []);
   check "D92 tool_names flat order"
     (TU.tool_names [ def "a" "1"; def "b" "2" ] = [ "a"; "b" ]);
   check "D92 tool_names namespace joins"
     (TU.tool_names
        [ TU.namespace "crm" [ def "lookup" "x"; def "edit" "y" ];
          def "b" "2" ]
      = [ "crm_lookup"; "crm_edit"; "b" ]);
   check "D92 tool_names nested namespace joins"
     (TU.tool_names
        [ TU.namespace "a" [ TU.namespace "b" [ def "c" "x" ] ] ]
      = [ "a_b_c" ]);
   check "D92 tool_names duplicate keeps first position"
     (TU.tool_names [ def "a" "1"; def "b" "2"; def "a" "3" ]
      = [ "a"; "b" ]));


  (* D93 (muse 91841 self-select): Managed_policy
     statements_of_json / integration_resource / account_of_value /
     integration_denied pure remainder -- zero test references
     (denied/plugin_denied/statements_of_entries are pinned in
     test_par67/par71). Pins effect filtering, message defaults,
     orgID-over-accountID precedence, and account-scoped
     integration.use resources. *)
  (let module MP = Managed_policy in
   let pol fields = Json.Object fields in
   let s f v = (f, Json.String v) in
   let full =
     MP.statements_of_json
       [ pol [ s "action" "provider.use"; s "resource" "openai";
               s "effect" "deny"; s "message" "nope" ] ]
   in
   check "D93 statements_of_json full"
     (match full with
      | [ st ] ->
          st.Permission.m_action = "provider.use"
          && st.m_resource = "openai" && st.m_effect = "deny"
          && st.m_message = "nope"
      | _ -> false);
   check "D93 statements_of_json default message"
     (match
        MP.statements_of_json
          [ pol [ s "action" "a"; s "resource" "r"; s "effect" "allow" ] ]
      with
      | [ st ] -> st.m_message = "Blocked by configuration policy"
      | _ -> false);
   check "D93 statements_of_json custom default message"
     (match
        MP.statements_of_json ~message:"org says no"
          [ pol [ s "action" "a"; s "resource" "r"; s "effect" "deny" ] ]
      with
      | [ st ] -> st.m_message = "org says no"
      | _ -> false);
   check "D93 statements_of_json non-string message falls back"
     (match
        MP.statements_of_json
          [ pol [ s "action" "a"; s "resource" "r"; s "effect" "deny";
                  ("message", Json.Number "3") ] ]
      with
      | [ st ] -> st.m_message = "Blocked by configuration policy"
      | _ -> false);
   check "D93 statements_of_json drops bad effect"
     (MP.statements_of_json
        [ pol [ s "action" "a"; s "resource" "r"; s "effect" "ask" ];
          pol [ s "action" "a"; s "resource" "r"; s "effect" "DENY" ];
          pol [ s "action" "a"; s "resource" "r" ] ]
      = []);
   check "D93 statements_of_json drops missing or typed fields"
     (MP.statements_of_json
        [ pol [ s "resource" "r"; s "effect" "deny" ];
          pol [ ("action", Json.Number "1"); s "resource" "r";
                s "effect" "deny" ];
          Json.String "not-an-object"; Json.Null ]
      = []);
   check "D93 statements_of_json keeps order drops invalid"
     (List.map
        (fun st -> st.Permission.m_resource)
        (MP.statements_of_json
           [ pol [ s "action" "a"; s "resource" "first";
                   s "effect" "allow" ];
             pol [ s "action" "a"; s "resource" "skip";
                   s "effect" "bogus" ];
             pol [ s "action" "a"; s "resource" "second";
                   s "effect" "deny" ] ])
      = [ "first"; "second" ]);
   check "D93 integration_resource bare"
     (MP.integration_resource "openai" None = "openai");
   check "D93 integration_resource account scoped"
     (MP.integration_resource "openai" (Some "org_1") = "openai#org_1");
   let key metadata = Credential.Key { key = "k"; metadata } in
   check "D93 account_of_value no metadata"
     (MP.account_of_value (key None) = None);
   check "D93 account_of_value orgID wins"
     (MP.account_of_value
        (key (Some [ s "accountID" "acct"; s "orgID" "org" ]))
      = Some "org");
   check "D93 account_of_value accountID fallback"
     (MP.account_of_value (key (Some [ s "accountID" "acct" ]))
      = Some "acct");
   check "D93 account_of_value empty orgID falls through"
     (MP.account_of_value
        (key (Some [ s "orgID" ""; s "accountID" "acct" ]))
      = Some "acct");
   check "D93 account_of_value non-string ignored"
     (MP.account_of_value
        (key (Some [ ("orgID", Json.Number "7") ]))
      = None);
   check "D93 account_of_value oauth and external"
     (MP.account_of_value
        (Credential.OAuth
           { method_id = "m"; refresh = "r"; access = "a"; expires = 0;
             metadata = Some [ s "orgID" "oauth-org" ] })
      = Some "oauth-org"
      && MP.account_of_value
           (Credential.External
              { method_id = "m";
                metadata = Some [ s "accountID" "ext-acct" ] })
         = Some "ext-acct");
   let stmt resource =
     { Permission.m_action = "integration.use"; m_resource = resource;
       m_effect = "deny"; m_message = "blocked" }
   in
   let store = Credential.create_store () in
   check "D93 integration_denied no credential bare resource"
     (MP.integration_denied [ stmt "openai" ] store "openai"
      && not (MP.integration_denied [ stmt "openai#org" ] store "openai"));
   ignore
     (Credential.create store ~id:"cred_d93" ~integration_id:"openai"
        (key (Some [ s "orgID" "org" ])));
   check "D93 integration_denied account scoped resource"
     (MP.integration_denied [ stmt "openai#org" ] store "openai"
      && not (MP.integration_denied [ stmt "openai#other" ] store "openai"));
   check "D93 integration_denied wildcard still matches"
     (MP.integration_denied [ stmt "*" ] store "openai"
      && not (MP.integration_denied [] store "openai")));

  (* D94 (muse 91863 self-select, D93 rerun PASS): Ai_job_outcomes
     status/failure classification remainder -- only xai warming_up
     Invalid_output was pinned (test_ut_ai15). Pins unknown-state
     Invalid_output (never Running), failure-code classification
     with Provider default, result_failure/unfinished_message,
     and the xAI/MiniMax/queued-image/AssemblyAI status tables. *)
  (let module AJ = Ai_job_outcomes in
   let obj fields = Json.Object fields in
   let s f v = (f, Json.String v) in
   check "D94 state_of known and unknown"
     (AJ.state_of AJ.xai_video_status_table "done" = "completed"
      && AJ.state_of AJ.xai_video_status_table "warming_up" = "unknown");
   check "D94 failure_of classified and Provider default"
     (AJ.failure_of AJ.xai_video_failure_table (Some "permission_denied")
      = "Authentication"
      && AJ.failure_of AJ.xai_video_failure_table (Some "bogus") = "Provider"
      && AJ.failure_of AJ.xai_video_failure_table None = "Provider");
   check "D94 status unknown raw is Invalid_output not Running"
     (match
        AJ.status ~name:"Job" ~table:AJ.xai_video_status_table
          ~raw:"warming_up" ~failed_tag:"Provider"
      with
      | AJ.Invalid_output msg ->
          msg = "Job reported an unknown job status: \"warming_up\""
      | _ -> false);
   check "D94 status unmapped table value is Invalid_output"
     (match
        AJ.status ~name:"Job" ~table:[ ("x", "paused") ] ~raw:"x"
          ~failed_tag:"Provider"
      with
      | AJ.Invalid_output msg ->
          msg = "Job reported an unknown job status"
      | _ -> false);
   check "D94 result_failure mapping"
     (AJ.result_failure (AJ.Failed "RateLimit") = "RateLimit"
      && AJ.result_failure (AJ.Invalid_output "m") = "InvalidOutput"
      && AJ.result_failure AJ.Running = "JobIncomplete"
      && AJ.result_failure AJ.Cancelled = "JobIncomplete"
      && AJ.result_failure AJ.Expired = "JobIncomplete"
      && AJ.result_failure AJ.Completed = "Completed");
   check "D94 unfinished_message wording"
     (AJ.unfinished_message ~name:"Video" ~id:"j1" AJ.Running
      = "Video generation j1 has not finished; await it before reading the result"
      && AJ.unfinished_message ~name:"Video" ~id:"j1" AJ.Cancelled
         = "Video generation j1 was cancelled"
      && AJ.unfinished_message ~name:"Video" ~id:"j1" AJ.Expired
         = "Video generation j1 expired");
   check "D94 xai running aliases and canceled spelling"
     (AJ.xai_video_status (obj [ s "status" "in_progress" ]) = AJ.Running
      && AJ.xai_video_status (obj [ s "status" "canceled" ]) = AJ.Cancelled
      && AJ.xai_video_status (obj [ s "status" "done" ]) = AJ.Completed
      && AJ.xai_video_status (obj [ s "status" "expired" ]) = AJ.Expired);
   check "D94 xai failed classification from error code"
     (AJ.xai_video_status
        (obj
           [ s "status" "failed";
             ("error", obj [ s "code" "imagine:content-moderated" ]) ])
      = AJ.Failed "ContentFilter"
      && AJ.xai_video_status (obj [ s "status" "failed" ])
         = AJ.Failed "Provider");
   check "D94 xai missing or typed status invalid"
     (AJ.xai_video_status (obj [])
      = AJ.Invalid_output "xAI Video returned an invalid response"
      && AJ.xai_video_status (obj [ ("status", Json.Number "3") ])
         = AJ.Invalid_output "xAI Video returned an invalid response"
      && AJ.xai_video_status Json.Null
         = AJ.Invalid_output "xAI Video returned an invalid response");
   check "D94 minimax nested task succeeded and numeric code"
     (AJ.minimax_video_status
        (obj [ ("task", obj [ s "status" "succeeded" ]) ])
      = AJ.Completed
      && AJ.minimax_video_status
           (obj
              [ s "status" "failed";
                ("error", obj [ ("code", Json.Number "1002") ]) ])
         = AJ.Failed "RateLimit");
   check "D94 minimax string code and missing status"
     (AJ.minimax_video_status
        (obj
           [ ("task",
              obj
                [ s "status" "failed";
                  ("error", obj [ s "code" "2013" ]) ]) ])
      = AJ.Failed "InvalidRequest"
      && AJ.minimax_video_status (obj [ ("task", obj []) ])
         = AJ.Invalid_output "MiniMax Video returned an invalid response");
   check "D94 queued image table"
     (AJ.queued_image_status (obj [ s "status" "pending" ]) = AJ.Running
      && AJ.queued_image_status (obj [ s "status" "done" ]) = AJ.Completed
      && AJ.queued_image_status (obj [ s "status" "failed" ])
         = AJ.Failed "Provider"
      && AJ.queued_image_status (obj [])
         = AJ.Invalid_output "Queued Image returned an invalid response");
   check "D94 assemblyai error is failed Provider"
     (AJ.assemblyai_status (obj [ s "status" "queued" ]) = AJ.Running
      && AJ.assemblyai_status (obj [ s "status" "processing" ]) = AJ.Running
      && AJ.assemblyai_status (obj [ s "status" "completed" ]) = AJ.Completed
      && AJ.assemblyai_status (obj [ s "status" "error" ])
         = AJ.Failed "Provider"
      && AJ.assemblyai_status (obj [ s "status" "cancelled" ])
         <> AJ.Cancelled));


  (* D95 (muse 91869 self-select, D94 rerun PASS): Ai_media_outcomes
     pure remainder -- google BLOCKLIST/SPII and unspecified/unknown
     finishes, no-candidate and partial-text search, compaction
     checkpoint absence, chunk_bytes edges, is_sse_body prefixes,
     image_edit/default-format/usage-retention/error-unknown, and
     transcription duration fallback/last-done-wins. Existing pins:
     ut_ai15 (8 google rows, collect-empty, checkpoint, chunk
     equivalence), provider6/7/9 (STOP, collect wording, image and
     transcription happy/incomplete). *)
  (let module M = Ai_media_outcomes in
   let obj fields = Json.Object fields in
   let s f v = (f, Json.String v) in
   let doc finish parts =
     obj
       [ ( "candidates",
           Json.Array
             [ obj
                 ((match finish with
                   | Some f -> [ s "finishReason" f ]
                   | None -> [])
                 @ [ ("content", obj [ ("parts", Json.Array parts) ]) ]) ] )
       ]
   in
   let heard text =
     obj [ ("audioTranscription", obj [ s "text" text ]) ]
   in
   let outcome modality body =
     match M.google_media_outcome ~modality body with
     | Ok () -> ("ok", None)
     | Error o -> (o.M.reason, o.M.partial)
   in
   check "D95 google blocklist and spii are ContentFilter"
     (outcome "speech" (doc (Some "BLOCKLIST") []) = ("ContentFilter", None)
      && outcome "speech" (doc (Some "SPII") []) = ("ContentFilter", None));
   check "D95 google unspecified ok unknown finish Provider"
     (outcome "speech" (doc (Some "FINISH_REASON_UNSPECIFIED") [])
      = ("ok", None)
      && outcome "speech" (doc (Some "RECITATION") []) = ("Provider", None));
   check "D95 google no candidates is Provider not ok"
     (outcome "speech" (obj []) = ("Provider", None)
      && outcome "speech" (obj [ ("candidates", Json.Array []) ])
         = ("Provider", None)
      && outcome "speech" Json.Null = ("Provider", None));
   check "D95 google transcription partial searched across parts"
     (outcome "transcription"
        (doc (Some "MAX_TOKENS") [ obj []; heard "later" ])
      = ("Incomplete", Some "later")
      && outcome "transcription" (doc (Some "MAX_TOKENS") [ obj [] ])
         = ("Incomplete", None));
   check "D95 compaction checkpoint absence"
     (M.compaction_checkpoint (obj [ ("output", Json.Array []) ]) = None
      && M.compaction_checkpoint (obj []) = None
      && M.compaction_checkpoint Json.Null = None
      && M.replay_input ~checkpoint:(Json.String "c")
           [ Json.String "a"; Json.String "b" ]
         = [ Json.String "c"; Json.String "a"; Json.String "b" ]);
   check "D95 chunk_bytes edges"
     (M.chunk_bytes "abcdef" 2 = [ "ab"; "cd"; "ef" ]
      && M.chunk_bytes "abc" 0 = [ "abc" ]
      && M.chunk_bytes "abc" (-1) = [ "abc" ]
      && M.chunk_bytes "" 3 = []);
   check "D95 is_sse_body prefixes"
     (M.is_sse_body "event: x\n\n" && M.is_sse_body ": ping\n\n"
      && M.is_sse_body "retry: 1\ndata: {}\n\n"
      && not (M.is_sse_body "") && not (M.is_sse_body "datax: {}"));
   check "D95 collect finish present passes through"
     (M.collect_media_response [ "delta"; "finish" ]
      = Ok [ "delta"; "finish" ]
      && (match M.collect_response ~modality:"transcription" [] with
          | Error e ->
              e.M.problem
              = "The transcription stream completed without a finish event"
              && e.M.retryable && e.M.reason = "Provider"
          | Ok _ -> false));
   let ev fields = obj fields in
   check "D95 image_edit default png order and usage retained"
     (match
        M.collect_image_events ~route_name:"R"
          [ ev
              [ s "type" "image_edit.completed"; s "b64_json" "QQ==";
                ("usage", obj [ ("total", Json.Number "9") ]) ];
            ev
              [ s "type" "image_generation.completed"; s "b64_json" "Qg==";
                s "output_format" "jpeg" ] ]
      with
      | Ok c ->
          c.M.images = [ ("QQ==", "png"); ("Qg==", "jpeg") ]
          && c.M.usage = Some (obj [ ("total", Json.Number "9") ])
      | Error _ -> false);
   check "D95 image completed without b64 is incomplete"
     (match
        M.collect_image_events ~route_name:"R"
          [ ev [ s "type" "image_generation.completed" ] ]
      with
      | Error e -> e.M.retryable && e.M.reason = "Provider"
      | Ok _ -> false);
   check "D95 image error without message unknown not retryable"
     (match
        M.collect_image_events ~route_name:"R"
          [ ev [ s "type" "image_generation.completed"; s "b64_json" "QQ==" ];
            ev [ s "type" "error" ] ]
      with
      | Error e ->
          e.M.problem = "R stream failed: unknown error"
          && not e.M.retryable
      | Ok _ -> false);
   check "D95 transcription duration fallback and defaults"
     (match
        M.collect_transcription_events ~route_name:"R"
          [ ev
              [ s "type" "transcript.text.done";
                ("duration", Json.Number "2.5") ] ]
      with
      | Ok c ->
          c.M.text = "" && c.M.language = None && c.M.duration = Some 2.5
          && c.M.usage = None
      | Error _ -> false);
   check "D95 transcription last done wins wholesale"
     (match
        M.collect_transcription_events ~route_name:"R"
          [ ev
              [ s "type" "transcript.text.done"; s "text" "first";
                ("durationSeconds", Json.Number "1");
                ("duration", Json.Number "9") ];
            ev
              [ s "type" "transcript.text.done"; s "text" "second";
                s "language" "ZH";
                ("usage", obj [ ("total", Json.Number "3") ]) ] ]
      with
      | Ok c ->
          c.M.text = "second" && c.M.language = Some "zh"
          && c.M.duration = None
          && c.M.usage = Some (obj [ ("total", Json.Number "3") ])
      | Error _ -> false);
   check "D95 transcription error unknown not retryable"
     (match
        M.collect_transcription_events ~route_name:"R"
          [ ev [ s "type" "error"; ("error", obj []) ] ]
      with
      | Error e ->
          e.M.problem = "R stream failed: unknown error"
          && not e.M.retryable && e.M.reason = "Provider"
      | Ok _ -> false));



  (* D96 (muse 91877 self-select, D95 rerun PASS): Mime pure
     remainder -- extension/file media type, essence and
     media_type_extension aliases, is_text UTF-8/control edges,
     detect_media_type RIFF/FORM/ID3/AAC/Ogg/flac branches,
     base64 validation/decode edges, is_textual suffixes.
     Existing pins: ut_core2/core13 (detect containers, pdf-in-text,
     essence happy, base64 happy, is_textual happy). *)
  (let module M = Mime in
   check "D96 extension_media_type case and misses"
     (M.extension_media_type "a.PNG" = Some "image/png"
      && M.extension_media_type ".md" = Some "text/markdown"
      && M.extension_media_type "a.tar.gz" = None
      && M.extension_media_type "noext" = None
      && M.extension_media_type "a." = None
      && M.extension_media_type "dir.x/file" = None);
   check "D96 file_media_type sniff beats extension"
     (M.file_media_type "\x89PNG\r\n\x1a\n" "a.txt" = Some "image/png"
      && M.file_media_type "hello" "a.md" = Some "text/markdown"
      && M.file_media_type "hello" "a.zzz" = None);
   check "D96 media_type_extension aliases and first match"
     (M.media_type_extension "audio/mp3" = Some "mp3"
      && M.media_type_extension "Audio/X-WAV; codecs=1" = Some "wav"
      && M.media_type_extension "image/jpeg" = Some "jpg"
      && M.media_type_extension "image/heif" = Some "heif"
      && M.media_type_extension "application/octet-stream" = None);
   check "D96 essence trim lower and empty"
     (M.essence "\t Text/HTML ; charset=utf-8" = "text/html"
      && M.essence "" = "" && M.essence " ; x" = "");
   check "D96 is_text empty nul truncated utf8"
     (M.is_text "" && not (M.is_text "a\000b")
      && M.is_text "abc\xe4\xb8" && not (M.is_text "abc\xe4x"));
   check "D96 is_text overlong and surrogate rejected"
     (not (M.is_text "\xc0\x80") && not (M.is_text "\xed\xa0\x80")
      && M.is_text "\xe4\xb8\xad");
   check "D96 is_text control ratio boundary"
     (M.is_text "\x01\x01\x01abcdefg"
      && not (M.is_text "\x01\x01\x01\x01abcdef"));
   check "D96 detect_media_type riff form branches"
     (M.detect_media_type "RIFF\x00\x00\x00\x00WAVE" = Some "audio/wav"
      && M.detect_media_type "RIFF\x00\x00\x00\x00AVI "
         = Some "video/x-msvideo"
      && M.detect_media_type "RIFF\x00\x00\x00\x00XXXX" = None
      && M.detect_media_type "FORM\x00\x00\x00\x00AIFC" = Some "audio/aiff");
   check "D96 detect_media_type id3 version gate aac flac"
     (M.detect_media_type "ID3\x03\x00" = Some "audio/mpeg"
      && M.detect_media_type "ID3\x05\x00" = None
      && M.detect_media_type "\xff\xf1\x00" = Some "audio/aac"
      && M.detect_media_type "fLaC\x00" = Some "audio/flac");
   check "D96 ogg theora is video plain ogg is audio"
     (M.detect_media_type
        ("OggS\000" ^ String.make 23 '\000' ^ "\x80theora")
      = Some "video/ogg"
      && M.detect_media_type "OggS\000rest" = Some "audio/ogg");
   check "D96 gif8 short header not media but text"
     (M.detect_media_type "GIF8" = Some "image/gif"
      && M.detect_media "GIF8xx" = None
      && M.detect "GIF8xx" = "text/plain");
   check "D96 base64 validation padding edges"
     (M.is_valid_base64 "QQ" && M.is_valid_base64 "QQQ"
      && M.is_valid_base64 " QU JD "
      && not (M.is_valid_base64 "Q===")
      && not (M.is_valid_base64 "QQ==QQ")
      && not (M.is_valid_base64 "===="));
   check "D96 base64_decode padding and partial"
     (M.base64_decode "QUJD" = "ABC" && M.base64_decode "QQ==" = "A"
      && M.base64_decode "QUI=" = "AB"
      && M.base64_decode "QUJDRA==" = "ABCD"
      && M.base64_decode "QU" = "");
   check "D96 detect_media_from_base64 jpeg whitespace short"
     (M.detect_media_from_base64 "/9j/" = Some "image/jpeg"
      && M.detect_media_from_base64 "iVBO Rw0KGgo=" = Some "image/png"
      && M.detect_media_from_base64 "QQ==" = None);
   check "D96 is_textual suffixes and audio_video roster"
     (M.is_textual "application/javascript"
      && M.is_textual "application/x-javascript"
      && M.is_textual "+json" && not (M.is_textual "text")
      && not (M.is_textual "application/octet-stream")
      && List.length M.audio_video = 15
      && List.mem "video/3gpp" M.audio_video
      && not (List.mem "image/png" M.audio_video)));


  (* D97 (self-select 2026-12-25, relay channel down since 02:02,
     D96 awaiting muse rerun): Project_id pure remainder --
     normalize_remote authority/port/userinfo, scp-like forms,
     slash/.git stripping edges, empty/no-colon/file rejects,
     host lowercased but path case and .GIT preserved,
     sha1_hex padding boundaries (56/64-byte, fox vector).
     Existing pins: audit_headers (sha1 empty/abc, https/scp
     happy, file reject), par86/ut_core24 (resolve). Extracted
     probe verified locally, sha1 vs python hashlib GT. *)
  (let module P = Project_id in
   check "D97 normalize ssh port and host case"
     (P.normalize_remote "ssh://git@GitHub.COM:22/layola13/ococ.git"
      = Some "github.com/layola13/ococ");
   check "D97 normalize https userinfo trailing slash"
     (P.normalize_remote "https://user:tok@github.com/a/b/"
      = Some "github.com/a/b");
   check "D97 normalize scp without user and slash edges"
     (P.normalize_remote "github.com:a/b.git" = Some "github.com/a/b"
      && P.normalize_remote "git@github.com:/a/b.git/"
         = Some "github.com/a/b");
   check "D97 normalize rejects empty host path colon file"
     (P.normalize_remote "https://github.com/.git" = None
      && P.normalize_remote "https://github.com" = None
      && P.normalize_remote "https://github.com/" = None
      && P.normalize_remote "  " = None
      && P.normalize_remote "github.com/a/b" = None
      && P.normalize_remote "file:///tmp/repo" = None
      && P.normalize_remote "git@:a/b" = None
      && P.normalize_remote "git@github.com:" = None);
   check "D97 normalize trim path case dotGIT preserved"
     (P.normalize_remote "  git@github.com:a/b  "
      = Some "github.com/a/b"
      && P.normalize_remote "git@GITHUB.com:Owner/Repo.GIT"
         = Some "github.com/Owner/Repo.GIT"
      && P.normalize_remote "https://github.com/a/b.git/c"
         = Some "github.com/a/b.git/c");
   check "D97 sha1 padding boundaries and fox"
     (P.sha1_hex (String.make 56 'a')
      = "c2db330f6083854c99d4b5bfb6e8f29f201be699"
      && P.sha1_hex (String.make 64 'a')
         = "0098ba824b5c16427bd7a1122a5a442a25ec644d"
      && P.sha1_hex "The quick brown fox jumps over the lazy dog"
         = "2fd4e1c67a2d28fced849ee1bb76e7391b93eb12"));

  (* D98 (self-select 2026-12-25, relay channel down since 02:02,
     D96/D97 awaiting muse rerun): Completions pure remainder --
     normalize identities for all six shells, exact-match rejects
     (empty/blank/padded/case/prefix/path/suffix), script None on
     the same rejects, four canonical scripts pairwise distinct
     with begin/end markers, invalid_message %S escaping.
     Existing pins: test_completions (shells list, script lengths
     and titles, aliases, tcsh/BASH, both messages verbatim).
     Extracted probe verified locally against lib/completions.ml. *)
  (let module C = Completions in
   check "D98 normalize identities and aliases"
     (C.normalize "bash" = Some "bash"
      && C.normalize "zsh" = Some "zsh"
      && C.normalize "fish" = Some "fish"
      && C.normalize "powershell" = Some "powershell"
      && C.normalize "sh" = Some "bash"
      && C.normalize "pwsh" = Some "powershell"
      && List.for_all
           (fun s -> C.normalize s <> None && C.script s <> None)
           C.shells);
   check "D98 normalize and script exact-match rejects"
     (List.for_all
        (fun s -> C.normalize s = None && C.script s = None)
        [ ""; " "; " bash"; "bash "; "Bash"; "ZSH"; "PowerShell";
          "pwsh.exe"; "/bin/bash"; "shx"; "powershell7"; "fish\n" ]);
   check "D98 canonical scripts distinct with markers"
     (let scripts =
        List.map
          (fun s -> Option.get (C.script s))
          [ "bash"; "zsh"; "fish"; "powershell" ]
      in
      List.for_all
        (fun t ->
          contains t "###-begin-opencode-completions-###"
          && contains t "###-end-opencode-completions-###")
        scripts
      && List.length (List.sort_uniq compare scripts) = 4);
   check "D98 invalid message escapes quoted value"
     (contains (C.invalid_message "a\"b") ": \"a\\\"b\"."
      && contains (C.invalid_message "a\\b") ": \"a\\\\b\"."
      && contains (C.invalid_message "a\nb") ": \"a\\nb\"."
      && contains (C.invalid_message "") ": \"\"."
      && C.invalid_message "tcsh" <> C.missing_message));

  (* D99 (self-select 2026-12-25, relay channel down since 02:02,
     D96-D98 awaiting muse rerun): Provider_gateway boundary --
     zero direct test references before this. Non-string Json and
     missing input are None; string input delegates to
     Provider_plugins.gateway_url (http(s) only, trim, query/hash
     and trailing slashes dropped, suffix removed, bare origin
     rejected); fingerprint of missing/empty secret is "", a
     present secret (blank included) is its sha256 hex prefix.
     Extracted probe verified locally against the lib sources. *)
  (let module G = Provider_gateway in
   let gw s suffix = G.gateway_url (Some (Json.String s)) suffix in
   check "D99 gateway_url non-string input is None"
     (G.gateway_url None "" = None
      && G.gateway_url (Some Json.Null) "" = None
      && G.gateway_url (Some (Json.Bool true)) "" = None
      && G.gateway_url (Some (Json.Number "42")) "" = None
      && G.gateway_url (Some (Json.Array [])) "" = None
      && G.gateway_url (Some (Json.Object [])) "" = None);
   check "D99 gateway_url shaping"
     (gw "https://gw.example.com/v1" "" = Some "https://gw.example.com/v1"
      && gw "  https://gw.example.com/v1/  " ""
         = Some "https://gw.example.com/v1"
      && gw "https://gw.example.com/v1?x=1#frag" ""
         = Some "https://gw.example.com/v1"
      && gw "https://gw.example.com/v1#frag?x=1" ""
         = Some "https://gw.example.com/v1"
      && gw "http://localhost:8080" "" = Some "http://localhost:8080");
   check "D99 gateway_url rejects"
     (List.for_all
        (fun s -> gw s "" = None)
        [ "ftp://gw.example.com"; "HTTPS://gw.example.com"; "https://";
          "https:///"; "https://?x=1"; ""; "gw.example.com/v1" ]);
   check "D99 gateway_url suffix removal"
     (gw "https://gw.example.com/v1/chat" "/chat"
      = Some "https://gw.example.com/v1"
      && gw "https://gw.example.com/v1/chat/" "/chat"
         = Some "https://gw.example.com/v1"
      && gw "https://gw.example.com/v1/chat" "/v1/chat"
         = Some "https://gw.example.com"
      && gw "https://gw.example.com/v1" "/nope"
         = Some "https://gw.example.com/v1"
      && gw "https://gw.example.com" "gw.example.com" = Some "https://");
   check "D99 fingerprint boundary"
     (G.fingerprint None = ""
      && G.fingerprint (Some "") = ""
      && G.fingerprint (Some "secret") = "2bb80d537b1da3e3"
      && G.fingerprint (Some " ") = "36a9e7f1c95b82ff"
      && String.length (G.fingerprint (Some "secret")) = 16
      && G.fingerprint (Some "secret") <> G.fingerprint (Some "secret2")));

  (* D100 (self-select 2026-12-25, relay channel down since 02:02,
     D96-D99 awaiting muse rerun): Session_environment boundary --
     zero references in this slice before this. Missing ids are
     None; set replaces the whole snapshot preserving order and
     duplicate keys; empty snapshot is Some []; instances are
     isolated; clear drops only its id and clearing a missing id
     is a no-op; the global instance is separate and clearable.
     Extracted probe verified locally against the lib source. *)
  (let module E = Session_environment in
   let a = E.create () and b = E.create () in
   check "D100 missing id is None"
     (E.get a "s1" = None && E.get a "" = None);
   E.set a "s1" [ ("A", "1"); ("B", "2"); ("A", "3") ];
   check "D100 set preserves order and duplicates"
     (E.get a "s1" = Some [ ("A", "1"); ("B", "2"); ("A", "3") ]
      && E.get b "s1" = None);
   E.set a "s1" [];
   check "D100 empty snapshot replaces, is Some []"
     (E.get a "s1" = Some []);
   E.set a "" [ ("X", "") ];
   check "D100 empty id and empty value round-trip"
     (E.get a "" = Some [ ("X", "") ] && E.get a "s1" = Some []);
   E.clear a "s1";
   E.clear a "s1";
   E.clear a "never-set";
   check "D100 clear drops only its id, missing clear is no-op"
     (E.get a "s1" = None && E.get a "" = Some [ ("X", "") ]);
   E.set E.global "d100-serve-slice-xhj1241" [ ("G", "1") ];
   check "D100 global instance is separate"
     (E.get E.global "d100-serve-slice-xhj1241" = Some [ ("G", "1") ]
      && E.get a "d100-serve-slice-xhj1241" = None);
   E.clear E.global "d100-serve-slice-xhj1241";
   check "D100 global clear"
     (E.get E.global "d100-serve-slice-xhj1241" = None));

  (* D101 (self-select 2026-12-25, relay channel down since 02:02,
     D96-D100 awaiting muse rerun): Location boundary -- zero
     references in this slice before this. bind derives persist/local
     from workspace_id, host availability and is_dir: remote
     workspace persists, is not local; local existing dir persists
     and is local; local non-dir path is local but not persisted;
     host unavailable with no workspace is neither. resolve_remote
     ignores both flags: global project, no vcs. Extracted probe
     verified locally against the lib source. *)
  (let module L = Location in
   let calls = ref [] in
   let resolve directory ~persist ~local =
     calls := (directory, persist, local) :: !calls;
     { L.project = { L.id = "p"; directory; canonical = directory };
       vcs = Some { L.type_ = "git"; store = ".git" } }
   in
   let t =
     L.bind ~host_available:true ~resolve
       { L.directory = "/no/such/dir-xhj1245"; workspace_id = Some "ws1" }
   in
   check "D101 remote workspace persists, not local"
     (!calls = [ ("/no/such/dir-xhj1245", true, false) ]
      && t.directory = "/no/such/dir-xhj1245"
      && t.workspace_id = Some "ws1" && t.project.id = "p"
      && t.vcs = Some { L.type_ = "git"; store = ".git" });
   calls := [];
   ignore
     (L.bind ~host_available:true ~resolve
        { L.directory = "/tmp"; workspace_id = None });
   check "D101 local dir persists and is local"
     (!calls = [ ("/tmp", true, true) ]);
   calls := [];
   ignore
     (L.bind ~host_available:true ~resolve
        { L.directory = "/no/such/dir-xhj1245"; workspace_id = None });
   check "D101 local non-dir is local, not persisted"
     (!calls = [ ("/no/such/dir-xhj1245", false, true) ]);
   calls := [];
   ignore
     (L.bind ~host_available:false ~resolve
        { L.directory = "/tmp"; workspace_id = None });
   check "D101 host down no workspace neither local nor persist"
     (!calls = [ ("/tmp", false, false) ]);
   let r1 = L.resolve_remote "/x" ~persist:true ~local:true in
   let r2 = L.resolve_remote "/x" ~persist:false ~local:false in
   check "D101 resolve_remote ignores flags, global, no vcs"
     (r1 = r2
      && r1.project = { L.id = "global"; directory = "/x"; canonical = "/x" }
      && r1.vcs = None);
   check "D101 is_dir"
     (L.is_dir "/tmp" && not (L.is_dir "/no/such/dir-xhj1245")));

  (* D102 (self-select 2026-12-25, relay channel down since 02:02,
     D96-D101 awaiting muse rerun): Command_service boundary --
     zero references in this slice before this. transform-registered
     definitions append in order, a later same-name definition
     replaces the earlier one in place; get/list project to info;
     execute passes the invocation through, unknown names surface
     Command.NotFoundError, callback errors surface
     Command.ExecutionError with the callback message. Extracted
     probe verified locally against the lib source. *)
  (let module C = Command_service in
   let s = C.create () in
   let inv =
     { C.session_id = "s1"; prompt_text = "hi"; prompt_files = [ "a" ];
       delivery = "queue" }
   in
   check "D102 empty list/get" (C.list s = [] && C.get s "x" = None);
   check "D102 not found tag/message"
     (match C.execute s ~name:"nope" inv with
      | Error e ->
          C.error_tag e = "Command.NotFoundError"
          && C.error_message e = "Command not found: nope"
      | Ok () -> false);
   let seen = ref [] in
   C.transform s (fun ed ->
       ed.add
         { C.name = "a"; description = Some "first";
           execute = (fun i -> seen := i :: !seen; Ok ()) };
       ed.add
         { C.name = "b"; description = None;
           execute = (fun _ -> Error "boom") };
       ed.add
         { C.name = "a"; description = Some "second";
           execute = (fun i -> seen := i :: !seen; Ok ()) });
   check "D102 replace in place keeps order"
     (C.list s
      = [ { C.name = "a"; description = Some "second" };
          { C.name = "b"; description = None } ]);
   check "D102 get"
     (C.get s "a" = Some { C.name = "a"; description = Some "second" }
      && C.get s "zz" = None);
   check "D102 execute ok passes invocation"
     (C.execute s ~name:"a" inv = Ok () && !seen = [ inv ]);
   check "D102 execution error tag/message"
     (match C.execute s ~name:"b" inv with
      | Error e ->
          C.error_tag e = "Command.ExecutionError"
          && C.error_message e = "boom"
      | Ok () -> false));

  (* D103 (self-select 2026-12-25, relay channel down since 02:02,
     D96-D102 awaiting muse rerun): State_group boundary -- zero
     references in this slice before this. Plain transforms apply
     in registration order and notify; dispose rebuilds without
     the transform and does not notify. A grouped transform
     failing on replay detaches the whole group across domains,
     reports the failure once with the failing domain name, and
     the refresh thunk notifies each affected domain once. A
     disabled group ignores later registrations. Notify failure
     after successful replay propagates without disabling.
     reload_grouped disables instead of raising. notify_batched
     defers to the outermost batch exit. Extracted probe verified
     locally against the lib source. *)
  (let module S = State_group in
   let n1 = ref 0 in
   let d1 =
     S.create_domain ~name:"d1" ~initial:(fun () -> ref [])
       ~notify:(fun () -> incr n1)
   in
   let r1 = S.transform_plain d1 (fun v -> v := !v @ [ "a" ]) in
   ignore (S.transform_plain d1 (fun v -> v := !v @ [ "b" ]));
   check "D103 plain order+notify" (!(S.get d1) = [ "a"; "b" ] && !n1 = 2);
   r1.S.dispose ();
   check "D103 dispose rebuild no notify" (!(S.get d1) = [ "b" ] && !n1 = 2);
   let na = ref 0 and nb = ref 0 in
   let da =
     S.create_domain ~name:"da" ~initial:(fun () -> ref 0)
       ~notify:(fun () -> incr na)
   in
   let db =
     S.create_domain ~name:"db" ~initial:(fun () -> ref 0)
       ~notify:(fun () -> incr nb)
   in
   let failures = ref [] in
   let refresh = ref (fun () -> ()) in
   let g = S.group (fun f r -> failures := f :: !failures; refresh := r) in
   ignore (S.transform_grouped g da (fun v -> v := !v + 1));
   ignore (S.transform_grouped g da (fun v -> v := !v + 10));
   check "D103 grouped applies" (!(S.get da) = 11 && !na = 2);
   ignore (S.transform_grouped g db (fun _ -> failwith "boom"));
   check "D103 failure once with domain"
     (match !failures with
      | [ f ] -> f.S.state = "db" && String.length f.S.message > 0
      | _ -> false);
   check "D103 group detached together" (!(S.get da) = 0 && !(S.get db) = 0);
   let na0 = !na and nb0 = !nb in
   !refresh ();
   check "D103 refresh dedup per domain" (!na = na0 + 1 && !nb = nb0 + 1);
   let r = S.transform_grouped g da (fun v -> v := !v + 100) in
   r.S.dispose ();
   check "D103 disabled ignores" (!(S.get da) = 0);
   let fail_notify = ref true in
   let dc =
     S.create_domain ~name:"dc" ~initial:(fun () -> ref 0)
       ~notify:(fun () -> if !fail_notify then failwith "notify")
   in
   let failures2 = ref [] in
   let g2 = S.group (fun f _ -> failures2 := f :: !failures2) in
   let raised =
     try
       ignore (S.transform_grouped g2 dc (fun v -> v := !v + 5));
       false
     with Failure _ -> true
   in
   fail_notify := false;
   ignore (S.transform_grouped g2 dc (fun v -> v := !v + 1));
   check "D103 notify failure propagates, group alive"
     (raised && !(S.get dc) = 6 && !failures2 = []);
   let armed = ref false in
   let dd =
     S.create_domain ~name:"dd" ~initial:(fun () -> ref 0)
       ~notify:(fun () -> ())
   in
   let failures3 = ref [] in
   let g3 = S.group (fun f _ -> failures3 := f :: !failures3) in
   ignore
     (S.transform_grouped g3 dd (fun v ->
          if !armed then failwith "late" else v := !v + 7));
   armed := true;
   S.reload_grouped g3 dd;
   check "D103 reload_grouped disables, no raise"
     (!(S.get dd) = 0
      && match !failures3 with [ f ] -> f.S.state = "dd" | _ -> false);
   let ne = ref 0 in
   let de =
     S.create_domain ~name:"de" ~initial:(fun () -> ref 0)
       ~notify:(fun () -> incr ne)
   in
   S.notify_batched de;
   check "D103 unbatched notify immediate" (!ne = 1);
   let inside = ref (-1) in
   S.batch (fun () ->
       S.notify_batched de;
       S.batch (fun () -> S.notify_batched de);
       inside := !ne);
   check "D103 batch defers to outermost" (!inside = 1 && !ne = 3));

  (* D104 (self-select 2026-12-25, relay channel down since 02:02,
     D96-D103 awaiting muse rerun): Bus boundary -- zero references
     in this slice before this. Durable publish assigns per-
     aggregate seq from 0 with version; ephemeral carries no
     envelope; missing/non-string aggregate raises; persist
     stores durable only with encode once; unlisten stops
     delivery. Routing: created claims owner, moved delivers
     both then transfers, forked routes via parent, deleted
     releases to broadcast, unknown owner and non-session
     broadcast, type filter holds, silent replay seeds ownership
     without delivery. Extracted probe verified locally against
     lib/json.ml + lib/bus.ml (15 checks). *)
  (let obj fields = Json.Object fields in
   let str s = Json.String s in
    let module B = Bus in
    let counted =
      B.durable ~type_:"test.counted" ~version:2 ~aggregate:"id" ()
    in
    let ping = B.ephemeral ~type_:"test.ping" () in
    let bus = B.create () in
    let seen = ref [] in
    let unlisten = B.listen bus (fun p -> seen := p.B.type_ :: !seen) in
    let p1 = B.publish bus counted (obj [ ("id", str "one") ]) in
    let p2 = B.publish bus counted (obj [ ("id", str "one") ]) in
    let p3 = B.publish bus counted (obj [ ("id", str "two") ]) in
    check "D104 seq per aggregate from 0"
      (match (p1.B.durable, p2.B.durable, p3.B.durable) with
       | Some a, Some b, Some c ->
           a.B.seq = 0 && b.B.seq = 1 && c.B.seq = 0 && a.B.version = 2
           && a.B.aggregate_id = "one" && c.B.aggregate_id = "two"
       | _ -> false);
    let pe = B.publish bus ping (obj []) in
    check "D104 ephemeral no envelope, listeners see all"
      (pe.B.durable = None
      && List.rev !seen
         = [ "test.counted"; "test.counted"; "test.counted"; "test.ping" ]);
    check "D104 no persist stored empty" (B.stored bus = []);
    let raised =
      try
        ignore (B.publish bus counted (obj [ ("id", Json.Number "3") ]));
        false
      with Failure msg -> msg = "Missing aggregate id for test.counted"
    in
    check "D104 missing/nonstring aggregate raises" raised;
    unlisten ();
    ignore (B.publish bus ping (obj []));
    check "D104 unlisten stops delivery" (List.length !seen = 4);
    let enc_calls = ref 0 in
    let enc_def =
      B.durable ~type_:"test.enc" ~version:1 ~aggregate:"id"
        ~encode:(fun d -> incr enc_calls; d)
        ()
    in
    let bus2 = B.create ~persist:true () in
    ignore
      (B.publish_all bus2
         [ (enc_def, obj [ ("id", str "a") ]); (ping, obj []) ]);
    check "D104 persist stores durable only, encode once"
      (!enc_calls = 1
      && match B.stored bus2 with [ ("test.enc", _) ] -> true | _ -> false);
    (* Routing *)
    let module R = B.Routing in
    let loc_a : R.location = { directory = "/a"; workspace_id = None } in
    let loc_b : R.location = { directory = "/b"; workspace_id = Some "w1" } in
    let rt = R.create () in
    let sub_a = R.subscribe ~scope:loc_a rt in
    let sub_b = R.subscribe ~scope:loc_b rt in
    let sub_all = R.subscribe rt in
    let sub_typed = R.subscribe ~types:[ "session.created" ] rt in
    let loc_json d = obj [ ("directory", str d) ] in
    ignore
      (R.publish rt ~type_:"session.created"
         (obj [ ("sessionID", str "s1"); ("location", loc_json "/a") ]));
    check "D104 created routes to owner only + global"
      (List.length (R.received sub_a) = 1
      && R.received sub_b = []
      && List.length (R.received sub_all) = 1
      && List.length (R.received sub_typed) = 1);
    ignore
      (R.publish rt ~type_:"session.updated"
         (obj [ ("sessionID", str "s1") ]));
    check "D104 owned update follows owner, type filter holds"
      (List.length (R.received sub_a) = 2
      && List.length (R.received sub_typed) = 1);
    ignore
      (R.publish rt ~type_:"session.moved"
         (obj
            [
              ("sessionID", str "s1");
              ( "location",
                obj [ ("directory", str "/b"); ("workspaceID", str "w1") ] );
            ]));
    check "D104 moved delivers both owners"
      (List.length (R.received sub_a) = 3
      && List.length (R.received sub_b) = 1);
    ignore
      (R.publish rt ~type_:"session.updated"
         (obj [ ("sessionID", str "s1") ]));
    check "D104 after move only new owner"
      (List.length (R.received sub_a) = 3
      && List.length (R.received sub_b) = 2);
    ignore
      (R.publish rt ~type_:"session.forked"
         (obj [ ("sessionID", str "s2"); ("parentID", str "s1") ]));
    check "D104 forked routes via parent owner"
      (List.length (R.received sub_b) = 3
      && List.length (R.received sub_a) = 3);
    ignore (R.publish rt ~type_:"app.heartbeat" (obj []));
    check "D104 non-session broadcast to scoped"
      (List.length (R.received sub_a) = 4
      && List.length (R.received sub_b) = 4);
    let ev =
      R.publish rt ~type_:"session.updated"
        (obj [ ("sessionID", str "ghost") ])
    in
    check "D104 unknown owner broadcast, auto id"
      (List.length (R.received sub_a) = 5 && String.length ev.R.id > 4
      && ev.R.location = None);
    ignore
      (R.publish rt ~type_:"session.deleted"
         (obj [ ("sessionID", str "s1") ]));
    let a_before = List.length (R.received sub_a) in
    let b_before = List.length (R.received sub_b) in
    ignore
      (R.publish rt ~type_:"session.updated"
         (obj [ ("sessionID", str "s1") ]));
    check "D104 deleted releases ownership to broadcast"
      (List.length (R.received sub_a) = a_before + 1
      && List.length (R.received sub_b) = b_before + 1);
    (* silent replay updates ownership, delivers nothing *)
    let all_before = List.length (R.received sub_all) in
    let rep =
      R.replay rt ~id:"evt_replay" ~type_:"session.created"
        (obj [ ("sessionID", str "s9"); ("location", loc_json "/a") ])
    in
    ignore
      (R.publish rt ~type_:"session.updated"
         (obj [ ("sessionID", str "s9") ]));
    check "D104 silent replay seeds owner, no delivery"
      (rep.R.id = "evt_replay"
      && List.length (R.received sub_all) = all_before + 1
      && List.length (R.received sub_b) = b_before + 1); );


  (* D105 (self-select 2026-12-25, relay channel down since 02:02,
     D96-D104 awaiting muse rerun): Model_preference boundary --
     zero references in this slice before this. Decode filters
     empty/missing ids and non-string variants, non-object is
     empty; encode round-trips; stored "default" resolves to
     None overriding agent variant; recent dedups head-first
     capped at 10; favorite enable prepends deduped, disable
     removes; save/load and save_variant/toggle/add_recent file
     round-trips, missing file is empty. Extracted probe verified
     locally against lib/json.ml + lib/global_paths.ml +
     lib/model_preference.ml (18 checks). *)
  (let module M = Model_preference in
   let m p i : M.model = { provider_id = p; model_id = i } in
   check "D105 key" (M.key (m "anthropic" "opus") = "anthropic/opus");
   check "D105 normalize default"
     (M.normalize_variant (Some "default") = None
      && M.normalize_variant (Some "high") = Some "high"
      && M.normalize_variant None = None);
   let json =
     Json.Object
       [ ("recent",
          Json.Array
            [ Json.Object
                [ ("providerID", Json.String "a");
                  ("modelID", Json.String "1") ];
              Json.Object
                [ ("providerID", Json.String ""); ("modelID", Json.String "x") ];
              Json.Object [ ("providerID", Json.String "b") ];
              Json.String "junk" ]);
         ("favorite", Json.String "notarray");
         ("variant",
          Json.Object
            [ ("a/1", Json.String "high"); ("", Json.String "x");
              ("b/2", Json.String ""); ("c/3", Json.Number "4") ]) ]
   in
   let pref = M.decode json in
   check "D105 decode filters invalid"
     (pref.M.recent = [ m "a" "1" ] && pref.M.favorite = []
      && pref.M.variant = [ ("a/1", "high") ]);
   check "D105 decode non-object empty"
     (M.decode (Json.Array []) = M.empty && M.decode Json.Null = M.empty);
   let pref2 =
     { M.recent = [ m "a" "1" ]; favorite = [ m "b" "2" ];
       variant = [ ("a/1", "default") ] }
   in
   check "D105 encode roundtrip" (M.decode (M.encode pref2) = pref2);
   check "D105 resolve stored default to None"
     (M.resolve_variant pref2 (m "a" "1") = None
      && M.resolve_variant pref2 (m "z" "9") = None
      && M.resolve_variant pref (m "a" "1") = Some "high");
   let many = List.init 12 (fun i -> m "p" (string_of_int i)) in
   let recents = M.recent_models (m "p" "5") many in
   check "D105 recent dedup cap10"
     (List.length recents = 10 && List.hd recents = m "p" "5"
      && List.length (List.filter (fun x -> x = m "p" "5") recents) = 1);
   check "D105 favorite enable/disable"
     (M.favorite_models (m "a" "1") [ m "b" "2"; m "a" "1" ] true
      = [ m "a" "1"; m "b" "2" ]
      && M.favorite_models (m "a" "1") [ m "b" "2"; m "a" "1" ] false
         = [ m "b" "2" ]);
   let path = Filename.temp_file "d105-model" ".json" in
   M.save ~path pref2;
   check "D105 save/load roundtrip" (M.load ~path () = pref2);
   M.save_variant ~path (m "a" "1") None;
   check "D105 save_variant None stores default"
     ((M.load ~path ()).M.variant = [ ("a/1", "default") ]);
   M.save_variant ~path (m "a" "1") (Some "low");
   check "D105 save_variant replaces"
     (M.resolve_variant (M.load ~path ()) (m "a" "1") = Some "low"
      && List.length (M.load ~path ()).M.variant = 1);
   check "D105 toggle favorite on then off"
     (M.toggle_favorite ~path (m "new" "m") = true
      && M.toggle_favorite ~path (m "new" "m") = false);
   M.add_recent ~path (m "r" "1");
   check "D105 add_recent head"
     (List.hd (M.load ~path ()).M.recent = m "r" "1");
   check "D105 load missing empty"
     (M.load ~path:(path ^ ".missing") () = M.empty);
   (try Sys.remove path with _ -> ()));


  (* D106 (self-select 2026-12-25, relay channel down since 02:02,
     D96-D105 awaiting muse rerun): File_mutation boundary --
     zero references in this slice before this. key_of normalizes
     dot/dotdot/slashes lexically and absolutizes relative paths;
     with_path returns the value, re-enters on spelling variants
     of the same file, propagates exceptions and releases;
     with_lock dedups spelling variants and accepts empty;
     another thread blocks on the same normalized path but
     enters a different path, then enters after release;
     reversed multi-path order does not deadlock (sorted
     locking). Extracted probe verified locally against
     lib/file_mutation.ml (15 checks). *)
  (let module F = File_mutation in
   check "D106 key dotdot" (F.key_of "/a/b/../c/./d" = "/a/c/d");
   check "D106 key root dotdot" (F.key_of "/../x" = "/x");
   check "D106 key slashes" (F.key_of "//a///b/" = "/a/b");
   check "D106 key root" (F.key_of "/" = "/");
   check "D106 key relative"
     (F.key_of "x/./y" = Sys.getcwd () ^ "/x/y");
   check "D106 with_path value"
     (F.with_path "/tmp/d106-a" (fun () -> 42) = 42);
   check "D106 reentry spelling variant"
     (F.with_path "/tmp/d106-b" (fun () ->
          F.with_path "/tmp/./d106-b" (fun () -> true)));
   let raised =
     try
       F.with_path "/tmp/d106-c" (fun () -> failwith "boom") |> ignore;
       false
     with Failure _ -> true
   in
   check "D106 exception propagates" raised;
   check "D106 exception releases"
     (F.with_path "/tmp/d106-c" (fun () -> true));
   check "D106 with_lock dup spellings"
     (F.with_lock [ "/tmp/d106-d"; "/tmp/./d106-d"; "/tmp/x/../d106-d" ]
        (fun () -> true));
   check "D106 with_lock empty" (F.with_lock [] (fun () -> true));
   let entered_same = ref false in
   let entered_diff = ref false in
   F.with_path "/tmp/d106-e" (fun () ->
       let _t1 =
         Thread.create
           (fun () ->
             F.with_path "/tmp/./d106-e" (fun () -> entered_same := true))
           ()
       in
       let t2 =
         Thread.create
           (fun () ->
             F.with_path "/tmp/d106-f" (fun () -> entered_diff := true))
           ()
       in
       Thread.delay 0.3;
       check "D106 same path blocks other thread" (not !entered_same);
       check "D106 diff path enters while held" !entered_diff;
       Thread.join t2);
   let rec wait n =
     if !entered_same then true
     else if n = 0 then false
     else (
       Thread.delay 0.05;
       wait (n - 1))
   in
   check "D106 blocked thread enters after release" (wait 40);
   let done1 = ref false in
   let done2 = ref false in
   let t1 =
     Thread.create
       (fun () ->
         F.with_lock [ "/tmp/d106-g"; "/tmp/d106-h" ] (fun () ->
             Thread.delay 0.05);
         done1 := true)
       ()
   in
   let t2 =
     Thread.create
       (fun () ->
         F.with_lock [ "/tmp/d106-h"; "/tmp/d106-g" ] (fun () ->
             Thread.delay 0.05);
         done2 := true)
       ()
   in
   Thread.join t1;
   Thread.join t2;
   check "D106 reversed multi-path no deadlock" (!done1 && !done2));


  (* D107 (self-select 2026-12-25, relay channel down since 02:02,
     D96-D106 awaiting muse rerun): Drive_manifest boundary --
     zero references in this slice before this. defaults are the
     loopback 40900/40950 endpoints with no viewport/timeline;
     valid_name is 1-64 chars, alnum first, then alnum/dot/underscore/
     dash; valid_endpoint requires ws://127.0.0.1: with an explicit
     canonical port (path suffix allowed, leading zero/plus/wss/
     hostname/non-loopback rejected); decode requires both endpoints,
     positive-integer viewport and absolute timeline when present;
     resolve with injected getenv: unset/bad name is a config error,
     "1" yields defaults, a missing registry file is not-found with
     its path. Extracted probe verified locally against
     lib/drive_manifest.ml + lib/json.ml (33 checks). *)
  (let module D = Drive_manifest in
   check "D107 defaults ui" (D.defaults.D.ui = "ws://127.0.0.1:40900");
   check "D107 defaults backend"
     (D.defaults.D.backend = "ws://127.0.0.1:40950");
   check "D107 defaults viewport" (D.defaults.D.viewport = None);
   check "D107 defaults timeline" (D.defaults.D.timeline = None);
   check "D107 name ok" (D.valid_name "inst-1_a.b");
   check "D107 name empty" (not (D.valid_name ""));
   check "D107 name leading dot" (not (D.valid_name ".hidden"));
   check "D107 name leading dash" (not (D.valid_name "-x"));
   check "D107 name slash" (not (D.valid_name "a/b"));
   check "D107 name space" (not (D.valid_name "a b"));
   check "D107 name 64" (D.valid_name (String.make 64 'a'));
   check "D107 name 65" (not (D.valid_name (String.make 65 'a')));
   check "D107 endpoint ok" (D.valid_endpoint "ws://127.0.0.1:40900");
   check "D107 endpoint path" (D.valid_endpoint "ws://127.0.0.1:40900/ui");
   check "D107 endpoint zero port" (D.valid_endpoint "ws://127.0.0.1:0");
   check "D107 endpoint no port" (not (D.valid_endpoint "ws://127.0.0.1:"));
   check "D107 endpoint leading zero"
     (not (D.valid_endpoint "ws://127.0.0.1:040900"));
   check "D107 endpoint plus" (not (D.valid_endpoint "ws://127.0.0.1:+40900"));
   check "D107 endpoint nonloopback"
     (not (D.valid_endpoint "ws://127.0.0.2:40900"));
   check "D107 endpoint wss" (not (D.valid_endpoint "wss://127.0.0.1:40900"));
   check "D107 endpoint hostname"
     (not (D.valid_endpoint "ws://localhost:40900"));
   check "D107 decode good"
     (match
        D.decode
          "{\"endpoints\":{\"ui\":\"ws://127.0.0.1:1\",\"backend\":\"ws://127.0.0.1:2/x\"},\"viewport\":{\"cols\":80,\"rows\":24},\"recording\":{\"timeline\":\"/tmp/t.json\"}}"
      with
      | Ok m ->
          m.D.ui = "ws://127.0.0.1:1" && m.D.backend = "ws://127.0.0.1:2/x"
          && m.D.viewport = Some (80, 24) && m.D.timeline = Some "/tmp/t.json"
      | Error _ -> false);
   check "D107 decode minimal"
     (match
        D.decode
          "{\"endpoints\":{\"ui\":\"ws://127.0.0.1:1\",\"backend\":\"ws://127.0.0.1:2\"}}"
      with
      | Ok m -> m.D.viewport = None && m.D.timeline = None
      | Error _ -> false);
   check "D107 decode bad endpoint"
     (match
        D.decode
          "{\"endpoints\":{\"ui\":\"ws://example.com:1\",\"backend\":\"ws://127.0.0.1:2\"}}"
      with
      | Error _ -> true
      | Ok _ -> false);
   check "D107 decode missing backend"
     (match D.decode "{\"endpoints\":{\"ui\":\"ws://127.0.0.1:1\"}}" with
      | Error _ -> true
      | Ok _ -> false);
   check "D107 decode viewport zero"
     (match
        D.decode
          "{\"endpoints\":{\"ui\":\"ws://127.0.0.1:1\",\"backend\":\"ws://127.0.0.1:2\"},\"viewport\":{\"cols\":0,\"rows\":24}}"
      with
      | Error msg -> msg = "viewport cols/rows must be positive integers"
      | Ok _ -> false);
   check "D107 decode viewport float"
     (match
        D.decode
          "{\"endpoints\":{\"ui\":\"ws://127.0.0.1:1\",\"backend\":\"ws://127.0.0.1:2\"},\"viewport\":{\"cols\":80.5,\"rows\":24}}"
      with
      | Error _ -> true
      | Ok _ -> false);
   check "D107 decode timeline relative"
     (match
        D.decode
          "{\"endpoints\":{\"ui\":\"ws://127.0.0.1:1\",\"backend\":\"ws://127.0.0.1:2\"},\"recording\":{\"timeline\":\"rel/t.json\"}}"
      with
      | Error msg -> msg = "recording.timeline must be an absolute path"
      | Ok _ -> false);
   check "D107 decode garbage"
     (match D.decode "not json" with Error _ -> true | Ok _ -> false);
   let env pairs name = List.assoc_opt name pairs in
   check "D107 resolve unset"
     (match D.resolve ~getenv:(env []) () with
      | Error e -> e.D.reason = "config" && e.D.path = None
      | Ok _ -> false);
   check "D107 resolve bad name"
     (match D.resolve ~getenv:(env [ ("OPENCODE_DRIVE", "../x") ]) () with
      | Error e -> e.D.reason = "config"
      | Ok _ -> false);
   check "D107 resolve default"
     (match D.resolve ~getenv:(env [ ("OPENCODE_DRIVE", "1") ]) () with
      | Ok m -> m = D.defaults
      | Error _ -> false);
   check "D107 resolve not found"
     (match
        D.resolve
          ~getenv:
            (env
               [
                 ("OPENCODE_DRIVE", "nope107");
                 ("DRIVE_REGISTRY_DIR", "/tmp/d107-xhj1259/reg");
               ])
          ()
      with
      | Error e ->
          e.D.reason = "not-found"
          && e.D.path = Some "/tmp/d107-xhj1259/reg/nope107.json"
      | Ok _ -> false));



  (* D108 (self-select 2026-12-25, relay channel down since 02:02,
     D96-D107 awaiting muse rerun): Session_view boundary -- zero
     references in this slice before this. view copies the observed
     idle watermark into viewed without touching updated/outcome, a
     stale watermark never regresses viewed, a watermark newer than
     idle is ignored; unread is idle>viewed (unviewed idle counts);
     succeeded/failed/interrupted(non-shutdown) set idle+outcome,
     interrupted(shutdown) leaves both; apply_execution advances
     time_idle past the previous terminal even within one
     millisecond. Extracted probe verified locally against
     lib/session_view.ml verbatim + a Session stub (32 checks). *)
  (let module S = Session_view in
   let e = S.empty ~updated:50L in
   check "D108 empty idle" (e.S.idle = None);
   check "D108 empty viewed" (e.S.viewed = None);
   check "D108 empty outcome" (e.S.outcome = None);
   check "D108 empty updated" (e.S.updated = 50L);
   check "D108 empty unread" (not (S.unread e));
   check "D108 view no idle" (S.view e ~idle:100L = e);
   let a =
     {
       S.idle = Some 100L;
       viewed = None;
       outcome = Some "succeeded";
       updated = 50L;
     }
   in
   check "D108 unread unviewed" (S.unread a);
   let v = S.view a ~idle:100L in
   check "D108 view copies" (v.S.viewed = Some 100L);
   check "D108 view keeps updated" (v.S.updated = 50L);
   check "D108 view keeps outcome" (v.S.outcome = Some "succeeded");
   check "D108 view keeps idle" (v.S.idle = Some 100L);
   check "D108 viewed not unread" (not (S.unread v));
   let stale = S.view { a with S.viewed = Some 90L } ~idle:80L in
   check "D108 stale no regress" (stale.S.viewed = Some 90L);
   check "D108 stale still unread" (S.unread stale);
   check "D108 newer ignored" (S.view a ~idle:101L = a);
   let partial = S.view a ~idle:90L in
   check "D108 partial view" (partial.S.viewed = Some 90L && S.unread partial);
   check "D108 unread equal" (not (S.unread { a with S.viewed = Some 100L }));
   check "D108 unread viewed ahead"
     (not (S.unread { a with S.viewed = Some 101L }));
   let ok =
     S.execution_succeeded { a with S.idle = None; outcome = None } ~now:200L
   in
   check "D108 succeeded"
     (ok.S.idle = Some 200L && ok.S.outcome = Some "succeeded");
   let bad = S.execution_failed a ~now:200L in
   check "D108 failed" (bad.S.idle = Some 200L && bad.S.outcome = Some "failed");
   check "D108 failed keeps viewed"
     (bad.S.viewed = a.S.viewed && bad.S.updated = 50L);
   let user = S.execution_interrupted a ~now:200L ~reason:"user" in
   check "D108 interrupted user"
     (user.S.idle = Some 200L && user.S.outcome = Some "interrupted");
   check "D108 interrupted shutdown unchanged"
     (S.execution_interrupted a ~now:200L ~reason:"shutdown" = a);
   check "D108 interrupted empty reason"
     ((S.execution_interrupted a ~now:200L ~reason:"").S.outcome
     = Some "interrupted");
   let sess =
     Session.create ~time_idle:100L ~time_updated:50L "ses_d108"
   in
   S.apply_view sess ~idle:90L;
   check "D108 apply_view sets" (sess.Session.time_viewed = Some 90L);
   check "D108 apply_view updated" (sess.Session.time_updated = 50L);
   S.apply_view sess ~idle:200L;
   check "D108 apply_view newer ignored" (sess.Session.time_viewed = Some 90L);
   S.apply_execution sess ~now:100L ~outcome:"succeeded" ~reason:"";
   check "D108 apply same-ms advance" (sess.Session.time_idle = Some 101L);
   check "D108 apply outcome" (sess.Session.outcome = Some "succeeded");
   let sess2 =
     Session.create ~time_idle:100L ~outcome:"succeeded" "ses_d108b"
   in
   S.apply_execution sess2 ~now:300L ~outcome:"interrupted" ~reason:"shutdown";
   check "D108 apply shutdown unchanged"
     (sess2.Session.time_idle = Some 100L
     && sess2.Session.outcome = Some "succeeded");
   let sess3 = Session.create "ses_d108c" in
   S.apply_execution sess3 ~now:100L ~outcome:"failed" ~reason:"";
   check "D108 apply fresh failed"
     (sess3.Session.time_idle = Some 100L
     && sess3.Session.outcome = Some "failed");
   let sess4 = Session.create ~time_idle:100L "ses_d108d" in
   S.apply_execution sess4 ~now:90L ~outcome:"interrupted" ~reason:"user";
   check "D108 apply earlier now advances" (sess4.Session.time_idle = Some 101L));


  (* D109 (self-select 2026-12-25, relay channel down since 02:02,
     D96-D108 awaiting muse rerun): Tool_wire boundary -- zero
     references in this slice before this. overrides is exactly the
     11 direct tools in order edit/glob/grep/question/read/shell/
     skill/webfetch/websearch/write/execute, names unique,
     descriptions nonempty; every schema is type object with
     additionalProperties false, nonempty properties and required,
     required a subset of property keys; per-tool required/property
     sets and numeric bounds (glob limit exclusiveMinimum 0, grep
     pattern minLength 1, read limit minimum 0, webfetch timeout
     maximum 120, question minItems 1) pinned; execute code carries
     no description; websearch description embeds the current year.
     Extracted probe verified locally against lib/tool_wire.ml
     verbatim + a Message stub (98 checks). *)
  (let ov = Tool_wire.overrides in
   let names = List.map (fun (name, _, _) -> name) ov in
   check "D109 count" (List.length ov = 11);
   check "D109 order"
     (names
     = [ "edit"; "glob"; "grep"; "question"; "read"; "shell"; "skill";
         "webfetch"; "websearch"; "write"; "execute" ]);
   check "D109 unique"
     (List.length (List.sort_uniq String.compare names) = 11);
   check "D109 desc nonempty"
     (List.for_all (fun (_, d, _) -> String.length d > 20) ov);
   let field k = function
     | Message.Object fields -> List.assoc_opt k fields
     | _ -> None
   in
   let strings = function
     | Some (Message.Array xs) ->
         List.map (function Message.String s -> s | _ -> "?") xs
     | _ -> []
   in
   let props schema =
     match field "properties" schema with
     | Some (Message.Object fields) -> fields
     | _ -> []
   in
   List.iter
     (fun (name, _, schema) ->
       check ("D109 " ^ name ^ " type object")
         (field "type" schema = Some (Message.String "object"));
       check ("D109 " ^ name ^ " additionalProperties false")
         (field "additionalProperties" schema = Some (Message.Bool false));
       let ps = props schema in
       check ("D109 " ^ name ^ " props nonempty") (ps <> []);
       let req = strings (field "required" schema) in
       check ("D109 " ^ name ^ " required nonempty") (req <> []);
       check ("D109 " ^ name ^ " required subset props")
         (List.for_all (fun r -> List.mem_assoc r ps) req);
       check ("D109 " ^ name ^ " prop types string")
         (List.for_all
            (fun (_, p) ->
              match field "type" p with
              | Some (Message.String _) -> true
              | _ -> false)
            ps))
     ov;
   let schema_of name =
     match List.find_opt (fun (n, _, _) -> n = name) ov with
     | Some (_, _, s) -> s
     | None -> Message.Null
   in
   let required_of name = strings (field "required" (schema_of name)) in
   let prop_keys name = List.map fst (props (schema_of name)) in
   check "D109 edit required"
     (required_of "edit" = [ "path"; "oldString"; "newString" ]);
   check "D109 edit props"
     (prop_keys "edit" = [ "path"; "oldString"; "newString"; "replaceAll" ]);
   check "D109 glob required" (required_of "glob" = [ "pattern" ]);
   check "D109 glob props"
     (prop_keys "glob" = [ "pattern"; "path"; "hidden"; "limit" ]);
   check "D109 grep required" (required_of "grep" = [ "pattern" ]);
   check "D109 grep props"
     (prop_keys "grep"
     = [ "pattern"; "path"; "include"; "literal"; "caseSensitive"; "limit" ]);
   check "D109 question required" (required_of "question" = [ "questions" ]);
   check "D109 read required" (required_of "read" = [ "path" ]);
   check "D109 read props" (prop_keys "read" = [ "path"; "offset"; "limit" ]);
   check "D109 shell required" (required_of "shell" = [ "command" ]);
   check "D109 shell props"
     (prop_keys "shell" = [ "command"; "workdir"; "timeout"; "background" ]);
   check "D109 skill required" (required_of "skill" = [ "id" ]);
   check "D109 webfetch required" (required_of "webfetch" = [ "url" ]);
   check "D109 webfetch props"
     (prop_keys "webfetch" = [ "url"; "format"; "timeout" ]);
   check "D109 websearch required" (required_of "websearch" = [ "query" ]);
   check "D109 write required" (required_of "write" = [ "path"; "content" ]);
   check "D109 execute required" (required_of "execute" = [ "code" ]);
   check "D109 execute props" (prop_keys "execute" = [ "code" ]);
   let prop name k = List.assoc_opt k (props (schema_of name)) in
   let pfield name k f =
     match prop name k with Some p -> field f p | None -> None
   in
   check "D109 glob limit exclusiveMinimum"
     (pfield "glob" "limit" "exclusiveMinimum" = Some (Message.Int 0));
   check "D109 grep pattern minLength"
     (pfield "grep" "pattern" "minLength" = Some (Message.Int 1));
   check "D109 read limit minimum"
     (pfield "read" "limit" "minimum" = Some (Message.Int 0));
   check "D109 webfetch timeout maximum"
     (pfield "webfetch" "timeout" "maximum" = Some (Message.Int 120));
   check "D109 webfetch format enum"
     (strings (pfield "webfetch" "format" "enum")
     = [ "text"; "markdown"; "html" ]);
   check "D109 execute code no description"
     (pfield "execute" "code" "description" = None);
   check "D109 edit replaceAll boolean"
     (pfield "edit" "replaceAll" "type" = Some (Message.String "boolean"));
   check "D109 question minItems"
     (pfield "question" "questions" "minItems" = Some (Message.Int 1));
   check "D109 question items required"
     (match
        (match prop "question" "questions" with
         | Some p -> field "items" p
         | None -> None)
      with
      | Some items ->
          strings (field "required" items)
          = [ "question"; "header"; "options" ]
      | None -> false);
   let desc_of name =
     match List.find_opt (fun (n, _, _) -> n = name) ov with
     | Some (_, d, _) -> d
     | None -> ""
   in
   let year =
     string_of_int ((Unix.localtime (Unix.time ())).Unix.tm_year + 1900)
   in
   check "D109 websearch desc year"
     (contains (desc_of "websearch") ("current year is " ^ year)));

  (* D110 (self-select 2026-12-25, relay channel down since 02:02,
     D96-D109 awaiting muse rerun): Server_auth boundary -- zero
     references in this slice before this. Constants pinned (400d
     cookie, 1h file ticket, key labels); empty password counts as
     no password everywhere (required/issue/authorized all false);
     base64url unpadded with -_ alphabet; ct_equal/equal_secret;
     session token is stamp.mac with 43-char MAC, verify rejects
     garbage/alpha/negative stamp/extra dot/empty MAC/wrong
     password, and (characterization) does not check expiry;
     file ticket is path-bound, expires exactly at boundary
     (expires_ms not > now_ms), labels separate session vs ticket
     MACs; authorized accepts password or session token only with
     the configured username. Extracted probe verified locally
     against lib/server_auth.ml verbatim + verbatim sha256/hmac
     segment of lib/provider_bedrock.ml (55 checks). *)
  (let module A = Server_auth in
   let cfg pw = { A.password = pw; username = "opencode" } in
   check "D110 cookie secs" (A.session_cookie_seconds = 34_560_000);
   check "D110 ticket ttl" (A.file_ticket_ttl_seconds = 3600);
   check "D110 session label"
     (A.session_key_label = "opencode-session-v1");
   check "D110 ticket label"
     (A.file_ticket_key_label = "opencode-machine-file-v1");
   check "D110 pw none" (A.password_of (cfg None) = None);
   check "D110 pw empty" (A.password_of (cfg (Some "")) = None);
   check "D110 pw some" (A.password_of (cfg (Some "x")) = Some "x");
   check "D110 required none" (not (A.required (cfg None)));
   check "D110 required empty" (not (A.required (cfg (Some ""))));
   check "D110 required some" (A.required (cfg (Some "x")));
   check "D110 b64 empty" (A.base64url_encode "" = "");
   check "D110 b64 f" (A.base64url_encode "f" = "Zg");
   check "D110 b64 fo" (A.base64url_encode "fo" = "Zm8");
   check "D110 b64 foo" (A.base64url_encode "foo" = "Zm9v");
   check "D110 b64 urlchars" (A.base64url_encode "\251\255" = "-_8");
   check "D110 ct eq" (A.ct_equal "abc" "abc");
   check "D110 ct neq" (not (A.ct_equal "abc" "abd"));
   check "D110 ct len" (not (A.ct_equal "abc" "abcd"));
   check "D110 ct empty" (A.ct_equal "" "");
   check "D110 ct empty vs a" (not (A.ct_equal "" "a"));
   check "D110 secret eq" (A.equal_secret "pw" "pw");
   check "D110 secret neq" (not (A.equal_secret "pw" "px"));
   let c = cfg (Some "secret") in
   check "D110 issue none" (A.issue_session (cfg None) ~now_ms:0 = None);
   check "D110 issue empty"
     (A.issue_session (cfg (Some "")) ~now_ms:0 = None);
   let tok =
     match A.issue_session c ~now_ms:1_000_000 with
     | Some t -> t
     | None -> ""
   in
   let stamp = string_of_int (1000 + A.session_cookie_seconds) in
   check "D110 issue stamp"
     (String.length tok > String.length stamp
     && String.sub tok 0 (String.length stamp + 1) = stamp ^ ".");
   check "D110 issue mac len"
     (String.length tok = String.length stamp + 1 + 43);
   check "D110 verify ok" (A.verify_session tok c);
   check "D110 verify wrong pw"
     (not (A.verify_session tok (cfg (Some "other"))));
   check "D110 verify no pw cfg" (not (A.verify_session tok (cfg None)));
   check "D110 verify garbage" (not (A.verify_session "garbage" c));
   check "D110 verify empty" (not (A.verify_session "" c));
   check "D110 verify nodot" (not (A.verify_session "12345" c));
   check "D110 verify alpha stamp" (not (A.verify_session "abc.def" c));
   check "D110 verify neg stamp" (not (A.verify_session "-1.def" c));
   check "D110 verify extra dot" (not (A.verify_session (tok ^ ".x") c));
   check "D110 verify empty mac"
     (not (A.verify_session (stamp ^ ".") c));
   let old =
     match A.issue_session c ~now_ms:0 with Some t -> t | None -> ""
   in
   check "D110 verify expired still ok" (A.verify_session old c);
   check "D110 sign label differs"
     (A.sign "secret" "payload"
     <> A.sign ~label:A.file_ticket_key_label "secret" "payload");
   check "D110 sign deterministic" (A.sign "secret" "p" = A.sign "secret" "p");
   check "D110 sign pw matters" (A.sign "a" "p" <> A.sign "b" "p");
   check "D110 ticket none"
     (A.issue_file_ticket (cfg None) ~path:"/x" ~now_ms:0 = None);
   let ticket, expires_ms =
     match A.issue_file_ticket c ~path:"/tmp/a.txt" ~now_ms:2_000_000 with
     | Some x -> x
     | None -> ("", 0)
   in
   check "D110 ticket expires" (expires_ms = (2000 + 3600) * 1000);
   check "D110 ticket verify ok"
     (A.verify_file_ticket ticket ~path:"/tmp/a.txt" c ~now_ms:2_000_000);
   check "D110 ticket wrong path"
     (not
        (A.verify_file_ticket ticket ~path:"/tmp/b.txt" c ~now_ms:2_000_000));
   check "D110 ticket expired at boundary"
     (not
        (A.verify_file_ticket ticket ~path:"/tmp/a.txt" c
           ~now_ms:expires_ms));
   check "D110 ticket ok just before"
     (A.verify_file_ticket ticket ~path:"/tmp/a.txt" c
        ~now_ms:(expires_ms - 1));
   check "D110 ticket not session" (not (A.verify_session ticket c));
   check "D110 session not ticket"
     (not (A.verify_file_ticket tok ~path:"/tmp/a.txt" c ~now_ms:0));
   check "D110 authorized pw"
     (A.authorized ~username:"opencode" ~password:"secret" c);
   check "D110 authorized token"
     (A.authorized ~username:"opencode" ~password:tok c);
   check "D110 authorized wrong user"
     (not (A.authorized ~username:"admin" ~password:"secret" c));
   check "D110 authorized wrong pw"
     (not (A.authorized ~username:"opencode" ~password:"nope" c));
   check "D110 authorized no cfg pw"
     (not (A.authorized ~username:"opencode" ~password:"secret" (cfg None)));
   check "D110 authorized empty cfg pw"
     (not
        (A.authorized ~username:"opencode" ~password:"" (cfg (Some "")))));


  (* D111 (self-select 2026-12-25, relay channel down since 02:02,
     D96-D110 awaiting muse rerun): Flag_service gated-tools /
     registry boundary -- gated_tools_of_flags,
     gated_snapshot_changed and the registry had zero test
     references anywhere before this. Default registered/direct
     sets; artifacts/todo insert in order and stay direct;
     full_codemode registers cancel and hides shell/websearch
     from direct; unknown flags ignored; first duplicate key
     wins. Snapshot change tracks exactly the ten gated keys,
     source-only and explicit-false-vs-missing are not changes.
     Registry starts at one rebuild, unrelated flips update the
     snapshot without rebuilding. Service: current is stale
     until notify while enabled/all resolve fresh, flips publish
     only flipped keys to subscribers in registration order,
     repeat notify is silent, dev channel defaults on except
     opt-in, session search start fires on each flip to on
     (latch lives in start). Extracted probe verified locally
     against lib/flag_service.ml verbatim + verbatim flag
     registry/resolve segment of lib/server_seed.ml. *)
  (let module F = Flag_service in
     let on key = (key, { Server_seed.enabled = true; source = "config" }) in
     let off key = (key, { Server_seed.enabled = false; source = "config" }) in
     let gated flags = F.gated_tools_of_flags flags in
     check "D111 gated default registered"
       ((gated []).registered
        = [ "shell"; "opencode_session_interrupt"; "websearch";
            "generate_image"; "generate_video"; "automation" ]);
     check "D111 gated default direct"
       ((gated []).direct = [ "shell"; "websearch" ]);
     check "D111 gated artifacts"
       ((gated [ on "artifacts" ]).registered
        = [ "shell"; "opencode_session_interrupt";
            "opencode_artifact_create"; "websearch"; "generate_image";
            "generate_video"; "automation" ]
        && (gated [ on "artifacts" ]).direct
           = [ "shell"; "opencode_artifact_create"; "websearch" ]);
     check "D111 gated todo"
       ((gated [ on "todo" ]).direct = [ "shell"; "todowrite"; "websearch" ]);
     check "D111 gated codemode registered"
       ((gated [ on "full_codemode" ]).registered
        = [ "shell"; "opencode_session_interrupt"; "cancel"; "websearch";
            "generate_image"; "generate_video"; "automation" ]);
     check "D111 gated codemode direct hides shell websearch"
       ((gated [ on "full_codemode" ]).direct = [ "cancel" ]);
     check "D111 gated all three"
       ((gated [ on "artifacts"; on "todo"; on "full_codemode" ]).registered
        = [ "shell"; "opencode_session_interrupt";
            "opencode_artifact_create"; "todowrite"; "cancel"; "websearch";
            "generate_image"; "generate_video"; "automation" ]
        && (gated [ on "artifacts"; on "todo"; on "full_codemode" ]).direct
           = [ "opencode_artifact_create"; "todowrite"; "cancel" ]);
     check "D111 gated unknown flag ignored"
       ((gated [ on "media_blob" ]).registered = (gated []).registered);
     check "D111 gated first duplicate wins on"
       (List.mem "todowrite"
          (gated [ on "todo"; off "todo" ]).registered);
     check "D111 gated first duplicate wins off"
       (not
          (List.mem "todowrite"
             (gated [ off "todo"; on "todo" ]).registered));
     check "D111 snapshot empty unchanged"
       (not (F.gated_snapshot_changed [] []));
     List.iter
       (fun key ->
         check ("D111 snapshot key " ^ key)
           (F.gated_snapshot_changed [] [ on key ]
            && F.gated_snapshot_changed [ on key ] []))
       [ "todo"; "artifacts"; "full_codemode"; "codemode_wait";
         "env_secrets"; "sqlite_fts"; "machines"; "home_memory";
         "project_overlay"; "opencode_api" ];
     check "D111 snapshot unrelated key"
       (not (F.gated_snapshot_changed [] [ on "media_blob" ]));
     check "D111 snapshot explicit false equals missing"
       (not (F.gated_snapshot_changed [] [ off "todo" ]));
     check "D111 snapshot source only"
       (not
          (F.gated_snapshot_changed [ on "todo" ]
             [ ("todo", { Server_seed.enabled = true; source = "env" }) ]));
     let registry = F.make_registry [] in
     check "D111 registry initial rebuilds" (F.registry_rebuilds registry = 1);
     check "D111 registry initial gated"
       ((F.registry_gated registry).direct = [ "shell"; "websearch" ]);
     check "D111 registry refresh same"
       (not (F.refresh_registry registry [])
        && F.registry_rebuilds registry = 1);
     check "D111 registry refresh unrelated"
       (not (F.refresh_registry registry [ on "media_blob" ])
        && F.registry_rebuilds registry = 1
        && (F.registry_gated registry).registered
           = (gated []).registered);
     check "D111 registry refresh todo"
       (F.refresh_registry registry [ on "media_blob"; on "todo" ]
        && F.registry_rebuilds registry = 2
        && List.mem "todowrite" (F.registry_gated registry).direct);
     check "D111 registry refresh repeat"
       (not (F.refresh_registry registry [ on "media_blob"; on "todo" ])
        && F.registry_rebuilds registry = 2);
     check "D111 registry refresh artifacts"
       (F.refresh_registry registry [ on "todo"; on "artifacts" ]
        && F.registry_rebuilds registry = 3);
     let document fields =
       Config_load.Document
         { path = None;
           info =
             { Config.empty with
               extra = [ ("experimental", Json.Object fields) ] } }
     in
     let entries = ref [] in
     let notify = ref (fun () -> ()) in
     let flags =
       F.make ~entries:(fun () -> !entries) ~channel:"latest"
         ~getenv:(fun _ -> None)
         ~subscribe_updated:(fun callback -> notify := callback)
         ()
     in
     check "D111 service current size" (List.length (F.current flags) = 30);
     check "D111 service latest all off"
       (not (F.enabled flags "artifacts") && not (F.enabled flags "todo"));
     check "D111 service unknown key" (not (F.enabled flags "nope"));
     entries := [ document [ ("artifacts", Json.Bool true) ] ];
     check "D111 service enabled fresh" (F.enabled flags "artifacts");
     check "D111 service all fresh"
       ((List.assoc "artifacts" (F.all flags)).enabled);
     check "D111 service current stale until notify"
       (not (List.assoc "artifacts" (F.current flags)).enabled);
     let seen = ref [] in
     F.on_changes flags (fun keys -> seen := ("a", keys) :: !seen);
     F.on_changes flags (fun keys -> seen := ("b", keys) :: !seen);
     !notify ();
     check "D111 service flips to subscribers in order"
       (!seen = [ ("b", [ "artifacts" ]); ("a", [ "artifacts" ]) ]);
     check "D111 service current after notify"
       ((List.assoc "artifacts" (F.current flags)).enabled);
     !notify ();
     check "D111 service repeat notify silent" (List.length !seen = 2);
     let dev =
       F.make ~entries:(fun () -> []) ~channel:"dev"
         ~getenv:(fun _ -> None) ~subscribe_updated:(fun _ -> ()) ()
     in
     check "D111 service dev defaults"
       (F.enabled dev "artifacts" && not (F.enabled dev "todo")
        && F.enabled dev "opencode_api");
     check "D111 session search id"
       (F.session_search_id = "opencode.config.session-search");
     let starts = ref 0 in
     let search_entries = ref [] in
     let search_notify = ref (fun () -> ()) in
     let search_flags =
       F.make ~entries:(fun () -> !search_entries) ~channel:"latest"
         ~getenv:(fun _ -> None)
         ~subscribe_updated:(fun callback -> search_notify := callback)
         ()
     in
     F.start_session_search ~flags:search_flags
       ~start:(fun () -> incr starts);
     check "D111 search off at load" (!starts = 0);
     search_entries := [ document [ ("sqlite_fts", Json.Bool true) ] ];
     !search_notify ();
     check "D111 search starts on flip" (!starts = 1);
     search_entries := [ document [ ("sqlite_fts", Json.Bool false) ] ];
     !search_notify ();
     check "D111 search flip off no start" (!starts = 1);
     search_entries := [ document [ ("sqlite_fts", Json.Bool true) ] ];
     !search_notify ();
     check "D111 search reflip calls start again" (!starts = 2));

  (* D112 (self-select, relay down): Oauth_page remainder --
     cancelled/bootstrap-escaping already in test_ut_core2/13.
     Pins escape_html five-char set, success/error/cancelled/
     bootstrap provider and no-provider messages, auto_close
     on/off, detail trim/whitespace-hidden, render_card escaping
     split (headline/detail/footnote escaped, message raw
     trusted), document shell, script_string. Residual pinned
     as-is: title separator renders as literal backslash-x-c-2
     backslash-x-b-7 (quoted-string escape not processed),
     reported for muse ruling, not fixed in this test-only face. *)
  (let module O = Oauth_page in
   check "D112 escape five"
     (O.escape_html "<a href=\"x\">&'</a>"
      = "&lt;a href=&quot;x&quot;&gt;&amp;&#39;&lt;/a&gt;");
   check "D112 escape plain/empty"
     (O.escape_html "plain text 123" = "plain text 123"
      && O.escape_html "" = "");
   let s = O.success () in
   check "D112 success no provider"
     (contains s "OpenCode is now authorized.");
   check "D112 success status/title"
     (contains s "data-status=\"success\""
      && contains s
           "<title>Authorization successful \\xc2\\xb7 OpenCode</title>");
   check "D112 success autoclose default"
     (contains s "window.close" && contains s "2500");
   check "D112 success footnote/detail hidden"
     (contains s "You can close this window."
      && contains s "id=\"oc-detail\" hidden></pre>");
   let s2 = O.success ~provider:"A&B" ~auto_close:false () in
   check "D112 success provider escaped"
     (contains s2 "connected to A&amp;B.");
   check "D112 success no autoclose" (not (contains s2 "<script>"));
   let e = O.error "  boom <x>\n" in
   check "D112 error no provider"
     (contains e "OpenCode couldn't complete authorization.");
   check "D112 error detail trimmed+escaped"
     (contains e "id=\"oc-detail\">boom &lt;x&gt;</pre>");
   check "D112 error footnote"
     (contains e "Close this window and try again from OpenCode.");
   let e2 = O.error ~provider:"P<q>" "   \t\n " in
   check "D112 error provider escaped"
     (contains e2 "connecting to P&lt;q&gt;.");
   check "D112 error whitespace detail hidden"
     (contains e2 "id=\"oc-detail\" hidden></pre>");
   check "D112 error empty detail hidden"
     (contains (O.error "") "id=\"oc-detail\" hidden></pre>");
   check "D112 cancelled no provider"
     (contains (O.cancelled ()) "OpenCode wasn't connected.");
   let b = O.bootstrap ~token_path:"/tok" () in
   check "D112 bootstrap no provider"
     (contains b "Completing authorization."
      && contains b "data-status=\"pending\"");
   check "D112 bootstrap empty provider var"
     (contains b "var PROVIDER=\"\";");
   check "D112 bootstrap token url"
     (contains b "new URL(\"/tok\",window.location.origin)");
   check "D112 bootstrap footnote"
     (contains b "close this window once sign-in finishes");
   let b2 = O.bootstrap ~token_path:"/t" ~provider:"Prov" () in
   check "D112 bootstrap provider"
     (contains b2 "Completing your Prov authorization."
      && contains b2 "var PROVIDER=\"Prov\";");
   check "D112 script_string lt"
     (O.script_string "a<b\"c" = "\"a\\u003cb\\\"c\"");
   let card =
     O.render_card ~status:"error" ~headline:"H<x>"
       ~message:"raw <b>msg</b>" ~detail:" d&e " ~footnote:"F'oot" ()
   in
   check "D112 card headline escaped" (contains card "H&lt;x&gt;");
   check "D112 card message raw trusted"
     (contains card "raw <b>msg</b>");
   check "D112 card detail trimmed escaped"
     (contains card ">d&amp;e</pre>");
   check "D112 card footnote escaped" (contains card "F&#39;oot");
   check "D112 card aria"
     (contains card "role=\"status\" aria-live=\"polite\"");
   let doc = O.render_document ~title:"T<t>" ~body:"BODY" () in
   check "D112 doc shell"
     (contains doc "<!doctype html>"
      && contains doc "name=\"robots\" content=\"noindex\"");
   check "D112 doc title escaped"
     (contains doc "<title>T&lt;t&gt; \\xc2\\xb7 OpenCode</title>");
   check "D112 doc no script" (not (contains doc "<script>"));
   check "D112 doc script appended"
     (contains
        (O.render_document ~title:"T" ~body:"B" ~script:"go()" ())
        "<script>go()</script>");
   check "D112 styles dark/status icons"
     (contains O.styles "prefers-color-scheme: dark"
      && contains O.styles
           ".card[data-status=\"cancelled\"] .icon-cancelled"));

  (* D113 (self-select, relay down): Config_watch boundary --
     plan/inputs basics already in test_ut_core15/cli5, zero
     slice_a refs. Pins ignored_directories/ignore_globs exact,
     contains (self/child/sibling-prefix/root/trailing-slash/
     dotdot/case), plan empty, duplicate directory collapse
     first-position, absent system file-only, entries parent
     first-seen order with sorted deduped names, directory
     itself keeping its parent entry while covered children
     drop, missing project file-only, inputs real_path
     reference resolution + case-insensitive + dotdot. *)
  (let module W = Config_watch in
   let empty : Config_discovery.sources =
     {
       system = None;
       global = None;
       explicit = None;
       direct = [];
       project = [];
       claude = [];
       agents = [];
     }
   in
   check "D113 ignored dirs exact"
     (W.ignored_directories
      = [ "node_modules"; ".git"; ".venv"; "venv"; "__pycache__" ]);
   check "D113 ignore globs exact"
     (W.ignore_globs
      = W.ignored_directories
        @ [ "**/{node_modules,.git,.venv,venv,__pycache__}/**" ]);
   check "D113 contains self/child"
     (W.contains "/a/b" "/a/b" && W.contains "/a/b" "/a/b/c.json");
   check "D113 contains sibling prefix no"
     (not (W.contains "/a/b" "/a/bc"));
   check "D113 contains parent no" (not (W.contains "/a/b" "/a"));
   check "D113 contains root"
     (W.contains "/" "/anything/x" && W.contains "/" "/");
   check "D113 contains trailing slash/dotdot"
     (W.contains "/a/b/" "/a/b/c" && W.contains "/a/b" "/a/x/../b/c");
   check "D113 contains case sensitive"
     (not (W.contains "/A" "/a/b"));
   check "D113 plan empty" (W.plan empty = []);
   check "D113 plan dup dirs collapse"
     (W.plan
        {
          empty with
          global = Some "/g";
          project = [ ("/g", true); ("/h", true); ("/g", true) ];
        }
      = [
          W.Directory { path = "/g"; ignore = W.ignore_globs };
          W.Directory { path = "/h"; ignore = W.ignore_globs };
          W.Entries { path = "/"; names = [ "g"; "h" ] };
        ]);
   check "D113 plan system absent file-only"
     (W.plan { empty with system = Some ("/etc/opencode", false) }
      = [ W.Entries { path = "/etc"; names = [ "opencode" ] } ]);
   check "D113 plan entries order/sort/dedup"
     (W.plan
        {
          empty with
          direct =
            [ "/p/z.json"; "/q/a.json"; "/p/a.json"; "/p/z.json" ];
        }
      = [
          W.Entries { path = "/p"; names = [ "a.json"; "z.json" ] };
          W.Entries { path = "/q"; names = [ "a.json" ] };
        ]);
   check "D113 plan dir itself keeps parent"
     (W.plan
        {
          empty with
          global = Some "/g";
          direct = [ "/g"; "/g/opencode.json" ];
        }
      = [
          W.Directory { path = "/g"; ignore = W.ignore_globs };
          W.Entries { path = "/"; names = [ "g" ] };
        ]);
   check "D113 plan project missing file-only"
     (W.plan { empty with project = [ ("/w/.opencode", false) ] }
      = [ W.Entries { path = "/w"; names = [ ".opencode" ] } ]);
   let is_input =
     W.inputs
       ~real_path:(fun p -> "/real" ^ p)
       {
         empty with
         global = Some "/G";
         project = [ ("/w/.opencode", false) ];
       }
       [ "/refs/shared.json" ]
   in
   check "D113 inputs roots" (is_input "/g" && is_input "/w/.opencode");
   check "D113 inputs names case-insensitive"
     (is_input "/G/OPENCODE.JSONC"
      && is_input "/w/.opencode/opencode.json");
   check "D113 inputs reference and real"
     (is_input "/refs/shared.json"
      && is_input "/real/refs/shared.json");
   check "D113 inputs dotdot"
     (is_input "/w/x/../.opencode/opencode.json");
   check "D113 inputs unrelated"
     (not (is_input "/w/.opencode/other.json"));
   check "D113 inputs empty sources"
     (not (W.inputs empty [] "/g/opencode.json")));

  (* D114 (self-select, relay down): Ai_tool_stream boundary --
     basics already in test_ut_ai15 (append/start/finish, partial,
     provider malformed, parallel), zero slice_a refs. Pins the
     remainder: start replace keeps position and overwrites
     identity/text, missing-identity matrix, delta identity
     ignored on existing key, append_existing cumulative input,
     finish unknown key / removes only its key, final whitespace
     and non-object inputs, error raw is the final override,
     provider error message exact, finish_all empty and provider
     error dropping valid parallel calls, partial_input edges. *)
  (let module TS = Ai_tool_stream in
   let ok = function
     | Ok value -> value
     | Error message -> failwith ("D114 unexpected Error " ^ message)
   in
   let st = TS.start TS.empty "0" ~id:"a" ~name:"first" ~input:"{}" () in
   let st = TS.start st "1" ~id:"b" ~name:"second" ~input:"{}" () in
   let st =
     TS.start st "0" ~id:"a2" ~name:"first2" ~input:{|{"x":1}|} ()
   in
   check "D114 start replace single entry" (List.length st = 2);
   let _, evs = ok (TS.finish_all ~adapter:"t" st) in
   check "D114 replace order and identity"
     (match evs with
      | TS.Input_end { id = "a2"; name = "first2" }
        :: TS.Call { id = "a2"; name = "first2"; input; _ }
        :: TS.Input_end { id = "b"; _ }
        :: [ TS.Call { id = "b"; _ } ] ->
          Json.equal input (Json.parse_exn {|{"x":1}|})
      | _ -> false);
   List.iter
     (fun (d_id, d_name) ->
       check "D114 missing identity verbatim"
         (match
            TS.append_or_start ~adapter:"t" TS.empty "k"
              { TS.d_id; d_name; d_text = "{}" } ~missing:"missing tool"
          with
          | Error message -> message = "missing tool"
          | Ok _ -> false))
     [
       (None, None);
       (Some "i", None);
       (None, Some "n");
       (Some "", Some "n");
       (Some "i", Some "");
     ];
   let st =
     TS.start TS.empty "0" ~id:"keep" ~name:"orig" ~input:{|{"a"|} ()
   in
   let st, evs =
     ok
       (TS.append_or_start ~adapter:"t" st "0"
          {
            TS.d_id = Some "other";
            d_name = Some "changed";
            d_text = ":1}";
          }
          ~missing:"m")
   in
   check "D114 delta identity ignored cumulative input"
     (match evs with
      | [ TS.Input_delta { id = "keep"; name = "orig"; text = ":1}"; input } ]
        ->
          Json.equal input (Json.parse_exn {|{"a":1}|})
      | _ -> false);
   let st2, evs =
     ok (TS.append_existing ~adapter:"t" st "0" "" ~missing:"m")
   in
   check "D114 append_existing cumulative"
     (List.length st2 = 1
      &&
      match evs with
      | [ TS.Input_delta { id = "keep"; input; _ } ] ->
          Json.equal input (Json.parse_exn {|{"a":1}|})
      | _ -> false);
   let st3, evs = ok (TS.finish ~adapter:"t" st "nope" ()) in
   check "D114 finish unknown key" (st3 = st && evs = []);
   let st = TS.start st "1" ~id:"b" ~name:"second" ~input:"{}" () in
   let st4, _ = ok (TS.finish ~adapter:"t" st "0" ()) in
   check "D114 finish removes only its key" (List.map fst st4 = [ "1" ]);
   let one input = TS.start TS.empty "0" ~id:"i" ~name:"n" ~input () in
   let call_input evs =
     match evs with
     | _ :: [ TS.Call { input; _ } ] -> Some input
     | _ -> None
   in
   let _, evs =
     ok (TS.finish ~adapter:"t" (one {|{"a":1}|}) "0" ~final:"  " ())
   in
   check "D114 final whitespace empty object"
     (call_input evs = Some (Json.Object []));
   List.iter
     (fun raw ->
       let _, evs =
         ok (TS.finish ~adapter:"t" (one "{}") "0" ~final:raw ())
       in
       check ("D114 final non-object " ^ raw)
         (match call_input evs with
          | Some input -> Json.equal input (Json.parse_exn raw)
          | None -> false))
     [ "[1,2]"; "42"; {|"s"|}; "null"; "true" ];
   let _, evs =
     ok (TS.finish ~adapter:"t" (one {|{"a":1}|}) "0" ~final:"bad{" ())
   in
   check "D114 error raw is final override"
     (match evs with
      | _ :: [ TS.Input_error { raw = "bad{"; _ } ] -> true
      | _ -> false);
   let st =
     TS.start TS.empty "0" ~id:"i" ~name:"web_search" ~input:"{}"
       ~provider_executed:true ()
   in
   check "D114 provider error message exact"
     (match TS.finish ~adapter:"t" st "0" ~final:"bad{" () with
      | Error message ->
          message = "Invalid tool input for web_search: bad{"
      | Ok _ -> false);
   let _, evs = ok (TS.finish ~adapter:"t" (one " \n ") "0" ()) in
   check "D114 whitespace accumulated empty object"
     (call_input evs = Some (Json.Object []));
   let st5, evs = ok (TS.finish_all ~adapter:"t" TS.empty) in
   check "D114 finish_all empty" (st5 = [] && evs = []);
   let st = TS.start TS.empty "0" ~id:"v" ~name:"ok" ~input:"{}" () in
   let st =
     TS.start st "1" ~id:"p" ~name:"web_search" ~input:"bad{"
       ~provider_executed:true ()
   in
   check "D114 finish_all provider error drops valid"
     (match TS.finish_all ~adapter:"t" st with
      | Error message ->
          message = "Invalid tool input for web_search: bad{"
      | Ok _ -> false);
   check "D114 partial_input edges"
     (TS.partial_input "  " = Json.Object []
      && TS.partial_input "x" = Json.Object []
      && Json.equal (TS.partial_input {|{"a":1}|})
           (Json.parse_exn {|{"a":1}|})));

  (let module W = Wellknown in
   let parse = Json.parse_exn in
   check "D115 keys"
     (W.sources_key = "wellknown:sources"
      && W.manifest_key "https://h" = "wellknown:manifest:https://h"
      && W.config_key "https://h" = "wellknown:config:https://h"
      && W.updated_event = "wellknown.updated");
   check "D115 strip slashes"
     (W.strip_trailing_slashes "https://h///" = "https://h"
      && W.strip_trailing_slashes "///" = ""
      && W.strip_trailing_slashes "" = ""
      && W.strip_trailing_slashes "a/b" = "a/b");
   check "D115 strings_of_json"
     (W.strings_of_json (parse {|[]|}) = Some []
      && W.strings_of_json (parse {|["a",""]|}) = Some [ "a"; "" ]
      && W.strings_of_json (parse {|["a",1]|}) = None
      && W.strings_of_json (parse {|"a"|}) = None
      && W.strings_of_json Json.Null = None);
   let manifest text = W.manifest_of_json (parse text) in
   check "D115 manifest empty and extra fields"
     (match manifest {|{"extra":1}|} with
      | Some m -> m.auth = None && m.config = None && m.remote_config = None
      | None -> false);
   check "D115 manifest non-object" (manifest {|[]|} = None && manifest {|null|} = None);
   check "D115 manifest config null vs non-object"
     ((match manifest {|{"config":null}|} with
       | Some m -> m.config = None
       | None -> false)
      && manifest {|{"config":[]}|} = None
      && manifest {|{"config":"x"}|} = None);
   check "D115 manifest auth edges"
     ((match manifest {|{"auth":{"command":[],"env":""}}|} with
       | Some m -> m.auth = Some { W.command = []; env = "" }
       | None -> false)
      && manifest {|{"auth":null}|} = None
      && manifest {|{"auth":{"command":["a",1],"env":"E"}}|} = None
      && manifest {|{"auth":{"command":["a"]}}|} = None
      && manifest {|{"auth":{"env":"E"}}|} = None);
   check "D115 manifest remote edges"
     ((match manifest {|{"remote_config":{"url":"u","headers":{}}}|} with
       | Some m ->
           m.remote_config = Some { W.url = "u"; headers = Some [] }
       | None -> false)
      && manifest {|{"remote_config":null}|} = None
      && manifest {|{"remote_config":{"headers":{}}}|} = None
      && manifest {|{"remote_config":{"url":"u","headers":null}}|} = None
      && manifest {|{"remote_config":{"url":"u","headers":{"a":1}}}|} = None
      && manifest {|{"remote_config":{"url":1}}|} = None);
   check "D115 manifest_to_json empty and headers distinction"
     (Json.equal
        (W.manifest_to_json
           { W.auth = None; config = None; remote_config = None })
        (parse {|{}|})
      && Json.equal
           (W.manifest_to_json
              {
                W.auth = None;
                config = None;
                remote_config = Some { W.url = "u"; headers = Some [] };
              })
           (parse {|{"remote_config":{"url":"u","headers":{}}}|})
      && Json.equal
           (W.manifest_to_json
              {
                W.auth = None;
                config = None;
                remote_config = Some { W.url = "u"; headers = None };
              })
           (parse {|{"remote_config":{"url":"u"}}|}));
   check "D115 substitute"
     (W.substitute [ ("A", "1"); ("B", "2") ] "{env:A}-{env:B}-{env:A}"
      = "1-2-1"
      && W.substitute [] "x{env:XHJ_D115_UNSET_9Z}y" = "xy"
      && W.substitute [ ("A", "{env:B}"); ("B", "2") ] "{env:A}"
         = "{env:B}"
      && W.substitute [] "{env:}" = "{env:}"
      && W.substitute [] "{env:ABC" = "{env:ABC"
      && W.substitute [] "{env" = "{env"
      && W.substitute [ ("A B", "sp") ] "{env:A B}" = "sp"
      && W.substitute [] "plain" = "plain"
      && W.substitute [] "" = "");
   check "D115 hostname"
     (W.hostname_of_origin "https://example.com:8080/path" = "example.com"
      && W.hostname_of_origin "example.com/path" = "example.com"
      && W.hostname_of_origin "localhost:3000" = "localhost"
      && W.hostname_of_origin "https://example.com?q=1" = "example.com"
      && W.hostname_of_origin "https://example.com#frag" = "example.com"
      && W.hostname_of_origin "https:///path" = "https:///path"
      && W.hostname_of_origin "" = "");
   let http_of status body : W.http =
     { W.get = (fun ~url:_ ~headers:_ -> Ok (status, body)) }
   in
   check "D115 inspect status boundaries"
     ((match W.inspect (http_of 299 {|{}|}) "https://h///" with
       | Ok _ -> true
       | Error _ -> false)
      && (match W.inspect (http_of 300 {|{}|}) "https://h" with
          | Error message ->
              message
              = "Failed to load wellknown manifest from \
                 https://h/.well-known/opencode: status 300"
          | Ok _ -> false)
      && (match W.inspect (http_of 199 {|{}|}) "https://h" with
          | Error _ -> true
          | Ok _ -> false));
   let failing : W.http =
     { W.get = (fun ~url:_ ~headers:_ -> Error "boom") }
   in
   check "D115 inspect transport and shape errors"
     ((match W.inspect failing "https://h/" with
       | Error message ->
           message
           = "Failed to load wellknown manifest from \
              https://h/.well-known/opencode: boom"
       | Ok _ -> false)
      && (match W.inspect (http_of 200 {|[]|}) "https://h" with
          | Error message ->
              message
              = "Failed to load wellknown manifest from \
                 https://h/.well-known/opencode"
          | Ok _ -> false)
      && (match W.inspect (http_of 200 "not json") "https://h" with
          | Error message ->
              contains message
                "Failed to load wellknown manifest from \
                 https://h/.well-known/opencode: "
          | Ok _ -> false));
   let entry remote : W.entry =
     {
       W.origin = "https://h";
       integration_id = "https://h";
       manifest =
         {
           W.auth = None;
           config = Some (parse {|{"embedded":1}|});
           remote_config = remote;
         };
     }
   in
   check "D115 resolve_entry embedded only"
     (match W.resolve_entry failing (entry None) [] with
      | Ok [ config ] -> Json.equal config (parse {|{"embedded":1}|})
      | _ -> false);
   let remote_http body : W.http =
     {
       W.get =
         (fun ~url ~headers ->
           if
             url = "https://h/cfg/secret"
             && headers
                = [
                    ("accept", "application/json");
                    ("authorization", "Bearer secret");
                  ]
           then Ok (200, body)
           else Ok (404, "no"));
     }
   in
   let remote =
     Some
       {
         W.url = "https://h/cfg/{env:TOK}";
         headers = Some [ ("authorization", "Bearer {env:TOK}") ];
       }
   in
   check "D115 resolve_entry remote shapes"
     ((match
         W.resolve_entry (remote_http {|{"config":{"r":1}}|}) (entry remote)
           [ ("TOK", "secret") ]
       with
       | Ok [ _; config ] -> Json.equal config (parse {|{"r":1}|})
       | _ -> false)
      && (match
            W.resolve_entry (remote_http {|{"config":[1],"other":2}|})
              (entry remote) [ ("TOK", "secret") ]
          with
          | Ok [ _; config ] ->
              Json.equal config (parse {|{"config":[1],"other":2}|})
          | _ -> false)
      && (match
            W.resolve_entry (remote_http {|{"other":2}|}) (entry remote)
              [ ("TOK", "secret") ]
          with
          | Ok [ _; config ] -> Json.equal config (parse {|{"other":2}|})
          | _ -> false)
      && (match
            W.resolve_entry (remote_http {|[1]|}) (entry remote)
              [ ("TOK", "secret") ]
          with
          | Error message ->
              message
              = "Failed to load wellknown remote config from \
                 https://h/cfg/secret"
          | Ok _ -> false));
   let store = Hashtbl.create 8 in
   let kv : W.kv =
     {
       W.get = (fun key -> Hashtbl.find_opt store key);
       set = (fun key value -> Hashtbl.replace store key value);
       remove = (fun key -> Hashtbl.remove store key);
     }
   in
   let service = W.make_service ~http:failing ~kv ~publish:(fun () -> ()) in
   check "D115 cached shapes"
     (W.cached service "https://h" = []
      && (Hashtbl.replace store (W.config_key "https://h")
            (parse {|[{"a":1},{}]|});
          List.length (W.cached service "https://h") = 2)
      && (Hashtbl.replace store (W.config_key "https://h")
            (parse {|[{"a":1},2]|});
          W.cached service "https://h" = [])
      && (Hashtbl.replace store (W.config_key "https://h") (parse {|{}|});
          W.cached service "https://h" = []));
   W.clear_cached service "https://h";
   check "D115 clear_cached"
     (Hashtbl.find_opt store (W.config_key "https://h") = None));

  (let module X = X25519 in
   let hex s =
     String.concat ""
       (List.init (String.length s) (fun i ->
            Printf.sprintf "%02x" (Char.code s.[i])))
   in
   let unhex s =
     String.init (String.length s / 2) (fun i ->
         Char.chr (int_of_string ("0x" ^ String.sub s (2 * i) 2)))
   in
   let alice =
     unhex "77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a"
   in
   let bob_pub =
     unhex "de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f"
   in
   let set_byte s i v =
     let b = Bytes.of_string s in
     Bytes.set b i (Char.chr v);
     Bytes.to_string b
   in
   check "D116 base_point shape"
     (String.length X.base_point = 32
      && hex X.base_point
         = "0900000000000000000000000000000000000000000000000000000000000000");
   (* scalars differing only in clamped bits are the same key:
      byte 0 low three bits, byte 31 top bit and bit 6 *)
   let clamped_variant =
     set_byte
       (set_byte alice 0 (Char.code alice.[0] lor 7))
       31
       ((Char.code alice.[31] lor 0x80) land 0xbf)
   in
   check "D116 clamp equivalence derive"
     (X.derive_public_key clamped_variant = X.derive_public_key alice);
   check "D116 clamp equivalence scalar_mult"
     (X.scalar_mult clamped_variant bob_pub = X.scalar_mult alice bob_pub);
   (* non-canonical u-coordinates reduce mod p: p + 9 is the base
      point, 2^255 - 1 is p + 18 *)
   check "D116 u p+9 equals base"
     (X.scalar_mult alice
        (unhex
           "f6ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f")
      = X.derive_public_key alice);
   check "D116 u max equals 18"
     (let max_u =
        unhex "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f"
      in
      X.scalar_mult alice max_u
      = X.scalar_mult alice (set_byte (String.make 32 '\000') 0 18)
      && hex (X.scalar_mult alice max_u)
         = "359668d79a67267a57ffef8f0f4a9882a7c0e3122cb1999c5626346383f9f811");
   check "D116 u top bit ignored"
     (X.scalar_mult alice
        (set_byte bob_pub 31 (Char.code bob_pub.[31] lor 0x80))
      = X.scalar_mult alice bob_pub);
   (* RFC 7748 iterated vector, 10 rounds (value cross-checked
      against an independent ladder) *)
   let k = ref X.base_point and u = ref X.base_point in
   for _ = 1 to 10 do
     let r = X.scalar_mult !k !u in
     u := !k;
     k := r
   done;
   check "D116 iterated 10"
     (hex !k
      = "7b96f292a115e83e78560105869c00b0f4fb2cd10e385b8c64bf047b0c0e1113");
   check "D116 extreme scalars"
     (hex (X.derive_public_key (String.make 32 '\000'))
      = "2fe57da347cd62431528daac5fbb290730fff684afc4cfc2ed90995f58cb3b74"
      && hex (X.derive_public_key (String.make 32 '\255'))
         = "847c0d2c375234f365e660955187a3735a0f7613d1609d3a6a4d8c53aeaa5a22");
   check "D116 output shape"
     (let pub = X.derive_public_key alice in
      String.length pub = 32 && Char.code pub.[31] land 0x80 = 0);
   let message f =
     try
       ignore (f ());
       "no-raise"
     with Invalid_argument m -> m
   in
   (* scalar length is checked before the u-coordinate *)
   check "D116 error messages and order"
     (message (fun () ->
          X.scalar_mult (String.make 31 'a') (String.make 33 'b'))
      = "scalar must be 32 bytes"
      && message (fun () -> X.scalar_mult alice (String.make 33 'b'))
         = "u-coordinate must be 32 bytes"
      && message (fun () -> X.derive_public_key "")
         = "private key must be 32 bytes"
      && message (fun () -> X.derive_public_key (String.make 33 'a'))
         = "private key must be 32 bytes"));

  (let module T = Tui_slot in
   let claim placement path text = { T.placement; path; text } in
   let texts claims = List.map (fun (c : T.claim) -> c.text) claims in
   let sup (s : T.suppressed) =
     ( s.claim.text,
       Option.map (fun (c : T.claim) -> c.text) s.by )
   in
   (* sidebar only mounts off-home; home swaps session paths out *)
   check "D117 mounted_paths matrix"
     (T.mounted_paths ~home:true ~sidebar:true
      = [
          "app";
          "prompt.footer";
          "prompt.footer.status";
          "prompt.footer.file";
          "home.footer";
          "home.footer.status";
        ]
      && T.mounted_paths ~home:true ~sidebar:false
         = T.mounted_paths ~home:true ~sidebar:true
      && T.mounted_paths ~home:false ~sidebar:true
         = [
             "app";
             "prompt.footer";
             "prompt.footer.status";
             "prompt.footer.file";
             "session.composer.top";
             "session.panel";
             "sidebar.content";
             "sidebar.footer";
           ]
      && T.mounted_paths ~home:false ~sidebar:false
         = [
             "app";
             "prompt.footer";
             "prompt.footer.status";
             "prompt.footer.file";
             "session.composer.top";
             "session.panel";
           ]);
   (* contains is strict dotted descent, not string prefix *)
   check "D117 contains"
     (not (T.contains "app" "app")
      && T.contains "app" "app.x"
      && T.contains "app" "app.x.y"
      && not (T.contains "app" "apple")
      && not (T.contains "app.x" "app")
      && T.contains "" ".x"
      && not (T.contains "app" ""));
   check "D117 valid_path and depth"
     (List.map T.valid_path
        [ ""; "."; "a."; ".a"; "a..b"; "a"; "a.b"; "a...b"; " "; "a b.c" ]
      = [ false; false; false; false; false; true; true; false; true; true ]
      && List.map T.depth [ ""; "a"; "a.b"; "a.b.c"; ".a" ]
         = [ 1; 1; 2; 3; 2 ]);
   (* ancestor search never returns the path itself *)
   check "D117 surviving_ancestor"
     (T.surviving_ancestor "a.b.c.d" [ "a"; "a.b" ] = Some "a.b"
      && T.surviving_ancestor "a.b" [ "a.b" ] = None
      && T.surviving_ancestor "a" [ "a" ] = None
      && T.surviving_ancestor "a.b" [ "x"; "a.c" ] = None
      && T.surviving_ancestor "a.b.c" [ "a" ] = Some "a");
   let paths = [ "app"; "app.panel"; "app.panel.inner"; "side" ] in
   (* unknown or miscased placements are additive appends *)
   let r =
     T.resolve ~paths
       [
         claim "bogus" "app" "BOGUS";
         claim "Replace" "app" "CASED";
         claim "BEFORE" "app" "UPPER";
         claim "append" "app" "APP";
       ]
   in
   check "D117 unknown placement appends"
     (texts (T.slotted_for r "app").append
      = [ "BOGUS"; "CASED"; "UPPER"; "APP" ]
      && (T.slotted_for r "app").before = []
      && r.suppressed = [] && r.degraded = []);
   (* every additive kind degrades into the ancestor append bucket *)
   let r =
     T.resolve ~paths
       [
         claim "before" "app.missing" "DB";
         claim "prepend" "app.missing" "DP";
         claim "after" "app.panel.missing.deep" "DA";
         claim "append" "nowhere.at.all" "ORPHAN";
       ]
   in
   check "D117 degraded kinds and order"
     (texts (T.slotted_for r "app").append = [ "DB"; "DP" ]
      && texts (T.slotted_for r "app.panel").append = [ "DA" ]
      && List.map (fun (d : T.degraded) -> (d.claim.text, d.to_path)) r.degraded
         = [ ("DB", "app"); ("DP", "app"); ("DA", "app.panel") ]
      && List.map sup r.suppressed = [ ("ORPHAN", None) ]);
   (* boundary: prepend/append on it and anything under it are
      suppressed by the winner, before/after on it survive *)
   let r =
     T.resolve ~paths
       [
         claim "replace" "app.panel" "WIN";
         claim "prepend" "app.panel" "PRE-IN";
         claim "append" "app.panel" "APP-IN";
         claim "before" "app.panel" "BEFORE-OUT";
         claim "after" "app.panel" "AFTER-OUT";
         claim "append" "app.panel.inner" "INNER";
         claim "before" "app.panel.missing" "MISS-UNDER";
         claim "append" "side" "SIDE";
       ]
   in
   check "D117 boundary suppression attribution"
     (T.compose_lines r "app.panel" [ "HOST" ]
      = [ "BEFORE-OUT"; "WIN"; "AFTER-OUT" ]
      && List.map sup r.suppressed
         = [
             ("PRE-IN", Some "WIN");
             ("APP-IN", Some "WIN");
             ("INNER", Some "WIN");
             ("MISS-UNDER", Some "WIN");
           ]
      && List.map fst r.slotted = [ "app.panel"; "side" ]);
   (* triple replace: each loser is attributed to its successor;
      unmounted/invalid replace suppresses with no winner and
      never degrades; inner winner falls to the outer boundary
      last, after the pass-1 claim-order suppressions *)
   let r =
     T.resolve ~paths
       [
         claim "replace" "app" "R1";
         claim "replace" "app" "R2";
         claim "replace" "app" "R3";
         claim "replace" "app.panel" "INNER-R";
         claim "replace" "side" "SIDE-R";
         claim "replace" "app.missing" "UNMOUNTED";
         claim "replace" "bad..path" "INVALID";
       ]
   in
   check "D117 replace chain attribution"
     (List.map sup r.suppressed
      = [
          ("R1", Some "R2");
          ("R2", Some "R3");
          ("UNMOUNTED", None);
          ("INVALID", None);
          ("INNER-R", Some "R3");
        ]
      && List.map fst r.slotted = [ "app"; "side" ]
      && Option.map (fun (c : T.claim) -> c.text)
           (T.slotted_for r "app").replace
         = Some "R3"
      && Option.map (fun (c : T.claim) -> c.text)
           (T.slotted_for r "side").replace
         = Some "SIDE-R"
      && r.degraded = []);
   (* empty resolution and compose line splitting *)
   let r = T.resolve ~paths [] in
   check "D117 empty resolve"
     (r.slotted = [] && r.suppressed = [] && r.degraded = []
      && T.slotted_for r "nope" = T.empty_slotted
      && T.lines_of_claims [] = []);
   let r =
     T.resolve ~paths
       [
         claim "before" "app" "l1\nl2";
         claim "prepend" "app" "";
         claim "append" "app" "tail\n";
         claim "after" "app" "\n";
       ]
   in
   check "D117 compose multiline and inline"
     (T.compose_lines r "app" [ "HOST"; "" ]
      = [ "l1"; "l2"; ""; "HOST"; ""; "tail"; ""; ""; "" ]
      && T.compose_inline r "app" [ "HOST"; "" ] = "l1  l2  HOST  tail"
      && T.lines_of_claims
           [ claim "append" "app" "a\nb"; claim "append" "app" "" ]
         = [ "a"; "b"; "" ]);
   (* buckets keep enable order per kind; slotted lists bucket
      creation order when no boundary rewrites it *)
   let r =
     T.resolve ~paths
       [
         claim "append" "app" "A1";
         claim "before" "app" "B1";
         claim "append" "side" "S1";
         claim "append" "app" "A2";
         claim "before" "app" "B2";
       ]
   in
   check "D117 enable order"
     (texts (T.slotted_for r "app").append = [ "A1"; "A2" ]
      && texts (T.slotted_for r "app").before = [ "B1"; "B2" ]
      && List.map fst r.slotted = [ "app"; "side" ]));

(* D118 Live_overlay remainder (self-select, relay down):
   append-before-set dropped, set overwrites, clear/no-text/
   non-assistant identity, last-text native preservation,
   metadata merge duplicate-key spread, per-call replace/clear.
   Basic set/append/last-text and running-metadata overlay are
   in test_ut_core8; slice_a had zero Live_overlay refs. *)
  (let d118_assistant id content =
  Message.Assistant
    {
      base = { Message.id; metadata = None; time_created = 0L };
      agent = "build";
      model = { Message.id = "model"; providerID = "provider"; variant = None };
      credentialID = None;
      content;
      finish = None;
      rawFinish = None;
      cost = None;
      tokens = None;
      error = None;
      time_first_token = None;
      time_streamed = None;
      snapshot = None;
      native = None;
      retry = None;
      time_completed = None;
    }
   in
   let d118_text ?native value = Message.Text { text = value; native } in
   let d118_tool id state =
  Message.Tool
    {
      id;
      name = "execute";
      executed = None;
      native = None;
      state;
      time_created = 0L;
      time_ran = None;
      time_completed = None;
    }
   in
   let d118_running ?(input = []) ?(metadata = []) ?data () =
  Message.Running { input; metadata; data } in
   let d118_texts message =
  match message with
  | Message.Assistant m ->
      List.filter_map
        (function Message.Text t -> Some t.text | _ -> None)
        m.content
  | _ -> [] in
   let d118_metas message =
  match message with
  | Message.Assistant m ->
      List.filter_map
        (function
          | Message.Tool t -> (
              match t.state with
              | Message.Running s -> Some (t.id, s.metadata)
              | _ -> None)
          | _ -> None)
        m.content
  | _ -> [] in
   let module D118_lt = Live_overlay.Live_text in
   let module D118_lm = Live_overlay.Live_tool_metadata in
   (
  (* append before any set is dropped, not buffered *)
  let msg = d118_assistant "d118a" [ d118_text "orig" ] in
  D118_lt.append "d118a" "X";
  check "D118 append-before-set dropped" (D118_lt.overlay msg = msg);
  D118_lt.set "d118a" "";
  D118_lt.append "d118a" "Y";
  check "D118 only post-set delta" (d118_texts (D118_lt.overlay msg) = [ "Y" ]);
  (* set overwrites accumulated text; empty append is identity *)
  D118_lt.set "d118a" "one";
  D118_lt.append "d118a" "2";
  D118_lt.set "d118a" "reset";
  D118_lt.append "d118a" "";
  check "D118 set overwrites" (d118_texts (D118_lt.overlay msg) = [ "reset" ]);
  (* empty live text still overwrites the last text part *)
  D118_lt.set "d118a" "";
  check "D118 empty live overwrites" (d118_texts (D118_lt.overlay msg) = [ "" ]);
  (* clear: unknown and double clear are no-ops; append after
     clear is dropped again *)
  D118_lt.clear "d118-unknown";
  D118_lt.clear "d118a";
  D118_lt.clear "d118a";
  D118_lt.append "d118a" "Z";
  check "D118 clear then append dropped" (D118_lt.overlay msg = msg);
  (* id isolation *)
  D118_lt.set "d118a" "A";
  let other = d118_assistant "d118b" [ d118_text "keep" ] in
  check "D118 id isolation" (D118_lt.overlay other = other);
  D118_lt.clear "d118a";
  (* no Text part: overlay is identity even with live text set *)
  let no_text =
    d118_assistant "d118c"
      [
        Message.Reasoning
          { text = "think"; native = None; time_created = None; time_completed = None };
        d118_tool "c1" (d118_running ());
      ]
  in
  D118_lt.set "d118c" "live";
  check "D118 no text part identity" (D118_lt.overlay no_text = no_text);
  D118_lt.clear "d118c";
  (* last text wins even with a tool after it; native preserved *)
  let multi =
    d118_assistant "d118d"
      [
        d118_text ~native:[ ("k", Message.Int 1) ] "old1";
        d118_text ~native:[ ("n", Message.Bool true) ] "old2";
        d118_tool "c1" (d118_running ());
      ]
  in
  D118_lt.set "d118d" "live";
  let overlaid = D118_lt.overlay multi in
  check "D118 last text before tool" (d118_texts overlaid = [ "old1"; "live" ]);
  (match overlaid with
   | Message.Assistant m -> (
       match m.content with
       | [ Message.Text _; Message.Text t; Message.Tool _ ] ->
           check "D118 native preserved" (t.native = Some [ ("n", Message.Bool true) ])
       | _ -> check "D118 shape" false)
   | _ -> check "D118 shape" false);
  D118_lt.clear "d118d";
  (* non-assistant messages never overlay, same id or not *)
  D118_lt.set "d118e" "live";
  let user =
    Message.User
      {
        base = { Message.id = "d118e"; metadata = None; time_created = 0L };
        text = "hi";
        files = None;
        agents = None;
        skills = None;
      }
  in
  let system =
    Message.System
      {
        base = { Message.id = "d118e"; metadata = None; time_created = 0L };
        text = "sys";
        description = None;
      }
  in
  check "D118 user identity" (D118_lt.overlay user = user);
  check "D118 system identity" (D118_lt.overlay system = system);
  D118_lt.clear "d118e";
  (* merge: JS spread order and duplicate-key behaviour *)
  let j n = Message.Int n in
  check "D118 merge empty" (D118_lm.merge [] [] = []);
  check "D118 merge order win"
    (D118_lm.merge [ ("a", j 1); ("b", j 2) ] [ ("b", j 9); ("c", j 3) ]
     = [ ("a", j 1); ("b", j 9); ("c", j 3) ]);
  check "D118 merge dup base both win"
    (D118_lm.merge [ ("a", j 1); ("a", j 2) ] [ ("a", j 9) ]
     = [ ("a", j 9); ("a", j 9) ]);
  check "D118 merge dup overlay new both kept"
    (D118_lm.merge [] [ ("x", j 1); ("x", j 2) ] = [ ("x", j 1); ("x", j 2) ]);
  check "D118 merge dup overlay existing first wins"
    (D118_lm.merge [ ("x", j 0) ] [ ("x", j 1); ("x", j 2) ] = [ ("x", j 1) ]);
  check "D118 merge overlay empty identity"
    (D118_lm.merge [ ("a", j 1) ] [] = [ ("a", j 1) ]);
  (* metadata overlay: per-call, running only, merge into existing *)
  let msg =
    d118_assistant "d118f"
      [
        d118_tool "c1"
          (d118_running ~input:[ ("q", Message.String "v") ]
             ~metadata:[ ("keep", j 1); ("over", j 2) ]
             ~data:(Message.String "d") ());
        d118_tool "c2" (d118_running ());
        d118_tool "c3" (d118_running ~metadata:[ ("base", j 7) ] ());
        d118_tool "c4" (Message.Streaming { input = "{" });
        d118_tool "c5"
          (Message.Completed
             { input = []; content = []; metadata = Some [ ("done", j 1) ] });
        d118_tool "c6"
          (Message.Error
             {
               input = [];
               error = Message.tools_interrupted_error;
               content = None;
               metadata = None;
             });
      ]
  in
  D118_lm.set "d118f" "c1" [ ("over", j 9); ("new", j 3) ];
  D118_lm.set "d118f" "c3" [ ("extra", j 8) ];
  D118_lm.set "d118f" "ghost" [ ("g", j 1) ];
  let overlaid = D118_lm.overlay msg in
  check "D118 metadata per call"
    (d118_metas overlaid
     = [
         ("c1", [ ("keep", j 1); ("over", j 9); ("new", j 3) ]);
         ("c2", []);
         ("c3", [ ("base", j 7); ("extra", j 8) ]);
       ]);
  (match overlaid with
   | Message.Assistant m -> (
       match m.content with
       | Message.Tool t :: _ -> (
           match t.state with
           | Message.Running s ->
               check "D118 input data preserved"
                 (s.input = [ ("q", Message.String "v") ]
                  && s.data = Some (Message.String "d"))
           | _ -> check "D118 shape" false)
       | _ -> check "D118 shape" false)
   | _ -> check "D118 shape" false);
  (* non-running states untouched: compare whole message after
     clearing the running overlays away is identity, and the
     streaming/completed/error parts equal the originals *)
  (match (msg, overlaid) with
   | Message.Assistant a, Message.Assistant b ->
       let tail l = List.filteri (fun i _ -> i >= 3) l in
       check "D118 non-running untouched" (tail a.content = tail b.content)
   | _ -> check "D118 shape" false);
  (* set replaces a call's metadata, does not merge across sets *)
  D118_lm.set "d118f" "c1" [ ("only", j 5) ];
  check "D118 set replaces call metadata"
    (List.assoc "c1" (d118_metas (D118_lm.overlay msg))
     = [ ("keep", j 1); ("over", j 2); ("only", j 5) ]);
  (* clear one call keeps the other; unknown clears are no-ops *)
  D118_lm.clear ~call_id:"nope" "d118f";
  D118_lm.clear ~call_id:"c1" "d118-unknown";
  D118_lm.clear ~call_id:"c1" "d118f";
  check "D118 clear one keeps other"
    (d118_metas (D118_lm.overlay msg)
     = [
         ("c1", [ ("keep", j 1); ("over", j 2) ]);
         ("c2", []);
         ("c3", [ ("base", j 7); ("extra", j 8) ]);
       ]);
  (* clearing the last remaining calls returns to identity;
     clear-all on absent id is a no-op *)
  D118_lm.clear "d118f";
  check "D118 clear all identity" (D118_lm.overlay msg = msg);
  D118_lm.clear "d118f";
  check "D118 clear absent identity" (D118_lm.overlay msg = msg);
  (* id isolation and non-assistant identity for metadata *)
  D118_lm.set "d118f" "c1" [ ("x", j 1) ];
  let other = d118_assistant "d118g" [ d118_tool "c1" (d118_running ()) ] in
  check "D118 metadata id isolation" (D118_lm.overlay other = other);
  check "D118 metadata user identity" (D118_lm.overlay user = user);
  D118_lm.clear "d118f";
   ));

(* D119 Config_model remainder (self-select, relay down):
   valid_* direct, short-form slash/hash/space boundaries with
   exact error text, decode dispatch on non-string non-object,
   object missing/non-string/duplicate-key (first wins) and
   variant type boundaries. Basic short/explicit decode and
   three rejects are in test_ut_core9/core14; slice_a had zero
   Config_model refs. *)
  (let d119_sel p m v : Config_model.selection =
     { provider_id = p; model = m; variant = v }
   in
   let d119_ok_short name input expected =
     check name (Config_model.decode_short input = Ok expected)
   in
   let d119_err_short name input =
     check name
       (Config_model.decode_short input
        = Error ("Invalid model selection: " ^ input))
   in
   let d119_ok name value expected =
     check name (Config_model.decode value = Ok expected)
   in
   let d119_err name value =
     check name (Config_model.decode value = Error "Invalid model selection")
   in
   let d119_obj fields = Json.Object fields in
   let d119_str s = Json.String s in
   check "D119 vp empty" (not (Config_model.valid_provider_id ""));
   check "D119 vp slash" (not (Config_model.valid_provider_id "a/b"));
   check "D119 vp hash" (not (Config_model.valid_provider_id "a#b"));
   check "D119 vp space kept" (Config_model.valid_provider_id " a ");
   check "D119 vm empty" (not (Config_model.valid_model_id ""));
   check "D119 vm slash ok" (Config_model.valid_model_id "a/b/c");
   check "D119 vm hash" (not (Config_model.valid_model_id "a#b"));
   check "D119 vv slash ok" (Config_model.valid_variant_id "a/b");
   check "D119 vv empty" (not (Config_model.valid_variant_id ""));
   d119_ok_short "D119 short plain" "p/m" (d119_sel "p" "m" None);
   d119_ok_short "D119 short model slashes" "p/a/b/c"
     (d119_sel "p" "a/b/c" None);
   d119_ok_short "D119 short double slash" "p//m" (d119_sel "p" "/m" None);
   d119_ok_short "D119 short variant slash" "p/m#v/w"
     (d119_sel "p" "m" (Some "v/w"));
   d119_ok_short "D119 short spaces preserved" " p / m # v "
     (d119_sel " p " " m " (Some " v "));
   d119_ok_short "D119 short unicode" "pr\xc3\xb6v/m\xc3\xb6del#v"
     (d119_sel "pr\xc3\xb6v" "m\xc3\xb6del" (Some "v"));
   d119_err_short "D119 short empty" "";
   d119_err_short "D119 short slash only" "/";
   d119_err_short "D119 short no provider" "/m";
   d119_err_short "D119 short no model" "p/";
   d119_err_short "D119 short variant only" "p/#v";
   d119_err_short "D119 short hash provider" "#p/m";
   d119_err_short "D119 short hash in variant" "p/m#v#w";
   d119_err_short "D119 short hash first" "#";
   d119_err_short "D119 short no slash hash" "p#v";
   d119_err "D119 dec null" Json.Null;
   d119_err "D119 dec bool" (Json.Bool true);
   d119_err "D119 dec number" (Json.Number "1");
   d119_err "D119 dec array" (Json.Array [ d119_str "p/m" ]);
   d119_ok "D119 dec string dispatch" (d119_str "p/m#v")
     (d119_sel "p" "m" (Some "v"));
   check "D119 dec string error carries input"
     (Config_model.decode (d119_str "nope")
      = Error "Invalid model selection: nope");
   d119_ok "D119 obj no variant"
     (d119_obj [ ("providerID", d119_str "p"); ("model", d119_str "a/b") ])
     (d119_sel "p" "a/b" None);
   d119_ok "D119 obj variant slash"
     (d119_obj
        [
          ("providerID", d119_str "p");
          ("model", d119_str "m");
          ("variant", d119_str "v/w");
        ])
     (d119_sel "p" "m" (Some "v/w"));
   d119_ok "D119 obj extra fields ignored"
     (d119_obj
        [
          ("providerID", d119_str "p");
          ("model", d119_str "m");
          ("extra", Json.Number "3");
          ("variant", d119_str "v");
        ])
     (d119_sel "p" "m" (Some "v"));
   d119_ok "D119 obj duplicate first wins"
     (d119_obj
        [
          ("providerID", d119_str "first");
          ("providerID", d119_str "second");
          ("model", d119_str "m1");
          ("model", d119_str "m2");
        ])
     (d119_sel "first" "m1" None);
   d119_err "D119 obj duplicate bad first"
     (d119_obj
        [
          ("providerID", d119_str "a/b");
          ("providerID", d119_str "good");
          ("model", d119_str "m");
        ]);
   d119_err "D119 obj empty" (d119_obj []);
   d119_err "D119 obj missing model"
     (d119_obj [ ("providerID", d119_str "p") ]);
   d119_err "D119 obj missing provider"
     (d119_obj [ ("model", d119_str "m") ]);
   d119_err "D119 obj case sensitive"
     (d119_obj [ ("ProviderID", d119_str "p"); ("model", d119_str "m") ]);
   d119_err "D119 obj provider number"
     (d119_obj [ ("providerID", Json.Number "1"); ("model", d119_str "m") ]);
   d119_err "D119 obj model null"
     (d119_obj [ ("providerID", d119_str "p"); ("model", Json.Null) ]);
   d119_err "D119 obj provider empty"
     (d119_obj [ ("providerID", d119_str ""); ("model", d119_str "m") ]);
   d119_err "D119 obj provider slash"
     (d119_obj [ ("providerID", d119_str "a/b"); ("model", d119_str "m") ]);
   d119_err "D119 obj provider hash"
     (d119_obj [ ("providerID", d119_str "a#b"); ("model", d119_str "m") ]);
   d119_err "D119 obj model empty"
     (d119_obj [ ("providerID", d119_str "p"); ("model", d119_str "") ]);
   d119_err "D119 obj variant null"
     (d119_obj
        [
          ("providerID", d119_str "p");
          ("model", d119_str "m");
          ("variant", Json.Null);
        ]);
   d119_err "D119 obj variant number"
     (d119_obj
        [
          ("providerID", d119_str "p");
          ("model", d119_str "m");
          ("variant", Json.Number "2");
        ]);
   d119_err "D119 obj variant empty"
     (d119_obj
        [
          ("providerID", d119_str "p");
          ("model", d119_str "m");
          ("variant", d119_str "");
        ]);
   d119_err "D119 obj variant hash"
     (d119_obj
        [
          ("providerID", d119_str "p");
          ("model", d119_str "m");
          ("variant", d119_str "v#w");
        ]));

  (* D120 Command_service remainder (self-select, relay down):
     empty-service and empty-name boundaries, in-place replacement
     position among siblings, case/whitespace-distinct names,
     transform accumulation and escaped editor, verbatim invocation,
     error command field with empty/unicode messages, exception
     propagation from callback and execute, re-entrant add/replace
     during execute, service independence. Basic get/execute,
     single replace and error tag/message are in
     test_ut_core3/core19; slice_a had zero Command_service refs. *)
  (let d120_inv : Command_service.invocation =
     {
       session_id = "ses_d120";
       prompt_text = "p";
       prompt_files = [ "a"; "b" ];
       delivery = "queue";
     }
   in
   let d120_def name description execute : Command_service.definition =
     { name; description; execute }
   in
   let d120_info name description : Command_service.info =
     { name; description }
   in
   let d120_ok _ = Ok () in
   (* empty service *)
   let s = Command_service.create () in
   check "D120 empty list" (Command_service.list s = []);
   check "D120 empty get" (Command_service.get s "goal" = None);
   check "D120 empty get empty-name" (Command_service.get s "" = None);
   (match Command_service.execute s ~name:"goal" d120_inv with
    | Error (Command_service.Not_found { command; message }) ->
        check "D120 notfound command" (command = "goal");
        check "D120 notfound message" (message = "Command not found: goal")
    | _ -> check "D120 notfound shape" false);
   (match Command_service.execute s ~name:"" d120_inv with
    | Error e ->
        check "D120 notfound empty tag"
          (Command_service.error_tag e = "Command.NotFoundError");
        check "D120 notfound empty message"
          (Command_service.error_message e = "Command not found: ")
    | Ok () -> check "D120 notfound empty shape" false);
   (* order, in-place replacement position, description flips *)
   let s = Command_service.create () in
   Command_service.transform s (fun editor ->
       editor.add (d120_def "a" (Some "A") d120_ok);
       editor.add (d120_def "b" None d120_ok);
       editor.add (d120_def "c" (Some "C") d120_ok));
   check "D120 order"
     (Command_service.list s
      = [ d120_info "a" (Some "A"); d120_info "b" None; d120_info "c" (Some "C") ]);
   Command_service.transform s (fun editor ->
       editor.add (d120_def "b" (Some "B2") (fun _ -> Error "b2")));
   check "D120 replace keeps position"
     (Command_service.list s
      = [
          d120_info "a" (Some "A");
          d120_info "b" (Some "B2");
          d120_info "c" (Some "C");
        ]);
   (match Command_service.execute s ~name:"b" d120_inv with
    | Error (Command_service.Execution { command; message }) ->
        check "D120 replaced execute runs" (command = "b" && message = "b2")
    | _ -> check "D120 replaced execute shape" false);
   Command_service.transform s (fun editor ->
       editor.add (d120_def "b" None d120_ok);
       editor.add (d120_def "b" (Some "B3") d120_ok));
   check "D120 triple replace last wins"
     (Command_service.get s "b" = Some (d120_info "b" (Some "B3")));
   check "D120 triple replace no dup"
     (List.length (Command_service.list s) = 3);
   (* case and whitespace are distinct names, no validation *)
   let s = Command_service.create () in
   Command_service.transform s (fun editor ->
       editor.add (d120_def "goal" None d120_ok);
       editor.add (d120_def "Goal" None d120_ok);
       editor.add (d120_def " goal" None d120_ok);
       editor.add (d120_def "" (Some "empty") d120_ok));
   check "D120 distinct names count"
     (List.length (Command_service.list s) = 4);
   check "D120 get case miss" (Command_service.get s "GOAL" = None);
   check "D120 get empty-name def"
     (Command_service.get s "" = Some (d120_info "" (Some "empty")));
   check "D120 execute empty-name def"
     (Command_service.execute s ~name:"" d120_inv = Ok ());
   check "D120 get trailing space miss"
     (Command_service.get s "goal " = None);
   (* escaped editor still registers after transform returns *)
   let s = Command_service.create () in
   let escaped = ref None in
   Command_service.transform s (fun editor -> escaped := Some editor);
   (match !escaped with
    | Some editor -> editor.add (d120_def "late-editor" None d120_ok)
    | None -> check "D120 editor captured" false);
   check "D120 escaped editor add"
     (Command_service.get s "late-editor"
      = Some (d120_info "late-editor" None));
   (* verbatim invocation, once per execute; not-found calls nothing *)
   let s = Command_service.create () in
   let calls = ref [] in
   Command_service.transform s (fun editor ->
       editor.add
         (d120_def "rec" None (fun inv ->
              calls := inv :: !calls;
              Ok ())));
   check "D120 rec ok1"
     (Command_service.execute s ~name:"rec" d120_inv = Ok ());
   check "D120 rec ok2"
     (Command_service.execute s ~name:"rec" d120_inv = Ok ());
   ignore (Command_service.execute s ~name:"nope" d120_inv);
   check "D120 invocation verbatim twice" (!calls = [ d120_inv; d120_inv ]);
   (* error messages: empty and unicode preserved verbatim *)
   let s = Command_service.create () in
   Command_service.transform s (fun editor ->
       editor.add (d120_def "e1" None (fun _ -> Error ""));
       editor.add (d120_def "e2" None (fun _ -> Error "失败: x")));
   (match Command_service.execute s ~name:"e1" d120_inv with
    | Error e ->
        check "D120 empty error message"
          (Command_service.error_message e = ""
           && Command_service.error_tag e = "Command.ExecutionError")
    | Ok () -> check "D120 empty error shape" false);
   (match Command_service.execute s ~name:"e2" d120_inv with
    | Error (Command_service.Execution { command; message }) ->
        check "D120 unicode error" (command = "e2" && message = "失败: x")
    | _ -> check "D120 unicode error shape" false);
   (* exceptions propagate; earlier adds in a failing transform persist *)
   let s = Command_service.create () in
   Command_service.transform s (fun editor ->
       editor.add
         (d120_def "boom" None (fun _ -> failwith "kaboom")));
   check "D120 execute exception propagates"
     (try
        ignore (Command_service.execute s ~name:"boom" d120_inv);
        false
      with Failure msg -> msg = "kaboom");
   check "D120 transform exception propagates"
     (try
        Command_service.transform s (fun editor ->
            editor.add (d120_def "kept" None d120_ok);
            (failwith "tx" : unit));
        false
      with Failure msg -> msg = "tx");
   check "D120 add before transform exception kept"
     (Command_service.get s "kept" = Some (d120_info "kept" None));
   (* re-entrant add and self-replace during execute *)
   let s = Command_service.create () in
   Command_service.transform s (fun editor ->
       editor.add
         (d120_def "self" (Some "v1") (fun _ ->
              Command_service.transform s (fun editor2 ->
                  editor2.add (d120_def "spawned" None d120_ok);
                  editor2.add
                    (d120_def "self" (Some "v2") (fun _ -> Error "v2")));
              Ok ())));
   check "D120 reentrant first call ok"
     (Command_service.execute s ~name:"self" d120_inv = Ok ());
   check "D120 reentrant spawned"
     (Command_service.get s "spawned" = Some (d120_info "spawned" None));
   check "D120 reentrant self replaced in place"
     (Command_service.list s
      = [ d120_info "self" (Some "v2"); d120_info "spawned" None ]);
   (match Command_service.execute s ~name:"self" d120_inv with
    | Error e -> check "D120 reentrant second call v2"
          (Command_service.error_message e = "v2")
    | Ok () -> check "D120 reentrant second shape" false);
   (* services are independent *)
   let s1 = Command_service.create () in
   let s2 = Command_service.create () in
   Command_service.transform s1 (fun editor ->
       editor.add (d120_def "only1" None d120_ok));
   check "D120 service independence"
     (Command_service.get s2 "only1" = None
      && Command_service.list s2 = []));


  (* D121 Private_executable install/validate boundary
     (self-select, relay down): modes, chmod repair, win32 suffix,
     verbatim version/name, sha separation, empty/binary bytes,
     read/embedded failure leaves no dest, short/empty/uppercase
     sha, file/symlink root, symlink/dir destination,
     replace_invalid semantics. Basic install/reuse/corrupt/
     embedded are in test_ut_core5/core14; slice_a had zero
     Private_executable refs. *)
  (
   let d121_base =
     Filename.concat (Filename.get_temp_dir_name ())
       (Printf.sprintf "d121-xhj1359-%d" (Unix.getpid ())) in
   let d121_read_file p =
     let c = open_in_bin p in
     let s = really_input_string c (in_channel_length c) in
     close_in c; s in
   let d121_write_file p s =
     let c = open_out_bin p in
     output_string c s; close_out c in
   let d121_perm p = (Unix.stat p).Unix.st_perm land 0o777 in
   let d121_fails_with frag f =
     match f () with
     | _ -> false
     | exception Failure m ->
         let rec sub i =
           i + String.length frag <= String.length m
           && (String.sub m i (String.length frag) = frag || sub (i + 1))
         in
         sub 0
     | exception _ -> false in
     (* sha256 known vectors *)
     check "D121 sha empty"
       (Private_executable.sha256 ""
        = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
     check "D121 sha abc"
       (Private_executable.sha256 "abc"
        = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
     let bytes = "#!/bin/sh\necho hi\n" in
     let digest = Private_executable.sha256 bytes in
     (* nested root creation + modes *)
     let root = Filename.concat (Filename.concat d121_base "a/b") "root" in
     let dest =
       Private_executable.install ~root ~name:"tool" ~version:"2.0"
         ~sha256:digest ~read:(fun () -> bytes) ()
     in
     check "D121 dest path"
       (dest
        = Filename.concat
            (Filename.concat root ("2.0-" ^ String.sub digest 0 16))
            "tool");
     check "D121 root mode 700" (d121_perm root = 0o700);
     check "D121 dir mode 700" (d121_perm (Filename.dirname dest) = 0o700);
     check "D121 file mode 755" (d121_perm dest = 0o755);
     check "D121 content" (d121_read_file dest = bytes);
     check "D121 no tmp left"
       (Array.to_list (Sys.readdir (Filename.dirname dest)) = [ "tool" ]);
     (* chmod repair on reuse: loosen dir, tighten file *)
     Unix.chmod root 0o755;
     Unix.chmod (Filename.dirname dest) 0o751;
     Unix.chmod dest 0o600;
     let dest2 =
       Private_executable.install ~root ~name:"tool" ~version:"2.0"
         ~sha256:digest ~read:(fun () -> failwith "must not read") ()
     in
     check "D121 reuse same" (dest2 = dest);
     check "D121 root mode repaired" (d121_perm root = 0o700);
     check "D121 dir mode repaired" (d121_perm (Filename.dirname dest) = 0o700);
     check "D121 file mode repaired" (d121_perm dest = 0o755);
     (* win32 extension, other platforms verbatim *)
     let wroot = Filename.concat d121_base "win" in
     let wdest =
       Private_executable.install ~platform:"win32" ~root:wroot ~name:"tool"
         ~version:"2.0" ~sha256:digest ~read:(fun () -> bytes) ()
     in
     check "D121 win32 exe" (Filename.basename wdest = "tool.exe");
     let lroot = Filename.concat d121_base "lin" in
     let ldest =
       Private_executable.install ~platform:"darwin" ~root:lroot ~name:"tool"
         ~version:"2.0" ~sha256:digest ~read:(fun () -> bytes) ()
     in
     check "D121 darwin no exe" (Filename.basename ldest = "tool");
     (* version/name verbatim with spaces and unicode *)
     let vroot = Filename.concat d121_base "verb" in
     let vdest =
       Private_executable.install ~root:vroot ~name:"my tool \xc3\xa9"
         ~version:"v 1 beta" ~sha256:digest ~read:(fun () -> bytes) ()
     in
     check "D121 verbatim name" (Filename.basename vdest = "my tool \xc3\xa9");
     check "D121 verbatim version dir"
       (Filename.basename (Filename.dirname vdest)
        = "v 1 beta-" ^ String.sub digest 0 16);
     (* different version / different sha: separate dirs *)
     let other = "other bytes" in
     let odigest = Private_executable.sha256 other in
     let d_v3 =
       Private_executable.install ~root ~name:"tool" ~version:"3.0"
         ~sha256:digest ~read:(fun () -> bytes) ()
     in
     check "D121 version separates" (Filename.dirname d_v3 <> Filename.dirname dest);
     let d_sha =
       Private_executable.install ~root ~name:"tool" ~version:"2.0"
         ~sha256:odigest ~read:(fun () -> other) ()
     in
     check "D121 sha separates" (Filename.dirname d_sha <> Filename.dirname dest);
     check "D121 sha content" (d121_read_file d_sha = other);
     (* empty and binary bytes *)
     let eroot = Filename.concat d121_base "empty" in
     let edest =
       Private_executable.install ~root:eroot ~name:"e" ~version:"1"
         ~sha256:(Private_executable.sha256 "") ~read:(fun () -> "") ()
     in
     check "D121 empty bytes" (d121_read_file edest = "" && d121_perm edest = 0o755);
     let bin = String.init 256 Char.chr in
     let broot = Filename.concat d121_base "bin" in
     let bdest =
       Private_executable.install ~root:broot ~name:"b" ~version:"1"
         ~sha256:(Private_executable.sha256 bin) ~read:(fun () -> bin) ()
     in
     check "D121 binary bytes" (d121_read_file bdest = bin);
     (* read exception propagates, no destination left *)
     let rroot = Filename.concat d121_base "readfail" in
     check "D121 read exn propagates"
       (match
          Private_executable.install ~root:rroot ~name:"tool" ~version:"1"
            ~sha256:digest ~read:(fun () -> failwith "boom") ()
        with
        | _ -> false
        | exception Failure m -> m = "boom");
     check "D121 read fail no dest"
       (not
          (Sys.file_exists
             (Filename.concat
                (Filename.concat rroot ("1-" ^ String.sub digest 0 16))
                "tool")));
     (* embedded mismatch leaves no dest *)
     let mroot = Filename.concat d121_base "mismatch" in
     check "D121 embedded mismatch"
       (d121_fails_with "Embedded tool checksum mismatch" (fun () ->
            Private_executable.install ~root:mroot ~name:"tool" ~version:"1"
              ~sha256:digest ~read:(fun () -> "nope") ()));
     check "D121 mismatch no dest"
       (not
          (Sys.file_exists
             (Filename.concat
                (Filename.concat mroot ("1-" ^ String.sub digest 0 16))
                "tool")));
     (* short / empty expected sha: dir suffix is whole string, then
        embedded check fails against real digest *)
     let sroot = Filename.concat d121_base "short" in
     check "D121 short sha embedded mismatch"
       (d121_fails_with "Embedded tool checksum mismatch" (fun () ->
            Private_executable.install ~root:sroot ~name:"tool" ~version:"1"
              ~sha256:"abc123" ~read:(fun () -> bytes) ()));
     check "D121 short sha dir created"
       (Sys.file_exists (Filename.concat sroot "1-abc123"));
     let zroot = Filename.concat d121_base "zerosha" in
     check "D121 empty sha embedded mismatch"
       (d121_fails_with "Embedded tool checksum mismatch" (fun () ->
            Private_executable.install ~root:zroot ~name:"tool" ~version:"1"
              ~sha256:"" ~read:(fun () -> bytes) ()));
     check "D121 empty sha dir" (Sys.file_exists (Filename.concat zroot "1-"));
     (* uppercase digest never matches lowercase computed *)
     let uroot = Filename.concat d121_base "upper" in
     check "D121 uppercase sha mismatch"
       (d121_fails_with "Embedded tool checksum mismatch" (fun () ->
            Private_executable.install ~root:uroot ~name:"tool" ~version:"1"
              ~sha256:(String.uppercase_ascii digest) ~read:(fun () -> bytes)
              ()));
     (* root is a regular file / symlink: unsafe directory *)
     let froot = Filename.concat d121_base "fileroot" in
     d121_write_file froot "x";
     check "D121 file root unsafe"
       (d121_fails_with "Unsafe tool directory" (fun () ->
            Private_executable.install ~root:froot ~name:"tool" ~version:"1"
              ~sha256:digest ~read:(fun () -> bytes) ()));
     let realdir = Filename.concat d121_base "realdir" in
     Unix.mkdir realdir 0o755;
     let linkroot = Filename.concat d121_base "linkroot" in
     Unix.symlink realdir linkroot;
     check "D121 symlink root unsafe"
       (d121_fails_with "Unsafe tool directory" (fun () ->
            Private_executable.install ~root:linkroot ~name:"tool" ~version:"1"
              ~sha256:digest ~read:(fun () -> bytes) ()));
     (* destination is a symlink: unsafe executable; replace_invalid
        replaces the link itself, target untouched *)
     let droot = Filename.concat d121_base "destlink" in
     let ddest =
       Private_executable.install ~root:droot ~name:"tool" ~version:"1"
         ~sha256:digest ~read:(fun () -> bytes) ()
     in
     let target = Filename.concat d121_base "target" in
     d121_write_file target "victim";
     Sys.remove ddest;
     Unix.symlink target ddest;
     check "D121 symlink dest unsafe"
       (d121_fails_with "Unsafe tool executable" (fun () ->
            Private_executable.install ~root:droot ~name:"tool" ~version:"1"
              ~sha256:digest ~read:(fun () -> bytes) ()));
     let ddest2 =
       Private_executable.install ~replace_invalid:true ~root:droot
         ~name:"tool" ~version:"1" ~sha256:digest ~read:(fun () -> bytes) ()
     in
     check "D121 replace_invalid relinks" (ddest2 = ddest && d121_read_file ddest = bytes);
     check "D121 symlink target untouched" (d121_read_file target = "victim");
     check "D121 dest now regular"
       ((Unix.lstat ddest).Unix.st_kind = Unix.S_REG);
     (* destination is a directory *)
     let groot = Filename.concat d121_base "destdir" in
     let gdest =
       Private_executable.install ~root:groot ~name:"tool" ~version:"1"
         ~sha256:digest ~read:(fun () -> bytes) ()
     in
     Sys.remove gdest;
     Unix.mkdir gdest 0o755;
     check "D121 dir dest unsafe"
       (d121_fails_with "Unsafe tool executable" (fun () ->
            Private_executable.install ~root:groot ~name:"tool" ~version:"1"
              ~sha256:digest ~read:(fun () -> bytes) ()));
     (* corrupt cache + replace_invalid + bad embedded: embedded
        mismatch, corrupt cache kept *)
     let croot = Filename.concat d121_base "corrupt" in
     let cdest =
       Private_executable.install ~root:croot ~name:"tool" ~version:"1"
         ~sha256:digest ~read:(fun () -> bytes) ()
     in
     d121_write_file cdest "corrupt";
     check "D121 corrupt cached mismatch"
       (d121_fails_with "Cached tool checksum mismatch" (fun () ->
            Private_executable.install ~root:croot ~name:"tool" ~version:"1"
              ~sha256:digest ~read:(fun () -> bytes) ()));
     check "D121 replace_invalid bad embedded"
       (d121_fails_with "Embedded tool checksum mismatch" (fun () ->
            Private_executable.install ~replace_invalid:true ~root:croot
              ~name:"tool" ~version:"1" ~sha256:digest
              ~read:(fun () -> "nope") ()));
     check "D121 corrupt kept after bad embedded" (d121_read_file cdest = "corrupt");
     check "D121 replace_invalid repairs"
       (Private_executable.install ~replace_invalid:true ~root:croot
          ~name:"tool" ~version:"1" ~sha256:digest ~read:(fun () -> bytes) ()
        = cdest
       && d121_read_file cdest = bytes);
     (* truncated cache (prefix of correct bytes) is mismatch *)
     d121_write_file cdest (String.sub bytes 0 5);
     check "D121 truncated cached mismatch"
       (d121_fails_with "Cached tool checksum mismatch" (fun () ->
            Private_executable.install ~root:croot ~name:"tool" ~version:"1"
              ~sha256:digest ~read:(fun () -> bytes) ())););
  (* D122 Session_execution hooks/interrupt/owner boundary
     (self-select, relay down): deleted/settle hook order,
     duplicate hooks, exception isolation, late registration,
     interrupt idempotence and preservation across coalesced
     begin/Adopted/Reentry/Busy, owner thread distinction,
     await_idle wake, bare-prefix/unicode/case-distinct ids, unknown
     finish/interrupt no-ops. Basic begin/claim/interrupt are in
     test_ctx3/par58/srvfix/ut_core22/23; slice_a had zero
     Session_execution refs. Hooks guard on the d122- prefix so
     later sections are unaffected. *)
  (let module SE = Session_execution in
   let d122_prefixed id =
     String.length id >= 5 && String.sub id 0 5 = "d122-" in
   (* deleted hooks: order, duplicates, exception isolation *)
   let deleted = ref [] in
   let record tag id =
     if d122_prefixed id then deleted := !deleted @ [ (tag, id) ] in
   SE.on_deleted (record "h1");
   SE.on_deleted (fun id ->
       if d122_prefixed id then failwith "d122 hook boom");
   SE.on_deleted (record "h2");
   SE.on_deleted (record "h1");
   SE.notify_deleted "d122-del";
   check "D122 deleted hook order/dup/exception"
     (!deleted
      = [ ("h1", "d122-del"); ("h2", "d122-del"); ("h1", "d122-del") ]);
   SE.notify_deleted "d122-unknown";
   check "D122 deleted fires for unknown id"
     (List.length !deleted = 6
      && List.nth !deleted 3 = ("h1", "d122-unknown"));
   (* late registration: only fires after registering *)
   let late = ref 0 in
   SE.notify_deleted "d122-late";
   SE.on_deleted (fun id -> if id = "d122-late" then incr late);
   check "D122 late hook not retroactive" (!late = 0);
   SE.notify_deleted "d122-late";
   check "D122 late hook fires once" (!late = 1);
   (* settle hooks: same discipline, independent list *)
   let settled = ref [] in
   SE.on_settle_asks (fun id ->
       if d122_prefixed id then settled := !settled @ [ ("s1", id) ]);
   SE.on_settle_asks (fun id ->
       if d122_prefixed id then failwith "d122 settle boom");
   SE.on_settle_asks (fun id ->
       if d122_prefixed id then settled := !settled @ [ ("s2", id) ]);
   SE.settle_asks "d122-settle";
   check "D122 settle hook order/exception"
     (!settled = [ ("s1", "d122-settle"); ("s2", "d122-settle") ]);
   check "D122 settle does not fire deleted"
     (List.for_all (fun (_, id) -> id <> "d122-settle") !deleted);
   SE.notify_deleted "d122-settle";
   check "D122 deleted does not fire settle"
     (List.length !settled = 2);
   (* unknown session no-ops *)
   check "D122 interrupt unknown false" (not (SE.interrupt "d122-none"));
   check "D122 is_interrupted unknown false"
     (not (SE.is_interrupted "d122-none"));
   check "D122 is_active unknown false" (not (SE.is_active "d122-none"));
   check "D122 is_owner unknown false" (not (SE.is_owner "d122-none"));
   SE.finish_drain "d122-none";
   SE.finish_drain "d122-none";
   check "D122 finish unknown no-op" (not (SE.is_active "d122-none"));
   SE.await_idle "d122-none";
   check "D122 await_idle unknown returns" true;
   (* interrupt lifecycle across coalescing paths *)
   check "D122 begin a" (SE.begin_drain "d122-a");
   check "D122 a active/owner"
     (SE.is_active "d122-a" && SE.is_owner "d122-a");
   check "D122 active contains a" (List.mem "d122-a" (SE.active ()));
   check "D122 interrupt a" (SE.interrupt "d122-a");
   check "D122 interrupt a idempotent" (SE.interrupt "d122-a");
   check "D122 a interrupted" (SE.is_interrupted "d122-a");
   check "D122 coalesced begin false" (not (SE.begin_drain "d122-a"));
   check "D122 coalesced begin keeps interrupt"
     (SE.is_interrupted "d122-a");
   check "D122 claim Adopted" (SE.claim_drain "d122-a" = SE.Adopted);
   check "D122 Adopted keeps interrupt" (SE.is_interrupted "d122-a");
   check "D122 claim Reentry" (SE.claim_drain "d122-a" = SE.Reentry);
   check "D122 Reentry keeps interrupt" (SE.is_interrupted "d122-a");
   let busy = ref None in
   let owner_elsewhere = ref None in
   let t =
     Thread.create
       (fun () ->
         busy := Some (SE.claim_drain "d122-a");
         owner_elsewhere := Some (SE.is_owner "d122-a"))
       ()
   in
   Thread.join t;
   check "D122 other thread Busy" (!busy = Some SE.Busy);
   check "D122 other thread not owner" (!owner_elsewhere = Some false);
   check "D122 Busy keeps interrupt" (SE.is_interrupted "d122-a");
   SE.finish_drain "d122-a";
   check "D122 finish clears active/interrupt"
     (not (SE.is_active "d122-a") && not (SE.is_interrupted "d122-a"));
   check "D122 interrupt after finish false"
     (not (SE.interrupt "d122-a"));
   check "D122 active drops a" (not (List.mem "d122-a" (SE.active ())));
   (* fresh begin after finish starts uninterrupted *)
   check "D122 rebegin a" (SE.begin_drain "d122-a");
   check "D122 rebegin not interrupted" (not (SE.is_interrupted "d122-a"));
   SE.finish_drain "d122-a";
   (* adoption by another thread transfers ownership *)
   check "D122 begin b" (SE.begin_drain "d122-b");
   let adopted = ref None in
   let reentry = ref None in
   let t2 =
     Thread.create
       (fun () ->
         adopted := Some (SE.claim_drain "d122-b");
         reentry := Some (SE.claim_drain "d122-b"))
       ()
   in
   Thread.join t2;
   check "D122 other thread Adopted/Reentry"
     (!adopted = Some SE.Adopted && !reentry = Some SE.Reentry);
   check "D122 adopter owns, main does not" (not (SE.is_owner "d122-b"));
   check "D122 main Busy after adoption"
     (SE.claim_drain "d122-b" = SE.Busy);
   SE.finish_drain "d122-b";
   check "D122 any thread may finish" (not (SE.is_active "d122-b"));
   (* await_idle blocks until finish, other sessions unaffected *)
   check "D122 begin c" (SE.begin_drain "d122-c");
   SE.await_idle "d122-other";
   check "D122 await other not blocked" true;
   let woke = ref false in
   let t3 =
     Thread.create
       (fun () ->
         SE.await_idle "d122-c";
         woke := true)
       ()
   in
   Thread.delay 0.05;
   check "D122 await c still blocked" (not !woke);
   SE.finish_drain "d122-other";
   Thread.delay 0.05;
   check "D122 finish other does not wake c" (not !woke);
   SE.finish_drain "d122-c";
   Thread.join t3;
   check "D122 await c wakes on finish" !woke;
   (* id identity: empty, unicode, case, whitespace distinct *)
   check "D122 begin bare-prefix id" (SE.begin_drain "d122-");
   check "D122 begin unicode id" (SE.begin_drain "d122-\228\184\173\230\150\135");
   check "D122 begin case id" (SE.begin_drain "D122-A");
   check "D122 begin lower id" (SE.begin_drain "d122-a");
   check "D122 begin space id" (SE.begin_drain "d122-a ");
   let ours =
     List.filter
       (fun id -> d122_prefixed id || id = "D122-A")
       (SE.active ())
     |> List.sort String.compare in
   check "D122 active exact id set"
     (ours
      = List.sort String.compare
          [ "d122-"; "D122-A"; "d122-a"; "d122-a ";
            "d122-\228\184\173\230\150\135" ]);
   check "D122 interrupt bare-prefix id" (SE.interrupt "d122-");
   check "D122 interrupt does not leak"
     (not (SE.is_interrupted "d122-a"));
   List.iter SE.finish_drain
     [ "d122-"; "D122-A"; "d122-a"; "d122-a ";
       "d122-\228\184\173\230\150\135" ];
   check "D122 all finished"
     (List.for_all
        (fun id -> not (SE.is_active id))
        [ "d122-"; "D122-A"; "d122-a"; "d122-a " ]));
  (* D123 Completions normalize/alias/script/message boundary
     (self-select, relay down): exact-match normalization (case,
     whitespace, NUL, unicode all rejected), alias script physical
     identity, pairwise-distinct scripts with pinned lengths and
     headers, invalid_message %S escaping, missing_message shape.
     Basic shells/script/lengths are in test_completions; slice_a
     had zero Completions refs. *)
  (let module C = Completions in
   let d123_contains hay needle =
     let m = String.length needle and h = String.length hay in
     let rec go i =
       i + m <= h && (String.sub hay i m = needle || go (i + 1))
     in
     m = 0 || go 0
   in
   check "D123 shells exact order"
     (C.shells = [ "bash"; "zsh"; "fish"; "powershell"; "sh"; "pwsh" ]);
   check "D123 shells no duplicates"
     (List.length (List.sort_uniq String.compare C.shells) = 6);
   check "D123 every shell normalizes"
     (List.for_all (fun s -> C.normalize s <> None) C.shells);
   check "D123 alias sh" (C.normalize "sh" = Some "bash");
   check "D123 alias pwsh" (C.normalize "pwsh" = Some "powershell");
   check "D123 normalize exact-match only"
     (List.for_all
        (fun s -> C.normalize s = None)
        [ ""; " bash"; "bash "; "Bash"; "BASH"; "SH"; "PowerShell";
          "PWSH"; "pwsh\n"; "ba sh"; "bash\000"; "zsh\t"; "fish\r";
          "powershell\228\184\173"; "sh "; " pwsh"; "bourne"; "cmd";
          "nu"; "elvish" ]);
   let d123_get s =
     match C.script s with Some x -> x | None -> failwith ("d123 " ^ s)
   in
   let bash = d123_get "bash" in
   let zsh = d123_get "zsh" in
   let fish = d123_get "fish" in
   let ps = d123_get "powershell" in
   check "D123 script sh physical identity" (d123_get "sh" == bash);
   check "D123 script pwsh physical identity" (d123_get "pwsh" == ps);
   check "D123 script repeat physical identity"
     (d123_get "bash" == bash && d123_get "zsh" == zsh
     && d123_get "fish" == fish && d123_get "powershell" == ps);
   check "D123 script lengths pinned"
     (String.length bash = 33080 && String.length zsh = 22725
     && String.length fish = 54981 && String.length ps = 33654);
   check "D123 scripts pairwise distinct"
     (List.length (List.sort_uniq String.compare [ bash; zsh; fish; ps ])
      = 4);
   check "D123 scripts substantial opencode"
     (List.for_all
        (fun s -> String.length s > 1000 && d123_contains s "opencode")
        [ bash; zsh; fish; ps ]);
   check "D123 bash header"
     (d123_contains bash "Static completion script for Bash"
     && d123_contains bash "###-begin-opencode-completions-###");
   check "D123 zsh compdef" (d123_contains zsh "#compdef opencode");
   check "D123 fish header"
     (d123_contains fish "Static completion script for Fish"
     && d123_contains fish "###-begin-opencode-completions-###");
   check "D123 powershell header"
     (d123_contains ps "Static completion script for PowerShell"
     && d123_contains ps "###-begin-opencode-completions-###");
   check "D123 script invalid none"
     (List.for_all
        (fun s -> C.script s = None)
        [ ""; "tcsh"; "BASH"; " bash"; "bash "; "cmd"; "sh\n"; "PWSH" ]);
   check "D123 invalid plain"
     (C.invalid_message "tcsh"
      = "Invalid value for flag --completions: \"tcsh\". Expected: \
         \"bash\" | \"zsh\" | \"fish\" | \"powershell\" | \"sh\" | \
         \"pwsh\"");
   check "D123 invalid empty"
     (d123_contains (C.invalid_message "") ": \"\". Expected:");
   check "D123 invalid quote escaped"
     (d123_contains (C.invalid_message "a\"b") "\"a\\\"b\"");
   check "D123 invalid backslash escaped"
     (d123_contains (C.invalid_message "a\\b") "\"a\\\\b\"");
   check "D123 invalid newline escaped"
     (d123_contains (C.invalid_message "a\nb") "\"a\\nb\""
     && not (d123_contains (C.invalid_message "a\nb") "a\nb"));
   check "D123 invalid tab escaped"
     (d123_contains (C.invalid_message "a\tb") "\"a\\tb\"");
   check "D123 invalid nul escaped"
     (d123_contains (C.invalid_message "a\000b") "\"a\\000b\"");
   check "D123 invalid high byte escaped"
     (d123_contains (C.invalid_message "\228") "\"\\228\"");
   check "D123 invalid deterministic"
     (C.invalid_message "x" = C.invalid_message "x");
   check "D123 missing exact"
     (C.missing_message
      = "Missing value for flag --completions. Expected: bash | zsh | \
         fish | powershell | sh | pwsh");
   check "D123 missing no quotes"
     (not (d123_contains C.missing_message "\"")));
  (* D124 Jsonc_edit modify/remove boundary (self-select, relay
     down; basic plugins modify in test_cli10, zero slice_a refs):
     empty path / non-object / unclosed / missing colon are None,
     duplicate keys last-wins, comments and formatting outside the
     edited span survive, nested creation and non-object
     intermediate replacement, remove line/comma pruning and
     absent-is-unchanged. Exact strings probed against
     lib/jsonc_edit.ml verbatim with a Json stub matching
     lib/json.ml to_string. *)
  (let module E = Jsonc_edit in
   check "D124 modify empty path"
     (E.modify "{}" [] (Json.Number "1") = None);
   check "D124 modify array doc"
     (E.modify "[]" [ "a" ] (Json.Number "1") = None);
   check "D124 modify empty doc"
     (E.modify "" [ "a" ] (Json.Number "1") = None);
   check "D124 modify unclosed"
     (E.modify "{\"a\": 1" [ "a" ] (Json.Number "2") = None);
   check "D124 modify no colon"
     (E.modify "{\"a\" 1}" [ "a" ] (Json.Number "2") = None);
   check "D124 add empty object"
     (E.modify "{}" [ "a" ] (Json.Number "1")
      = Some "{\n  \"a\": 1\n}");
   check "D124 add comment-only object"
     (E.modify "{ /* c */ }" [ "a" ] (Json.Number "1")
      = Some "{ /* c */ \n  \"a\": 1\n}");
   check "D124 add compact"
     (E.modify "{\"a\":1}" [ "b" ] (Json.Bool true)
      = Some "{\"a\":1,\n  \"b\": true\n}");
   check "D124 add trailing comma"
     (E.modify "{\n  \"a\": 1,\n}\n" [ "b" ] (Json.Bool true)
      = Some "{\n  \"a\": 1,\n\n  \"b\": true,}\n");
   check "D124 replace keeps comment"
     (E.modify "{\n  // keep\n  \"a\": 1\n}\n" [ "a" ] (Json.String "x")
      = Some "{\n  // keep\n  \"a\": \"x\"\n}\n");
   check "D124 duplicate modify last wins"
     (E.modify "{\"a\":1,\"a\":2}" [ "a" ] (Json.Number "9")
      = Some "{\"a\":1,\"a\":9}");
   check "D124 nested create"
     (E.modify "{}" [ "a"; "b" ] (Json.Number "2")
      = Some "{\n  \"a\": {\n    \"b\": 2\n  }\n}");
   check "D124 nested insert"
     (E.modify "{\n  \"a\": {\n    \"x\": 1\n  }\n}\n" [ "a"; "b" ]
        (Json.Number "2")
      = Some "{\n  \"a\": {\n    \"x\": 1\n  ,\n    \"b\": 2\n  }\n}\n");
   check "D124 non-object intermediate replaced"
     (E.modify "{\"a\": 5}" [ "a"; "b" ] (Json.Number "2")
      = Some "{\"a\": {\n    \"b\": 2\n  }}");
   check "D124 empty array value"
     (E.modify "{}" [ "a" ] (Json.Array [])
      = Some "{\n  \"a\": []\n}");
   check "D124 empty object value"
     (E.modify "{}" [ "a" ] (Json.Object [])
      = Some "{\n  \"a\": {}\n}");
   check "D124 nested array format"
     (E.modify "{}" [ "a" ]
        (Json.Array
           [ Json.Array [ Json.Number "1" ];
             Json.Object [ ("k", Json.Null) ] ])
      = Some
          "{\n  \"a\": [\n    [\n      1\n    ],\n    {\n      \"k\": \
           null\n    }\n  ]\n}");
   check "D124 key escape on insert"
     (E.modify "{}" [ "a\"b" ] (Json.Number "1")
      = Some "{\n  \"a\\\"b\": 1\n}");
   check "D124 escaped key matches"
     (E.modify "{\"a\\\"b\": 1}" [ "a\"b" ] (Json.Number "2")
      = Some "{\"a\\\"b\": 2}");
   check "D124 braces inside strings scanned"
     (E.modify "{\"a\": [\"}\", \"{\"], \"b\": 1}" [ "a" ]
        (Json.Number "0")
      = Some "{\"a\": 0, \"b\": 1}");
   check "D124 block comment skipped"
     (E.modify "{ /* \"a\": 9 */ \"a\": 1 }" [ "a" ] (Json.Number "2")
      = Some "{ /* \"a\": 9 */ \"a\": 2 }");
   check "D124 scalar null"
     (E.modify "{\"a\":1}" [ "a" ] Json.Null
      = Some "{\"a\":null}");
   check "D124 remove empty path" (E.remove "{}" [] = None);
   check "D124 remove array doc" (E.remove "[]" [ "a" ] = None);
   check "D124 remove unclosed"
     (E.remove "{\"a\": 1" [ "a" ] = None);
   check "D124 remove middle line"
     (E.remove "{\n  \"a\": 1,\n  \"b\": 2,\n  \"c\": 3\n}\n" [ "b" ]
      = Some "{\n  \"a\": 1,\n  \"c\": 3\n}\n");
   check "D124 remove last takes comma"
     (E.remove "{\n  \"a\": 1,\n  \"b\": 2\n}\n" [ "b" ]
      = Some "{\n  \"a\": 1\n}\n");
   check "D124 remove only property"
     (E.remove "{\n  \"a\": 1\n}\n" [ "a" ] = Some "{\n}\n");
   check "D124 remove absent unchanged"
     (E.remove "{\"a\":1}" [ "z" ] = Some "{\"a\":1}");
   check "D124 remove non-object intermediate unchanged"
     (E.remove "{\"a\":5}" [ "a"; "b" ] = Some "{\"a\":5}");
   check "D124 remove duplicate last only"
     (E.remove "{\"a\":1,\"a\":2}" [ "a" ] = Some "{\"a\":1}");
   check "D124 remove inline first"
     (E.remove "{\"a\":1,\"b\":2}" [ "a" ] = Some "{\"b\":2}");
   check "D124 remove nested"
     (E.remove "{\n  \"a\": {\n    \"b\": 2,\n    \"c\": 3\n  }\n}\n"
        [ "a"; "b" ]
      = Some "{\n  \"a\": {\n    \"c\": 3\n  }\n}\n");
   check "D124 remove keeps comment"
     (E.remove "{\n  // keep\n  \"a\": 1,\n  \"b\": 2\n}\n" [ "a" ]
      = Some "{\n  // keep\n  \"b\": 2\n}\n"));
  (* D125 Kv prefix_end boundary (self-select, relay down; Kv
     get/set/scan/lease in test_ut_core16, test_mcp2,
     test_server6, prefix_end itself zero direct refs): the scan
     upper bound increments the last code point below U+10FFFF,
     carrying left past trailing max code points, None when none
     is incrementable. Width crossings re-encode (U+007F, U+07FF,
     U+FFFF), the surrogate gap is not skipped, overlong and
     bad-continuation bytes decode leniently, a truncated
     sequence raises. Exact bytes probed against lib/kv.ml
     prefix_end verbatim. *)
  (let module K = Kv in
   check "D125 empty none" (K.prefix_end "" = None);
   check "D125 ascii" (K.prefix_end "a" = Some "b");
   check "D125 ascii tail" (K.prefix_end "ab" = Some "ac");
   check "D125 colon" (K.prefix_end "a:" = Some "a;");
   check "D125 z brace" (K.prefix_end "z" = Some "{");
   check "D125 del widens" (K.prefix_end "\127" = Some "\194\128");
   check "D125 a del widens" (K.prefix_end "a\127" = Some "a\194\128");
   check "D125 two byte" (K.prefix_end "\195\169" = Some "\195\170");
   check "D125 07ff widens"
     (K.prefix_end "\223\191" = Some "\224\160\128");
   check "D125 three byte"
     (K.prefix_end "\228\184\173" = Some "\228\184\174");
   check "D125 ffff widens"
     (K.prefix_end "\239\191\191" = Some "\240\144\128\128");
   check "D125 max none" (K.prefix_end "\244\143\191\191" = None);
   check "D125 carry past max"
     (K.prefix_end "a\244\143\191\191" = Some "b");
   check "D125 max max none"
     (K.prefix_end "\244\143\191\191\244\143\191\191" = None);
   check "D125 carry tail"
     (K.prefix_end "ab\244\143\191\191" = Some "ac");
   check "D125 surrogate not skipped"
     (K.prefix_end "\237\159\191" = Some "\237\160\128");
   check "D125 nul" (K.prefix_end "\000" = Some "\001");
   check "D125 a nul" (K.prefix_end "a\000" = Some "a\001");
   check "D125 overlong two" (K.prefix_end "\192\128" = Some "\001");
   check "D125 overlong three"
     (K.prefix_end "\224\128\128" = Some "\001");
   check "D125 bad continuation lenient"
     (K.prefix_end "\195(" = Some "\195\169");
   check "D125 above max none"
     (K.prefix_end "\244\144\128\128" = None);
   check "D125 truncated raises"
     (try
        ignore (K.prefix_end "\195");
        false
      with Invalid_argument _ -> true);
   check "D125 bound orders after prefix"
     (match K.prefix_end "ab" with
      | Some e -> "ab" < e && "ab\255\255" < e && e <= "ac"
      | None -> false);
   check "D125 bound orders after utf8 prefix"
     (match K.prefix_end "\228\184\173" with
      | Some e -> "\228\184\173x" < e
      | None -> false));
  (* D126 Ai_speech describe/mime/rate/provider/gemini/speed/usage
     boundary (self-select, relay down; Ai_speech zero direct test
     refs, used from generate_ops): mime table is exact-lowercase
     with octet-stream fallback, OpenAI native format wins and pcm
     pins s16le/24000/mono, Deepgram headerless encodings ride a
     default WAV container unless container=none (mulaw/alaw 8000,
     linear16 24000, explicit rate wins), rate= scan is
     case-insensitive substring, first wins, empty digits None,
     Google WAV base is case/space-insensitive and non-WAV keeps
     the mime verbatim, unknown routes pass through, gemini-3.8
     -tts needs dash-or-end, speed must be positive finite,
     usage header keeps trimmed non-negative finite only.
     Exact values probed against lib/ai_speech.ml verbatim. *)
  (let module S = Ai_speech in
   check "D126 mime wav" (S.mime_of_format "wav" = "audio/wav");
   check "D126 mime opus ogg" (S.mime_of_format "opus" = "audio/ogg");
   check "D126 mime mp3 mpeg" (S.mime_of_format "mp3" = "audio/mpeg");
   check "D126 mime unknown octet"
     (S.mime_of_format "ogg" = "application/octet-stream");
   check "D126 mime case octet"
     (S.mime_of_format "WAV" = "application/octet-stream");
   check "D126 openai default mp3"
     (let d = S.describe_openai ~format:None ~native_format:None in
      d.media_type = "audio/mpeg"
      && (match d.info with
          | Some i ->
              i.format = "mp3" && i.encoding = None
              && i.sample_rate = None && i.channels = None
          | None -> false));
   check "D126 openai native pcm wins"
     (let d =
        S.describe_openai ~format:(Some "wav") ~native_format:(Some "pcm")
      in
      d.media_type = "audio/pcm"
      && (match d.info with
          | Some i ->
              i.encoding = Some "pcm_s16le" && i.sample_rate = Some 24000
              && i.channels = Some 1
          | None -> false));
   check "D126 deepgram default mp3"
     ((S.describe_deepgram ~encoding:None ~container:None
         ~sample_rate:None)
        .media_type
      = "audio/mpeg");
   check "D126 deepgram linear16 wav container"
     (let d =
        S.describe_deepgram ~encoding:(Some "linear16") ~container:None
          ~sample_rate:None
      in
      d.media_type = "audio/wav"
      && (match d.info with
          | Some i -> i.format = "wav" && i.encoding = None
          | None -> false));
   check "D126 deepgram linear16 none"
     (let d =
        S.describe_deepgram ~encoding:(Some "linear16")
          ~container:(Some "none") ~sample_rate:None
      in
      d.media_type = "audio/pcm"
      && (match d.info with
          | Some i ->
              i.encoding = Some "pcm_s16le" && i.sample_rate = Some 24000
              && i.channels = Some 1
          | None -> false));
   check "D126 deepgram mulaw rate override"
     (let d =
        S.describe_deepgram ~encoding:(Some "mulaw")
          ~container:(Some "none") ~sample_rate:(Some 11025)
      in
      d.media_type = "audio/mulaw"
      && (match d.info with
          | Some i ->
              i.encoding = Some "pcm_mulaw" && i.sample_rate = Some 11025
          | None -> false));
   check "D126 deepgram alaw 8000"
     (let d =
        S.describe_deepgram ~encoding:(Some "alaw")
          ~container:(Some "none") ~sample_rate:None
      in
      d.media_type = "audio/alaw"
      && (match d.info with
          | Some i -> i.sample_rate = Some 8000
          | None -> false));
   check "D126 deepgram nonheaderless keeps format"
     ((S.describe_deepgram ~encoding:(Some "opus")
         ~container:(Some "none") ~sample_rate:None)
        .media_type
      = "audio/ogg");
   check "D126 rate none" (S.sample_rate_of_mime None = None);
   check "D126 rate basic"
     (S.sample_rate_of_mime (Some "audio/L16;rate=16000") = Some 16000);
   check "D126 rate case"
     (S.sample_rate_of_mime (Some "AUDIO/L16;RATE=8000") = Some 8000);
   check "D126 rate digits stop"
     (S.sample_rate_of_mime (Some "rate=22050;codec=pcm") = Some 22050);
   check "D126 rate empty digits"
     (S.sample_rate_of_mime (Some "rate=;x") = None);
   check "D126 rate first wins"
     (S.sample_rate_of_mime (Some "rate=8000;rate=16000") = Some 8000);
   check "D126 rate substring"
     (S.sample_rate_of_mime (Some "xrate=44100") = Some 44100);
   check "D126 google none default"
     (let d = S.describe_google ~mime_type:None in
      d.media_type = "audio/L16;codec=pcm;rate=24000"
      && (match d.info with
          | Some i ->
              i.format = "pcm" && i.sample_rate = Some 24000
              && i.channels = Some 1
          | None -> false));
   check "D126 google wav case trim"
     (let d = S.describe_google ~mime_type:(Some "Audio/WAV ; rate=16000") in
      d.media_type = "audio/wav"
      && (match d.info with
          | Some i ->
              i.format = "wav" && i.sample_rate = Some 16000
              && i.channels = None && i.encoding = None
          | None -> false));
   check "D126 google pcm preserves mime"
     (let d =
        S.describe_google ~mime_type:(Some "audio/L16;codec=pcm;rate=8000")
      in
      d.media_type = "audio/L16;codec=pcm;rate=8000"
      && (match d.info with
          | Some i -> i.sample_rate = Some 8000
          | None -> false));
   check "D126 route openai" (S.provider_of_route "openai-speech" = "openai");
   check "D126 route unknown passthrough"
     (S.provider_of_route "acme-speech" = "acme-speech");
   check "D126 gemini tts end" (S.is_gemini_38_tts "gemini-3.8-flash-tts");
   check "D126 gemini tts dash suffix"
     (S.is_gemini_38_tts "gemini-3.8-pro-tts-preview");
   check "D126 gemini tts glued no"
     (not (S.is_gemini_38_tts "gemini-3.8-flash-tts2"));
   check "D126 gemini wrong ver"
     (not (S.is_gemini_38_tts "gemini-3.9-flash-tts"));
   check "D126 speed none" (S.valid_speed None);
   check "D126 speed tiny" (S.valid_speed (Some 1e-300));
   check "D126 speed zero no" (not (S.valid_speed (Some 0.)));
   check "D126 speed nan no" (not (S.valid_speed (Some Float.nan)));
   check "D126 speed inf no" (not (S.valid_speed (Some Float.infinity)));
   check "D126 usage none" (S.parse_usage_header None = None);
   check "D126 usage blank" (S.parse_usage_header (Some "  ") = None);
   check "D126 usage trimmed" (S.parse_usage_header (Some " 3 ") = Some 3.);
   check "D126 usage zero kept" (S.parse_usage_header (Some "0") = Some 0.);
   check "D126 usage neg ignored" (S.parse_usage_header (Some "-1") = None);
   check "D126 usage nan ignored" (S.parse_usage_header (Some "nan") = None);
   check "D126 usage inf ignored" (S.parse_usage_header (Some "inf") = None);
   check "D126 usage exp" (S.parse_usage_header (Some "1e3") = Some 1000.));
  (* D127 App make/useragent + Web_shell_snapshot metadata
     boundary (self-select, relay down; both zero direct slice_a
     refs): App defaults opencode/unknown/unknown, each field
     overrides independently, empty strings are kept (no
     fallback), useragent is fixed opencode/ prefix then
     channel/version/name verbatim (slashes, percent, spaces
     unescaped). Snapshot raw_length 10152, gzip base64 is
     3448 chars (multiple of 4), H4sI gzip prefix, JwAA tail,
     base64 charset only, no whitespace, no padding.
     Exact values probed against lib/app.ml and
     lib/web_shell_snapshot.ml verbatim; snapshot also
     gunzipped externally to 10152 bytes, sha256 matching the
     module comment. *)
  (let module A = App in
   let d = A.make () in
   check "D127 app default name" (d.name = "opencode");
   check "D127 app default version" (d.version = "unknown");
   check "D127 app default channel" (d.channel = "unknown");
   check "D127 app default ua"
     (A.useragent d = "opencode/unknown/unknown/opencode");
   let a = A.make ~name:"cat" ~version:"2.5.1" ~channel:"stable" () in
   check "D127 app full name" (a.name = "cat");
   check "D127 app ua order" (A.useragent a = "opencode/stable/2.5.1/cat");
   let b = A.make ~version:"1.0" () in
   check "D127 app only version"
     (b.name = "opencode" && b.channel = "unknown"
      && A.useragent b = "opencode/unknown/1.0/opencode");
   let c = A.make ~channel:"beta" () in
   check "D127 app only channel"
     (A.useragent c = "opencode/beta/unknown/opencode");
   let e = A.make ~name:"" ~version:"" ~channel:"" () in
   check "D127 app empty kept" (e.name = "" && e.version = "" && e.channel = "");
   check "D127 app empty ua" (A.useragent e = "opencode///");
   let f = A.make ~name:"a/b%c d" ~version:"v% s" ~channel:"x/y" () in
   check "D127 app verbatim ua" (A.useragent f = "opencode/x/y/v% s/a/b%c d");
   check "D127 app utf8 name" ((A.make ~name:"\228\184\173" ()).name = "\228\184\173");
   check "D127 app record direct"
     (A.useragent { A.name = "n"; version = "v"; channel = "c" }
      = "opencode/c/v/n");
   check "D127 app prefix fixed"
     (String.sub (A.useragent a) 0 9 = "opencode/"));
  (let module W = Web_shell_snapshot in
   check "D127 shell raw length" (W.raw_length = 10152);
   check "D127 shell b64 length" (String.length W.gzip_base64 = 3448);
   check "D127 shell b64 mod4" (String.length W.gzip_base64 mod 4 = 0);
   check "D127 shell b64 prefix" (String.sub W.gzip_base64 0 4 = "H4sI");
   check "D127 shell b64 suffix"
     (String.sub W.gzip_base64 (String.length W.gzip_base64 - 4) 4 = "JwAA");
   check "D127 shell b64 charset"
     (let ok = ref true in
      String.iter
        (fun ch ->
          let good =
            (ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z')
            || (ch >= '0' && ch <= '9') || ch = '+' || ch = '/' || ch = '='
          in
          if not good then ok := false)
        W.gzip_base64;
      !ok);
   check "D127 shell b64 no whitespace"
     (not
        (String.contains W.gzip_base64 ' '
         || String.contains W.gzip_base64 '\n'
         || String.contains W.gzip_base64 '\t'));
   check "D127 shell b64 no padding"
     (not (String.contains W.gzip_base64 '=')));
  (* D128 Tui_graphics boundary (self-select, relay down; zero
     direct slice_a refs): protocol names/fps, env selection
     (multiplexer tmux/screen beats kitty ids, kitty beats
     sixel, substring matching so xterm-prior reads as rio,
     empty vars do not count, SIXEL=0 counts), base64 padding
     shapes, kitty APC header/chunking at exactly 4096 payload
     bytes vs one chunk over, delete form, cube quantization
     boundaries (25/26, 76/77, 127/128, 229/230), sixel
     palette (216 registers, 3130 bytes, percent levels),
     alpha 127 unset vs 128 set, short pixel string unset,
     run repeat at >=4 vs literal, trailing empty columns
     dropped, 7-row image splits into two bands with '-'.
     Exact values probed against lib/tui_graphics.ml verbatim
     (70 checks). *)
  (let module G = Tui_graphics in
   let proto pairs =
     G.protocol_of_env (fun name -> List.assoc_opt name pairs)
   in
   let count_sub hay needle =
     let m = String.length needle and len = String.length hay in
     let rec go i acc =
       if i + m > len then acc
       else if String.sub hay i m = needle then go (i + m) (acc + 1)
       else go (i + 1) acc
     in
     go 0 0
   in
   let ends hay suffix =
     let len = String.length hay and m = String.length suffix in
     len >= m && String.sub hay (len - m) m = suffix
   in
   check "D128 gfx names"
     (G.protocol_name G.Kitty = "kitty" && G.protocol_name G.Sixel = "sixel"
      && G.protocol_name G.Blocks = "blocks");
   check "D128 gfx fps"
     (G.thumbnail_fps G.Kitty = 15 && G.thumbnail_fps G.Sixel = 10
      && G.thumbnail_fps G.Blocks = 12);
   check "D128 gfx env empty" (proto [] = G.Blocks);
   check "D128 gfx env dumb" (proto [ ("TERM", "dumb") ] = G.Blocks);
   check "D128 gfx kitty term" (proto [ ("TERM", "xterm-kitty") ] = G.Kitty);
   check "D128 gfx kitty id" (proto [ ("KITTY_WINDOW_ID", "1") ] = G.Kitty);
   check "D128 gfx kitty id empty"
     (proto [ ("KITTY_WINDOW_ID", "") ] = G.Blocks);
   check "D128 gfx tmux wins"
     (proto [ ("TERM", "tmux-256color"); ("KITTY_WINDOW_ID", "1") ]
      = G.Blocks);
   check "D128 gfx screen wins"
     (proto [ ("TERM", "screen.xterm-kitty") ] = G.Blocks);
   check "D128 gfx wezterm prog"
     (proto [ ("TERM_PROGRAM", "WezTerm") ] = G.Kitty);
   check "D128 gfx kitty beats sixel"
     (proto [ ("TERM", "foot"); ("TERM_PROGRAM", "wezterm") ] = G.Kitty);
   check "D128 gfx wezterm pane" (proto [ ("WEZTERM_PANE", "3") ] = G.Kitty);
   check "D128 gfx ghostty"
     (proto [ ("TERM", "xterm-ghostty") ] = G.Kitty
      && proto [ ("TERM_PROGRAM", "ghostty") ] = G.Kitty);
   check "D128 gfx konsole upper" (proto [ ("TERM", "KONSOLE") ] = G.Kitty);
   check "D128 gfx warp"
     (proto [ ("TERM_PROGRAM", "WarpTerminal") ] = G.Kitty);
   check "D128 gfx foot" (proto [ ("TERM", "foot-extra") ] = G.Sixel);
   check "D128 gfx mlterm contour"
     (proto [ ("TERM", "mlterm-256color") ] = G.Sixel
      && proto [ ("TERM", "contour") ] = G.Sixel);
   check "D128 gfx rio substring" (proto [ ("TERM", "xterm-prior") ] = G.Sixel);
   check "D128 gfx sixel term" (proto [ ("TERM", "xterm-sixel") ] = G.Sixel);
   check "D128 gfx sixel var zero" (proto [ ("SIXEL", "0") ] = G.Sixel);
   check "D128 gfx sixel var empty" (proto [ ("SIXEL", "") ] = G.Blocks);
   check "D128 gfx b64 shapes"
     (G.base64_encode "" = "" && G.base64_encode "f" = "Zg=="
      && G.base64_encode "fo" = "Zm8=" && G.base64_encode "foo" = "Zm9v"
      && G.base64_encode "foobar" = "Zm9vYmFy");
   check "D128 gfx b64 bytes"
     (G.base64_encode "\255\255\255" = "////"
      && G.base64_encode "\000\000\000" = "AAAA"
      && G.base64_encode "\255" = "/w==");
   check "D128 gfx kitty empty"
     (G.kitty_encode ~id:1 ~width:1 ~height:1 ~cols:1 ~rows:1 "" = "");
   check "D128 gfx kitty 1px"
     (G.kitty_encode ~id:7 ~width:1 ~height:1 ~cols:2 ~rows:3
        "\255\000\000\255"
      = "\x1b_Ga=T,f=32,s=1,v=1,c=2,r=3,i=7,q=2,C=1,m=0;/wAA/w==\x1b\\");
   let exact =
     G.kitty_encode ~id:1 ~width:768 ~height:1 ~cols:1 ~rows:1
       (String.make 3072 'a')
   in
   check "D128 gfx kitty exact chunk"
     (count_sub exact "\x1b_G" = 1 && count_sub exact ",m=0;" = 1);
   let over =
     G.kitty_encode ~id:1 ~width:769 ~height:1 ~cols:1 ~rows:1
       (String.make 3075 'a')
   in
   check "D128 gfx kitty over chunk"
     (count_sub over "\x1b_G" = 2 && count_sub over ",m=1;" = 1
      && ends over "\x1b_Gm=0;YWFh\x1b\\");
   check "D128 gfx kitty delete"
     (G.kitty_delete ~id:42 = "\x1b_Ga=d,d=I,i=42,q=2\x1b\\"
      && G.kitty_delete ~id:0 = "\x1b_Ga=d,d=I,i=0,q=2\x1b\\");
   check "D128 gfx cube anchors"
     (G.cube_index 0 0 0 = 0 && G.cube_index 255 255 255 = 215
      && G.cube_index 51 102 153 = 51 && G.cube_index 255 0 0 = 180);
   check "D128 gfx cube boundaries"
     (G.cube_index 25 0 0 = 0 && G.cube_index 26 0 0 = 36
      && G.cube_index 0 76 0 = 6 && G.cube_index 0 77 0 = 12
      && G.cube_index 0 0 127 = 2 && G.cube_index 0 0 128 = 3
      && G.cube_index 229 0 0 = 144 && G.cube_index 230 0 0 = 180);
   let pal = G.sixel_palette () in
   check "D128 gfx palette"
     (String.length pal = 3130 && count_sub pal "#" = 216
      && String.sub pal 0 22 = "#0;2;0;0;0#1;2;0;0;20#"
      && ends pal "#215;2;100;100;100");
   check "D128 gfx sixel degenerate"
     (G.sixel_encode ~width:0 ~height:1 "\255\000\000\255" = ""
      && G.sixel_encode ~width:1 ~height:(-1) "\255\000\000\255" = "");
   let one = G.sixel_encode ~width:1 ~height:1 "\255\000\000\255" in
   check "D128 gfx sixel 1px"
     (String.sub one 0 11 = "\x1bPq\"1;1;1;1" && ends one "#180@\x1b\\");
   check "D128 gfx sixel alpha boundary"
     (ends
        (G.sixel_encode ~width:1 ~height:1 "\255\000\000\127")
        "#215;2;100;100;100\x1b\\"
      && ends
           (G.sixel_encode ~width:1 ~height:1 "\255\000\000\128")
           "#180@\x1b\\");
   check "D128 gfx sixel short pixels"
     (ends
        (G.sixel_encode ~width:1 ~height:1 "\255\000")
        "#215;2;100;100;100\x1b\\");
   let reds n =
     String.concat "" (List.init n (fun _ -> "\255\000\000\255"))
   in
   check "D128 gfx sixel run repeat"
     (ends (G.sixel_encode ~width:5 ~height:1 (reds 5)) "#180!5@\x1b\\"
      && ends (G.sixel_encode ~width:3 ~height:1 (reds 3)) "#180@@@\x1b\\");
   check "D128 gfx sixel trailing dropped"
     (ends
        (G.sixel_encode ~width:2 ~height:1
           "\255\000\000\255\000\255\000\000")
        "#180@\x1b\\");
   check "D128 gfx sixel two bands"
     (ends (G.sixel_encode ~width:1 ~height:7 (reds 7)) "#180~-#180@\x1b\\"));
  (* D129 Logging boundary (self-select, relay down; zero direct
     slice_a refs): level names, capacity 200, file basename
     (non-local always opencode.log, local channel sanitized
     char-by-char to '-' keeping [A-Za-z0-9._-], empty channel
     and dots verbatim), log split on newline with empty lines
     dropped and level prefix per line, sink receives exactly
     the stored lines, empty/blank message feeds nothing,
     debug/info/warn/error prefixes, ring keeps last 200
     (205 fresh lines push head to line 6), trim constants
     50MB/25MB/3600s and trim_due boundary at exactly one
     interval. Exact values probed against lib/logging.ml
     verbatim. *)
  (let module L = Logging in
   check "D129 log level names"
     (L.level_name L.Debug = "DEBUG" && L.level_name L.Info = "INFO"
      && L.level_name L.Warn = "WARN" && L.level_name L.Error = "ERROR");
   check "D129 log capacity" (L.capacity = 200);
   check "D129 log file default"
     (Filename.basename (L.file ()) = "opencode-local.log");
   check "D129 log file non-local"
     (Filename.basename (L.file ~local:false ~channel:"next" ())
      = "opencode.log");
   check "D129 log file channel"
     (Filename.basename (L.file ~channel:"beta-1.2_x" ())
      = "opencode-beta-1.2_x.log");
   check "D129 log file sanitize"
     (Filename.basename (L.file ~channel:"a/b c:d" ())
      = "opencode-a-b-c-d.log");
   check "D129 log file empty channel"
     (Filename.basename (L.file ~channel:"" ()) = "opencode-.log");
   check "D129 log file dots kept"
     (Filename.basename (L.file ~channel:".." ()) = "opencode-...log");
   let fed = ref [] in
   L.set_sink (Some (fun line -> fed := line :: !fed));
   L.log L.Warn "d129-one\n\nd129-two\n";
   check "D129 log split filter prefix"
     (List.rev !fed = [ "WARN d129-one"; "WARN d129-two" ]);
   fed := [];
   L.log L.Info "";
   L.log L.Info "\n\n";
   check "D129 log blank feeds nothing" (!fed = []);
   L.debug "d129-d";
   L.info "d129-i";
   L.warn "d129-w";
   L.error "d129-e";
   check "D129 log level helpers"
     (List.rev !fed
      = [ "DEBUG d129-d"; "INFO d129-i"; "WARN d129-w"; "ERROR d129-e" ]);
   check "D129 log recent tail"
     (let r = L.recent () in
      List.nth r (List.length r - 1) = "ERROR d129-e");
   fed := [];
   L.log L.Info
     (String.concat "\n"
        (List.init 205 (fun i -> Printf.sprintf "d129-ring-%d" (i + 1))));
   let r = L.recent () in
   check "D129 log ring cap"
     (List.length r = 200 && List.length !fed = 205);
   check "D129 log ring head tail"
     (List.hd r = "INFO d129-ring-6"
      && List.nth r 199 = "INFO d129-ring-205");
   L.set_sink None;
   check "D129 log trim constants"
     (L.log_max_bytes = 52428800 && L.log_keep_bytes = 26214400
      && L.log_trim_interval_seconds = 3600.);
   check "D129 log trim due boundary"
     (L.trim_due ~last:100. ~now:3700.
      && not (L.trim_due ~last:100. ~now:3699.999)
      && not (L.trim_due ~last:100. ~now:50.)));
  (* D130 Shared_cache boundary (self-select, relay down; zero
     direct slice_a refs): interval 600000ms / unread 86400000ms,
     transient only Transport/Timeout/Status 408,429,500,502,503,
     504, fingerprint first 16 hex of sha256, virtual clock,
     fresh hit inside interval, reload at exactly interval, force
     reload, per-key independence, custom interval boundary,
     kept failure delivers and re-stores last good, unkept failure
     delivered and cached fresh, Die/Interrupt never stored (old
     good survives a forced Die), transient retry succeeds on
     third attempt, retry exhausts after 1+3 attempts, no retry
     when predicate false, async handle join/poll. Exact values
     probed against lib/shared_cache.ml verbatim (Provider_bedrock
     sha256 stubbed to the known digest). *)
  (let module C = Shared_cache in
   check "D130 cache constants"
     (C.interval_ms = 600000 && C.unread_ms = 86400000);
   check "D130 cache transient shapes"
     (C.transient C.Transport && C.transient C.Timeout
      && List.for_all
           (fun code -> C.transient (C.Status code))
           [ 408; 429; 500; 502; 503; 504 ]
      && List.for_all
           (fun code -> not (C.transient (C.Status code)))
           [ 200; 404; 501 ]
      && (not (C.transient C.Invalid_url))
      && (not (C.transient (C.Message "boom")))
      && not (C.transient (C.Number 503)));
   check "D130 cache fingerprint"
     (C.fingerprint "d130-secret" = "808caf786cb9b2c6"
      && String.length (C.fingerprint "other") = 16);
   let fresh () =
     let vc = C.Virtual_clock.make () in
     (vc, C.make (C.Virtual_clock.clock vc))
   in
   let pump vc handle =
     let rec go n =
       match C.poll handle with
       | Some result -> result
       | None ->
           if n <= 0 then failwith "d130 pump exhausted"
           else begin
             C.Virtual_clock.advance vc 1000;
             Thread.delay 0.001;
             go (n - 1)
           end
     in
     go 200
   in
   let vc, cache = fresh () in
   check "D130 virtual clock"
     (C.Virtual_clock.now_ms vc = 0
      && (C.Virtual_clock.advance vc 1500;
          C.Virtual_clock.now_ms vc = 1500));
   let vc, cache = fresh () in
   let count = ref 0 in
   let load () =
     incr count;
     C.Success !count
   in
   check "D130 cache first load"
     (C.get cache ~key:"a" ~load () = C.Success 1 && !count = 1);
   C.Virtual_clock.advance vc 599999;
   check "D130 cache fresh hit"
     (C.get cache ~key:"a" ~load () = C.Success 1 && !count = 1);
   C.Virtual_clock.advance vc 1;
   check "D130 cache expiry at interval"
     (C.get cache ~key:"a" ~load () = C.Success 2 && !count = 2);
   check "D130 cache force reload"
     (C.get cache ~key:"a" ~force:true ~load () = C.Success 3
      && !count = 3);
   check "D130 cache per-key"
     (C.get cache ~key:"b" ~load () = C.Success 4 && !count = 4);
   let vc, cache = fresh () in
   let count = ref 0 in
   let load () =
     incr count;
     C.Success !count
   in
   ignore (C.get cache ~key:"k" ~interval_ms:1000 ~load ());
   C.Virtual_clock.advance vc 999;
   check "D130 cache custom interval fresh"
     (C.get cache ~key:"k" ~interval_ms:1000 ~load () = C.Success 1
      && !count = 1);
   C.Virtual_clock.advance vc 1;
   check "D130 cache custom interval expiry"
     (C.get cache ~key:"k" ~interval_ms:1000 ~load () = C.Success 2
      && !count = 2);
   let _vc, cache = fresh () in
   let count = ref 0 in
   let mode = ref (C.Success "good") in
   let load () =
     incr count;
     !mode
   in
   check "D130 cache seed good"
     (C.get cache ~key:"k" ~load () = C.Success "good" && !count = 1);
   mode := C.Failure "boom";
   check "D130 cache kept failure delivers good"
     (C.get cache ~key:"k" ~force:true ~keep:(fun e -> e = "boom")
        ~load ()
      = C.Success "good"
      && !count = 2);
   check "D130 cache kept failure restores fresh"
     (C.get cache ~key:"k" ~load () = C.Success "good" && !count = 2);
   mode := C.Failure "drop";
   check "D130 cache unkept failure delivered"
     (C.get cache ~key:"k" ~force:true ~keep:(fun _ -> false) ~load ()
      = C.Failure "drop"
      && !count = 3);
   check "D130 cache failure cached fresh"
     (C.get cache ~key:"k" ~load () = C.Failure "drop" && !count = 3);
   mode := C.Die "defect";
   check "D130 cache die delivered"
     (C.get cache ~key:"k" ~force:true ~load () = C.Die "defect"
      && !count = 4);
   check "D130 cache die not stored"
     (C.get cache ~key:"k" ~load () = C.Failure "drop" && !count = 4);
   let _vc, cache = fresh () in
   let count = ref 0 in
   let mode = ref C.Interrupt in
   let load () =
     incr count;
     !mode
   in
   check "D130 cache interrupt delivered"
     (C.get cache ~key:"k" ~load () = C.Interrupt && !count = 1);
   mode := C.Success "ok";
   check "D130 cache interrupt not stored"
     (C.get cache ~key:"k" ~load () = C.Success "ok" && !count = 2);
   let vc, cache = fresh () in
   let attempts = ref 0 in
   let load () =
     incr attempts;
     if !attempts < 3 then C.Failure "net" else C.Success "after-retry"
   in
   let handle =
     C.get_async cache ~key:"k" ~transient:(fun _ -> true) ~load ()
   in
   check "D130 cache retry then success"
     (pump vc handle = C.Success "after-retry" && !attempts = 3);
   let vc, cache = fresh () in
   let attempts = ref 0 in
   let load () =
     incr attempts;
     C.Failure "net"
   in
   let handle =
     C.get_async cache ~key:"k" ~transient:(fun _ -> true) ~load ()
   in
   check "D130 cache retry exhausts"
     (pump vc handle = C.Failure "net" && !attempts = 4);
   let _vc, cache = fresh () in
   let attempts = ref 0 in
   let load () =
     incr attempts;
     C.Failure "net"
   in
   check "D130 cache no retry predicate false"
     (C.get cache ~key:"k" ~transient:(fun _ -> false) ~load ()
      = C.Failure "net"
      && !attempts = 1);
   let _vc, cache = fresh () in
   let handle =
     C.get_async cache ~key:"k" ~load:(fun () -> C.Success 7) ()
   in
   check "D130 cache async join poll"
     (C.join cache handle = C.Success 7
      && C.poll handle = Some (C.Success 7)));
  (* D131 Push_crypto hkdf/agree/seal boundary (self-select, relay
     down; zero direct slice_a refs before this face). HKDF vectors
     probed in python3 hmac/hashlib (RFC 5869 case 1 + d131 salt/
     info vectors, probe md5 256b0b0f7174c3907aea1349bc838200);
     phone point generated with openssl prime256v1. Native rerun
     deferred (memory), muse rerun queue. *)
  (let module P = Push_crypto in
   let hex s =
     let buf = Buffer.create (2 * String.length s) in
     String.iter
       (fun c -> Buffer.add_string buf (Printf.sprintf "%02x" (Char.code c)))
       s;
     Buffer.contents buf
   in
   let unhex s =
     String.init (String.length s / 2) (fun i ->
         Char.chr (int_of_string ("0x" ^ String.sub s (2 * i) 2)))
   in
   check "D131 push context"
     (P.context = "OpenCode mobile notifications v2");
   check "D131 hkdf rfc5869 case1"
     (hex
        (P.hkdf_sha256
           ~ikm:(String.make 22 '\011')
           ~salt:(unhex "000102030405060708090a0b0c")
           ~info:(unhex "f0f1f2f3f4f5f6f7f8f9") 42)
      = "3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865");
   check "D131 hkdf d131 vector 32"
     (hex
        (P.hkdf_sha256 ~ikm:"d131-ikm" ~salt:"d131-salt" ~info:"d131-info"
           32)
      = "d55b4cd8da89476fb655c62db9ca0491a20c69c494a043c460e8c8ee2d785587");
   check "D131 hkdf expand prefix 64"
     (hex
        (P.hkdf_sha256 ~ikm:"d131-ikm" ~salt:"d131-salt" ~info:"d131-info"
           64)
      = "d55b4cd8da89476fb655c62db9ca0491a20c69c494a043c460e8c8ee2d785587ce246dbdd3d9f1f315a495bbe8a6e78635717498f1f74e73d04d5479ddaeb0df");
   check "D131 hkdf zero length"
     (P.hkdf_sha256 ~ikm:"i" ~salt:"s" ~info:"n" 0 = "");
   check "D131 hkdf salt info sensitivity"
     (P.hkdf_sha256 ~ikm:"i" ~salt:"s1" ~info:"n" 32
      <> P.hkdf_sha256 ~ikm:"i" ~salt:"s2" ~info:"n" 32
      && P.hkdf_sha256 ~ikm:"i" ~salt:"s" ~info:"n1" 32
         <> P.hkdf_sha256 ~ikm:"i" ~salt:"s" ~info:"n2" 32);
   let secret = Machine_link.base64_encode (String.make 32 'k') in
   let nonce = String.make 12 'n' in
   let sealed =
     match P.seal ~nonce ~secret ~id:"dev1" "hello push" with
     | Some s -> s
     | None -> failwith "d131 seal"
   in
   check "D131 seal open roundtrip"
     (P.open_sealed ~secret ~id:"dev1" sealed = Some "hello push");
   check "D131 seal wire length"
     (match Machine_link.base64_decode sealed with
      | Some bytes ->
          String.length bytes = 12 + String.length "hello push" + 16
          && String.sub bytes 0 12 = nonce
      | None -> false);
   check "D131 seal deterministic nonce"
     (P.seal ~nonce ~secret ~id:"dev1" "hello push" = Some sealed);
   check "D131 seal other nonce opens"
     (match P.seal ~nonce:(String.make 12 'm') ~secret ~id:"dev1" "hello push" with
      | Some other ->
          other <> sealed
          && P.open_sealed ~secret ~id:"dev1" other = Some "hello push"
      | None -> false);
   check "D131 seal empty plaintext"
     (match P.seal ~nonce ~secret ~id:"dev1" "" with
      | Some s -> P.open_sealed ~secret ~id:"dev1" s = Some ""
      | None -> false);
   check "D131 open wrong id"
     (P.open_sealed ~secret ~id:"dev2" sealed = None);
   check "D131 open wrong secret"
     (P.open_sealed
        ~secret:(Machine_link.base64_encode (String.make 32 'x'))
        ~id:"dev1" sealed
      = None);
   check "D131 open tampered tag"
     (match Machine_link.base64_decode sealed with
      | Some bytes ->
          let tampered = Bytes.of_string bytes in
          let last = Bytes.length tampered - 1 in
          Bytes.set tampered last
            (Char.chr (Char.code (Bytes.get tampered last) lxor 1));
          P.open_sealed ~secret ~id:"dev1"
            (Machine_link.base64_encode (Bytes.to_string tampered))
          = None
      | None -> false);
   check "D131 open truncated and bad b64"
     (P.open_sealed ~secret ~id:"dev1"
        (Machine_link.base64_encode (String.make 27 'a'))
      = None
      && P.open_sealed ~secret ~id:"dev1" "!!!not-b64!!!" = None);
   check "D131 seal bad secret shapes"
     (P.seal ~nonce ~secret:"!!!not-b64!!!" ~id:"dev1" "x" = None
      && P.seal ~nonce
           ~secret:(Machine_link.base64_encode (String.make 31 'k'))
           ~id:"dev1" "x"
         = None
      && P.seal ~nonce
           ~secret:(Machine_link.base64_encode (String.make 33 'k'))
           ~id:"dev1" "x"
         = None);
   let phone_key =
     "BHvfS0e6+BsFNoL0ldAKxAk6+1rjghLIbSEzCM8lSNS5TRH+laD0BzThaKT1AjXJ7+kNUokkFtvnxui084Bdtxc="
   in
   check "D131 agree invalid shapes"
     (P.agree ~phone_key:"!!!not-b64!!!" ~id:"dev1" = None
      && P.agree ~phone_key:"" ~id:"dev1" = None
      && P.agree ~phone_key:(phone_key ^ "=") ~id:"dev1" = None
      && P.agree
           ~phone_key:
             "BAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=="
           ~id:"dev1"
         = None
      && P.agree
           ~phone_key:
             "A3vfS0e6+BsFNoL0ldAKxAk6+1rjghLIbSEzCM8lSNS5TRH+laD0BzThaKT1AjXJ7+kNUokkFtvnxui084Bdtxc="
           ~id:"dev1"
         = None);
   (match P.agree ~phone_key ~id:"dev1" with
    | None -> check "D131 agree valid point" false
    | Some agreement ->
        check "D131 agree valid point"
          (match
             ( Machine_link.base64_decode agreement.P.server_key,
               Machine_link.base64_decode agreement.P.secret )
           with
           | Some point, Some derived ->
               String.length point = 65 && point.[0] = '\004'
               && String.length derived = 32
           | _ -> false);
        check "D131 agree secret seals"
          (match
             P.seal ~nonce ~secret:agreement.P.secret ~id:"dev1" "ping"
           with
           | Some s ->
               P.open_sealed ~secret:agreement.P.secret ~id:"dev1" s
               = Some "ping"
           | None -> false);
        check "D131 agree fresh server key"
          (match P.agree ~phone_key ~id:"dev1" with
           | Some again -> again.P.server_key <> agreement.P.server_key
           | None -> false)));
  (* D132: Websocket handshake/frame/parser boundary. *)
  let module W = Websocket in
  check "D132 guid and accept rfc6455"
    (W.guid = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
    && W.accept_key "dGhlIHNhbXBsZSBub25jZQ=="
       = "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=");
  check "D132 accept empty and short key"
    (W.accept_key "" = "Kfh9QIsMVZcl6xEPYxPHzW8SZ8w="
    && W.accept_key "x" = "JVxkmtKFjDcI/Pm/AGPEKSN6wT8=");
  check "D132 handshake response exact"
    (W.handshake_response "dGhlIHNhbXBsZSBub25jZQ=="
     = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n\
        Connection: Upgrade\r\nSec-WebSocket-Accept: \
        s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\n\r\n");
  check "D132 base64 rfc4648"
    (W.base64_encode "" = "" && W.base64_encode "f" = "Zg=="
    && W.base64_encode "fo" = "Zm8=" && W.base64_encode "foo" = "Zm9v"
    && W.base64_encode "foob" = "Zm9vYg=="
    && W.base64_encode "fooba" = "Zm9vYmE="
    && W.base64_encode "foobar" = "Zm9vYmFy");
  check "D132 hex to bytes"
    (W.hex_to_bytes "" = "" && W.hex_to_bytes "00ff10" = "\000\255\016"
    && W.hex_to_bytes "FFaB" = "\255\171"
    && W.hex_to_bytes "abc" = "\171" && W.hex_to_bytes "zz" = "\000");
  check "D132 opcode roundtrip"
    (List.for_all
       (fun (n, op) -> W.opcode_of_int n = op && W.int_of_opcode op = n)
       [ (0, W.Continuation); (1, W.Text); (2, W.Binary); (8, W.Close);
         (9, W.Ping); (10, W.Pong); (3, W.Other 3); (11, W.Other 11);
         (15, W.Other 15) ]);
  check "D132 encode small frames"
    (W.text_frame "Hello" = "\129\005Hello"
    && W.binary_frame "" = "\130\000"
    && W.pong_frame "hi" = "\138\002hi"
    && W.encode_frame ~fin:false W.Continuation "x" = "\000\001x"
    && W.encode_frame W.Ping "" = "\137\000");
  check "D132 encode length forms"
    (let f125 = W.text_frame (String.make 125 'a') in
     let f126 = W.text_frame (String.make 126 'a') in
     let f65535 = W.binary_frame (String.make 65535 'b') in
     let f65536 = W.binary_frame (String.make 65536 'b') in
     String.length f125 = 127 && f125.[1] = '\125'
     && String.length f126 = 130 && f126.[1] = '\126'
     && f126.[2] = '\000' && f126.[3] = '\126'
     && String.length f65535 = 65539 && f65535.[1] = '\126'
     && f65535.[2] = '\255' && f65535.[3] = '\255'
     && String.length f65536 = 65546 && f65536.[1] = '\127'
     && String.sub f65536 2 8 = "\000\000\000\000\000\001\000\000");
  check "D132 close frame and code"
    (W.close_frame 1000 = "\136\002\003\232"
    && W.close_frame ~reason:"bye" 1001 = "\136\005\003\233bye"
    && W.close_code "\003\232" = Some 1000
    && W.close_code "\003\232bye" = Some 1000
    && W.close_code "" = None && W.close_code "x" = None);
  let masked_hello = "\129\133\055\250\033\061\127\159\077\081\088" in
  let hello_frame = { W.fin = true; W.opcode = W.Text; W.payload = "Hello" } in
  check "D132 feed masked rfc6455 hello"
    (W.feed (W.make_parser ()) masked_hello = W.Frames [ hello_frame ]);
  check "D132 feed incremental split"
    (let p = W.make_parser () in
     W.feed p (String.sub masked_hello 0 3) = W.Frames []
     && W.feed p (String.sub masked_hello 3 5) = W.Frames []
     && W.feed p (String.sub masked_hello 8 3) = W.Frames [ hello_frame ]);
  check "D132 feed empty and two frames"
    (let p = W.make_parser () in
     W.feed p "" = W.Frames []
     && W.feed p (masked_hello ^ masked_hello)
        = W.Frames [ hello_frame; hello_frame ]);
  check "D132 feed unmasked is protocol error"
    (W.feed (W.make_parser ()) "\129\005Hello"
     = W.Protocol_error "unmasked client frame"
    && W.feed (W.make_parser ()) (W.text_frame "hi")
       = W.Protocol_error "unmasked client frame");
  check "D132 feed masked empty ping and fragment"
    (W.feed (W.make_parser ()) "\137\128\001\002\003\004"
     = W.Frames [ { W.fin = true; W.opcode = W.Ping; W.payload = "" } ]
    && W.feed (W.make_parser ()) "\001\129\000\000\000\000x"
       = W.Frames
           [ { W.fin = false; W.opcode = W.Text; W.payload = "x" } ]);
  check "D132 feed rsv bits ignored"
    (W.feed (W.make_parser ()) "\193\129\000\000\000\000x"
     = W.Frames [ { W.fin = true; W.opcode = W.Text; W.payload = "x" } ]);
  check "D132 feed 126 length masked"
    (let mask = "\001\002\003\004" in
     let payload = String.make 126 'a' in
     let masked =
       String.init 126 (fun i ->
           Char.chr (Char.code 'a' lxor Char.code mask.[i mod 4]))
     in
     let wire = "\130\254\000\126" ^ mask ^ masked in
     let p = W.make_parser () in
     W.feed p (String.sub wire 0 3) = W.Frames []
     && W.feed p (String.sub wire 3 (String.length wire - 3))
        = W.Frames
            [ { W.fin = true; W.opcode = W.Binary; W.payload = payload } ]);
  check "D132 feed 127 length nonminimal masked"
    (W.feed (W.make_parser ())
       "\129\255\000\000\000\000\000\000\000\005\000\000\000\000Hello"
     = W.Frames [ hello_frame ]);
  check "D132 feed too large"
    (W.feed (W.make_parser ())
       "\130\255\000\000\000\000\004\000\000\001"
     = W.Protocol_error "frame too large");
  check "D132 feed incomplete payload waits"
    (let p = W.make_parser () in
     W.feed p (String.sub masked_hello 0 10) = W.Frames []
     && W.feed p (String.sub masked_hello 10 1)
        = W.Frames [ hello_frame ]);
  (* D133: Auth_models format/connections/list/models boundary. *)
  let module A = Auth_models in
  check "D133 format parse"
    (A.format_of_string "default" = Ok A.Default
    && A.format_of_string "json" = Ok A.Json
    && A.format_of_string "yaml" = Error "Invalid format: yaml"
    && A.format_of_string "" = Error "Invalid format: "
    && A.format_of_string "JSON" = Error "Invalid format: JSON");
  let store133 = Credential.create_store () in
  ignore
    (Credential.create store133 ~id:"c1" ~label:"work"
       ~integration_id:"openai"
       (Credential.Key { key = "k1"; metadata = None }));
  ignore
    (Credential.create store133 ~id:"c2" ~label:"personal"
       ~integration_id:"openai"
       (Credential.OAuth
          { method_id = "m"; refresh = "r"; access = "a"; expires = 0;
            metadata = None }));
  ignore
    (Credential.create store133 ~id:"sh1" ~label:"shared-one"
       ~integration_id:"shared"
       (Credential.Key { key = "k2"; metadata = None }));
  ignore
    (Credential.create store133 ~id:"sh2" ~label:"shared-two"
       ~integration_id:"shared"
       (Credential.External { method_id = "ext"; metadata = None }));
  ignore
    (Credential.create store133 ~id:"other1" ~label:"other"
       ~integration_id:"anthropic"
       (Credential.Key { key = "k3"; metadata = None }));
  let getenv133 = function
    | "OPENAI_API_KEY" -> Some "sk-test"
    | "EMPTY_KEY" -> Some ""
    | _ -> None
  in
  let shared133 : A.shared_group list =
    [ { A.identity_name = "team@example.com";
        A.shared_integration_id = "shared";
        A.status_of =
          (fun _ ->
            Some { A.message = "sign in"; A.url = Some "https://x.test" }) } ]
  in
  let conns133 =
    A.connections ~store:store133 ~integration_id:"openai"
      ~env_names:[ "MISSING_KEY"; "OPENAI_API_KEY"; "EMPTY_KEY" ]
      ~getenv:getenv133 ~shared:shared133 ()
  in
  check "D133 connections order shared own env"
    (List.map
       (function
         | A.Credential_connection { id; _ } -> id
         | A.Env_connection { name; _ } -> name)
       conns133
     = [ "sh2"; "sh1"; "c2"; "c1"; "OPENAI_API_KEY" ]);
  check "D133 connections methods and identity"
    (match conns133 with
     | A.Credential_connection sh2 :: A.Credential_connection sh1
       :: A.Credential_connection c2 :: A.Credential_connection c1
       :: A.Env_connection env :: [] ->
         sh2.method_name = "external" && sh1.method_name = "key"
         && c2.method_name = "oauth" && c1.method_name = "key"
         && sh2.identity = Some "team@example.com"
         && sh1.identity = Some "team@example.com"
         && c2.identity = None && c1.identity = None
         && c2.status = None && c1.status = None && env.status = None
         && (match sh2.status with
             | Some s -> s.A.message = "sign in" && s.A.url = Some "https://x.test"
             | None -> false)
     | _ -> false);
  check "D133 connections empty"
    (A.connections ~store:(Credential.create_store ())
       ~integration_id:"none" ~env_names:[ "X" ] ~getenv:(fun _ -> None) ()
     = []);
  let integ133 =
    A.integration_of_store ~store:store133 ~id:"anthropic"
      ~name:"Anthropic" ~env_names:[] ~getenv:getenv133 ()
  in
  check "D133 integration of store"
    (integ133.A.id = "anthropic" && integ133.A.name = "Anthropic"
    && List.length integ133.A.connections = 1);
  check "D133 status json with and without url"
    (Json.to_string
       (A.status_to_json { A.message = "m"; A.url = Some "u" })
     = "{\"status\":\"needs_auth\",\"message\":\"m\",\"url\":\"u\"}"
    && Json.to_string (A.status_to_json { A.message = "m"; A.url = None })
       = "{\"status\":\"needs_auth\",\"message\":\"m\"}");
  check "D133 connection json shapes"
    (Json.to_string
       (A.connection_to_json
          (A.Credential_connection
             { id = "c1"; label = "work"; method_name = "key";
               status = None; identity = Some "team" }))
     = "{\"type\":\"credential\",\"id\":\"c1\",\"label\":\"work\",\
        \"method\":\"key\",\"experimental\":{\"identity\":\"team\"}}"
    && Json.to_string
         (A.connection_to_json
            (A.Env_connection
               { name = "K";
                 status = Some { A.message = "m"; A.url = None } }))
       = "{\"type\":\"env\",\"name\":\"K\",\"status\":\
          {\"status\":\"needs_auth\",\"message\":\"m\"}}");
  check "D133 pad end"
    (A.pad_end 5 "ab" = "ab   " && A.pad_end 2 "abc" = "abc"
    && A.pad_end 0 "" = "" && A.pad_end 3 "" = "   ");
  let listed133 : A.integration list =
    [ { A.id = "openai"; A.name = "OpenAI";
        A.connections =
          [ A.Credential_connection
              { id = "c1"; label = "work"; method_name = "key";
                status = None; identity = None };
            A.Env_connection { name = "OPENAI_API_KEY"; status = None } ] };
      { A.id = "empty"; A.name = "Empty"; A.connections = [] };
      { A.id = "anthropic"; A.name = "Anthropic";
        A.connections =
          [ A.Credential_connection
              { id = "a1"; label = "default"; method_name = "key";
                status = None; identity = None } ] } ]
  in
  check "D133 auth list default exact"
    (A.auth_list_output ~format:A.Default listed133
     = "OpenAI     work                        stored\n\
        OpenAI     OPENAI_API_KEY              environment\n\
        Anthropic  default                     stored\n");
  check "D133 auth list default empty and long source"
    (A.auth_list_output ~format:A.Default [] = "No authenticated integrations\n"
    && A.auth_list_output ~format:A.Default
         [ { A.id = "e"; A.name = "E"; A.connections = [] } ]
       = "No authenticated integrations\n"
    && A.auth_list_output ~format:A.Default
         [ { A.id = "x"; A.name = "X";
             A.connections =
               [ A.Credential_connection
                   { id = "c"; label = String.make 30 'a';
                     method_name = "key"; status = None; identity = None } ] } ]
       = "X  " ^ String.make 30 'a' ^ "stored\n");
  check "D133 auth list json exact"
    (A.auth_list_output ~format:A.Json
       [ { A.id = "openai"; A.name = "OpenAI";
           A.connections =
             [ A.Credential_connection
                 { id = "c1"; label = "work"; method_name = "key";
                   status = None; identity = None };
               A.Env_connection { name = "OPENAI_API_KEY"; status = None } ] };
         { A.id = "empty"; A.name = "Empty"; A.connections = [] } ]
     = "[\n  {\n    \"id\": \"openai\",\n    \"name\": \"OpenAI\",\n    \
        \"connections\": [\n      {\n        \"type\": \"credential\",\n        \
        \"id\": \"c1\",\n        \"label\": \"work\",\n        \"method\": \"key\"\n      \
        },\n      {\n        \"type\": \"env\",\n        \"name\": \
        \"OPENAI_API_KEY\"\n      }\n    ]\n  }\n]\n"
    && A.auth_list_output ~format:A.Json [] = "[]\n");
  check "D133 models output sorted and empty"
    (A.models_output [] = ""
    && A.models_output
         [ { A.provider_id = "openai"; A.id = "gpt-5" };
           { A.provider_id = "anthropic"; A.id = "claude" };
           { A.provider_id = "openai"; A.id = "gpt-4" } ]
     = "anthropic/claude\nopenai/gpt-4\nopenai/gpt-5\n"
    && A.models_output [ { A.provider_id = "p"; A.id = "m" } ] = "p/m\n");
  (* D134: Identity_wire configured/providers/shared/register/mcp
     boundary. *)
  let module IW = Identity_wire in
  let oidc_json134 name =
    Json.Object
      [ ("type", Json.String "oidc"); ("name", Json.String name);
        ("issuer", Json.String "https://idp.example.com");
        ("client_id", Json.String "client-1") ]
  in
  let provider134 ?name ?identity () : Config.provider =
    { Config.canonical = None; name; env = None; package = None;
      settings = None; headers = None; body = None; identity;
      discovery = None; models = None; compatibility = None }
  in
  let entry134 ?identities ?providers () : Config.t =
    { Config.empty with identities; providers }
  in
  let entries134 =
    [ entry134
        ~identities:
          [ ("corp", oidc_json134 "Acme");
            ( "cmd",
              Json.Object
                [ ("type", Json.String "command");
                  ("name", Json.String "Cmd");
                  ("command", Json.Array [ Json.String "tok" ]) ] );
            ("bad", Json.Object [ ("type", Json.String "wat") ]);
            ( "broken",
              Json.Object
                [ ("type", Json.String "oidc");
                  ("name", Json.String "Broken") ] ) ]
        ~providers:
          [ ("p1", provider134 ~name:"P One" ~identity:"corp" ());
            ("p2", provider134 ()) ]
        ();
      entry134
        ~identities:
          [ ("corp", oidc_json134 "Acme2"); ("extra", oidc_json134 "Extra") ]
        ~providers:
          [ ("p1", provider134 ~identity:"corp" ());
            ("p3", provider134 ~identity:"cmd" ());
            ("p4", provider134 ~identity:"ghost" ()) ]
        () ]
  in
  check "D134 configured order replace drop invalid"
    (List.map
       (fun (id, info) -> (id, Identity.name_of info))
       (IW.configured entries134)
     = [ ("cmd", "Cmd"); ("corp", "Acme2"); ("extra", "Extra") ]
    && IW.configured [] = []
    && IW.configured [ Config.empty ] = []);
  check "D134 providers later wins no-identity skipped"
    (IW.providers entries134
     = [ ("p1", ("corp", None)); ("p3", ("cmd", None));
         ("p4", ("ghost", None)) ]
    && IW.providers [] = []);
  let key134 = Credential.Key { key = "k"; metadata = None } in
  let owned134 =
    Credential.OAuth
      { method_id = "oidc"; refresh = "r"; access = "a"; expires = 0;
        metadata =
          Some
            [ ("issuer", Json.String "https://idp.example.com/");
              ("client_id", Json.String "client-1") ] }
  in
  let rejected134 =
    Credential.OAuth
      { method_id = "oidc"; refresh = "r"; access = "a"; expires = 0;
        metadata =
          Some
            [ ("issuer", Json.String "https://idp.example.com");
              ("client_id", Json.String "client-1");
              ("rejected", Json.Bool true) ] }
  in
  check "D134 shared groups oidc only"
    (match IW.shared_groups ~entries:entries134 ~provider_id:"p1" with
     | [ group ] ->
         group.Auth_models.identity_name = "Acme2"
         && group.shared_integration_id = "identity:corp"
         && group.status_of owned134 = None
         && group.status_of rejected134
            = Some
                { Auth_models.message = "The sign-in expired"; url = None }
         && group.status_of key134
            = Some
                { Auth_models.message =
                    "The saved sign-in is for a different identity provider";
                  url = None }
     | _ -> false);
  check "D134 shared groups empty cases"
    (IW.shared_groups ~entries:entries134 ~provider_id:"p3" = []
    && IW.shared_groups ~entries:entries134 ~provider_id:"p4" = []
    && IW.shared_groups ~entries:entries134 ~provider_id:"nope" = []);
  let identity134 : Identity.oidc =
    { Identity.name = "Acme2"; issuer = "https://idp.example.com";
      client_id = "client-1"; client_secret = None; scope = None;
      token = None; callback_port = None; redirect_uri = None }
  in
  check "D134 sign in method exact"
    (IW.sign_in_method ~id:"corp" identity134
     = Auth_login.OAuth_method
         { id = "identity:corp"; label = "Sign in with Acme2"; form = None });
  let integration134 id name : Connect.integration =
    { Connect.id; name; metadata_source = None;
      methods =
        [ Auth_login.Key_method { label = None; form = None } ];
      connections =
        [ Auth_models.Env_connection { name = "P_KEY"; status = None } ];
      experimental_status =
        Some { Auth_models.message = "keep"; url = Some "u" } }
  in
  let named134 =
    [ entry134
        ~identities:[ ("corp", oidc_json134 "Acme2");
                      ( "cmd",
                        Json.Object
                          [ ("type", Json.String "command");
                            ("name", Json.String "Cmd");
                            ( "command",
                              Json.Array [ Json.String "tok" ] ) ] ) ]
        ~providers:
          [ ("p1", provider134 ~name:"P One" ~identity:"corp" ());
            ("p3", provider134 ~identity:"cmd" ());
            ("p4", provider134 ~identity:"ghost" ()) ]
        () ]
  in
  let registered134 ~required ~credentials ?credential_entries items =
    IW.register_connect ~entries:named134 ~required ~credentials
      ?credential_entries items
  in
  check "D134 register untouched and command"
    (registered134 ~required:true ~credentials:(fun _ -> None)
       [ integration134 "other" "Other"; integration134 "p4" "P4" ]
     = [ integration134 "other" "Other"; integration134 "p4" "P4" ]
    && (match
          registered134 ~required:true ~credentials:(fun _ -> None)
            [ integration134 "p3" "P3" ]
        with
        | [ item ] ->
            item.Connect.methods = [] && item.name = "P3"
            && item.connections
               = (integration134 "p3" "P3").connections
        | _ -> false));
  check "D134 register oidc signed out required"
    (match
       registered134 ~required:true ~credentials:(fun _ -> None)
         [ integration134 "p1" "Orig" ]
     with
     | [ item ] ->
         item.Connect.name = "P One"
         && item.methods = [ IW.sign_in_method ~id:"corp" identity134 ]
         && item.connections
            = (integration134 "p1" "Orig").connections
         && item.experimental_status
            = Some
                { Auth_models.message = "Sign in with Acme2"; url = None }
     | _ -> false);
  check "D134 register oidc signed out not required keeps status"
    (match
       registered134 ~required:false ~credentials:(fun _ -> None)
         [ integration134 "p1" "Orig" ]
     with
     | [ item ] ->
         item.Connect.experimental_status
         = Some { Auth_models.message = "keep"; url = Some "u" }
     | _ -> false);
  check "D134 register oidc saved credential prepended"
    (match
       registered134 ~required:true
         ~credentials:(fun id ->
           if id = "identity:corp" then Some key134 else None)
         [ integration134 "p1" "Orig" ]
     with
     | [ item ] -> (
         item.Connect.experimental_status
         = Some { Auth_models.message = "keep"; url = Some "u" }
         &&
         match item.connections with
         | Auth_models.Credential_connection conn :: _ ->
             conn.id = "identity:corp" && conn.label = "Acme2"
             && conn.method_name = "oauth"
             && conn.identity = Some "Acme2"
             && conn.status
                = Some
                    { Auth_models.message =
                        "The saved sign-in is for a different identity \
                         provider";
                      url = None }
         | _ -> false)
     | _ -> false);
  let cred_entry134 id value : Credential.entry =
    { Credential.id; integration_id = "identity:corp"; label = id;
      active = true; value }
  in
  check "D134 register shared entries reversed real ids"
    (match
       registered134 ~required:true ~credentials:(fun _ -> None)
         ~credential_entries:(fun id ->
           if id = "identity:corp" then
             [ cred_entry134 "c1" key134; cred_entry134 "c2" owned134 ]
           else [])
         [ integration134 "p1" "Orig" ]
     with
     | [ item ] -> (
         (* saved=None + required still flags needs_auth even with
            shared entries present *)
         item.Connect.experimental_status
         = Some
             { Auth_models.message = "Sign in with Acme2"; url = None }
         &&
         match item.connections with
         | Auth_models.Credential_connection first
           :: Auth_models.Credential_connection second :: _ ->
             first.id = "c2" && first.method_name = "oauth"
             && first.status = None && second.id = "c1"
             && second.method_name = "key"
             && second.identity = Some "Acme2"
         | _ -> false)
     | _ -> false);
  let remote134 ?identity ?(oauth = Mcp.Oauth_default) url : Mcp.server_config
      =
    Mcp.Remote
      { Mcp.url; headers = None; oauth; identity; disabled = None;
        codemode = None; timeout = None; protocol = None; pool = None }
  in
  let local134 : Mcp.server_config =
    Mcp.Local
      { Mcp.command = [ "srv" ]; cwd = None; environment = None;
        disabled = None; codemode = None; timeout = None; protocol = None;
        pool = None }
  in
  check "D134 mcp credentials integration"
    (IW.mcp_credentials_integration ~name:"srv"
       (remote134 ~identity:"corp" "https://example.com/mcp")
     = Some "identity:corp"
    && IW.mcp_credentials_integration ~name:"srv"
         (remote134 "https://example.com/mcp")
       = Some "mcp_fe64838d80356515"
    && IW.mcp_credentials_integration ~name:"srv"
         (remote134 ~oauth:Mcp.Oauth_disabled "https://example.com/mcp")
       = None
    && IW.mcp_credentials_integration ~name:"srv" local134 = None);
  check "D134 mcp registration oidc command unknown local"
    (match
       IW.mcp_registration ~entries:named134 ~name:"srv"
         (remote134 ~identity:"corp" "https://example.com/mcp")
     with
     | Some reg ->
         reg.IW.integration_id = "mcp_fe64838d80356515"
         && reg.identity = Some "corp"
         && reg.method_ = IW.sign_in_method ~id:"corp" identity134
     | None -> false);
  check "D134 mcp registration none cases and plain remote"
    (IW.mcp_registration ~entries:named134 ~name:"srv"
       (remote134 ~identity:"cmd" "https://example.com/mcp")
     = None
    && IW.mcp_registration ~entries:named134 ~name:"srv"
         (remote134 ~identity:"ghost" "https://example.com/mcp")
       = None
    && IW.mcp_registration ~entries:named134 ~name:"srv" local134 = None
    && IW.mcp_registration ~entries:named134 ~name:"plain"
         (remote134 ~oauth:Mcp.Oauth_disabled "https://x.test/")
       = None
    &&
    match
      IW.mcp_registration ~entries:named134 ~name:"plain"
        (remote134 "https://x.test/")
    with
    | Some reg ->
        reg.IW.integration_id = "mcp_3048b7cc208cca61"
        && reg.identity = None
        && reg.method_
           = Auth_login.OAuth_method
               { id = "mcp_3048b7cc208cca61"; label = "plain"; form = None }
    | None -> false);
  (* D135: Config_wire observer_entries/create/reload boundary.
     Integration/Wellknown entries map to plain observer Document
     (not Integration_document), so layers() never drops them;
     shell/websearch/tool-output/snapshot replay over initial
     state on reload, while image/compaction/watcher/worktree
     editors only ever set and keep stale values when the key
     disappears. *)
  let module CW = Config_wire in
  let paths135 : Global_paths.t =
    { home = "/home/d135"; data = "/nonexistent-d135/data";
      cache = "/nonexistent-d135/cache";
      config = "/nonexistent-d135/config";
      state = "/nonexistent-d135/state"; tmp = "/nonexistent-d135/tmp";
      bin = "/nonexistent-d135/bin"; log = "/nonexistent-d135/log";
      repos = "/nonexistent-d135/repos";
      db = "/nonexistent-d135/opencode.db" }
  in
  let cfg135 ?shell ?snapshots ?extra () : Config.t =
    { Config.empty with shell; snapshots;
      extra = Option.value extra ~default:[] }
  in
  let doc135 info = Config_load.Document { path = None; info } in
  let full135 =
    cfg135 ~shell:"/bin/fish" ~snapshots:false
      ~extra:
        [ ( "tool_output",
            Json.Object
              [ ("max_lines", Json.Number "10");
                ("max_bytes", Json.Number "20") ] );
          ("websearch", Json.Object [ ("provider", Json.String "random") ]);
          ( "media",
            Json.Object
              [ ( "image",
                  Json.Object
                    [ ("auto_resize", Json.Bool true);
                      ("max_width", Json.Number "800") ] ) ] );
          ( "compaction",
            Json.Object
              [ ("auto", Json.Bool true); ("buffer", Json.Number "5");
                ( "keep",
                  Json.Object [ ("tokens", Json.Number "7") ] ) ] );
          ( "watcher",
            Json.Object
              [ ( "ignore",
                  Json.Array
                    [ Json.String "a"; Json.Number "1"; Json.String "b" ]
                ) ] );
          ( "worktree",
            Json.Object [ ("directory", Json.String "~/wt") ] ) ]
      ()
  in
  check "D135 observer entries map kinds order empty"
    (CW.observer_entries [] = []
    && CW.observer_entries
         [ doc135 full135;
           Config_load.Integration
             { integration_id = "org"; organization = Some "Acme";
               info = cfg135 ~shell:"/bin/int" () };
           Config_load.Wellknown
             { integration_id = "https://wk.example";
               info = cfg135 ~shell:"/bin/wk" () };
           Config_load.Directory "/cfgdir" ]
       = [ Config_observers.Document full135;
           Config_observers.Document (cfg135 ~shell:"/bin/int" ());
           Config_observers.Document (cfg135 ~shell:"/bin/wk" ());
           Config_observers.Directory "/cfgdir" ]);
  let wire135 =
    CW.create ~paths:paths135 ~directory:"/nonexistent-d135/proj"
      ~project_id:"p135"
      ~entries:
        [ doc135 full135; Config_load.Directory "/cfgdir";
          doc135 (cfg135 ~shell:"/bin/zsh" ~snapshots:true ()) ]
  in
  check "D135 create applies latest shell snapshot websearch tool-output"
    (wire135.CW.shell.Shell_select.shell = Some "/bin/zsh"
    && wire135.snapshot.Snapshot.enabled = true
    && wire135.websearch.Config_observers.selection
       = Some Config_observers.Random
    && wire135.tool_output.Tool_output.limits.Tool_output.max_lines = 10
    && wire135.tool_output.limits.max_bytes = 20
    && wire135.tool_output.directory
       = "/nonexistent-d135/data/tool-output");
  check "D135 create applies image compaction watcher worktree"
    (wire135.CW.image_limits.Config_observers.auto_resize = Some true
    && wire135.image_limits.max_width = Some 800
    && wire135.image_limits.max_height = None
    && wire135.image_limits.max_base64_bytes = None
    && wire135.compaction.Config_observers.auto = Some true
    && wire135.compaction.background = None
    && wire135.compaction.buffer = Some 5
    && wire135.compaction.keep = Some 7
    && !(wire135.watcher_ignore) = [ "a"; "b" ]
    && !(wire135.worktree_directory) = Some "/home/d135/wt");
  check "D135 create records home directory entries subscriber"
    (wire135.CW.home = "/home/d135"
    && wire135.directory = "/nonexistent-d135/proj"
    && List.length wire135.entries = 3
    && List.length !(wire135.current) = 3
    && List.length wire135.loaded.Config_observers.entries = 3
    && List.length !(wire135.subscribers) = 1);
  let integ135 =
    CW.create ~paths:paths135 ~directory:"/nonexistent-d135/proj"
      ~project_id:"p135"
      ~entries:
        [ Config_load.Integration
            { integration_id = "org"; organization = None;
              info =
                cfg135
                  ~extra:
                    [ ( "media",
                        Json.Object
                          [ ( "image",
                              Json.Object
                                [ ("max_width", Json.Number "111");
                                  ("max_height", Json.Number "222") ] )
                          ] ) ]
                  () };
          doc135
            (cfg135
               ~extra:
                 [ ( "media",
                     Json.Object
                       [ ( "image",
                           Json.Object
                             [ ("max_width", Json.Number "333") ] ) ] )
                 ]
               ()) ]
  in
  check "D135 integration document not layer-dropped"
    (integ135.CW.image_limits.Config_observers.max_width = Some 333
    && integ135.image_limits.max_height = Some 222);
  CW.reload wire135 [];
  check "D135 reload empty resets replayed domains"
    (wire135.CW.shell.Shell_select.shell = None
    && wire135.websearch.Config_observers.selection = None
    && wire135.tool_output.Tool_output.limits.Tool_output.max_lines
       = Tool_output.max_lines
    && wire135.tool_output.limits.max_bytes = Tool_output.max_bytes
    && wire135.snapshot.Snapshot.enabled = true
    && wire135.entries = [] && !(wire135.current) = []
    && wire135.loaded.Config_observers.entries = []);
  check "D135 reload empty keeps set-only domains stale"
    (wire135.CW.image_limits.Config_observers.max_width = Some 800
    && wire135.compaction.Config_observers.keep = Some 7
    && !(wire135.watcher_ignore) = [ "a"; "b" ]
    && !(wire135.worktree_directory) = Some "/home/d135/wt");
  CW.reload wire135
    [ doc135
        (cfg135 ~shell:"/bin/sh" ~snapshots:false
           ~extra:
             [ ("websearch", Json.Bool false);
               ( "tool_output",
                 Json.Object [ ("max_lines", Json.Number "3") ] );
               ( "media",
                 Json.Object
                   [ ( "image",
                       Json.Object
                         [ ("max_height", Json.Number "600") ] ) ] );
               ( "watcher",
                 Json.Object
                   [ ("ignore", Json.Array [ Json.String "c" ]) ] );
               ( "worktree",
                 Json.Object [ ("directory", Json.String "rel/wt") ] ) ]
           ()) ];
  check "D135 reload reapplies new entries partial tool-output"
    (wire135.CW.shell.Shell_select.shell = Some "/bin/sh"
    && wire135.snapshot.Snapshot.enabled = false
    && wire135.websearch.Config_observers.selection
       = Some Config_observers.Disabled
    && wire135.tool_output.Tool_output.limits.Tool_output.max_lines = 3
    && wire135.tool_output.limits.max_bytes = Tool_output.max_bytes
    && wire135.image_limits.Config_observers.max_height = Some 600
    && wire135.image_limits.max_width = Some 800
    && !(wire135.watcher_ignore) = [ "c" ]
    && !(wire135.worktree_directory)
       = Some "/nonexistent-d135/proj/rel/wt"
    && List.length wire135.entries = 1);
  CW.reload wire135
    [ doc135
        (cfg135
           ~extra:
             [ ("websearch", Json.Object [ ("provider", Json.String "acme") ]);
               ( "worktree",
                 Json.Object [ ("directory", Json.String "/abs/wt") ] ) ]
           ()) ];
  check "D135 reload websearch provider absolute worktree shell cleared"
    (wire135.CW.websearch.Config_observers.selection
     = Some (Config_observers.Provider "acme")
    && !(wire135.worktree_directory) = Some "/abs/wt"
    && wire135.shell.Shell_select.shell = None
    && wire135.snapshot.Snapshot.enabled = true);
  (* D136: Media_limit_wire route/of_history/removed_notes/
     append_notes/bound/measure/record boundary. Attachments
     without a string mime drop out of the media view, uri-only
     attachments count but carry no bytes, non-media history
     kinds map to empty user messages, and removed notes are
     recognized only by the exact "[This " prefix. Learned
     count caps are route-shared (clear_session does not clear
     them); payload caps stay session-scoped. *)
  let module MW = Media_limit_wire in
  let module ML = Media_limit in
  check "D136 recoveries recoverable route empty base"
    (MW.max_media_recoveries = 4 && MW.recoverable "media-limit"
    && MW.recoverable "payload-too-large"
    && not (MW.recoverable "Media-Limit")
    && not (MW.recoverable "")
    && MW.route ~provider_id:"prov" ~model_id:"model" ~base_url:""
       = "prov/model/"
    && MW.route ~provider_id:"prov" ~model_id:"model"
         ~base_url:"https://x.example"
       = "prov/model/https://x.example");
  let att136 fields = Message.Object fields in
  let img136 name =
    att136
      [ ("mime", Message.String "image/png");
        ("data", Message.String "AAAA"); ("name", Message.String name) ]
  in
  let user136 =
    Message.user ~files:
      [ img136 "a.png";
        att136 [ ("mime", Message.String "image/jpeg") ];
        att136 [ ("data", Message.String "AAAA") ];
        att136 [ ("mime", Message.Int 3); ("data", Message.String "AAAA") ];
        Message.String "not-an-object" ]
      "hello"
  in
  check "D136 of_history user attachments mime data remote drops"
    (MW.of_history [ user136 ]
     = [ { ML.role = "user";
           content =
             [ ML.Text "hello";
               ML.Media
                 { mime = "image/png"; name = Some "a.png";
                   source = ML.Base64 "AAAA" };
               ML.Media
                 { mime = "image/jpeg"; name = None; source = ML.Remote } ]
         } ]
    && MW.of_history [ Message.user "" ]
       = [ { ML.role = "user"; content = [] } ]);
  let model136 : Message.model_ref =
    { id = "m136"; providerID = "p136"; variant = None }
  in
  let tool136 state : Message.assistant_content =
    Message.Tool
      { id = "call136"; name = "read"; executed = None; native = None;
        state; time_created = 0L; time_ran = None; time_completed = None }
  in
  let assistant136 =
    Message.assistant ~agent:"a136" ~model:model136
      [ Message.Text { text = "hi"; native = None };
        Message.Reasoning
          { text = "secret"; native = None; time_created = None;
            time_completed = None };
        tool136
          (Message.Completed
             { input = [];
               content =
                 [ Message.ToolText { text = "out" };
                   Message.ToolFile
                     { uri = "data:image/png;base64,AAAA";
                       mime = "image/png"; name = Some "t.png" } ];
               metadata = None });
        tool136
          (Message.Error
             { input = [];
               error = Message.error_of_message "boom";
               content = Some [ Message.ToolText { text = "err-out" } ];
               metadata = None });
        tool136
          (Message.Error
             { input = []; error = Message.error_of_message "boom2";
               content = None; metadata = None });
        tool136 (Message.Running { input = []; metadata = []; data = None });
        tool136 (Message.Streaming { input = "{" }) ]
  in
  check "D136 of_history assistant text completed error tools only"
    (MW.of_history [ assistant136 ]
     = [ { ML.role = "assistant";
           content =
             [ ML.Text "hi";
               ML.Tool_result
                 [ ML.Tool_text "out";
                   ML.Tool_file
                     { uri = "data:image/png;base64,AAAA";
                       mime = "image/png"; name = Some "t.png" } ];
               ML.Tool_result [ ML.Tool_text "err-out" ] ] } ]);
  check "D136 of_history synthetic system skill shell location empty kinds"
    (MW.of_history
       [ Message.synthetic "syn"; Message.system "sys";
         Message.skill ~skill:"s136" ~name:"n136" "skill-text";
         Message.shell ~shellID:"sh136" ~command:"ls" ~status:"exited"
           ~output:
             { Message.output = "file"; cursor = 4; size = 4;
               truncated = false }
           ();
         Message.shell ~shellID:"sh137" ~command:"pwd" ~status:"running"
           ();
         Message.location_switched
           { Message.directory = "/work/d136"; workspaceID = None };
         Message.AgentSelected
           { base = Message.base (); agent = "a136"; previous = None };
         Message.model_selected model136; Message.idle "done";
         Message.Compaction
           { base = Message.base (); reason = "auto";
             status = Message.Compaction_running { summary = "" } } ]
     = [ { ML.role = "user"; content = [ ML.Text "syn" ] };
         { ML.role = "system"; content = [ ML.Text "sys" ] };
         { ML.role = "user"; content = [ ML.Text "skill-text" ] };
         { ML.role = "user"; content = [ ML.Text "ls\nfile" ] };
         { ML.role = "user"; content = [ ML.Text "pwd" ] };
         { ML.role = "user";
           content =
             [ ML.Text "The working directory has been changed to /work/d136." ]
         };
         { ML.role = "user"; content = [] };
         { ML.role = "user"; content = [] };
         { ML.role = "user"; content = [] };
         { ML.role = "user"; content = [] } ]);
  check "D136 is_removed_note exact prefix"
    (MW.is_removed_note "[This image was removed"
    && MW.is_removed_note "[This "
    && not (MW.is_removed_note "[This")
    && not (MW.is_removed_note " [This image")
    && not (MW.is_removed_note ""));
  check "D136 removed_notes text and tool-text only per message"
    (MW.removed_notes
       [ { ML.role = "user";
           content =
             [ ML.Text "[This image was removed"; ML.Text "ordinary";
               ML.Media
                 { mime = "image/png"; name = None; source = ML.Remote } ]
         };
         { ML.role = "assistant";
           content =
             [ ML.Tool_result
                 [ ML.Tool_text "[This PDF was removed";
                   ML.Tool_text "plain";
                   ML.Tool_file
                     { uri = "x"; mime = "image/png"; name = None } ] ] };
         { ML.role = "user"; content = [] } ]
     = [ [ "[This image was removed" ]; [ "[This PDF was removed" ]; [] ]);
  let appended136 =
    MW.append_notes
      [ Message.user ~files:[ img136 "a.png" ] "hello";
        Message.user ~files:[ img136 "b.png" ] "";
        Message.synthetic ""; Message.assistant_text ~agent:"a136"
          ~model:model136 "hi";
        Message.system "sys"; Message.user "untouched" ]
      [ [ "note-a"; "note-b" ]; [ "note-c" ]; [ "note-d" ]; [ "note-e" ];
        [ "note-f" ]; [] ]
  in
  check "D136 append_notes user synthetic assistant system untouched"
    (match appended136 with
     | [ Message.User u1; Message.User u2; Message.Synthetic s1;
         Message.Assistant a1; Message.System sys1; Message.User u3 ] ->
         u1.text = "hello\n\nnote-a\n\nnote-b" && u1.files = None
         && u2.text = "note-c" && u2.files = None
         && s1.text = "\n\nnote-d"
         && a1.content
            = [ Message.Text { text = "hi"; native = None };
                Message.Text { text = "note-e"; native = None } ]
         && sys1.text = "sys" && u3.text = "untouched"
     | _ -> false);
  let measured136 =
    MW.measure_history
      [ Message.user ~files:
          [ img136 "a.png";
            att136 [ ("mime", Message.String "image/jpeg") ];
            att136
              [ ("mime", Message.String "application/pdf");
                ("data", Message.String "AAAAAA") ];
            att136
              [ ("mime", Message.String "audio/mpeg");
                ("data", Message.String "AAA") ];
            att136
              [ ("mime", Message.String "video/mp4");
                ("data", Message.String "AAAAA") ];
            att136
              [ ("mime", Message.String "text/plain");
                ("data", Message.String (String.make 100 'x')) ] ]
          "";
        assistant136 ]
  in
  check "D136 measure_history counts bytes remote unknown tool-data"
    (measured136
     = ( { ML.image = 3; pdf = 1; video = 1; audio = 1 }, 44 ));
  let six136 =
    List.init 6 (fun i ->
        Message.user ~files:[ img136 (Printf.sprintf "i%d.png" i) ] "")
  in
  let route136 =
    MW.route ~provider_id:"p136" ~model_id:"m136" ~base_url:""
  in
  let bound136, sent136 =
    MW.bound_history ~session_id:"ses_d136" ~route:route136 six136
  in
  check "D136 bound_history uncapped keeps history measured"
    (bound136 = six136
    && sent136 = ({ ML.image = 6; pdf = 0; video = 0; audio = 0 }, 24));
  check "D136 record_failure unknown and zero payload refused"
    (not
       (MW.record_failure ~session_id:"ses_d136" ~route:route136
          ~problem:"other" ~message:"x" ~sent:sent136)
    && not
         (MW.record_failure ~session_id:"ses_d136" ~route:route136
            ~problem:"payload-too-large" ~message:"x"
            ~sent:(ML.zero_counts, 0))
    && not
         (MW.record_failure ~session_id:"ses_d136" ~route:route136
            ~problem:"media-limit" ~message:"unrelated"
            ~sent:(ML.zero_counts, 0)));
  check "D136 record_failure media-limit explicit cap recorded"
    (MW.record_failure ~session_id:"ses_d136" ~route:route136
       ~problem:"media-limit"
       ~message:"Too many images: maximum of 4 images per request"
       ~sent:sent136);
  let capped136, capped_sent136 =
    MW.bound_history ~session_id:"ses_d136" ~route:route136 six136
  in
  check "D136 bound_history learned count cap drops oldest notes"
    (capped_sent136
     = ({ ML.image = 4; pdf = 0; video = 0; audio = 0 }, 16)
    && (match capped136 with
        | [ Message.User u1; Message.User u2; Message.User u3; _; _; _ ] ->
            MW.is_removed_note u1.text && MW.is_removed_note u2.text
            && u1.files = None && u2.files = None && u3.text = ""
            && u3.files <> None
        | _ -> false));
  MW.clear_session "ses_d136";
  let after_clear136, after_clear_sent136 =
    MW.bound_history ~session_id:"ses_d136" ~route:route136 six136
  in
  check "D136 clear_session keeps route-shared count cap"
    (after_clear_sent136 = capped_sent136
    && List.length after_clear136 = 6);
  let route136b =
    MW.route ~provider_id:"p136b" ~model_id:"m136" ~base_url:""
  in
  check "D136 record_failure payload cap recorded session scoped"
    (MW.record_failure ~session_id:"ses_d136b" ~route:route136b
       ~problem:"payload-too-large" ~message:"request entity too large"
       ~sent:(ML.zero_counts, 10));
  let payload136, payload_sent136 =
    MW.bound_history ~session_id:"ses_d136b" ~route:route136b six136
  in
  check "D136 bound_history payload cap drops to byte window"
    (payload_sent136
     = ({ ML.image = 2; pdf = 0; video = 0; audio = 0 }, 8)
    && (match payload136 with
        | [ Message.User u1; Message.User u2; Message.User u3;
            Message.User u4; Message.User u5; _ ] ->
            List.for_all MW.is_removed_note
              [ u1.text; u2.text; u3.text; u4.text ]
            && u5.text = "" && u5.files <> None
        | _ -> false));
  MW.clear_session "ses_d136b";
  let payload_cleared136, payload_cleared_sent136 =
    MW.bound_history ~session_id:"ses_d136b" ~route:route136b six136
  in
  check "D136 clear_session drops session payload cap"
    (payload_cleared136 = six136
    && payload_cleared_sent136
       = ({ ML.image = 6; pdf = 0; video = 0; audio = 0 }, 24));
  (* D137 Goal_wire storage/command/context/watchdog/sweep boundary
     (self-select, relay down): injected ops only, no production
     change. Pins create/pause/resume/clear effects, replace
     staleness, round scan paging, reminder insertion, watchdog
     events, sweep and server-command current-instance gating. *)
  (let module GW = Goal_wire in
   let store137 = Hashtbl.create 8 in
   let emitted137 = ref [] in
   let synthetics137 = ref [] in
   let prompts137 = ref [] in
   let titles137 = ref [] in
   let timers137 = Hashtbl.create 4 in
   let armed137 = ref [] in
   let warnings137 = ref [] in
   let generate137 = ref (Error "boom137") in
   let generate_calls137 = ref 0 in
   let history137 = ref [] in
   let sessions137 =
     [
       ("ses137", Session.create "ses137");
       ("ses137t", Session.create ~title:"Mine" "ses137t");
       ("parent137", Session.create "parent137");
       ( "child137",
         Session.create ~parentID:"parent137" "child137" );
     ]
   in
   let ops137 : GW.ops =
     {
       storage =
         {
           get = (fun k -> Hashtbl.find_opt store137 k);
           set = (fun k v -> Hashtbl.replace store137 k v);
           remove = (fun k -> Hashtbl.remove store137 k);
           scan =
             (fun prefix ->
               Hashtbl.fold
                 (fun k v acc ->
                   if
                     String.length k >= String.length prefix
                     && String.sub k 0 (String.length prefix) = prefix
                   then (k, v) :: acc
                   else acc)
                 store137 []);
         };
       emit_changed =
         (fun ~session_id goal ->
           emitted137 := (session_id, goal) :: !emitted137);
       synthetic =
         (fun ~session_id ~text ~description ~metadata ~delivery ->
           synthetics137 :=
             (session_id, text, description, metadata, delivery)
             :: !synthetics137);
       prompt =
         (fun ~session_id ~input:_ ~text ~metadata ->
           prompts137 := (session_id, text, metadata) :: !prompts137);
       generate =
         (fun ~session_id:_ ~prompt:_ ->
           incr generate_calls137;
           !generate137);
       compact = (fun ~session_id:_ -> ());
       get_session = (fun id -> List.assoc_opt id sessions137);
       update_title =
         (fun ~session_id ~title ->
           titles137 := (session_id, title) :: !titles137);
       history = (fun ~session_id:_ -> !history137);
       now_ms = (fun () -> 1000.);
       new_id = (fun () -> "goal137");
       boot = "boot137";
       arm_timer =
         (fun ~session_id ~delay_ms fire ->
           armed137 := (session_id, delay_ms) :: !armed137;
           Hashtbl.replace timers137 session_id fire);
       disarm_timer = (fun ~session_id -> Hashtbl.remove timers137 session_id);
       has_timer = (fun ~session_id -> Hashtbl.mem timers137 session_id);
       log_warning = (fun m -> warnings137 := m :: !warnings137);
     }
   in
   let t137 = GW.create ops137 in
   let input137 ?(delivery = Session_runner.Steer) text : GW.prompt_input =
     { text; files = []; agents = []; skills = []; delivery }
   in
   check "D137 metadata exact"
     (GW.metadata "g1"
      = [ ("source", Message.String "goal"); ("goalID", Message.String "g1") ]);
   check "D137 command_registration"
     (GW.command_registration.Tui_slash.server_name = "goal"
     && GW.command_registration.Tui_slash.server_description
        = Some Goal.command_description);
   let payload137 =
     GW.prompt_input_of_payload ~text:"hi"
       (Json.Object
          [
            ("files", Json.Array [ Json.String "f" ]);
            ("agents", Json.String "not-array");
            ("delivery", Json.String "queue");
          ])
   in
   check "D137 prompt_input_of_payload queue and non-array dropped"
     (payload137.delivery = Session_runner.Queue
     && payload137.files = [ Json.String "f" ]
     && payload137.agents = [] && payload137.skills = []);
   check "D137 prompt_input_of_payload garbage delivery steers"
     ((GW.prompt_input_of_payload ~text:"hi"
         (Json.Object [ ("delivery", Json.String "later") ]))
        .delivery
      = Session_runner.Steer);
   check "D137 empty command no goal is usage"
     (GW.execute_outcome t137 ~session_id:"ses137" (input137 "")
      = Error Goal.usage);
   check "D137 pause/resume/clear without goal refused"
     (GW.execute_outcome t137 ~session_id:"ses137" (input137 "pause")
      = Error "No active goal to pause."
     && GW.execute_outcome t137 ~session_id:"ses137" (input137 "resume")
        = Error "No paused goal to resume."
     && GW.execute_outcome t137 ~session_id:"ses137" (input137 "clear")
        = Error "No goal is set.");
   check "D137 create queued kickoff admitted"
     (GW.execute_outcome t137 ~session_id:"ses137"
        (input137 ~delivery:Session_runner.Queue "Ship 137")
      = Ok true);
   let goal137 = Option.get (GW.rpc_get t137 "ses137") in
   check "D137 create stored active rounds0 boot"
     (goal137.id = "goal137" && goal137.objective = "Ship 137"
     && goal137.status = Goal.Active && goal137.rounds = 0
     && goal137.boot = "boot137"
     && Hashtbl.mem store137 "session:ses137"
     && List.length !emitted137 = 1);
   check "D137 create synthetic keeps queue delivery and description"
     (match !synthetics137 with
      | [ (sid, _text, Some description, metadata, delivery) ] ->
          sid = "ses137" && description = "Goal: Ship 137"
          && delivery = Session_runner.Queue
          && List.assoc_opt "goalID" metadata
             = Some (Message.String "goal137")
      | _ -> false);
   check "D137 create root-fallback title updated"
     (!titles137 = [ ("ses137", "Ship 137") ]);
   check "D137 context reminder after first message"
     (match
        GW.context t137 ~session_id:"ses137"
          [ Message.user "hi"; Message.user "there" ]
      with
      | [ Message.User _; Message.User reminder; Message.User _ ] ->
          reminder.text = Goal.reminder "Ship 137"
      | _ -> false);
   check "D137 context objective visible no reminder"
     (let visible137 = [ Message.user (Goal.kickoff "Ship 137") ] in
      GW.context t137 ~session_id:"ses137" visible137 = visible137);
   check "D137 context empty history reminder alone"
     (match GW.context t137 ~session_id:"ses137" [] with
      | [ Message.User reminder ] ->
          reminder.text = Goal.reminder "Ship 137"
      | _ -> false);
   check "D137 replace stale expected refused no emit"
     (not
        (GW.replace t137 "ses137"
           { goal137 with updated_at = goal137.updated_at +. 1. }
           { goal137 with rounds = 9 })
     && List.length !emitted137 = 1
     && (Option.get (GW.read t137 "ses137")).rounds = 0);
   check "D137 replace exact expected applies"
     (GW.replace t137 "ses137" goal137 { goal137 with rounds = 2 }
     && (Option.get (GW.read t137 "ses137")).rounds = 2);
   check "D137 pause writes only no turn"
     (GW.execute_outcome t137 ~session_id:"ses137" (input137 "pause")
      = Ok false
     && (let g = Option.get (GW.read t137 "ses137") in
         g.status = Goal.Paused && g.reason = Some "Paused by the user")
     && List.length !synthetics137 = 1);
   check "D137 resume synthetic steers even when queued"
     (GW.execute_outcome t137 ~session_id:"ses137"
        (input137 ~delivery:Session_runner.Queue "resume")
      = Ok true
     && (let g = Option.get (GW.read t137 "ses137") in
         g.status = Goal.Active && g.rounds = 1 && g.reason = None)
     && (match !synthetics137 with
         | (_, _, None, _, delivery) :: _ ->
             delivery = Session_runner.Steer
         | _ -> false));
   let model137 : Message.model_ref =
     { id = "m137"; providerID = "p137"; variant = None }
   in
   let tool137 =
     Message.assistant ~agent:"a137" ~model:model137
       [
         Message.Tool
           {
             id = "call137";
             name = "read";
             executed = None;
             native = None;
             state = Message.Streaming { input = "" };
             time_created = 0L;
             time_ran = None;
             time_completed = None;
           };
       ]
   in
   check "D137 round_message marker only for own goal"
     (GW.round_message ~goal_id:"goal137"
        (Message.synthetic
           ~metadata:(GW.metadata "goal137")
           "kickoff")
      = Goal.Round_marker "goal137"
     && GW.round_message ~goal_id:"goal137"
          (Message.user ~metadata:(GW.metadata "other") "hello")
        = Goal.Round_user "hello"
     && GW.round_message ~goal_id:"goal137" tool137
        = Goal.Round_assistant_tool
     && GW.round_message ~goal_id:"goal137"
          (Message.assistant_text ~agent:"a137" ~model:model137 "done")
        = Goal.Round_assistant
     && GW.round_message ~goal_id:"goal137" (Message.system "sys")
        = Goal.Round_other);
   history137 :=
     [
       Message.user " newest ";
       tool137;
       Message.synthetic ~metadata:(GW.metadata "goal137") "kickoff";
       Message.user "older";
     ];
   check "D137 round stops at own marker"
     (GW.round t137 "ses137" "goal137" = (true, Some [ "newest" ]));
   history137 := [];
   check "D137 round empty history progress default"
     (GW.round t137 "ses137" "goal137" = (true, None));
   history137 :=
     List.init 25 (fun i -> Message.user (Printf.sprintf "u%d" i));
   check "D137 round paged past 20 without marker"
     (GW.round t137 "ses137" "goal137" = (true, None));
   GW.watch t137 "ses137";
   check "D137 watch arms wait limit for active goal"
     (Hashtbl.mem timers137 "ses137"
     && List.hd !armed137 = ("ses137", Goal.wait_limit_ms));
   (Hashtbl.find timers137 "ses137") ();
   check "D137 watch fire pauses with wait reason"
     (let g = Option.get (GW.read t137 "ses137") in
      g.status = Goal.Paused && g.reason = Some Goal.wait_pause_reason);
   let active137 =
     { (Option.get (GW.read t137 "ses137")) with
       status = Goal.Active;
       reason = None;
       updated_at = 2000.
     }
   in
   GW.write t137 "ses137" (Some active137);
   GW.watch t137 "ses137";
   GW.write t137 "ses137" (Some { active137 with updated_at = 3000. });
   (Hashtbl.find timers137 "ses137") ();
   check "D137 watch fire stale goal does not settle"
     ((Option.get (GW.read t137 "ses137")).status = Goal.Active);
   GW.on_event t137 ~session_id:"ses137" `Execution_started;
   check "D137 execution started disarms"
     (not (Hashtbl.mem timers137 "ses137"));
   GW.on_event t137 ~session_id:"ses137" `Execution_succeeded;
   check "D137 execution succeeded re-arms active"
     (Hashtbl.mem timers137 "ses137");
   GW.on_event t137 ~session_id:"ses137" (`Execution_interrupted "shutdown");
   check "D137 interrupted non-user keeps active"
     ((Option.get (GW.read t137 "ses137")).status = Goal.Active);
   GW.on_event t137 ~session_id:"ses137" (`Execution_interrupted "user");
   check "D137 interrupted user pauses"
     (let g = Option.get (GW.read t137 "ses137") in
      g.status = Goal.Paused && g.reason = Some "Stopped by the user");
   GW.on_event t137 ~session_id:"ses137" (`Execution_failed "boom");
   check "D137 failed on paused goal is no-op"
     ((Option.get (GW.read t137 "ses137")).reason
      = Some "Stopped by the user");
   GW.write t137 "ses137"
     (Some
        { (Option.get (GW.read t137 "ses137")) with
          status = Goal.Active;
          reason = None;
          updated_at = 4000.
        });
   GW.on_event t137 ~session_id:"ses137" (`Execution_failed "boom");
   check "D137 failed pauses active with message"
     (let g = Option.get (GW.read t137 "ses137") in
      g.status = Goal.Paused
      && g.reason = Some "The session failed: boom");
   GW.write t137 "parent137"
     (Some { active137 with id = "goal137p"; updated_at = 5000. });
   Hashtbl.replace timers137 "parent137" (fun () -> ());
   let armed_before137 = List.length !armed137 in
   GW.on_event t137 ~session_id:"child137" `Step_started;
   check "D137 step in child re-arms waiting parent"
     (List.length !armed137 = armed_before137 + 1
     && List.hd !armed137 = ("parent137", Goal.wait_limit_ms));
   Hashtbl.remove timers137 "parent137";
   GW.on_event t137 ~session_id:"child137" `Step_ended;
   check "D137 step with untimed parent climbs and stops"
     (List.length !armed137 = armed_before137 + 1);
   check "D137 idle without goal does not judge"
     (GW.idle t137 ~session_id:"ses137t" ~background:[];
      !generate_calls137 = 0 && !warnings137 = []);
   GW.write t137 "ses137"
     (Some
        { (Option.get (GW.read t137 "ses137")) with
          status = Goal.Active;
          reason = None;
          rounds = 1;
          updated_at = 6000.
        });
   GW.idle t137 ~session_id:"ses137" ~background:[];
   check "D137 idle judge error warns and pauses"
     (!generate_calls137 = 1
     && !warnings137 = [ "goal continuation failed: boom137" ]
     && (let g = Option.get (GW.read t137 "ses137") in
         g.status = Goal.Paused
         && g.reason = Some Goal.error_pause_reason));
   check "D137 server command wrong name falls through"
     (GW.execute_server_command ~session_id:"ses137" ~name:"other"
        ~text:"clear" ~payload:(Json.Object [])
      = None);
   check "D137 server command clear writes only"
     (GW.execute_server_command ~session_id:"ses137" ~name:"goal"
        ~text:"clear"
        ~payload:
          (Json.Object [ ("delivery", Json.String "queue") ])
      = Some (Ok false)
     && GW.read t137 "ses137" = None
     && not (Hashtbl.mem store137 "session:ses137"));
   let other137 = GW.create ops137 in
   GW.clear_current t137;
   check "D137 clear_current non-owner keeps current"
     (GW.execute_server_command ~session_id:"ses137" ~name:"goal"
        ~text:"clear" ~payload:(Json.Object [])
      = Some (Error "No goal is set."));
   GW.clear_current other137;
   check "D137 clear_current owner disables server command"
     (GW.execute_server_command ~session_id:"ses137" ~name:"goal"
        ~text:"clear" ~payload:(Json.Object [])
      = None);
   GW.notify_deleted "parent137";
   check "D137 notify_deleted without current is no-op"
     (Hashtbl.mem store137 "session:parent137");
   GW.set_current t137;
   GW.notify_deleted "parent137";
   check "D137 notify_deleted drops goal and timer"
     (not (Hashtbl.mem store137 "session:parent137")
     && not (Hashtbl.mem timers137 "parent137"));
   let synthetics_before137 = List.length !synthetics137 in
   check "D137 attached create prompts instead of synthetic"
     (GW.execute_outcome t137 ~session_id:"ses137t"
        { (input137 "Attached 137") with
          files = [ Json.String "f137" ]
        }
      = Ok true
     && List.length !prompts137 = 1
     && List.length !synthetics137 = synthetics_before137
     && !titles137 = [ ("ses137", "Ship 137") ]);
   GW.write t137 "ses137t" None;
   check "D137 write none removes and emits none"
     (GW.read t137 "ses137t" = None
     && (match !emitted137 with
         | ("ses137t", None) :: _ -> true
         | _ -> false));
   Hashtbl.replace store137 "session:ses137t" (Json.String "junk");
   check "D137 read unparseable stored goal is none"
     (GW.read t137 "ses137t" = None);
   (* sweep on a fresh store: drop missing, pause stale-boot active,
      keep same-boot active and stale-boot paused *)
   let store137s = Hashtbl.create 8 in
   let seed137 sid goal =
     Hashtbl.replace store137s (Goal.storage_key sid)
       (Goal.state_to_json goal)
   in
   seed137 "ses137" { active137 with boot = "old-boot" };
   seed137 "ses137t"
     { active137 with status = Goal.Paused; boot = "old-boot" };
   seed137 "parent137" active137;
   seed137 "ghost137" active137;
   let ops137s =
     { ops137 with
       storage =
         {
           get = (fun k -> Hashtbl.find_opt store137s k);
           set = (fun k v -> Hashtbl.replace store137s k v);
           remove = (fun k -> Hashtbl.remove store137s k);
           scan =
             (fun prefix ->
               Hashtbl.fold
                 (fun k v acc ->
                   if
                     String.length k >= String.length prefix
                     && String.sub k 0 (String.length prefix) = prefix
                   then (k, v) :: acc
                   else acc)
                 store137s []);
         }
     }
   in
   let t137s = GW.create ops137s in
   GW.sweep t137s;
   check "D137 sweep drop pause keep"
     (not (Hashtbl.mem store137s "session:ghost137")
     && (let g = Option.get (GW.read t137s "ses137") in
         g.status = Goal.Paused
         && g.reason = Some Goal.restart_pause_reason)
     && (Option.get (GW.read t137s "ses137t")).status = Goal.Paused
     && (Option.get (GW.read t137s "parent137")).status = Goal.Active);
   GW.set_current t137);
  (* D138 Repository_cache clone/cached/refresh/branch/failure
     boundary (self-select, relay down). Local git repo as remote. *)
  (let module RC = Repository_cache in
   let root138 =
     let path = Filename.temp_file "d138" "" in
     Unix.unlink path;
     Unix.mkdir path 0o755;
     path
   in
   let src138 = Filename.concat root138 "src" in
   let repos138 = Filename.concat root138 "repos" in
   let git138 args =
     let code, _, stderr = RC.run_capture ("git" :: args) in
     if code <> 0 then failwith ("D138 git setup: " ^ stderr)
   in
   let write138 path text =
     let oc = open_out path in
     output_string oc text;
     close_out oc
   in
   let read138 path =
     let ic = open_in path in
     let text = really_input_string ic (in_channel_length ic) in
     close_in ic;
     text
   in
   Unix.mkdir src138 0o755;
   git138 [ "init"; "-q"; "-b"; "main"; src138 ];
   git138 [ "-C"; src138; "config"; "user.email"; "a@b.c" ];
   git138 [ "-C"; src138; "config"; "user.name"; "a" ];
   write138 (Filename.concat src138 "f.txt") "one\n";
   git138 [ "-C"; src138; "add"; "." ];
   git138 [ "-C"; src138; "commit"; "-qm"; "one" ];
   git138 [ "-C"; src138; "checkout"; "-qb"; "feature/x" ];
   write138 (Filename.concat src138 "f.txt") "feat\n";
   git138 [ "-C"; src138; "commit"; "-qam"; "feat" ];
   git138 [ "-C"; src138; "checkout"; "-q"; "main" ];
   let advance138 text =
     write138 (Filename.concat src138 "f.txt") text;
     git138 [ "-C"; src138; "commit"; "-qam"; text ]
   in
   let kv138 = Hashtbl.create 8 in
   let kv_get138 key = Hashtbl.find_opt kv138 key in
   let kv_set138 key value = Hashtbl.replace kv138 key value in
   let reference138 : Repository.reference =
     {
       host = "example.com";
       path = "owner/repo138";
       segments = [ "owner"; "repo138" ];
       repo = "repo138";
       remote = src138;
       label = "example.com/owner/repo138";
       protocol = None;
     }
   in
   let ensure138 ?branch ?refresh now =
     RC.ensure ~repos:repos138 ~kv_get:kv_get138 ~kv_set:kv_set138
       ?branch ?refresh ~now_ms:(fun () -> now) reference138
   in
   let local138 =
     Filename.concat repos138 "example.com/owner/repo138"
   in
   let key138 = "repository-cache:" ^ local138 in
   let attempted138 () =
     match kv_get138 key138 with
     | Some json -> Json.find "attemptedAt" json
     | None -> None
   in
   check "D138 day_ms and error_message"
     (RC.day_ms = 86_400_000.
     && RC.error_message (RC.Invalid_branch "m") = "m"
     && RC.error_message (RC.Clone_failed "c") = "c"
     && RC.error_message (RC.Fetch_failed "f") = "f");
   check "D138 invalid branch refused before any work"
     (ensure138 ~branch:"-x" 1_000_000.
      = Error
          (RC.Invalid_branch
             "Branch must contain only alphanumeric characters, /, _, \
              ., and -, and cannot start with - or contain ..")
     && (match ensure138 ~branch:"a..b" 1_000_000. with
         | Error (RC.Invalid_branch _) -> true
         | _ -> false)
     && not (Sys.file_exists local138)
     && Hashtbl.length kv138 = 0);
   check "D138 first ensure clones and records attempt"
     (ensure138 1_000_000.
      = Ok { RC.status = RC.Cloned; local_path = local138 }
     && read138 (Filename.concat local138 "f.txt") = "one\n"
     && attempted138 () = Some (Json.Number "1000000"));
   advance138 "two\n";
   check "D138 daily fresh is cached despite upstream advance"
     (ensure138 (1_000_000. +. RC.day_ms -. 1.)
      = Ok { RC.status = RC.Cached; local_path = local138 }
     && read138 (Filename.concat local138 "f.txt") = "one\n"
     && attempted138 () = Some (Json.Number "1000000"));
   check "D138 daily due at exactly one day refreshes"
     (ensure138 (1_000_000. +. RC.day_ms)
      = Ok { RC.status = RC.Refreshed; local_path = local138 }
     && read138 (Filename.concat local138 "f.txt") = "two\n"
     && attempted138 () = Some (Json.Number "87400000"));
   Hashtbl.replace kv138 key138
     (Json.Object [ ("attemptedAt", Json.Number "0") ]);
   check "D138 never refresh stays cached when stale"
     (ensure138 ~refresh:RC.Never 999_000_000.
      = Ok { RC.status = RC.Cached; local_path = local138 });
   advance138 "three\n";
   check "D138 forced refresh ignores fresh attempt"
     (ensure138 ~refresh:RC.Forced 87_400_001.
      = Ok { RC.status = RC.Refreshed; local_path = local138 }
     && read138 (Filename.concat local138 "f.txt") = "three\n");
   advance138 "four\n";
   Hashtbl.replace kv138 key138
     (Json.Object [ ("refreshedAt", Json.Number "87400001") ]);
   check "D138 legacy refreshedAt alone does not suppress daily"
     (ensure138 87_400_002.
      = Ok { RC.status = RC.Refreshed; local_path = local138 }
     && read138 (Filename.concat local138 "f.txt") = "four\n");
   advance138 "five\n";
   Hashtbl.replace kv138 key138
     (Json.Object [ ("attemptedAt", Json.String "junk") ]);
   check "D138 garbage attemptedAt is due"
     (ensure138 87_400_003.
      = Ok { RC.status = RC.Refreshed; local_path = local138 }
     && read138 (Filename.concat local138 "f.txt") = "five\n");
   let branch_local138 = local138 ^ "@feature%2Fx" in
   check "D138 branch clone gets encoded own directory"
     (ensure138 ~branch:"feature/x" 2_000_000.
      = Ok { RC.status = RC.Cloned; local_path = branch_local138 }
     && read138 (Filename.concat branch_local138 "f.txt") = "feat\n"
     && read138 (Filename.concat local138 "f.txt") = "five\n");
   git138 [ "-C"; src138; "checkout"; "-q"; "feature/x" ];
   advance138 "feat2\n";
   git138 [ "-C"; src138; "checkout"; "-q"; "main" ];
   check "D138 branch forced refresh resets to origin branch"
     (ensure138 ~branch:"feature/x" ~refresh:RC.Forced 2_000_001.
      = Ok { RC.status = RC.Refreshed; local_path = branch_local138 }
     && read138 (Filename.concat branch_local138 "f.txt") = "feat2\n"
     && read138 (Filename.concat local138 "f.txt") = "five\n");
   git138
     [
       "-C";
       local138;
       "config";
       "remote.origin.url";
       Filename.concat root138 "elsewhere";
     ];
   check "D138 mismatched origin reclones even when never"
     (ensure138 ~refresh:RC.Never 3_000_000.
      = Ok { RC.status = RC.Cloned; local_path = local138 }
     && read138 (Filename.concat local138 "f.txt") = "five\n"
     && attempted138 () = Some (Json.Number "3000000"));
   let stale138 =
     Filename.concat repos138 "example.com/owner/repo138b"
   in
   RC.mkdir_p stale138;
   write138 (Filename.concat stale138 "junk.txt") "junk";
   check "D138 stale non-checkout tree is replaced by clone"
     (RC.ensure ~repos:repos138 ~kv_get:kv_get138 ~kv_set:kv_set138
        ~now_ms:(fun () -> 4_000_000.)
        { reference138 with
          path = "owner/repo138b";
          segments = [ "owner"; "repo138b" ];
          repo = "repo138b";
        }
      = Ok { RC.status = RC.Cloned; local_path = stale138 }
     && not (Sys.file_exists (Filename.concat stale138 "junk.txt"))
     && read138 (Filename.concat stale138 "f.txt") = "five\n");
   let missing138 = Filename.concat root138 "missing138" in
   check "D138 clone failure reports remote and records nothing"
     (match
        RC.ensure ~repos:repos138 ~kv_get:kv_get138 ~kv_set:kv_set138
          ~now_ms:(fun () -> 5_000_000.)
          { reference138 with
            path = "owner/missing138";
            segments = [ "owner"; "missing138" ];
            repo = "missing138";
            remote = missing138;
          }
      with
      | Error (RC.Clone_failed message) ->
          String.length message > 17
          && String.sub message 0 17 = "Failed to clone "
          && kv_get138
               ("repository-cache:"
               ^ Filename.concat repos138
                   "example.com/owner/missing138")
             = None
      | _ -> false);
   Unix.rename src138 (src138 ^ "-gone");
   check "D138 fetch failure reports and attempt already recorded"
     (match ensure138 ~refresh:RC.Forced 6_000_000. with
      | Error (RC.Fetch_failed message) ->
          String.length message > 17
          && String.sub message 0 17 = "Failed to fetch "
          && attempted138 () = Some (Json.Number "6000000")
      | _ -> false);
   Unix.rename (src138 ^ "-gone") src138;
   check "D138 recovered remote refreshes after fetch failure"
     (ensure138 ~refresh:RC.Forced 6_000_001.
      = Ok { RC.status = RC.Refreshed; local_path = local138 }));
  (* D139 Reference list/json/editor/ensure/polling boundary
     (self-select, relay down). Injected ensure/publish/schedule. *)
  (let module R = Reference in
   let local139 : R.source =
     R.Local
       { path = "/docs139"; description = Some "Docs"; hidden = Some true }
   in
   let git139 : R.source =
     R.Git
       {
         repository = "github:owner/repo139";
         branch = Some "feature/x";
         description = None;
         hidden = Some false;
       }
   in
   let infos139 =
     R.list_of "/repos139"
       [
         ("docs", local139);
         ( "bad",
           R.Git
             {
               repository = "";
               branch = None;
               description = None;
               hidden = None;
             } );
         ( "file",
           R.Git
             {
               repository = "file:///tmp/repo139";
               branch = None;
               description = None;
               hidden = None;
             } );
         ( "branch",
           R.Git
             {
               repository = "owner/repo139";
               branch = Some "-x";
               description = None;
               hidden = None;
             } );
         ("code", git139);
       ]
   in
   check "D139 list_of drops invalid file bad-branch keeps order"
     (List.map (fun (info : R.info) -> info.name) infos139
      = [ "docs"; "code" ]
     && (List.nth infos139 0).path = "/docs139"
     && (List.nth infos139 0).description = Some "Docs"
     && (List.nth infos139 0).hidden = Some true
     && (List.nth infos139 0).source = local139
     && (List.nth infos139 1).path
        = "/repos139/github.com/owner/repo139@feature%2Fx"
     && (List.nth infos139 1).description = None
     && (List.nth infos139 1).hidden = Some false
     && (List.nth infos139 1).source = git139);
   check "D139 source_to_json exact fields and omissions"
     (R.source_to_json local139
      = Json.Object
          [
            ("type", Json.String "local");
            ("path", Json.String "/docs139");
            ("description", Json.String "Docs");
            ("hidden", Json.Bool true);
          ]
     && R.source_to_json git139
        = Json.Object
            [
              ("type", Json.String "git");
              ("repository", Json.String "github:owner/repo139");
              ("branch", Json.String "feature/x");
              ("hidden", Json.Bool false);
            ]
     && R.source_to_json
          (R.Git
             {
               repository = "owner/repo139";
               branch = None;
               description = None;
               hidden = None;
             })
        = Json.Object
            [
              ("type", Json.String "git");
              ("repository", Json.String "owner/repo139");
            ]);
   check "D139 infos_to_json name path source only"
     (R.updated_event = "reference.updated"
     && R.infos_to_json infos139
        = Json.Array
            [
              Json.Object
                [
                  ("name", Json.String "docs");
                  ("path", Json.String "/docs139");
                  ("source", R.source_to_json local139);
                ];
              Json.Object
                [
                  ("name", Json.String "code");
                  ( "path",
                    Json.String
                      "/repos139/github.com/owner/repo139@feature%2Fx" );
                  ("source", R.source_to_json git139);
                ];
            ]);
   let ensures139 = ref [] in
   let fail139 = ref false in
   let publishes139 = ref 0 in
   let schedules139 = ref [] in
   let cancels139 = ref 0 in
   let service139 =
     R.make_service ~repos:"/repos139"
       ~ensure:(fun (input : R.ensure_input) ->
         ensures139 :=
           !ensures139
           @ [ (input.reference.path, input.branch, input.refresh) ];
         if !fail139 then failwith "D139 ensure boom")
       ~publish:(fun () -> incr publishes139)
       ~schedule:(fun ms callback ->
         schedules139 := !schedules139 @ [ (ms, callback) ];
         fun () -> incr cancels139)
   in
   check "D139 fresh service is empty and silent"
     (R.list service139 = [] && !publishes139 = 0 && !ensures139 = []
     && !schedules139 = []);
   let editor_seen139 = ref [] in
   R.transform service139 (fun (editor : R.editor) ->
       editor.add "docs"
         (R.Local
            { path = "/old139"; description = None; hidden = None });
       editor.add "temp"
         (R.Local
            { path = "/temp139"; description = None; hidden = None });
       editor.add "docs" local139;
       editor_seen139 :=
         List.map fst (editor.list ())
         @ [
             (match editor.get "docs" with
              | Some source when source = local139 -> "get-docs"
              | _ -> "get-docs-miss");
             (match editor.get "missing" with
              | None -> "get-missing-none"
              | Some _ -> "get-missing-some");
           ];
       editor.remove "temp";
       editor.remove "missing");
   check "D139 editor replace in place remove get list"
     (!editor_seen139 = [ "docs"; "temp"; "get-docs"; "get-missing-none" ]
     && List.map (fun (info : R.info) -> info.name) (R.list service139)
        = [ "docs" ]
     && (List.hd (R.list service139)).path = "/docs139");
   check "D139 local-only publishes once no ensure no polling"
     (!publishes139 = 1 && !ensures139 = [] && !schedules139 = []);
   R.reload service139;
   check "D139 reload same projection is deduped"
     (!publishes139 = 1 && !ensures139 = [] && !schedules139 = []);
   let unregister139 =
     R.transform_scoped service139 (fun (editor : R.editor) ->
         editor.add "code" git139)
   in
   check "D139 git add ensures daily publishes schedules hourly"
     (List.map (fun (info : R.info) -> info.name) (R.list service139)
      = [ "docs"; "code" ]
     && !publishes139 = 2
     && !ensures139 = [ ("owner/repo139", Some "feature/x", "daily") ]
     && List.map fst !schedules139 = [ 3_600_000 ]
     && !cancels139 = 0);
   R.reload service139;
   check "D139 reload with git does not re-ensure or reschedule"
     (!publishes139 = 2 && List.length !ensures139 = 1
     && List.length !schedules139 = 1);
   (snd (List.nth !schedules139 0)) ();
   check "D139 polling fire refreshes and reschedules no publish"
     (List.length !ensures139 = 2 && List.length !schedules139 = 2
     && List.map fst !schedules139 = [ 3_600_000; 3_600_000 ]
     && !publishes139 = 2 && !cancels139 = 0);
   fail139 := true;
   (snd (List.nth !schedules139 1)) ();
   fail139 := false;
   check "D139 ensure failure swallowed polling still reschedules"
     (List.length !ensures139 = 3 && List.length !schedules139 = 3
     && !publishes139 = 2 && !cancels139 = 0);
   unregister139 ();
   check "D139 unregister git cancels polling publishes local only"
     (List.map (fun (info : R.info) -> info.name) (R.list service139)
      = [ "docs" ]
     && !publishes139 = 3 && !cancels139 = 1
     && List.length !ensures139 = 3);
   unregister139 ();
   check "D139 second unregister is a no-op"
     (!publishes139 = 3 && !cancels139 = 1);
   R.transform service139 (fun (editor : R.editor) ->
       editor.add "bad"
         (R.Git
            {
              repository = "";
              branch = None;
              description = None;
              hidden = None;
            }));
   check "D139 invalid git add leaves projection deduped silent"
     (List.map (fun (info : R.info) -> info.name) (R.list service139)
      = [ "docs" ]
     && !publishes139 = 3 && List.length !ensures139 = 3
     && List.length !schedules139 = 3 && !cancels139 = 1));
  (* D140 Mcp_resilience retry/cold-start/canonical/saved-key/codec
     boundary (self-select, relay down). Pure functions only;
     prune (sqlite) not exercised. *)
  (let module MR = Mcp_resilience in
   check "D140 constants backoff cold ttl prefix"
     (MR.backoff_ms = 1_000 && MR.max_backoff_ms = 10_000
     && MR.cold_start_backoff_ms = 2_000 && MR.cold_start_retries = 6
     && MR.saved_prefix = "mcp/tools/"
     && MR.saved_ttl_ms = 2_592_000_000);
   let r1 = MR.next_retry None 5_000 in
   let r2 = MR.next_retry (Some r1) 5_000 in
   let r3 = MR.next_retry (Some r2) 5_000 in
   let r4 = MR.next_retry (Some r3) 5_000 in
   let r5 = MR.next_retry (Some r4) 5_000 in
   let r6 = MR.next_retry (Some r5) 5_000 in
   check "D140 retry doubles then caps at ten seconds"
     (List.map (fun (r : MR.retry) -> (r.failures, r.retry_at))
        [ r1; r2; r3; r4; r5; r6 ]
      = [
          (1, 6_000); (2, 7_000); (3, 9_000); (4, 13_000); (5, 15_000);
          (6, 15_000);
        ]);
   let rec cold140 previous acc =
     match MR.next_cold_start_retry previous 100 with
     | None -> List.rev acc
     | Some r -> cold140 (Some r) ((r.failures, r.retry_at) :: acc)
   in
   check "D140 cold start quadruples six times then stops"
     (cold140 None []
      = [
          (1, 2_100); (2, 8_100); (3, 32_100); (4, 128_100);
          (5, 512_100); (6, 2_048_100);
        ]
     && MR.next_cold_start_retry
          (Some { MR.failures = 6; retry_at = 0 })
          100
        = None);
   check "D140 canonical json sorts keys recursively keeps arrays"
     (MR.canonical_json
        (Json.Object
           [
             ( "b",
               Json.Array
                 [
                   Json.Number "2";
                   Json.Object
                     [ ("d", Json.Number "1"); ("a", Json.Bool true) ];
                 ] );
             ("a", Json.Null);
           ])
      = "{\"a\":null,\"b\":[2,{\"a\":true,\"d\":1}]}"
     && MR.canonical_json (Json.String "x\"y") = "\"x\\\"y\"");
   let remote140 : Mcp.remote =
     {
       url = "https://example.com/mcp140";
       headers = None;
       oauth = Mcp.Oauth_default;
       identity = None;
       disabled = None;
       codemode = None;
       timeout = None;
       protocol = None;
       pool = None;
     }
   in
   let key140 config = MR.saved_key config in
   check "D140 remote saved key exact hash"
     (key140 (Mcp.Remote remote140)
      = "mcp/tools/351e030da681f5cd1c6477b8526c2dcfbfe561b635c39ab4646b590069ea30b3");
   check "D140 remote key ignores transport enablement identity"
     (key140
        (Mcp.Remote
           {
             remote140 with
             oauth = Mcp.Oauth_disabled;
             identity = Some "id140";
             disabled = Some true;
             timeout =
               Some
                 { Mcp.startup = Some 1; catalog = None; execution = None };
             protocol = Some Mcp.Legacy;
             pool = Some true;
           })
      = key140 (Mcp.Remote remote140)
     && key140 (Mcp.Remote { remote140 with headers = Some [] })
        = key140 (Mcp.Remote remote140)
     && key140 (Mcp.Remote { remote140 with codemode = Some true })
        = key140 (Mcp.Remote remote140));
   check "D140 remote key tracks url headers codemode workspace credential"
     (key140
        (Mcp.Remote { remote140 with url = "https://example.com/other" })
      <> key140 (Mcp.Remote remote140)
     && key140
          (Mcp.Remote
             { remote140 with headers = Some [ ("a", "1"); ("b", "2") ] })
        = key140
            (Mcp.Remote
               { remote140 with headers = Some [ ("b", "2"); ("a", "1") ] })
     && key140
          (Mcp.Remote { remote140 with headers = Some [ ("a", "9") ] })
        <> key140 (Mcp.Remote remote140)
     && key140 (Mcp.Remote { remote140 with codemode = Some false })
        <> key140 (Mcp.Remote remote140)
     && MR.saved_key ~workspace_id:"ws140" (Mcp.Remote remote140)
        <> key140 (Mcp.Remote remote140)
     && MR.saved_key ~credential:"cred140" (Mcp.Remote remote140)
        <> key140 (Mcp.Remote remote140));
   let local140 : Mcp.local =
     {
       command = [ "srv140"; "--stdio" ];
       cwd = None;
       environment = None;
       disabled = None;
       codemode = None;
       timeout = None;
       protocol = None;
       pool = None;
     }
   in
   check "D140 local key ignores codemode transport tracks command env cwd"
     (key140 (Mcp.Local local140) <> key140 (Mcp.Remote remote140)
     && String.length (key140 (Mcp.Local local140))
        = String.length "mcp/tools/" + 64
     && key140
          (Mcp.Local
             {
               local140 with
               codemode = Some false;
               disabled = Some true;
               protocol = Some Mcp.Auto;
               pool = Some true;
             })
        = key140 (Mcp.Local local140)
     && key140 (Mcp.Local { local140 with environment = Some [] })
        = key140 (Mcp.Local local140)
     && key140
          (Mcp.Local
             { local140 with environment = Some [ ("A", "1"); ("B", "2") ] })
        = key140
            (Mcp.Local
               { local140 with environment = Some [ ("B", "2"); ("A", "1") ] })
     && key140 (Mcp.Local { local140 with command = [ "srv140" ] })
        <> key140 (Mcp.Local local140)
     && MR.saved_key ~cwd:"/work140" (Mcp.Local local140)
        <> key140 (Mcp.Local local140));
   let tool140 : Mcp.tool =
     {
       server = "srv140";
       name = "read140";
       title = Some "Read";
       description = None;
       input_schema =
         Json.Object [ ("type", Json.String "object") ];
       output_schema = None;
       annotations = Some (Json.Object [ ("readOnly", Json.Bool true) ]);
       meta = None;
       codemode = false;
     }
   in
   let skill_raw140 =
     Json.Object
       [
         ("uri", Json.String "skill://s140");
         ( "frontmatter",
           Json.Object
             [
               ("name", Json.String "s140");
               ("description", Json.String "d140");
             ] );
         ("resources", Json.String "dynamic");
       ]
   in
   let retained140 : MR.retained =
     {
       tools = [ tool140 ];
       instructions = Some "use140";
       skills =
         [
           {
             Mcp.uri = "skill://s140";
             frontmatter =
               Json.Object
                 [
                   ("name", Json.String "s140");
                   ("description", Json.String "d140");
                 ];
             resources = `Dynamic;
             raw = skill_raw140;
           };
         ];
     }
   in
   let encoded140 = MR.encode_saved ~updated:12345 retained140 in
   check "D140 encode_saved exact fields omissions"
     (encoded140
      = Json.Object
          [
            ("updated", Json.Number "12345");
            ("instructions", Json.String "use140");
            ("skills", Json.Array [ skill_raw140 ]);
            ( "tools",
              Json.Array
                [
                  Json.Object
                    [
                      ("name", Json.String "read140");
                      ("title", Json.String "Read");
                      ( "inputSchema",
                        Json.Object [ ("type", Json.String "object") ] );
                      ( "annotations",
                        Json.Object [ ("readOnly", Json.Bool true) ] );
                    ];
                ] );
          ]);
   check "D140 decode roundtrip sets server codemode true"
     (match MR.decode_saved ~server:"srv140" (Some encoded140) with
      | Some decoded ->
          decoded.instructions = Some "use140"
          && List.length decoded.skills = 1
          && (List.hd decoded.skills).uri = "skill://s140"
          && (match decoded.tools with
              | [ tool ] ->
                  tool.server = "srv140" && tool.name = "read140"
                  && tool.title = Some "Read" && tool.description = None
                  && tool.codemode
              | _ -> false)
      | None -> false);
   let saved140 tools =
     Some
       (Json.Object
          [ ("updated", Json.Number "1"); ("tools", Json.Array tools) ])
   in
   let good140 =
     Json.Object
       [
         ("name", Json.String "t140");
         ("title", Json.Number "7");
         ("description", Json.String "desc140");
         ("inputSchema", Json.Object [ ("type", Json.String "object") ]);
         ("outputSchema", Json.String "nope");
         ("annotations", Json.Array []);
         ("_meta", Json.Object [ ("k", Json.String "v") ]);
       ]
   in
   check "D140 decode drops wrongly typed optional fields"
     (match MR.decode_saved ~server:"s" (saved140 [ good140 ]) with
      | Some decoded -> (
          decoded.instructions = None && decoded.skills = []
          && match decoded.tools with
             | [ tool ] ->
                 tool.title = None
                 && tool.description = Some "desc140"
                 && tool.output_schema = None
                 && tool.annotations = None
                 && tool.meta
                    = Some (Json.Object [ ("k", Json.String "v") ])
             | _ -> false)
      | None -> false);
   check "D140 decode off-schema is a miss"
     (MR.decode_saved ~server:"s" None = None
     && MR.decode_saved ~server:"s" (Some (Json.Array [])) = None
     && MR.decode_saved ~server:"s"
          (Some (Json.Object [ ("tools", Json.Array []) ]))
        = None
     && MR.decode_saved ~server:"s"
          (Some
             (Json.Object
                [
                  ("updated", Json.String "1");
                  ("tools", Json.Array []);
                ]))
        = None
     && MR.decode_saved ~server:"s"
          (Some (Json.Object [ ("updated", Json.Number "1") ]))
        = None
     && MR.decode_saved ~server:"s"
          (saved140
             [
               Json.Object
                 [
                   ( "inputSchema",
                     Json.Object [ ("type", Json.String "object") ] );
                 ];
             ])
        = None
     && MR.decode_saved ~server:"s"
          (saved140
             [
               Json.Object
                 [
                   ("name", Json.String "t");
                   ("inputSchema", Json.String "object");
                 ];
             ])
        = None
     && MR.decode_saved ~server:"s"
          (saved140
             [
               good140;
               Json.Object
                 [
                   ("name", Json.String "bad");
                   ( "inputSchema",
                     Json.Object [ ("type", Json.String "array") ] );
                 ];
             ])
        = None);
   check "D140 decode drops invalid skills keeps valid"
     (match
        MR.decode_saved ~server:"s"
          (Some
             (Json.Object
                [
                  ("updated", Json.Number "1");
                  ("instructions", Json.Number "9");
                  ("tools", Json.Array []);
                  ( "skills",
                    Json.Array
                      [ Json.String "junk"; skill_raw140; Json.Object [] ]
                  );
                ]))
      with
      | Some decoded ->
          decoded.instructions = None && decoded.tools = []
          && List.map (fun (skill : Mcp.skill) -> skill.uri) decoded.skills
             = [ "skill://s140" ]
      | None -> false));
  (* D141 Runner_multistep surface/exit/stop-reason/ask/compaction-skip
     boundary (self-select, relay down). Declared test/model seam, not
     production-wired (module status note); pins are the seam contract:
     outcome mapping, permission-ask settlement per mode, compaction
     skip paths and unknown-session entry points. No provider turn is
     driven here. *)
  (let module RM = Runner_multistep in
   check "D141 surface names"
     (RM.surface_to_string RM.Run = "run"
     && RM.surface_to_string RM.Tui = "tui"
     && RM.surface_to_string RM.Acp = "acp");
   let err141 : Message.error =
     {
       Message.type_ = "provider.error";
       message = "boom141";
       status = None;
       retryAfterMs = None;
     }
   in
   check "D141 exit codes succeeded and no-work are zero"
     (RM.exit_code_of_outcome Session_runner.Succeeded = 0
     && RM.exit_code_of_outcome Session_runner.No_work = 0);
   check "D141 exit codes failure shapes are one"
     (RM.exit_code_of_outcome (Session_runner.Failed err141) = 1
     && RM.exit_code_of_outcome Session_runner.Interrupted = 1
     && RM.exit_code_of_outcome Session_runner.Declined = 1
     && RM.exit_code_of_outcome Session_runner.Busy = 1);
   check "D141 acp stop reason end turn default"
     (RM.acp_stop_reason Session_runner.Succeeded () = "end_turn"
     && RM.acp_stop_reason Session_runner.No_work () = "end_turn"
     && RM.acp_stop_reason (Session_runner.Failed err141) () = "end_turn"
     && RM.acp_stop_reason Session_runner.Busy () = "end_turn");
   check "D141 acp stop reason length and refusal refine"
     (RM.acp_stop_reason Session_runner.Succeeded ~finish:"length" ()
      = "max_tokens"
     && RM.acp_stop_reason (Session_runner.Failed err141) ~finish:"length" ()
        = "max_tokens"
     && RM.acp_stop_reason Session_runner.Succeeded
          ~finish:"content-filter" ()
        = "refusal"
     && RM.acp_stop_reason Session_runner.Succeeded
          ~error:"provider.content-filter" ()
        = "refusal");
   check "D141 acp stop reason cancelled wins over length"
     (RM.acp_stop_reason Session_runner.Interrupted ~finish:"length" ()
      = "cancelled"
     && RM.acp_stop_reason Session_runner.Declined () = "cancelled"
     && RM.acp_stop_reason Session_runner.Succeeded ~error:"aborted" ()
        = "cancelled"
     && RM.acp_stop_reason (Session_runner.Failed err141) ~finish:"length"
          ~error:"aborted" ()
        = "cancelled");
   let request141 required : Permission.request =
     {
       Permission.id = "per_d141";
       session_id = "ses_d141";
       action = "edit";
       resources = [ "a.txt" ];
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
   in
   let asked141 = ref 0 in
   let on_event141 = function
     | RM.Permission_asked _ -> incr asked141
     | _ -> ()
   in
   let noninteractive141 auto =
     RM.ask_of_mode on_event141 (RM.Noninteractive { auto })
   in
   check "D141 noninteractive auto approves optional once"
     (noninteractive141 true (request141 false) = (Permission.Once, None)
     && !asked141 = 1);
   check "D141 noninteractive auto still rejects required with feedback"
     (noninteractive141 true (request141 true)
      = (Permission.Reject, Some Permission.permission_rejected_feedback)
     && !asked141 = 2);
   check "D141 noninteractive without auto rejects optional"
     (noninteractive141 false (request141 false)
      = (Permission.Reject, Some Permission.permission_rejected_feedback)
     && !asked141 = 3);
   let delegated141 = ref 0 in
   let delegate141 _request =
     incr delegated141;
     (Permission.Always, Some "delegated141")
   in
   let autoaccept141 =
     RM.ask_of_mode on_event141 (RM.Autoaccept { ask = delegate141 })
   in
   check "D141 autoaccept settles optional silently"
     (autoaccept141 (request141 false) = (Permission.Once, None)
     && !asked141 = 3 && !delegated141 = 0);
   check "D141 autoaccept delegates required with event"
     (autoaccept141 (request141 true)
      = (Permission.Always, Some "delegated141")
     && !asked141 = 4 && !delegated141 = 1);
   let interactive141 =
     RM.ask_of_mode on_event141 (RM.Interactive delegate141)
   in
   check "D141 interactive always delegates with event"
     (interactive141 (request141 false)
      = (Permission.Always, Some "delegated141")
     && !asked141 = 5 && !delegated141 = 2);
   let store141 = Session_store.create_store () in
   let agents141 =
     Agent.registry_of [ Agent.default_info "build" ]
   in
   let events141 = ref [] in
   let make141 ?compaction () =
     RM.create ~surface:RM.Run ~store:store141 ~agents:agents141
       ~cwd:(make_dir ())
       ~provider:(fun _request -> [])
       ~sleep_ms:(fun _ -> ())
       ~on_event:(fun event -> events141 := event :: !events141)
       ?compaction
       ~permission_mode:(RM.Noninteractive { auto = false })
       ()
   in
   let runner141 = make141 () in
   let stats141 = RM.stats runner141 in
   check "D141 fresh stats zero and no compaction recorded"
     (stats141.RM.steps = 0 && stats141.RM.retries = 0
     && stats141.RM.titles = 0 && stats141.RM.compactions = 0
     && stats141.RM.permission_asks = 0
     && RM.last_compaction runner141 = None);
   check "D141 unknown session idle surface"
     (not (RM.is_active runner141 "ses_missing141")
     && RM.pending runner141 "ses_missing141" = []
     && not (RM.interrupt runner141 "ses_missing141"));
   check "D141 maybe compact without config skips silently"
     (RM.maybe_compact runner141 ~session_id:"ses_missing141"
        ~reason:Compaction.Auto_trigger
      = `Skipped
     && !events141 = []);
   let config141 : RM.compaction_config =
     {
       RM.settings = Compaction.default_settings;
       limit = { Compaction.context = 200_000; input = 0; output = 0 };
       summarize = (fun ~prompt:_ -> Some "summary141");
     }
   in
   let runner141c = make141 ~compaction:config141 () in
   check "D141 maybe compact missing session skips silently"
     (RM.maybe_compact runner141c ~session_id:"ses_missing141"
        ~reason:Compaction.Auto_trigger
      = `Skipped
     && !events141 = []);
   let session141 = new_session store141 in
   let sid141 = Session.id session141 in
   check "D141 entries of empty session"
     (RM.entries_of session141 = []);
   check "D141 auto compact not due skips with event"
     (RM.maybe_compact runner141c ~session_id:sid141
        ~reason:Compaction.Auto_trigger
      = `Skipped
     && !events141 = [ RM.Compaction_skipped { session_id = sid141 } ]);
   check "D141 manual compact empty history skips with event"
     (RM.compact_now runner141c ~session_id:sid141 = `Skipped
     && List.length !events141 = 2
     && RM.last_compaction runner141c = None
     && (RM.stats runner141c).RM.compactions = 0);
   check "D141 run prompt unknown session exit one"
     (RM.run_prompt runner141 ~session_id:"ses_missing141" "hi141"
      = (1, Error "Session not found: ses_missing141"));
   check "D141 acp prompt unknown session errors"
     (RM.acp_prompt runner141 ~session_id:"ses_missing141" "hi141"
      = Error "Session not found: ses_missing141");
   check "D141 tui submit and queue unknown session error"
     (RM.tui_submit runner141 ~session_id:"ses_missing141" "hi141"
      = Error "Session not found: ses_missing141"
     && RM.tui_queue runner141 ~session_id:"ses_missing141" "hi141"
        = Error "Session not found: ses_missing141");
   check "D141 drain unknown session errors"
     (RM.drain runner141 ~session_id:"ses_missing141" ()
      = Error "Session not found: ses_missing141"));
  let module UL = Usage_limits in
  let make142 ~credential ~responses ~now =
    let queue = ref responses in
    let calls = ref [] in
    let refreshes = ref [] in
    let http : UL.http =
      {
        UL.get =
          (fun ~url ~headers ->
            calls := (url, headers) :: !calls;
            match !queue with
            | [] -> Error "no scripted response142"
            | response :: rest ->
                queue := rest;
                response);
      }
    in
    let service =
      UL.make_service ~credential ~http
        ~refresh:(fun name -> refreshes := name :: !refreshes)
        ~now_ms:(fun () -> !now)
    in
    (service, calls, refreshes)
  in
  let key142 metadata =
    Ok (Some (Credential.Key { key = "key142"; metadata }))
  in
  let meta142 =
    Some
      [
        ("orgID", Json.String "ws142");
        ("orgName", Json.String "Workspace 142");
        ("server", Json.String "https://console.example.test/base");
      ]
  in
  let budget142 =
    {|[{"ruleID":"rule142","limitDollars":100,"spentDollars":40.25,|}
    ^ {|"scope":"each","per":"model","coverage":"models",|}
    ^ {|"models":[{"providerID":"prov142","modelID":"mod142",|}
    ^ {|"name":"Model 142","spentDollars":3.5},|}
    ^ {|{"providerID":"prov142","modelID":"mod143","name":"Model 143"}],|}
    ^ {|"vendors":[{"name":"Vendor 142"}],|}
    ^ {|"inputPriceAtLeast":1.5,"picked":true,"shared":false,|}
    ^ {|"resetsAt":"2027-01-02T03:04:05Z"}]|}
  in
  let go142 =
    {|{"usage":{"rolling":{"status":"ok","percent":12.5,|}
    ^ {|"resetsAt":"2027-01-02T03:04:05Z"},|}
    ^ {|"weekly":{"status":"rate-limited","percent":100,|}
    ^ {|"resetsAt":"2027-01-02T03:04:05Z"},|}
    ^ {|"monthly":{"status":"ok","percent":0,|}
    ^ {|"resetsAt":"2027-01-02T03:04:05Z"}}}|}
  in
  check "D142 unavailable tag"
    ((UL.unavailable "x142").UL.tag = "UsageLimits.UnavailableError"
    && (UL.unavailable "x142").UL.message = "x142");
  let now142 = ref 1_000_000 in
  let service142, calls142, refreshes142 =
    make142
      ~credential:(fun () -> key142 meta142)
      ~responses:
        [
          Ok (200, budget142); Ok (200, go142); Ok (200, budget142);
          Ok (200, go142); Ok (200, budget142); Ok (200, go142);
        ]
      ~now:now142
  in
  let info142 =
    match UL.get service142 with
    | Ok (Some info) -> info
    | _ -> failwith "test_serve_slice_a: D142 happy get"
  in
  check "D142 info identity and usage url"
    (info142.UL.workspace_id = "ws142"
    && info142.UL.workspace_name = Some "Workspace 142"
    && info142.UL.usage_url
       = "https://console.example.test/base/ws142/activity/overview");
  check "D142 budget fields decoded"
    (match info142.UL.budgets with
    | [ budget ] ->
        budget.UL.id = "rule142" && budget.UL.limit = 100.0
        && budget.UL.spent = 40.25 && budget.UL.scope = "each"
        && budget.UL.per = "model" && budget.UL.coverage = "models"
        && budget.UL.vendors = [ "Vendor 142" ]
        && budget.UL.input_price_at_least = Some 1.5 && budget.UL.picked
        && not budget.UL.shared
        && budget.UL.resets_at = 1798859045000
        && (match budget.UL.models with
           | [ first; second ] ->
               first.UL.provider_id = "prov142"
               && first.UL.model_id = "mod142"
               && first.UL.name = "Model 142"
               && first.UL.spent = Some 3.5
               && second.UL.model_id = "mod143"
               && second.UL.spent = None
           | _ -> false)
    | _ -> false);
  check "D142 go meters decoded"
    (match info142.UL.go with
    | Some go ->
        go.UL.rolling.UL.percent = 12.5
        && not go.UL.rolling.UL.limited
        && go.UL.rolling.UL.resets_at = 1798859045000
        && go.UL.weekly.UL.percent = 100.0 && go.UL.weekly.UL.limited
        && go.UL.monthly.UL.percent = 0.0
        && not go.UL.monthly.UL.limited
    | None -> false);
  check "D142 request urls and headers"
    (match List.rev !calls142 with
    | [ (budget_url, budget_headers); (go_url, go_headers) ] ->
        budget_url
        = "https://console.example.test/base/api/policies/current-budgets"
        && List.mem ("accept", "application/json") budget_headers
        && List.mem ("authorization", "Bearer key142") budget_headers
        && List.mem ("x-org-id", "ws142") budget_headers
        && go_url = "https://console.example.test/zen/go/v1/usage"
        && List.mem ("accept", "application/json") go_headers
        && List.mem ("authorization", "Bearer key142") go_headers
        && List.mem ("x-opencode-org-id", "ws142") go_headers
    | _ -> false);
  check "D142 first go read announces refresh once"
    (!refreshes142 = [ "opencode" ]);
  now142 := !now142 + 59_999;
  ignore (UL.get service142);
  check "D142 announce throttled inside a minute"
    (!refreshes142 = [ "opencode" ]);
  now142 := !now142 + 1;
  ignore (UL.get service142);
  check "D142 announce again at sixty seconds"
    (!refreshes142 = [ "opencode"; "opencode" ]);
  let gate142 credential =
    let service, calls, _ =
      make142 ~credential ~responses:[] ~now:(ref 0)
    in
    (UL.get service, !calls)
  in
  check "D142 credential error is unavailable"
    (match gate142 (fun () -> Error "resolve142") with
    | Error error, [] ->
        error.UL.tag = "UsageLimits.UnavailableError"
        && error.UL.message = "resolve142"
    | _ -> false);
  check "D142 no credential shows nothing"
    (gate142 (fun () -> Ok None) = (Ok None, []));
  check "D142 external credential shows nothing"
    (gate142
       (fun () ->
         Ok
           (Some
              (Credential.External
                 { method_id = "ext142"; metadata = meta142 })))
    = (Ok None, []));
  check "D142 missing or non-string org shows nothing"
    (gate142 (fun () -> key142 None) = (Ok None, [])
    && gate142
         (fun () -> key142 (Some [ ("orgID", Json.Bool true) ]))
       = (Ok None, []));
  let halves142 responses =
    let service, calls, refreshes =
      make142
        ~credential:(fun () -> key142 meta142)
        ~responses ~now:(ref 0)
    in
    (UL.get service, List.rev !calls, !refreshes)
  in
  check "D142 both halves 403 show empty without announce"
    (match halves142 [ Ok (403, "no"); Ok (403, "no") ] with
    | Ok (Some info), [ _; _ ], [] ->
        info.UL.budgets = [] && info.UL.go = None
    | _ -> false);
  check "D142 budgets 500 unavailable and go not read"
    (match halves142 [ Ok (500, "no") ] with
    | Error error, [ _ ], [] ->
        error.UL.message
        = "OpenCode Console budgets are unavailable: status 500"
    | _ -> false);
  check "D142 budgets transport error unavailable"
    (match halves142 [ Error "boom142" ] with
    | Error error, [ _ ], [] ->
        error.UL.message
        = "OpenCode Console budgets are unavailable: boom142"
    | _ -> false);
  check "D142 invalid budget literal rejected"
    (match
       halves142
         [
           Ok
             ( 200,
               {|[{"ruleID":"r","limitDollars":1,"spentDollars":0,|}
               ^ {|"scope":"all","per":"set","coverage":"all",|}
               ^ {|"models":[],"vendors":[],"picked":false,|}
               ^ {|"shared":true,"resetsAt":"2027-01-02T03:04:05Z"}]|} );
         ]
     with
    | Error error, [ _ ], [] ->
        error.UL.message
        = "OpenCode Console budgets are unavailable: invalid response"
    | _ -> false);
  check "D142 go transport error unavailable"
    (match halves142 [ Ok (200, "[]"); Error "down142" ] with
    | Error error, [ _; _ ], [] ->
        error.UL.message = "OpenCode Go usage is unavailable: down142"
    | _ -> false);
  check "D142 invalid go meter status rejected"
    (match
       halves142
         [
           Ok (200, "[]");
           Ok
             ( 200,
               {|{"usage":{"rolling":{"status":"limited","percent":1,|}
               ^ {|"resetsAt":"2027-01-02T03:04:05Z"},|}
               ^ {|"weekly":{"status":"ok","percent":1,|}
               ^ {|"resetsAt":"2027-01-02T03:04:05Z"},|}
               ^ {|"monthly":{"status":"ok","percent":1,|}
               ^ {|"resetsAt":"2027-01-02T03:04:05Z"}}}|} );
         ]
     with
    | Error error, [ _; _ ], [] ->
        error.UL.message
        = "OpenCode Go usage is unavailable: invalid response"
    | _ -> false);
  let oauth142 =
    Credential.OAuth
      {
        method_id = "oauth142";
        refresh = "refresh142";
        access = "oauth-access142";
        expires = 0;
        metadata = Some [ ("orgID", Json.String "ws142") ];
      }
  in
  let service142o, calls142o, _ =
    make142
      ~credential:(fun () -> Ok (Some oauth142))
      ~responses:[ Ok (403, "no"); Ok (403, "no") ]
      ~now:(ref 0)
  in
  check "D142 oauth access and default server urls"
    (match (UL.get service142o, List.rev !calls142o) with
    | Ok (Some info), [ (budget_url, budget_headers); (go_url, _) ] ->
        info.UL.workspace_name = None
        && info.UL.usage_url
           = "https://opencode.ai/console/ws142/activity/overview"
        && budget_url
           = "https://opencode.ai/console/api/policies/current-budgets"
        && List.mem ("authorization", "Bearer oauth-access142")
             budget_headers
        && go_url = "https://opencode.ai/zen/go/v1/usage"
    | _ -> false);
  let service142l, calls142l, _ =
    make142
      ~credential:
        (fun () ->
          key142
            (Some
               [
                 ("orgID", Json.String "ws142");
                 ("server", Json.String "https://console.opencode.ai/team");
               ]))
      ~responses:[ Ok (403, "no"); Ok (403, "no") ]
      ~now:(ref 0)
  in
  check "D142 legacy console server mapped"
    (match (UL.get service142l, List.rev !calls142l) with
    | Ok (Some info), [ (budget_url, _); (go_url, _) ] ->
        budget_url
        = "https://opencode.ai/console/team/api/policies/current-budgets"
        && go_url = "https://opencode.ai/zen/go/v1/usage"
        && info.UL.usage_url
           = "https://opencode.ai/console/team/ws142/activity/overview"
    | _ -> false);
  (* D143 Session_blob hash/ref/split/externalize/refs boundary
     (self-select, relay down): kept-inline mimes, hash/ref codec,
     data-uri payload gate, user file externalization with dedupe,
     tool completed/error vs running/streaming, refs_of dedupe,
     externalize disabled identity, staged read-only blob file,
     stage error on a file blob_dir. slice_a had zero
     Session_blob refs. *)
  let module SB = Session_blob in
  let hash143 =
    "9e047e8824c764e49cc8d77644e0950d75857d9729914ff7fedb278dc0903a86"
  in
  let tool_hash143 =
    "d837cae2d6c225487f5fe19c2eaf33e5bd1da3b5cbc8ab1c262fc3af5da4ebb9"
  in
  let err_hash143 =
    "5d911feb0ca817398c72ba4bdf63615cd327bbfc3de371d9f756ef5578702209"
  in
  let base143 id = { Message.id; metadata = None; time_created = 0L } in
  let user143 files =
    Message.User
      {
        base = base143 "d143u";
        text = "hi143";
        files;
        agents = None;
        skills = None;
      }
  in
  let assistant143 content =
    Message.Assistant
      {
        base = base143 "d143a";
        agent = "build";
        model =
          { Message.id = "model"; providerID = "provider"; variant = None };
        credentialID = None;
        content;
        snapshot = None;
        finish = None;
        rawFinish = None;
        native = None;
        cost = None;
        tokens = None;
        error = None;
        time_first_token = None;
        time_streamed = None;
        time_completed = None;
        retry = None;
      }
  in
  let tool143 id state =
    Message.Tool
      {
        id;
        name = "execute";
        executed = None;
        native = None;
        state;
        time_created = 0L;
        time_ran = None;
        time_completed = None;
      }
  in
  check "D143 kept inline mimes"
    (SB.kept_inline = [ "text/plain"; "application/x-directory" ]);
  check "D143 is_hash boundary"
    (SB.is_hash hash143
    && not (SB.is_hash (String.uppercase_ascii hash143))
    && not (SB.is_hash (String.sub hash143 0 63))
    && not (SB.is_hash (String.make 64 'g'))
    && not (SB.is_hash ""));
  check "D143 ref codec"
    (SB.ref_of_hash hash143 = "media:" ^ hash143
    && SB.hash_of_ref ("media:" ^ hash143) = Some hash143
    && SB.hash_of_ref "media:short" = None
    && SB.hash_of_ref ("media:" ^ String.uppercase_ascii hash143) = None
    && SB.hash_of_ref ("https://example.test/" ^ hash143) = None
    && SB.hash_of_ref "media:" = None
    && SB.hash_of_ref ("media" ^ hash143) = None);
  check "D143 hash_of_bytes known vectors"
    (SB.hash_of_bytes ""
     = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
    && SB.hash_of_bytes "abc"
       = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    && SB.hash_of_bytes "PNG143-bytes" = hash143);
  check "D143 data uri payload gate"
    (SB.data_uri_payload "data:image/png;base64,UE5H" = Some "UE5H"
    && SB.data_uri_payload "data:text/plain;charset=utf-8;base64,QQ=="
       = Some "QQ=="
    && SB.data_uri_payload "data:image/png,UE5H" = None
    && SB.data_uri_payload "data:image/png;base64" = None
    && SB.data_uri_payload "https://example.test/x" = None
    && SB.data_uri_payload "data:;base64," = Some ""
    && SB.data_uri_payload "data:image/png;BASE64,UE5H" = None
    && SB.data_uri_payload "data:image/png;base64x,UE5H" = None);
  let png143 =
    Message.Object
      [
        ("mime", Message.String "image/png");
        ("data", Message.String "UE5HMTQzLWJ5dGVz");
        ("name", Message.String "pic143.png");
        ("uri", Message.String "old143");
      ]
  in
  let dup143 =
    Message.Object
      [
        ("mime", Message.String "image/jpeg");
        ("data", Message.String "UE5HMTQzLWJ5dGVz");
        ("name", Message.String "dup143.jpg");
      ]
  in
  let text143 =
    Message.Object
      [
        ("mime", Message.String "text/plain");
        ("data", Message.String "aGVsbG8xNDM=");
        ("name", Message.String "note143.txt");
      ]
  in
  let dir143_file =
    Message.Object
      [
        ("mime", Message.String "application/x-directory");
        ("data", Message.String "UE5HMTQzLWJ5dGVz");
      ]
  in
  let no_mime143 =
    Message.Object [ ("data", Message.String "UE5HMTQzLWJ5dGVz") ]
  in
  let no_data143 =
    Message.Object [ ("mime", Message.String "image/png") ]
  in
  let user_msg143 =
    user143
      (Some
         [
           png143; dup143; text143; dir143_file; no_mime143; no_data143;
           Message.String "plain143";
         ])
  in
  let stored143, blobs143 = SB.split user_msg143 in
  check "D143 split user files stored shape"
    (stored143
     = user143
         (Some
            [
              Message.Object
                [
                  ("uri", Message.String ("media:" ^ hash143));
                  ("mime", Message.String "image/png");
                  ("name", Message.String "pic143.png");
                ];
              Message.Object
                [
                  ("uri", Message.String ("media:" ^ hash143));
                  ("mime", Message.String "image/jpeg");
                  ("name", Message.String "dup143.jpg");
                ];
              text143; dir143_file; no_mime143; no_data143;
              Message.String "plain143";
            ]));
  check "D143 split user dedupes blob first wins"
    (match blobs143 with
    | [ blob ] ->
        blob.SB.hash = hash143 && blob.SB.bytes = "PNG143-bytes"
        && blob.SB.mime = "image/png" && blob.SB.name = Some "pic143.png"
    | _ -> false);
  check "D143 refs_of stored user dedupes"
    (SB.refs_of stored143
     = [ (hash143, "image/png", Some "pic143.png") ]);
  let plain143 = user143 (Some [ text143 ]) in
  check "D143 split kept-inline identity" (SB.split plain143 = (plain143, []));
  check "D143 split no files identity"
    (SB.split (user143 None) = (user143 None, []));
  let system143 =
    Message.System
      { base = base143 "d143s"; text = "sys143"; description = None }
  in
  check "D143 split system identity" (SB.split system143 = (system143, []));
  check "D143 refs_of empty shapes"
    (SB.refs_of system143 = [] && SB.refs_of (user143 None) = []);
  let completed143 =
    tool143 "d143t1"
      (Message.Completed
         {
           input = [];
           content =
             [
               Message.ToolText { text = "done143" };
               Message.ToolFile
                 {
                   uri = "data:image/png;base64,dG9vbDE0My1ieXRlcw==";
                   mime = "image/png";
                   name = Some "tool143.png";
                 };
               Message.ToolFile
                 {
                   uri = "https://example.test/remote143.png";
                   mime = "image/png";
                   name = None;
                 };
             ];
           metadata = None;
         })
  in
  let error143 =
    tool143 "d143t2"
      (Message.Error
         {
           input = [];
           error = Message.tools_interrupted_error;
           content =
             Some
               [
                 Message.ToolFile
                   {
                     uri = "data:application/pdf;base64,ZXJyMTQz";
                     mime = "application/pdf";
                     name = None;
                   };
               ];
           metadata = None;
         })
  in
  let error_none143 =
    tool143 "d143t3"
      (Message.Error
         {
           input = [];
           error = Message.tools_interrupted_error;
           content = None;
           metadata = None;
         })
  in
  let running143 =
    tool143 "d143t4"
      (Message.Running { input = []; metadata = []; data = None })
  in
  let streaming143 =
    tool143 "d143t5" (Message.Streaming { input = "partial143" })
  in
  let assistant_msg143 =
    assistant143
      [
        Message.Text { text = "hi143"; native = None };
        completed143; error143; error_none143; running143; streaming143;
      ]
  in
  let stored_a143, blobs_a143 = SB.split assistant_msg143 in
  check "D143 split assistant tool blobs order"
    (List.map (fun (blob : SB.blob) -> blob.SB.hash) blobs_a143
     = [ tool_hash143; err_hash143 ]
    && List.map (fun (blob : SB.blob) -> blob.SB.bytes) blobs_a143
       = [ "tool143-bytes"; "err143" ]);
  check "D143 refs_of stored assistant"
    (SB.refs_of stored_a143
     = [
         (tool_hash143, "image/png", Some "tool143.png");
         (err_hash143, "application/pdf", None);
       ]);
  check "D143 split running streaming untouched"
    (SB.split (assistant143 [ running143; streaming143; error_none143 ])
     = (assistant143 [ running143; streaming143; error_none143 ], []));
  let manual_refs143 =
    user143
      (Some
         [
           Message.Object
             [
               ("uri", Message.String ("media:" ^ hash143));
               ("mime", Message.String "image/png");
               ("name", Message.String "a143.png");
             ];
           Message.Object
             [
               ("uri", Message.String ("media:" ^ hash143));
               ("mime", Message.String "image/jpeg");
             ];
           Message.Object
             [
               ("uri", Message.String "media:short");
               ("mime", Message.String "image/png");
             ];
           Message.Object
             [ ("uri", Message.String ("media:" ^ tool_hash143)) ];
           Message.String "plain143";
         ])
  in
  check "D143 refs_of manual dedupe and skips"
    (SB.refs_of manual_refs143
     = [ (hash143, "image/png", Some "a143.png") ]);
  check "D143 externalize disabled identity"
    (SB.externalize ~enabled:false ~blob_dir:"/nonexistent-d143/blobs"
       user_msg143
     = Ok (user_msg143, [])
    && not (Sys.file_exists "/nonexistent-d143"));
  let blob_dir143 =
    Filename.concat (Filename.get_temp_dir_name ())
      ("d143-blobs-" ^ string_of_int (Unix.getpid ()))
  in
  let staged143 =
    SB.externalize ~enabled:true ~blob_dir:blob_dir143
      (user143 (Some [ png143 ]))
  in
  check "D143 externalize enabled stages blob"
    (match staged143 with
    | Ok (_, [ blob ]) -> blob.SB.hash = hash143
    | _ -> false);
  let staged_path143 = Filename.concat blob_dir143 hash143 in
  check "D143 staged file bytes and read-only mode"
    (let ic = open_in_bin staged_path143 in
     let bytes = really_input_string ic (in_channel_length ic) in
     close_in ic;
     bytes = "PNG143-bytes"
     && (Unix.stat staged_path143).Unix.st_perm land 0o777 = 0o400);
  check "D143 externalize again existing blob ok"
    (match
       SB.externalize ~enabled:true ~blob_dir:blob_dir143
         (user143 (Some [ png143 ]))
     with
    | Ok (_, [ blob ]) -> blob.SB.hash = hash143
    | _ -> false);
  Unix.chmod staged_path143 0o600;
  Sys.remove staged_path143;
  Unix.rmdir blob_dir143;
  let file_dir143 = Filename.temp_file "d143" ".tmp" in
  let blob143 : SB.blob =
    {
      SB.hash = hash143;
      bytes = "PNG143-bytes";
      mime = "image/png";
      name = Some "pic143.png";
    }
  in
  check "D143 stage into file blob_dir errors"
    (match SB.stage ~blob_dir:file_dir143 blob143 with
    | Error _ -> true
    | Ok () -> false);
  check "D143 stage_all empty ok and error propagates"
    (SB.stage_all ~blob_dir:file_dir143 [] = Ok ()
    && (match SB.stage_all ~blob_dir:file_dir143 [ blob143 ] with
       | Error _ -> true
       | Ok () -> false));
  Sys.remove file_dir143;
  (* D144: Drive_ui capabilities/handshake/handle/dispatch/
     parse_endpoint/header_value boundary (self-select, relay
     down). Socket serve path already covered by test_cli13;
     here the pure protocol boundaries are pinned. *)
  let module DU = Drive_ui in
  check "D144 capabilities exact list and order"
    (DU.capabilities
     = [
         "ui.type";
         "ui.press";
         "ui.enter";
         "ui.arrow";
         "ui.focus";
         "ui.click";
         "ui.click.semantic";
         "ui.mouse";
         "ui.resize";
         "ui.matches";
         "ui.state";
         "ui.snapshot";
         "ui.capture";
         "ui.recording.finish";
         "ui.recording.pointer";
       ]);
  let exec144 = ref [] in
  let harness144 : DU.harness =
    {
      DU.capture = (fun () -> Json.String "cap144");
      state = (fun () -> Json.String "state144");
      snapshot = (fun () -> Json.String "snap144");
      matches = (fun text -> text = "hit144");
      execute =
        (fun action _params ->
          exec144 := action :: !exec144;
          if action = "ui.press" then Error "boom144"
          else Ok (Json.String ("exec:" ^ action)));
    }
  in
  let ui144 =
    DU.start ~endpoint:"ws://127.0.0.1:0" ~version:"9.9.144" harness144
  in
  check "D144 url is loopback ws with bound port"
    (let u = DU.url ui144 in
     String.length u > 15 && String.sub u 0 15 = "ws://127.0.0.1:");
  let fails144 f message =
    match (try ignore (f ()); None with Failure m -> Some m) with
    | Some m -> m = message
    | None -> false
  in
  let hs144 params = DU.handshake ui144 params in
  check "D144 handshake ok shape"
    (hs144
       (Json.Object
          [
            ("expectedRole", Json.String "ui");
            ( "offeredVersions",
              Json.Array [ Json.Number "2"; Json.Number "1" ] );
            ( "requiredCapabilities",
              Json.Array
                [ Json.String "ui.type"; Json.Number "7"; Json.String "ui.capture" ]
            );
          ])
     = Json.Object
         [
           ("protocolVersion", Json.Number "1");
           ("role", Json.String "ui");
           ( "server",
             Json.Object
               [
                 ("name", Json.String "opencode");
                 ("version", Json.String "9.9.144");
               ] );
           ( "capabilities",
             Json.Array (List.map (fun c -> Json.String c) DU.capabilities) );
           ("surface", Json.String "terminal");
         ]);
  check "D144 handshake wrong and missing role"
    (fails144
       (fun () ->
         hs144
           (Json.Object
              [
                ("expectedRole", Json.String "core");
                ("offeredVersions", Json.Array [ Json.Number "1" ]);
              ]))
       "Expected simulation endpoint role core, received ui"
    && fails144
         (fun () ->
           hs144
             (Json.Object
                [ ("offeredVersions", Json.Array [ Json.Number "1" ]) ]))
         "Expected simulation endpoint role , received ui");
  check "D144 handshake version gate"
    (fails144
       (fun () ->
         hs144
           (Json.Object
              [
                ("expectedRole", Json.String "ui");
                ("offeredVersions", Json.Array [ Json.Number "2" ]);
              ]))
       "No mutually supported simulation protocol version"
    && fails144
         (fun () ->
           hs144
             (Json.Object
                [
                  ("expectedRole", Json.String "ui");
                  ("offeredVersions", Json.String "1");
                ]))
         "No mutually supported simulation protocol version");
  check "D144 handshake missing capabilities in order"
    (fails144
       (fun () ->
         hs144
           (Json.Object
              [
                ("expectedRole", Json.String "ui");
                ("offeredVersions", Json.Array [ Json.Number "1" ]);
                ( "requiredCapabilities",
                  Json.Array [ Json.String "ui.nope"; Json.String "x.y" ] );
              ]))
       "Simulation endpoint is missing required capabilities: ui.nope, x.y");
  check "D144 handshake non-array required ignored"
    (match
       hs144
         (Json.Object
            [
              ("expectedRole", Json.String "ui");
              ("offeredVersions", Json.Array [ Json.Number "1" ]);
              ("requiredCapabilities", Json.String "ui.type");
            ])
     with
    | Json.Object fields -> List.mem_assoc "capabilities" fields
    | _ -> false);
  check "D144 handle reads and matches default"
    (DU.handle ui144 "ui.capture" (Json.Object []) = Json.String "cap144"
    && DU.handle ui144 "ui.state" (Json.Object []) = Json.String "state144"
    && DU.handle ui144 "ui.snapshot" (Json.Object [])
       = Json.String "snap144"
    && DU.handle ui144 "ui.matches"
         (Json.Object [ ("text", Json.String "hit144") ])
       = Json.Bool true
    && DU.handle ui144 "ui.matches" (Json.Object []) = Json.Bool false
    && DU.handle ui144 "ui.matches"
         (Json.Object [ ("text", Json.Number "3") ])
       = Json.Bool false);
  check "D144 handle actions dispatch to execute"
    (List.for_all
       (fun action ->
         DU.handle ui144 action (Json.Object [])
         = Json.String ("exec:" ^ action))
       [
         "ui.type";
         "ui.enter";
         "ui.arrow";
         "ui.focus";
         "ui.click";
         "ui.mouse";
         "ui.resize";
       ]
    && List.length !exec144 = 7);
  check "D144 handle execute error and recording finish"
    (fails144
       (fun () -> DU.handle ui144 "ui.press" (Json.Object []))
       "boom144"
    && fails144
         (fun () -> DU.handle ui144 "ui.recording.finish" (Json.Object []))
         "UI recording is not available");
  check "D144 capability-only methods are unknown to handle"
    (fails144
       (fun () -> DU.handle ui144 "ui.click.semantic" (Json.Object []))
       "Unknown simulation method: ui.click.semantic"
    && fails144
         (fun () -> DU.handle ui144 "ui.recording.pointer" (Json.Object []))
         "Unknown simulation method: ui.recording.pointer"
    && fails144
         (fun () -> DU.handle ui144 "" (Json.Object []))
         "Unknown simulation method: ");
  let sent144 = ref [] in
  let send144 text = sent144 := text :: !sent144 in
  DU.dispatch ui144 send144
    "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"ui.state\"}";
  check "D144 dispatch result envelope"
    (!sent144
     = [ "{\"jsonrpc\":\"2.0\",\"id\":7,\"result\":\"state144\"}" ]);
  sent144 := [];
  DU.dispatch ui144 send144 "{\"method\":\"ui.state\"}";
  check "D144 dispatch notification sends nothing" (!sent144 = []);
  DU.dispatch ui144 send144
    "{\"id\":\"a144\",\"method\":\"ui.nope\",\"params\":{}}";
  check "D144 dispatch error envelope keeps id"
    (match !sent144 with
    | [ text ] -> (
        match Json.parse text with
        | Ok (Json.Object fields) -> (
            List.assoc_opt "id" fields = Some (Json.String "a144")
            &&
            match List.assoc_opt "error" fields with
            | Some (Json.Object error) ->
                List.assoc_opt "code" error = Some (Json.Number "-32000")
                && List.assoc_opt "message" error
                   = Some (Json.String "Unknown simulation method: ui.nope")
            | _ -> false)
        | _ -> false)
    | _ -> false);
  sent144 := [];
  DU.dispatch ui144 send144 "not json144";
  check "D144 dispatch parse error id null"
    (match !sent144 with
    | [ text ] -> (
        match Json.parse text with
        | Ok (Json.Object fields) ->
            List.assoc_opt "id" fields = Some Json.Null
            && List.mem_assoc "error" fields
        | _ -> false)
    | _ -> false);
  sent144 := [];
  DU.dispatch ui144 send144 "{\"id\":9}";
  check "D144 dispatch missing method defaults empty"
    (match !sent144 with
    | [ text ] -> (
        match Json.parse text with
        | Ok (Json.Object fields) -> (
            match List.assoc_opt "error" fields with
            | Some (Json.Object error) ->
                List.assoc_opt "message" error
                = Some (Json.String "Unknown simulation method: ")
            | _ -> false)
        | _ -> false)
    | _ -> false);
  check "D144 parse_endpoint valid forms"
    (DU.parse_endpoint "ws://127.0.0.1:0" = 0
    && DU.parse_endpoint "ws://127.0.0.1:8080/path" = 8080);
  check "D144 parse_endpoint invalid forms"
    (List.for_all
       (fun endpoint ->
         fails144
           (fun () -> DU.parse_endpoint endpoint)
           ("Invalid Drive ui endpoint: " ^ endpoint))
       [
         "ws://127.0.0.1:";
         "ws://localhost:80";
         "http://127.0.0.1:80";
         "ws://127.0.0.1";
       ]);
  check "D144 header_value case trim colon and missing"
    (let headers =
       [
         "GET / HTTP/1.1";
         "Sec-WebSocket-Key:  abc144 ";
         "X-Test: a:b:c";
         "nocolon";
         "  Host : h144";
       ]
     in
     DU.header_value headers "sec-websocket-key" = Some "abc144"
     && DU.header_value headers "x-test" = Some "a:b:c"
     && DU.header_value headers "host" = Some "h144"
     && DU.header_value headers "missing" = None
     && DU.header_value [] "x" = None);
  DU.stop ui144;
  (* D145: Fs_search trim/directories/score/find boundary
     (zero refs in slice_a before this face; cli10/cli11 pin
     gitignore + loose ordering, this pins the rest). *)
  let module FS = Fs_search in
  check "D145 trim spaces tabs only"
    (FS.trim " \t main \t " = "main"
    && FS.trim "\nmain\n" = "\nmain\n"
    && FS.trim "   " = "" && FS.trim "" = "" && FS.trim "a b" = "a b");
  check "D145 directories_of prefixes dedup order"
    (FS.directories_of
       [ "a/b/c.txt"; "a/d.txt"; "e.txt"; "a/b/f.txt"; "x/y/z/w.txt" ]
     = [ "a/"; "a/b/"; "x/"; "x/y/"; "x/y/z/" ]
    && FS.directories_of [] = []
    && FS.directories_of [ "only.txt" ] = []);
  check "D145 fff_score exact values"
    (FS.fff_score "" "ab" = Some 90
    && FS.fff_score "main" "src/main.ml" = Some 494
    && FS.fff_score "main" "main.ml" = Some 503
    && FS.fff_score "Main" "main.ml" = Some 501
    && FS.fff_score "guide" "docs/guide.md" = Some 519
    && FS.fff_score "txt" "a.txt" = Some 165
    && FS.fff_score "txt" "ab.txt" = Some 164);
  check "D145 fff_score loose typo tolerance floor"
    (FS.fff_score "main" ".gitignore" = Some (-46)
    && FS.fff_score "zzzz" "src/main.ml" = None
    && FS.fff_score "xyzq" "xabc" = None
    && FS.fff_score "main" "a.txt" = None);
  check "D145 fff_score boundary camel depth ordering"
    (match
       ( FS.fff_score "b" "a/b",
         FS.fff_score "b" "ab",
         FS.fff_score "fb" "fooBar",
         FS.fff_score "fb" "fooxbar",
         FS.fff_score "main" "deep/er/main.ml" )
     with
    | Some bound, Some plain, Some camel, Some flat, Some deep ->
        bound > plain && camel > flat && deep = 486 && deep < 503
    | _ -> false);
  let dir145 = Filename.temp_file "d145-fff" "" in
  Sys.remove dir145;
  Unix.mkdir dir145 0o755;
  Unix.mkdir (Filename.concat dir145 ".git") 0o755;
  Unix.mkdir (Filename.concat dir145 "src") 0o755;
  Unix.mkdir (Filename.concat dir145 "docs") 0o755;
  let write145 path =
    let oc = open_out (Filename.concat dir145 path) in
    output_string oc "x";
    close_out oc
  in
  List.iter write145
    [ "a.txt"; "ab.txt"; "src/main.ml"; "src/util.ml"; "docs/guide.md" ];
  let paths145 entries =
    List.map (fun (entry : FS.entry) -> entry.path) entries
  in
  let kinds145 entries =
    List.map (fun (entry : FS.entry) -> entry.kind) entries
  in
  let home145 = Sys.getenv_opt "HOME" in
  Unix.putenv "OPENCODE_DISABLE_FFF" "0";
  check "D145 fff_enabled git gate"
    (FS.fff_enabled ~directory:dir145
    && not (FS.fff_enabled ~directory:(Filename.concat dir145 "src")));
  check "D145 truthy_env forms"
    (List.for_all
       (fun (value, expected) ->
         Unix.putenv "X145_FLAG" value;
         FS.truthy_env "X145_FLAG" = expected)
       [
         ("1", true);
         ("true", true);
         ("TRUE", true);
         ("0", false);
         ("false", false);
         ("", false);
         ("yes", false);
       ]
    && not (FS.truthy_env "X145_FLAG_ABSENT_145"));
  check "D145 fff_enabled disable env forms"
    (List.for_all
       (fun (value, expected) ->
         Unix.putenv "OPENCODE_DISABLE_FFF" value;
         FS.fff_enabled ~directory:dir145 = expected)
       [
         ("1", false);
         ("true", false);
         ("0", true);
         ("false", true);
         ("", true);
       ]);
  Unix.putenv "OPENCODE_DISABLE_FFF" "0";
  Unix.putenv "HOME" dir145;
  check "D145 fff_enabled home excluded"
    (not (FS.fff_enabled ~directory:dir145));
  Unix.putenv "HOME" (Option.value home145 ~default:"");
  check "D145 find empty query root depth sort"
    (paths145 (FS.find ~directory:dir145 ~query:"" ~kind:None ~limit:50)
     = [
         "/";
         "a.txt";
         "ab.txt";
         "src/";
         "docs/";
         "src/main.ml";
         "src/util.ml";
         "docs/guide.md";
       ]);
  check "D145 find empty query kinds"
    (kinds145 (FS.find ~directory:dir145 ~query:"" ~kind:None ~limit:50)
     = [
         "directory";
         "file";
         "file";
         "directory";
         "directory";
         "file";
         "file";
         "file";
       ]
    && paths145
         (FS.find ~directory:dir145 ~query:"" ~kind:(Some "file") ~limit:50)
       = [ "a.txt"; "ab.txt"; "src/main.ml"; "src/util.ml"; "docs/guide.md" ]
    && paths145
         (FS.find ~directory:dir145 ~query:"" ~kind:(Some "directory")
            ~limit:50)
       = [ "/"; "src/"; "docs/" ]);
  check "D145 find limit truncates"
    (paths145 (FS.find ~directory:dir145 ~query:"" ~kind:None ~limit:2)
     = [ "/"; "a.txt" ]
    && FS.find ~directory:dir145 ~query:"" ~kind:None ~limit:0 = []
    && FS.find ~directory:dir145 ~query:"" ~kind:None ~limit:(-1) = []);
  check "D145 find query trimmed exact only"
    (paths145
       (FS.find ~directory:dir145 ~query:" main " ~kind:None ~limit:50)
     = [ "src/main.ml" ]);
  check "D145 find query score order"
    (paths145 (FS.find ~directory:dir145 ~query:"txt" ~kind:None ~limit:50)
     = [ "a.txt"; "ab.txt" ]);
  Unix.putenv "OPENCODE_DISABLE_FFF" "1";
  check "D145 find ripgrep layer empty query"
    (FS.find ~directory:dir145 ~query:"" ~kind:None ~limit:50 = []
    && FS.find ~directory:dir145 ~query:"" ~kind:(Some "file") ~limit:50
       = []);
  Unix.putenv "OPENCODE_DISABLE_FFF" "0";
  (* D146: Background_jobs register/refresh/settle/cancel/claim/
     blocking boundary (zero refs in slice_a before this face;
     aud4/bghang/par* pin wait/cancel flows, this pins registry
     semantics). Note: cancel of a finished job returns Missing,
     not Already_finished, despite the cancel.ts comment. *)
  let module BJ = Background_jobs in
  let prev_hook146 = !BJ.updated_hook in
  BJ.clear ();
  check "D146 kind and status strings"
    (BJ.kind_to_string BJ.Shell = "shell"
    && BJ.kind_to_string BJ.Image = "image"
    && BJ.kind_to_string BJ.Video = "video"
    && BJ.status_to_string BJ.Running = "running"
    && BJ.status_to_string BJ.Completed = "completed"
    && BJ.status_to_string BJ.Error_status = "error"
    && BJ.status_to_string BJ.Cancelled = "cancelled");
  let updates146 = ref [] in
  BJ.updated_hook :=
    Some (fun (job : BJ.job) -> updates146 := job.id :: !updates146);
  let job_a146 =
    BJ.register ~session_id:"s146" ~kind:BJ.Shell ~command:"sleep 1"
      ~id:"a146" ()
  in
  check "D146 register defaults and hook"
    (job_a146.status = BJ.Running && job_a146.body = ""
    && job_a146.completed_at = None && not job_a146.quiet_cancelled
    && not job_a146.claimed && job_a146.command = Some "sleep 1"
    && job_a146.path = None && job_a146.model = None
    && !updates146 = [ "a146" ]);
  let auto146 = BJ.register ~session_id:"s146" ~kind:BJ.Image () in
  check "D146 auto id prefix"
    (String.length auto146.id > 10
    && String.sub auto146.id 0 10 = "job_image_");
  let job_b146 =
    BJ.register ~session_id:"other146" ~kind:BJ.Video ~id:"b146" ()
  in
  check "D146 list session filter oldest first"
    (List.map (fun (j : BJ.job) -> j.id) (BJ.list "s146")
     = [ "a146"; auto146.id ]
    && List.map (fun (j : BJ.job) -> j.id) (BJ.all_jobs ())
       = [ "a146"; auto146.id; "b146" ]
    && BJ.find "s146" "b146" = None
    && BJ.find "other146" "b146" = Some job_b146);
  let job_a2_146 =
    BJ.register ~session_id:"s146" ~kind:BJ.Shell ~id:"a146" ()
  in
  check "D146 register same id replaces"
    (List.map (fun (j : BJ.job) -> j.id) (BJ.list "s146")
     = [ auto146.id; "a146" ]
    && BJ.find "s146" "a146" = Some job_a2_146);
  let polls146 = ref 0 in
  let job_p146 =
    BJ.register ~session_id:"s146" ~kind:BJ.Shell ~id:"p146"
      ~poll:(fun () ->
        incr polls146;
        if !polls146 = 1 then Some (BJ.Completed, "done146")
        else Some (BJ.Error_status, "late146"))
      ()
  in
  BJ.refresh job_p146;
  BJ.refresh job_p146;
  check "D146 refresh settles once"
    (job_p146.status = BJ.Completed && job_p146.body = "done146"
    && job_p146.completed_at <> None && !polls146 = 1);
  let job_x146 =
    BJ.register ~session_id:"s146" ~kind:BJ.Shell ~id:"x146"
      ~poll:(fun () -> failwith "poll146")
      ()
  in
  BJ.refresh job_x146;
  check "D146 refresh poll exception stays running"
    (job_x146.status = BJ.Running && job_x146.completed_at = None);
  BJ.settle job_x146 BJ.Error_status "err146";
  BJ.settle job_x146 BJ.Completed "again146";
  check "D146 settle idempotent"
    (job_x146.status = BJ.Error_status && job_x146.body = "err146");
  BJ.settle_by_id "a146" BJ.Completed "byid146";
  BJ.settle_by_id "a146" BJ.Error_status "again146";
  BJ.settle_by_id "missing146" BJ.Completed "no146";
  check "D146 settle_by_id running only"
    (job_a2_146.status = BJ.Completed && job_a2_146.body = "byid146");
  check "D146 claimable settled unclaimed only"
    (List.map (fun (j : BJ.job) -> j.id) (BJ.claimable "s146")
     = [ "a146"; "p146"; "x146" ]);
  BJ.claim job_p146;
  check "D146 claim removes from claimable"
    (List.map (fun (j : BJ.job) -> j.id) (BJ.claimable "s146")
     = [ "a146"; "x146" ]);
  let cancelled146 = ref 0 in
  let job_c146 =
    BJ.register ~session_id:"s146" ~kind:BJ.Shell ~id:"c146"
      ~cancel:(fun () -> incr cancelled146)
      ()
  in
  check "D146 cancel running quiet"
    (BJ.cancel "s146" "c146" = BJ.Cancelled_now && !cancelled146 = 1
    && job_c146.status = BJ.Cancelled && job_c146.quiet_cancelled
    && job_c146.completed_at <> None
    && not
         (List.exists
            (fun (j : BJ.job) -> j.id = "c146")
            (BJ.claimable "s146")));
  check "D146 cancel finished and unknown missing"
    (BJ.cancel "s146" "c146" = BJ.Missing
    && BJ.cancel "s146" "a146" = BJ.Missing
    && BJ.cancel "s146" "missing146" = BJ.Missing
    && BJ.cancel_any "missing146" = BJ.Missing);
  let job_d146 =
    BJ.register ~session_id:"s146" ~kind:BJ.Shell ~id:"d146"
      ~cancel:(fun () -> failwith "cancel146")
      ()
  in
  check "D146 cancel callback exception still cancels"
    (BJ.cancel_any "d146" = BJ.Cancelled_now
    && job_d146.status = BJ.Cancelled && job_d146.quiet_cancelled);
  check "D146 all_running filter"
    (List.map (fun (j : BJ.job) -> j.id) (BJ.all_running ())
     = [ auto146.id; "b146" ]);
  let job_e146 =
    BJ.register ~session_id:"s146" ~kind:BJ.Shell ~id:"e146" ()
  in
  BJ.cancel_session "s146";
  check "D146 cancel_session own running only"
    (job_e146.status = BJ.Cancelled && auto146.status = BJ.Cancelled
    && job_b146.status = BJ.Running);
  BJ.updated_hook := Some (fun _ -> failwith "hook146");
  let job_h146 =
    BJ.register ~session_id:"s146" ~kind:BJ.Shell ~id:"h146" ()
  in
  check "D146 updated hook exception swallowed"
    (job_h146.status = BJ.Running);
  BJ.updated_hook := prev_hook146;
  let flag1_146 =
    BJ.register_blocking ~session_id:"s146" ~id:"blk1_146"
      ~type_:"shell" ~title:"Title146"
  in
  let flag2_146 =
    BJ.register_blocking ~session_id:"s146" ~id:"blk2_146"
      ~type_:"image" ~title:""
  in
  let flag3_146 =
    BJ.register_blocking ~session_id:"other146" ~id:"blk3_146"
      ~type_:"shell" ~title:"Other146"
  in
  check "D146 blocking_hint fresh and unknown none"
    (BJ.blocking_hint "s146" = None
    && BJ.blocking_hint "missing146" = None);
  check "D146 background_all order title fallback"
    (BJ.background_all "s146"
     = [ ("shell", "Title146"); ("image", "blk2_146") ]
    && !flag1_146 && !flag2_146 && not !flag3_146
    && BJ.background_all "s146" = []);
  check "D146 background_synthetic_text exact"
    (BJ.background_synthetic_text
       [ ("shell", "Title146"); ("image", "blk2_146") ]
     = "User requested that active blocking work be moved to the \
        background.\n\nBackgrounded work:\n- shell: Title146\n- \
        image: blk2_146\n\nThe backgrounded work is still \
        unfinished. Move on to other work if you can. If there is \
        nothing else useful to do, finish your response. Do not \
        wait, sleep, poll, or report the backgrounded work as \
        complete until a later completion notification is added to \
        the conversation.");
  BJ.unregister_blocking "blk3_146";
  check "D146 unregister blocking then background empty"
    (BJ.background_all "other146" = [] && not !flag3_146);
  BJ.clear ();
  check "D146 clear empties registry"
    (BJ.all_jobs () = [] && BJ.list "s146" = [] && BJ.all_running () = []);
  (* D147: File_access path resolution / external-directory
     boundary (self-select, relay down). Zero refs before this
     face. Fictional absolute roots keep real_prefix lexical. *)
  let module FA = File_access in
  check "D147 normalize_absolute dot dotdot slashes"
    (FA.normalize_absolute "/a//b/./c/../d" = "/a/b/d"
    && FA.normalize_absolute "/../x" = "/x"
    && FA.normalize_absolute "/" = "/"
    && FA.normalize_absolute "/a/../../b" = "/b");
  check "D147 dirname join relative"
    (FA.dirname "/a/b" = "/a" && FA.dirname "/a" = "/"
    && FA.dirname "/" = "/" && FA.join "/a" "b" = "/a/b"
    && FA.relative "/a/b" "/a/c/d" = "../c/d"
    && FA.relative "/a/b" "/a/b" = ""
    && FA.relative "/a" "/a/b/c" = "b/c");
  check "D147 contains self child sibling parent"
    (FA.contains "/a" "/a" && FA.contains "/a" "/a/b"
    && not (FA.contains "/a" "/ab")
    && not (FA.contains "/a/b" "/a")
    && FA.contains "/" "/anything");
  check "D147 windows_path identity off win32"
    (FA.windows_path "/mnt/c/Users" = "/mnt/c/Users");
  check "D147 windows_path win32 mnt cygdrive drive forms"
    (FA.windows_path ~win32:true "/mnt/c/Users" = "C:/Users"
    && FA.windows_path ~win32:true "/cygdrive/d/foo" = "D:/foo"
    && FA.windows_path ~win32:true "/c:/foo" = "C:/foo"
    && FA.windows_path ~win32:true "/mnt/cc/x" = "/mnt/cc/x"
    && FA.windows_path ~win32:true "/home/u" = "/home/u");
  check "D147 resolve_path home expansion"
    (FA.resolve_path ~home:"/home147" "/work147" "~" = "/home147"
    && FA.resolve_path ~home:"/home147" "/work147" "~/a/../b"
       = "/home147/b"
    && FA.resolve_path ~home:"/home147" "/work147" "~other"
       = "/work147/~other");
  check "D147 resolve_path relative and absolute"
    (FA.resolve_path ~home:"/home147" "/work147" "rel/./x"
     = "/work147/rel/x"
    && FA.resolve_path ~home:"/home147" "/work147" "/abs/../y"
       = "/y"
    && FA.resolve_path ~home:"/home147" "/work147" "../up"
       = "/up");
  check "D147 key length-prefixed environment"
    (FA.key ~environment_id:"env147" "/a" = "6:env147:/a"
    && FA.key ~environment_id:"" "/a" = "0::/a"
    && FA.key ~environment_id:"e" "1:/a"
       <> FA.key ~environment_id:"e1" ":/a");
  let tgt147 machine : FA.target =
    {
      absolute = "/proj147/src/a.ml";
      resource = "src/a.ml";
      external_directory = None;
      environment_id = "env147";
      machine;
    }
  in
  check "D147 always and parent"
    (FA.always (tgt147 None) = "*"
    && FA.always (tgt147 (Some "m147")) = "m147:*"
    && FA.parent (tgt147 None) = ("/proj147/src", "env147"));
  let ext147 resource save : FA.target =
    {
      absolute = "/x147";
      resource = "/x147";
      external_directory =
        Some
          {
            FA.action = "external_directory";
            directory = "/x147";
            resource;
            save;
          };
      environment_id = "env147";
      machine = None;
    }
  in
  check "D147 external_directory_request empty none"
    (FA.external_directory_request [] = None
    && FA.external_directory_request [ tgt147 None ] = None);
  check "D147 external_directory_request dedup and saves"
    (FA.external_directory_request
       [
         ext147 "/a147/*" (Some "/a147/*");
         ext147 "/a147/*" (Some "/dup147/*");
         ext147 "/b147/*" (Some "/b147/*");
       ]
     = Some
         ( "external_directory",
           [ "/a147/*"; "/b147/*" ],
           Some [ "/a147/*"; "/b147/*" ] ));
  check "D147 external_directory_request missing save drops saves"
    (FA.external_directory_request
       [ ext147 "/a147/*" (Some "/a147/*"); ext147 "/b147" None ]
     = Some ("external_directory", [ "/a147/*"; "/b147" ], None));
  check "D147 project_root git hg and none"
    (FA.project_root
       ~exists:(fun p -> p = "/repo147/.git")
       "/repo147/a/b"
     = Some "/repo147"
    && FA.project_root
         ~exists:(fun p -> p = "/repo147/.hg")
         "/repo147/a"
       = Some "/repo147"
    && FA.project_root ~exists:(fun _ -> false) "/repo147/a" = None);
  let ctx147 : FA.context =
    {
      directory = "/proj147";
      project_directory = "/proj147";
      home = "/home147";
      environment_id = "env147";
      type_following = (fun _ -> None);
      exists = (fun _ -> false);
      ready = true;
    }
  in
  let internal147 = FA.resolve ctx147 "src/a.ml" in
  check "D147 resolve internal relative resource"
    (internal147.absolute = "/proj147/src/a.ml"
    && internal147.resource = "src/a.ml"
    && internal147.external_directory = None
    && internal147.environment_id = "env147"
    && internal147.machine = None);
  check "D147 resolve dot resource"
    ((FA.resolve ctx147 ".").resource = "."
    && (FA.resolve ctx147 "/proj147").resource = ".");
  let external147 = FA.resolve ctx147 "/etc147/passwd" in
  check "D147 resolve external file boundary"
    (external147.absolute = "/etc147/passwd"
    && external147.resource = "/etc147/passwd"
    && external147.external_directory
       = Some
           {
             FA.action = "external_directory";
             directory = "/etc147";
             resource = "/etc147/*";
             save = Some "/etc147/*";
           });
  let extdir147 = FA.resolve ctx147 ~kind:FA.Directory "/opt147" in
  check "D147 resolve external directory kind boundary"
    (match extdir147.external_directory with
     | Some e ->
         e.directory = "/opt147" && e.resource = "/opt147/*"
         && e.save = Some "/opt147/*"
     | None -> false);
  check "D147 resolve sibling prefix is external"
    ((FA.resolve ctx147 "/proj1472/x").external_directory <> None);
  let cold147 = FA.resolve { ctx147 with ready = false } "/etc147/passwd" in
  check "D147 resolve cold narrows to path no save"
    (match cold147.external_directory with
     | Some e ->
         e.directory = "/etc147/passwd"
         && e.resource = "/etc147/passwd" && e.save = None
     | None -> false);
  let wd147 =
    FA.resolve ctx147 ~working_directory:"/proj147/sub" "x.ml"
  in
  check "D147 resolve working_directory override"
    (wd147.absolute = "/proj147/sub/x.ml" && wd147.resource = "x.ml"
    && wd147.external_directory = None);
  check "D147 resolve home input external"
    (let t = FA.resolve ctx147 "~/notes.txt" in
     t.absolute = "/home147/notes.txt"
     && t.external_directory <> None);
  (* D148: Keyed_mutex per-key lock boundary (self-select, relay
     down). Zero refs before this face. Same key queues FIFO,
     different keys independent, cancel_waiter interrupts only
     the waiter, entries reclaimed when users reach zero. *)
  let module KM = Keyed_mutex in
  let km148 = KM.make () in
  check "D148 empty size" (KM.size km148 = 0);
  check "D148 with_lock value and reclaim"
    (KM.with_lock km148 "a148" (fun () -> 42) = 42
    && KM.size km148 = 0);
  check "D148 with_lock exception releases"
    (try
       ignore (KM.with_lock km148 "a148" (fun () -> failwith "x148"));
       false
     with Failure _ -> KM.size km148 = 0);
  KM.acquire km148 "k148";
  check "D148 held size one" (KM.size km148 = 1);
  check "D148 other key independent while held"
    (KM.with_lock km148 "other148" (fun () -> 7) = 7
    && KM.size km148 = 1);
  let entered148 = ref false in
  let waiter148 =
    Thread.create
      (fun () ->
        KM.acquire km148 "k148";
        entered148 := true;
        KM.release km148 "k148")
      ()
  in
  Thread.delay 0.2;
  check "D148 same key queues behind holder" (not !entered148);
  check "D148 cancel unknown key false"
    (not (KM.cancel_waiter km148 "nope148" 999999));
  check "D148 cancel holder false"
    (not
       (KM.cancel_waiter km148 "k148" (Thread.id (Thread.self ()))));
  KM.release km148 "k148";
  Thread.join waiter148;
  check "D148 waiter enters after release"
    (!entered148 && KM.size km148 = 0);
  KM.acquire km148 "c148";
  let outcome148 = ref "pending" in
  let wid148 = ref (-1) in
  let w148 =
    Thread.create
      (fun () ->
        wid148 := Thread.id (Thread.self ());
        try
          KM.acquire km148 "c148";
          outcome148 := "acquired";
          KM.release km148 "c148"
        with KM.Interrupted -> outcome148 := "interrupted")
      ()
  in
  Thread.delay 0.2;
  check "D148 cancel waiter true" (KM.cancel_waiter km148 "c148" !wid148);
  Thread.join w148;
  check "D148 cancelled waiter raises Interrupted"
    (!outcome148 = "interrupted");
  check "D148 holder keeps lock after cancel" (KM.size km148 = 1);
  check "D148 recancel false"
    (not (KM.cancel_waiter km148 "c148" !wid148));
  KM.release km148 "c148";
  check "D148 size zero after holder release" (KM.size km148 = 0);
  KM.release km148 "ghost148";
  check "D148 release unknown key noop" (KM.size km148 = 0);
  KM.acquire km148 "f148";
  let order148 = ref [] in
  let mk148 tag =
    Thread.create
      (fun () ->
        KM.acquire km148 "f148";
        order148 := !order148 @ [ tag ];
        KM.release km148 "f148")
      ()
  in
  let fw1 = mk148 "w1" in
  Thread.delay 0.15;
  let fw2 = mk148 "w2" in
  Thread.delay 0.15;
  KM.release km148 "f148";
  Thread.join fw1;
  Thread.join fw2;
  check "D148 waiters FIFO order" (!order148 = [ "w1"; "w2" ]);
  check "D148 fifo entries reclaimed" (KM.size km148 = 0);
  (* D149: Config_update edit/apply_patch/agent-model boundary
     (self-select, relay down). Zero refs before this face.
     Null deletes, absent untouched, legacy mode/agent edited
     in place with model#variant split, native agents pruned
     when emptied, title small_model keeps explicit empty
     native entry, update patches last existing candidate. *)
  let module CU = Config_update in
  let patch149 s =
    match Json.parse s with
    | Ok v -> v
    | Error e -> failwith (Json.error_to_string e)
  in
  let ap149 text patch = CU.apply_patch text (patch149 patch) in
  check "D149 shell set keeps others"
    (ap149 "{\"shell\":\"bash\",\"keep\":1}\n" "{\"shell\":\"zsh\"}"
    = Ok "{\"shell\":\"zsh\",\"keep\":1}\n");
  check "D149 shell null deletes"
    (ap149 "{\"shell\":\"bash\",\"keep\":1}\n" "{\"shell\":null}"
    = Ok "{\"keep\":1}\n");
  check "D149 absent shell untouched"
    (ap149 "{\"keep\":1}\n" "{}" = Ok "{\"keep\":1}\n");
  check "D149 shell add preserves comment"
    (ap149 "// hi149\n{\"keep\":1}\n" "{\"shell\":\"fish\"}"
    = Ok "// hi149\n{\"keep\":1,\n  \"shell\": \"fish\"\n}\n");
  check "D149 experimental set both"
    (ap149 "{}\n"
       "{\"experimental\":{\"mcp_apps\":true,\"env_secrets\":false}}"
    = Ok
        "{\n  \"experimental\": {\n    \"mcp_apps\": true\n  ,\n    \"env_secrets\": false\n  }\n}\n");
  check "D149 experimental null deletes one"
    (ap149 "{\"experimental\":{\"mcp_apps\":true,\"other\":2}}\n"
       "{\"experimental\":{\"mcp_apps\":null}}"
    = Ok "{\"experimental\":{\"other\":2}}\n");
  check "D149 experimental non-object ignored"
    (ap149 "{\"keep\":1}\n" "{\"experimental\":5}"
    = Ok "{\"keep\":1}\n");
  check "D149 agent native set"
    (ap149 "{}\n" "{\"agents\":{\"build\":{\"model\":\"m149\"}}}"
    = Ok
        "{\n  \"agents\": {\n    \"build\": {\n      \"model\": \"m149\"\n    }\n  }\n}\n");
  check "D149 agent native delete prunes empty"
    (ap149 "{\"agents\":{\"build\":{\"model\":\"m149\"}}}\n"
       "{\"agents\":{\"build\":{\"model\":null}}}" = Ok "{}\n");
  check "D149 agent native delete keeps other fields"
    (ap149 "{\"agents\":{\"build\":{\"model\":\"m149\",\"temp\":1}}}\n"
       "{\"agents\":{\"build\":{\"model\":null}}}"
    = Ok "{\"agents\":{\"build\":{\"temp\":1}}}\n");
  check "D149 legacy mode model variant split"
    (ap149 "{\"mode\":{\"build\":{\"model\":\"old\",\"variant\":\"v1\"}}}\n"
       "{\"agents\":{\"build\":{\"model\":\"new#v2\"}}}"
    = Ok "{\"mode\":{\"build\":{\"model\":\"new\",\"variant\":\"v2\"}}}\n");
  check "D149 legacy agent no variant deletes variant"
    (ap149 "{\"agent\":{\"build\":{\"model\":\"old\",\"variant\":\"v1\"}}}\n"
       "{\"agents\":{\"build\":{\"model\":\"new\"}}}"
    = Ok "{\"agent\":{\"build\":{\"model\":\"new\"}}}\n");
  check "D149 legacy empty variant deletes variant"
    (ap149 "{\"agent\":{\"build\":{\"model\":\"old\",\"variant\":\"v1\"}}}\n"
       "{\"agents\":{\"build\":{\"model\":\"new#\"}}}"
    = Ok "{\"agent\":{\"build\":{\"model\":\"new\"}}}\n");
  check "D149 legacy delete prunes root"
    (ap149
       "{\"mode\":{\"build\":{\"model\":\"old\",\"variant\":\"v1\"}},\"keep\":1}\n"
       "{\"agents\":{\"build\":{\"model\":null}}}" = Ok "{\"keep\":1}\n");
  check "D149 title small_model delete keeps empty native"
    (ap149 "{\"small_model\":\"sm\"}\n"
       "{\"agents\":{\"title\":{\"model\":null}}}"
    = Ok "{\"small_model\":\"sm\",\n  \"agents\": {\n    \"title\": {}\n  }\n}\n");
  check "D149 non-string model ignored"
    (ap149 "{\"keep\":1}\n" "{\"agents\":{\"build\":{\"model\":5}}}"
    = Ok "{\"keep\":1}\n");
  check "D149 agent without model field ignored"
    (ap149 "{\"keep\":1}\n" "{\"agents\":{\"build\":{\"temp\":1}}}"
    = Ok "{\"keep\":1}\n");
  check "D149 non-object root set replaces"
    (ap149 "5\n" "{\"shell\":\"zsh\"}"
    = Ok "{\n  \"shell\": \"zsh\"\n}");
  check "D149 non-object root delete leaves"
    (ap149 "5\n" "{\"shell\":null}" = Ok "5\n");
  check "D149 malformed is error"
    (match ap149 "{bad\n" "{\"shell\":\"zsh\"}" with
     | Error _ -> true
     | Ok _ -> false);
  check "D149 duplicate key last wins"
    (ap149
       "{\"agent\":{\"build\":{\"model\":\"a\"}},\"agent\":{\"build\":{\"model\":\"b\"}}}\n"
       "{\"agents\":{\"build\":{\"model\":\"c\"}}}"
    = Ok
        "{\"agent\":{\"build\":{\"model\":\"a\"}},\"agent\":{\"build\":{\"model\":\"c\"}}}\n");
  let dir149 =
    Filename.concat (Filename.get_temp_dir_name ())
      ("xhj-d149-" ^ string_of_int (Unix.getpid ()))
  in
  check "D149 update fresh creates jsonc"
    (CU.update ~directory:dir149 (patch149 "{\"shell\":\"zsh\"}")
    = Ok (Filename.concat dir149 "opencode.jsonc"));
  let read149 path =
    let ic = open_in_bin path in
    Fun.protect
      ~finally:(fun () -> close_in_noerr ic)
      (fun () -> really_input_string ic (in_channel_length ic))
  in
  check "D149 update fresh content newline"
    (read149 (Filename.concat dir149 "opencode.jsonc")
    = "{\n  \"shell\": \"zsh\"\n}\n");
  let oc149 = open_out_bin (Filename.concat dir149 "opencode.json") in
  output_string oc149 "{\"shell\":\"jsonfile\"}\n";
  close_out oc149;
  check "D149 update patches last candidate"
    (CU.update ~directory:dir149 (patch149 "{\"shell\":\"fish\"}")
    = Ok (Filename.concat dir149 "opencode.jsonc")
    && read149 (Filename.concat dir149 "opencode.jsonc")
       = "{\n  \"shell\": \"fish\"\n}\n"
    && read149 (Filename.concat dir149 "opencode.json")
       = "{\"shell\":\"jsonfile\"}\n");
  (* D150: Deps find/env-override/manager/hint/argv/check/
     first-run/gate boundary (zero refs in slice_a before this
     face). Fake executables in a temp tree; path/bin/getenv and
     gate IO injected, no real package manager runs. *)
  let module DP = Deps in
  let dir150 =
    Filename.concat (Filename.get_temp_dir_name ())
      ("xhj-d150-" ^ string_of_int (Unix.getpid ()))
  in
  let mkdir150 d =
    try Unix.mkdir d 0o755 with Unix.Unix_error (Unix.EEXIST, _, _) -> ()
  in
  mkdir150 dir150;
  let sub150 name =
    let d = Filename.concat dir150 name in
    mkdir150 d;
    d
  in
  let tool150 dir name =
    let p = Filename.concat dir name in
    let oc = open_out_bin p in
    output_string oc "#!/bin/sh\nexit 0\n";
    close_out oc;
    Unix.chmod p 0o755;
    p
  in
  let env150 pairs = Some (fun var -> List.assoc_opt var pairs) in
  let names150 deps = List.map (fun d -> d.DP.name) deps in
  check "D150 required deps"
    (names150 DP.required_deps = [ "sqlite3" ]
    && List.for_all (fun d -> d.DP.required) DP.required_deps);
  check "D150 optional deps order"
    (names150 DP.optional_deps
     = [ "curl"; "zstd"; "gzip"; "ffmpeg"; "git"; "openssl"; "rg" ]
    && List.for_all (fun d -> not d.DP.required) DP.optional_deps);
  check "D150 no bun or node dep"
    (not
       (List.mem "bun" (names150 (DP.required_deps @ DP.optional_deps))
       || List.mem "node" (names150 (DP.required_deps @ DP.optional_deps))));
  check "D150 env override names"
    (DP.env_override "rg" = Some "OPENCODE_RIPGREP_PATH"
    && DP.env_override "ffmpeg" = Some "OPENCODE_FFMPEG_PATH"
    && DP.env_override "curl" = None);
  check "D150 package names"
    (DP.package_name DP.Apt "rg" = "ripgrep"
    && DP.package_name DP.Brew "rg" = "ripgrep"
    && DP.package_name DP.Apt "sqlite3" = "sqlite3"
    && DP.package_name DP.Brew "sqlite3" = "sqlite"
    && DP.package_name DP.Pacman "sqlite3" = "sqlite"
    && DP.package_name DP.Dnf "sqlite3" = "sqlite"
    && DP.package_name DP.Apt "curl" = "curl");
  check "D150 yes answers"
    (DP.yes_answer (Some "y") && DP.yes_answer (Some " Y ")
    && DP.yes_answer (Some "yes") && DP.yes_answer (Some "YES")
    && not (DP.yes_answer (Some "n"))
    && not (DP.yes_answer (Some "ye"))
    && not (DP.yes_answer (Some ""))
    && not (DP.yes_answer None));
  check "D150 marker path"
    (DP.marker_path "/state150" = "/state150/deps-checked");
  check "D150 missing list message"
    (DP.missing_list_message
       [
         DP.{ name = "sqlite3"; purpose = "db"; required = true };
         DP.{ name = "rg"; purpose = "grep"; required = false };
       ]
     = "Some system dependencies are missing:\n\
       \  sqlite3 (required) - db\n\
       \  rg (optional) - grep");
  let empty150 = sub150 "empty" in
  let path150 = sub150 "path" in
  let sqlite150 = tool150 path150 "sqlite3" in
  check "D150 find in path"
    (DP.find_tool ~path:(Some path150) "sqlite3" = Some sqlite150
    && DP.present ~path:(Some path150) "sqlite3"
    && not (DP.present ~path:(Some empty150) "sqlite3"));
  let bin150 = sub150 "bin" in
  let binrg150 = tool150 bin150 "rg" in
  check "D150 find appends bin dir"
    (DP.find_tool ~path:(Some empty150) ~bin:(Some bin150) "rg"
     = Some binrg150);
  mkdir150 (Filename.concat path150 "curl");
  let zstd150 = Filename.concat path150 "zstd" in
  let oc150 = open_out_bin zstd150 in
  output_string oc150 "not exec";
  close_out oc150;
  Unix.chmod zstd150 0o644;
  check "D150 dir and non-exec are not tools"
    (DP.find_tool ~path:(Some path150) "curl" = None
    && DP.find_tool ~path:(Some path150) "zstd" = None);
  let ff150 = tool150 (sub150 "ff") "ffmpeg" in
  ignore (tool150 path150 "ffmpeg");
  check "D150 ffmpeg override authoritative hit"
    (DP.find_tool ~path:(Some empty150)
       ~getenv:(env150 [ ("OPENCODE_FFMPEG_PATH", ff150) ])
       "ffmpeg"
     = Some ff150);
  check "D150 ffmpeg stale override blocks path"
    (DP.find_tool ~path:(Some path150)
       ~getenv:(env150 [ ("OPENCODE_FFMPEG_PATH", "/nonexistent150/ff") ])
       "ffmpeg"
     = None);
  check "D150 ffmpeg empty override falls through"
    (DP.find_tool ~path:(Some path150)
       ~getenv:(env150 [ ("OPENCODE_FFMPEG_PATH", "") ])
       "ffmpeg"
     = Some (Filename.concat path150 "ffmpeg"));
  let rgov150 = tool150 (sub150 "rgov") "rg" in
  check "D150 rg override hit on path miss"
    (DP.find_tool ~path:(Some empty150)
       ~getenv:(env150 [ ("OPENCODE_RIPGREP_PATH", rgov150) ])
       "rg"
     = Some rgov150);
  let dl150 = sub150 "dlbin" in
  let dlver150 = Filename.concat (Filename.concat dl150 "ripgrep") "16.0.0" in
  mkdir150 (Filename.concat dl150 "ripgrep");
  mkdir150 dlver150;
  let dlrg150 = tool150 dlver150 "rg" in
  check "D150 rg stale override falls to downloaded"
    (DP.find_tool ~path:(Some empty150) ~bin:(Some dl150)
       ~getenv:(env150 [ ("OPENCODE_RIPGREP_PATH", "/nonexistent150/rg") ])
       "rg"
     = Some dlrg150);
  let dl2_150 = sub150 "dlbin2" in
  mkdir150 (Filename.concat dl2_150 "ripgrep");
  let old150 =
    Filename.concat (Filename.concat dl2_150 "ripgrep") "14.0.0"
  in
  mkdir150 old150;
  let oldrg150 = Filename.concat old150 "rg" in
  let oc150 = open_out_bin oldrg150 in
  output_string oc150 "old";
  close_out oc150;
  Unix.chmod oldrg150 0o644;
  let new150 =
    Filename.concat (Filename.concat dl2_150 "ripgrep") "15.9.9"
  in
  mkdir150 new150;
  let newrg150 = tool150 new150 "rg" in
  check "D150 rg downloaded version scan skips non-exec"
    (DP.find_tool ~path:(Some empty150) ~bin:(Some dl2_150) "rg"
     = Some newrg150);
  check "D150 rg nowhere is none"
    (DP.find_tool ~path:(Some empty150) "rg" = None
    && names150
         (DP.missing ~path:(Some empty150)
            (DP.required_deps @ DP.optional_deps))
       = "sqlite3" :: names150 DP.optional_deps);
  let brew150 = sub150 "brew" in
  ignore (tool150 brew150 "brew");
  ignore (tool150 brew150 "pacman");
  let apt150 = sub150 "apt" in
  ignore (tool150 apt150 "apt-get");
  ignore (tool150 apt150 "brew");
  let dnf150 = sub150 "dnf" in
  ignore (tool150 dnf150 "dnf");
  check "D150 detect manager order"
    (DP.detect_manager ~path:(Some apt150) () = Some DP.Apt
    && DP.detect_manager ~path:(Some brew150) () = Some DP.Brew
    && DP.detect_manager ~path:(Some dnf150) () = Some DP.Dnf
    && DP.detect_manager ~path:(Some empty150) () = None);
  let pac150 = sub150 "pac" in
  ignore (tool150 pac150 "pacman");
  check "D150 install hints"
    (DP.install_hint ~path:(Some apt150) [ "sqlite3"; "rg" ]
     = "sudo apt install sqlite3 ripgrep"
    && DP.install_hint ~path:(Some brew150) [ "sqlite3"; "rg" ]
       = "brew install sqlite ripgrep"
    && DP.install_hint ~path:(Some pac150) [ "sqlite3"; "rg" ]
       = "sudo pacman -S sqlite ripgrep"
    && DP.install_hint ~path:(Some dnf150) [ "sqlite3"; "rg" ]
       = "sudo dnf install sqlite ripgrep"
    && DP.install_hint ~path:(Some empty150) [ "sqlite3"; "rg" ]
       = "install with your system package manager: sqlite3 rg");
  let sudo150 = sub150 "sudo" in
  ignore (tool150 sudo150 "sudo");
  check "D150 install argv sudo rules"
    (DP.install_argv ~path:(Some empty150) ~euid:0 DP.Apt
       [ "sqlite3"; "rg" ]
     = Some [ "apt-get"; "install"; "-y"; "sqlite3"; "ripgrep" ]
    && DP.install_argv ~path:(Some empty150) ~euid:1000 DP.Brew [ "rg" ]
       = Some [ "brew"; "install"; "ripgrep" ]
    && DP.install_argv ~path:(Some sudo150) ~euid:1000 DP.Pacman [ "rg" ]
       = Some [ "sudo"; "pacman"; "-S"; "--noconfirm"; "ripgrep" ]
    && DP.install_argv ~path:(Some empty150) ~euid:1000 DP.Dnf [ "rg" ]
       = None);
  let all150 = sub150 "all" in
  List.iter
    (fun n -> ignore (tool150 all150 n))
    ("sqlite3" :: names150 DP.optional_deps);
  check "D150 check all present"
    (DP.check ~path:(Some all150) () = (None, ""));
  let req150 = sub150 "reqonly" in
  ignore (tool150 req150 "sqlite3");
  check "D150 check optional missing warns"
    (DP.check ~path:(Some req150) ()
     = ( None,
         "opencode: optional tools not found (some features disabled): \
          curl, zstd, gzip, ffmpeg, git, openssl, rg" ));
  check "D150 check required missing blocks"
    (DP.check ~path:(Some empty150) ()
     = ( Some 1,
         "opencode: missing required system dependencies:\n\
         \  sqlite3 - session and credential database\n\
          Install them, then run opencode again:\n\
         \  install with your system package manager: sqlite3" ));
  let frm150 = DP.first_run_message ~path:(Some all150) () in
  check "D150 first run message all installed"
    (contains frm150 "[installed] sqlite3 (required)"
    && contains frm150 "All dependencies are installed.");
  let frm2_150 =
    DP.first_run_message ~path:(Some empty150) ~hint:false ()
  in
  check "D150 first run message hint suppressed"
    (contains frm2_150 "[missing] rg (optional) - fast grep tool"
    && not (contains frm2_150 "Install the missing ones"));
  let state150 = Filename.concat (sub150 "stateparent") "nested/state" in
  let first150 = DP.first_run ~path:(Some all150) ~state_dir:state150 () in
  check "D150 first run writes marker once"
    ((match first150 with
      | Some msg -> contains msg "first run - system dependencies"
      | None -> false)
    && Sys.file_exists (DP.marker_path state150)
    && DP.first_run ~path:(Some all150) ~state_dir:state150 () = None);
  let gate150 ~path ~state_dir ~interactive ~answer ~code =
    let written = Buffer.create 256 in
    let ran = ref [] in
    let result =
      DP.gate ~path:(Some path) ~state_dir ~interactive
        ~read_line:(fun () -> answer)
        ~write:(Buffer.add_string written)
        ~run_command:(fun argv ->
          ran := argv :: !ran;
          code)
        ~euid:1000 ()
    in
    (result, Buffer.contents written, List.rev !ran)
  in
  let gstate150 = sub150 "gstate1" in
  let g1_150, gw1_150, gran1_150 =
    gate150 ~path:req150 ~state_dir:gstate150 ~interactive:false
      ~answer:None ~code:0
  in
  check "D150 gate non-interactive first run"
    (g1_150.DP.exit_code = None && gran1_150 = []
    && contains gw1_150 "first run - system dependencies"
    && contains gw1_150 "Install the missing ones with:"
    && Sys.file_exists (DP.marker_path gstate150));
  let aptfull150 = sub150 "aptfull" in
  ignore (tool150 aptfull150 "apt-get");
  ignore (tool150 aptfull150 "sudo");
  ignore (tool150 aptfull150 "sqlite3");
  let g2_150, gw2_150, gran2_150 =
    gate150 ~path:aptfull150 ~state_dir:(sub150 "gstate2")
      ~interactive:true ~answer:(Some "y") ~code:0
  in
  check "D150 gate interactive yes installs"
    (g2_150.DP.exit_code = None
    && gran2_150
       = [
           [
             "sudo";
             "apt-get";
             "install";
             "-y";
             "curl";
             "zstd";
             "gzip";
             "ffmpeg";
             "git";
             "openssl";
             "ripgrep";
           ];
         ]
    && contains gw2_150 "Install them now? (y/n) "
    && contains gw2_150
         "Running: sudo apt-get install -y curl zstd gzip ffmpeg git \
          openssl ripgrep");
  let _g3_150, gw3_150, _gran3_150 =
    gate150 ~path:aptfull150 ~state_dir:(sub150 "gstate3")
      ~interactive:true ~answer:(Some "yes") ~code:3
  in
  check "D150 gate install failure reported"
    (contains gw3_150 "dependency install failed (exit 3).");
  let _g4_150, _gw4_150, gran4_150 =
    gate150 ~path:aptfull150 ~state_dir:(sub150 "gstate4")
      ~interactive:true ~answer:(Some "n") ~code:0
  in
  check "D150 gate answer no runs nothing" (gran4_150 = []);
  let later150 = sub150 "gstate5" in
  let oc150 = open_out_bin (DP.marker_path later150) in
  output_string oc150 "1\n";
  close_out oc150;
  let g5_150, gw5_150, gran5_150 =
    gate150 ~path:aptfull150 ~state_dir:later150 ~interactive:true
      ~answer:(Some "y") ~code:0
  in
  check "D150 gate later optional-only no prompt"
    (g5_150.DP.exit_code = None && gw5_150 = "" && gran5_150 = []);
  let later2_150 = sub150 "gstate6" in
  let oc150 = open_out_bin (DP.marker_path later2_150) in
  output_string oc150 "1\n";
  close_out oc150;
  let aptonly150 = sub150 "aptonly" in
  ignore (tool150 aptonly150 "apt-get");
  ignore (tool150 aptonly150 "sudo");
  let g6_150, gw6_150, gran6_150 =
    gate150 ~path:aptonly150 ~state_dir:later2_150 ~interactive:true
      ~answer:(Some "n") ~code:0
  in
  check "D150 gate later required missing prompts and blocks"
    (g6_150.DP.exit_code = Some 1 && gran6_150 = []
    && contains gw6_150 "Install them now? (y/n) ");
  let ok150 = tool150 (sub150 "runok") "ok150" in
  check "D150 run install exit codes"
    (DP.run_install [] = 1 && DP.run_install [ ok150 ] = 0
    && DP.run_install [ "/nonexistent150/x" ] = 1);
  (* D151: Provider_packages table/alias/package-name/loadable/
     keyless/oauth-key boundary (zero refs in slice_a before this
     face). Pure table module, no IO. *)
  let module PP = Provider_packages in
  let pp151 name = "@opencode/ai/providers/" ^ name in
  check "D151 auth of string matrix"
    (PP.auth_of_string "auth-token" = PP.Auth_token
    && PP.auth_of_string "access-token" = PP.Access_token
    && PP.auth_of_string "sigv4" = PP.Sigv4
    && PP.auth_of_string "api-key" = PP.Api_key
    && PP.auth_of_string "" = PP.Api_key
    && PP.auth_of_string "AUTH-TOKEN" = PP.Api_key
    && PP.auth_of_string " sigv4" = PP.Api_key);
  check "D151 table size unique sorted ends"
    (List.length PP.table = 130
    && List.length (List.sort_uniq String.compare (List.map fst PP.table))
       = 130
    && List.map fst PP.table
       = List.sort String.compare (List.map fst PP.table)
    && fst (List.hd PP.table) = pp151 "alibaba"
    && fst (List.hd (List.rev PP.table)) = pp151 "zai/images");
  check "D151 aliases and all"
    (PP.aliases
     = [ (pp151 "openai-compatible-responses",
          pp151 "openai-compatible/responses") ]
    && List.length PP.all = 131
    && List.hd PP.all = pp151 "alibaba"
    && List.hd (List.rev PP.all) = pp151 "openai-compatible-responses"
    && List.length (List.sort_uniq String.compare PP.all) = 131);
  check "D151 mem all"
    (PP.mem_all (pp151 "openai")
    && PP.mem_all (pp151 "openai-compatible-responses")
    && not (PP.mem_all (pp151 "nope"))
    && not (PP.mem_all "")
    && not (PP.mem_all "@opencode-ai/ai/providers/openai")
    && not (PP.mem_all "openai"));
  check "D151 get per auth kind"
    (PP.get (pp151 "openai")
     = Some { PP.provider = "openai"; api = "responses"; auth = PP.Api_key }
    && PP.get (pp151 "anthropic")
       = Some
           { PP.provider = "anthropic"; api = "messages"; auth = PP.Auth_token }
    && PP.get (pp151 "google-vertex")
       = Some
           {
             PP.provider = "google-vertex";
             api = "generate-content";
             auth = PP.Access_token;
           }
    && PP.get (pp151 "amazon-bedrock")
       = Some
           { PP.provider = "amazon-bedrock"; api = "converse"; auth = PP.Sigv4 });
  check "D151 get alias resolves unknown none"
    (PP.get (pp151 "openai-compatible-responses")
     = PP.get (pp151 "openai-compatible/responses")
    && PP.get (pp151 "openai-compatible-responses")
       = Some
           {
             PP.provider = "openai-compatible";
             api = "responses";
             auth = PP.Api_key;
           }
    && PP.get (pp151 "nope") = None
    && PP.get "" = None
    && PP.get "@opencode-ai/ai/providers/openai" = None);
  let count151 f = List.length (List.filter f PP.table) in
  check "D151 distinct providers apis auth counts"
    (List.length
       (List.sort_uniq String.compare
          (List.map (fun (_, s) -> s.PP.provider) PP.table))
     = 35
    && List.length
         (List.sort_uniq String.compare
            (List.map (fun (_, s) -> s.PP.api) PP.table))
       = 36
    && count151 (fun (_, s) -> s.PP.auth = PP.Api_key) = 110
    && count151 (fun (_, s) -> s.PP.auth = PP.Access_token) = 13
    && count151 (fun (_, s) -> s.PP.auth = PP.Sigv4) = 5
    && count151 (fun (_, s) -> s.PP.auth = PP.Auth_token) = 2);
  check "D151 provider name mismatches pinned"
    ((match PP.get (pp151 "moonshot") with
      | Some s -> s.PP.provider = "moonshotai"
      | None -> false)
    && (match PP.get (pp151 "google-vertex-messages") with
        | Some s ->
            s.PP.provider = "google-vertex" && s.PP.api = "messages"
            && s.PP.auth = PP.Access_token
        | None -> false)
    && List.for_all
         (fun (name, s) ->
           s.PP.provider <> "" && s.PP.api <> ""
           && String.starts_with ~prefix:"@opencode/ai/providers/" name)
         PP.table);
  check "D151 package name scope mapping"
    (PP.package_name "@opencode-ai/ai/providers/openai"
     = Some (pp151 "openai")
    && PP.package_name (pp151 "openai") = Some (pp151 "openai")
    && PP.package_name "@opencode-ai/ai/" = Some "@opencode/ai/"
    && PP.package_name "@opencode/ai/" = Some "@opencode/ai/"
    && PP.package_name "openai" = None
    && PP.package_name "" = None
    && PP.package_name "@opencode-ai/other/openai" = None
    && PP.package_name "@opencode/ai" = None);
  check "D151 loadable"
    (PP.loadable (pp151 "openai")
    && PP.loadable "@opencode-ai/ai/providers/openai"
    && PP.loadable (pp151 "openai-compatible-responses")
    && PP.loadable "@opencode-ai/ai/providers/openai-compatible-responses"
    && not (PP.loadable (pp151 "nope"))
    && not (PP.loadable "@opencode-ai/ai/providers/nope")
    && not (PP.loadable "openai")
    && not (PP.loadable ""));
  check "D151 every table and all loadable get mem"
    (List.for_all
       (fun (name, spec) ->
         PP.get name = Some spec && PP.mem_all name && PP.loadable name)
       PP.table
    && List.for_all PP.loadable PP.all
    && List.for_all PP.mem_all PP.all);
  check "D151 keyless allowlist shape"
    (List.length PP.keyless_allowlist = 20
    && List.hd PP.keyless_allowlist = pp151 "anthropic"
    && List.hd (List.rev PP.keyless_allowlist) = pp151 "xai"
    && List.for_all PP.mem_all PP.keyless_allowlist
    && List.length (List.sort_uniq String.compare PP.keyless_allowlist) = 20);
  check "D151 uses api key auth none unknown"
    (not (PP.uses_api_key_auth None)
    && not (PP.uses_api_key_auth (Some (pp151 "nope")))
    && not (PP.uses_api_key_auth (Some "openai"))
    && not (PP.uses_api_key_auth (Some "")));
  check "D151 uses api key auth openai azure subpaths"
    (List.for_all
       (fun (name, s) ->
         (s.PP.provider <> "openai" && s.PP.provider <> "azure")
         || PP.uses_api_key_auth (Some name))
       PP.table
    && count151 (fun (_, s) -> s.PP.provider = "openai") = 8
    && count151 (fun (_, s) -> s.PP.provider = "azure") = 6
    && PP.uses_api_key_auth (Some "@opencode-ai/ai/providers/azure/chat"));
  check "D151 uses api key auth allowlist exact only"
    (List.for_all
       (fun name -> PP.uses_api_key_auth (Some name))
       PP.keyless_allowlist
    && not (PP.uses_api_key_auth (Some (pp151 "google/embeddings")))
    && not (PP.uses_api_key_auth (Some (pp151 "xai/images")))
    && not (PP.uses_api_key_auth (Some (pp151 "openai-compatible/embeddings")))
    && PP.uses_api_key_auth (Some (pp151 "anthropic-compatible")));
  check "D151 uses api key auth sigv4 access excluded count"
    (not (PP.uses_api_key_auth (Some (pp151 "amazon-bedrock")))
    && not (PP.uses_api_key_auth (Some (pp151 "google-vertex")))
    && not (PP.uses_api_key_auth (Some (pp151 "google-vertex-messages")))
    && not (PP.uses_api_key_auth (Some (pp151 "zai")))
    && List.length
         (List.filter
            (fun name -> PP.uses_api_key_auth (Some name))
            PP.all)
       = 34);
  check "D151 oauth token key matrix"
    (PP.oauth_token_key (pp151 "google-vertex-messages") = "apiKey"
    && PP.oauth_token_key (pp151 "anthropic") = "authToken"
    && PP.oauth_token_key (pp151 "anthropic-compatible") = "authToken"
    && PP.oauth_token_key (pp151 "google-vertex") = "accessToken"
    && PP.oauth_token_key (pp151 "openai") = "apiKey"
    && PP.oauth_token_key (pp151 "amazon-bedrock") = "apiKey"
    && PP.oauth_token_key (pp151 "openai-compatible-responses") = "apiKey"
    && PP.oauth_token_key (pp151 "nope") = "apiKey"
    && PP.oauth_token_key "" = "apiKey");
  (* D152: Server9 follow queue/backoff/reindex/catch-up, race
     guard, stats SQL, static assets, content types, CSP, theme
     preload script, etag/if-none-match, brotli boundary (zero
     refs in slice_a before this face). Pure, no IO; wait_idle
     only called when already idle. *)
  let module S9 = Server9 in
  let ev152 seq =
    { S9.ev_type = "t" ^ string_of_int seq; ev_data = Json.Null; ev_seq = seq }
  in
  check "D152 retry const and follow defaults"
    (S9.retry_after_ms = 30_000
    && (let f = S9.make_follow () in
        S9.follow_seq f = None && S9.unchecked_ids f = []
        && S9.follow_pending_length f = 0 && S9.follow_peek f = None
        && S9.follow_dequeue f = None
        && not (S9.retry_due f ~now_ms:1_000_000)
        && S9.catch_up_needed f ~latest:0));
  check "D152 enqueue start flags order drain restart"
    (let f = S9.make_follow () in
     let e1 = ev152 1 and e2 = ev152 2 and e3 = ev152 3 in
     S9.follow_enqueue f e1 && not (S9.follow_enqueue f e2)
     && S9.follow_pending_length f = 2 && S9.follow_peek f = Some e1
     && S9.follow_dequeue f = Some e1 && S9.follow_peek f = Some e2
     && S9.follow_dequeue f = Some e2 && S9.follow_dequeue f = None
     && S9.follow_enqueue f e3 && S9.follow_dequeue f = Some e3
     && S9.follow_dequeue f = None && S9.follow_pending_length f = 0);
  check "D152 drop head physical identity and clear"
    (let f = S9.make_follow () in
     let e1 = ev152 1 and e2 = ev152 2 in
     ignore (S9.follow_enqueue f e1);
     ignore (S9.follow_enqueue f e2);
     S9.follow_drop_head f (ev152 1);
     S9.follow_pending_length f = 2
     && (S9.follow_drop_head f e2;
         S9.follow_pending_length f = 2)
     && (S9.follow_drop_head f e1;
         S9.follow_peek f = Some e2)
     && (S9.follow_clear f;
         S9.follow_pending_length f = 0 && S9.follow_peek f = None));
  check "D152 wait idle returns when idle"
    (let f = S9.make_follow () in
     S9.follow_wait_idle f;
     let e1 = ev152 1 in
     ignore (S9.follow_enqueue f e1);
     ignore (S9.follow_dequeue f);
     ignore (S9.follow_dequeue f);
     S9.follow_wait_idle f;
     true);
  check "D152 reindex add dedup order remove"
    (let f = S9.make_follow () in
     S9.reindex_result f ~message_ids:[ "a"; "b"; "c" ] ~unchecked:[ "a"; "c" ];
     S9.unchecked_ids f = [ "c"; "a" ]
     && (S9.reindex_result f ~message_ids:[ "a"; "c" ]
           ~unchecked:[ "a"; "c" ];
         S9.unchecked_ids f = [ "c"; "a" ])
     && (S9.reindex_result f ~message_ids:[ "a" ] ~unchecked:[];
         S9.unchecked_ids f = [ "c" ])
     && (S9.reindex_result f ~message_ids:[ "x" ] ~unchecked:[ "y" ];
         S9.unchecked_ids f = [ "c" ]));
  check "D152 back off and retry due"
    (let f = S9.make_follow () in
     S9.reindex_result f ~message_ids:[ "a" ] ~unchecked:[ "a" ];
     S9.retry_due f ~now_ms:0
     && (S9.back_off f ~environment_ready:true ~unchecked_count:1 ~now_ms:1000;
         not (S9.retry_due f ~now_ms:30_999)
         && S9.retry_due f ~now_ms:31_000)
     && (S9.back_off f ~environment_ready:false ~unchecked_count:1 ~now_ms:0;
         S9.retry_due f ~now_ms:31_000
         && not (S9.retry_due f ~now_ms:30_999))
     && (S9.back_off f ~environment_ready:true ~unchecked_count:0 ~now_ms:0;
         not (S9.retry_due f ~now_ms:30_999))
     && (S9.reindex_result f ~message_ids:[ "a" ] ~unchecked:[];
         not (S9.retry_due f ~now_ms:1_000_000)));
  check "D152 catch up and seq set overwrite"
    (let f = S9.make_follow () in
     S9.catch_up_needed f ~latest:10
     && (S9.set_follow_seq f 5;
         S9.follow_seq f = Some 5 && S9.catch_up_needed f ~latest:6
         && not (S9.catch_up_needed f ~latest:5)
         && not (S9.catch_up_needed f ~latest:4))
     && (S9.reindex_result f ~message_ids:[ "a" ] ~unchecked:[ "a" ];
         S9.catch_up_needed f ~latest:5
         && S9.catch_up_needed f ~latest:4)
     && (S9.set_follow_seq f 9;
         S9.follow_seq f = Some 9));
  check "D152 race guard promote demote generations"
    (let g = S9.make_guard () in
     S9.guard_generation g = 0 && not (S9.guard_leading g)
     && not (S9.may_run g 0)
     && S9.promote g = 1 && S9.guard_leading g && S9.may_run g 1
     && not (S9.may_run g 0) && not (S9.may_run g 2)
     && (S9.demote g;
         S9.guard_generation g = 2 && not (S9.guard_leading g)
         && not (S9.may_run g 1) && not (S9.may_run g 2))
     && S9.promote g = 3 && S9.may_run g 3 && not (S9.may_run g 1));
  check "D152 stats main sql exact"
    (S9.stats_main_sql ~from_ms:100L ~to_ms:200L
     = "SELECT COUNT(DISTINCT s.id), SUM(CASE WHEN m.type='user' THEN 1 \
        ELSE 0 END), SUM(CASE WHEN m.type='assistant' THEN 1 ELSE 0 END) \
        FROM session_v2 s LEFT JOIN message_v2 m ON m.session_id=s.id WHERE \
        s.time_created >= 100 AND s.time_created < 200"
    && S9.stats_main_sql ~from_ms:0L ~to_ms:(-1L)
       = "SELECT COUNT(DISTINCT s.id), SUM(CASE WHEN m.type='user' THEN 1 \
          ELSE 0 END), SUM(CASE WHEN m.type='assistant' THEN 1 ELSE 0 END) \
          FROM session_v2 s LEFT JOIN message_v2 m ON m.session_id=s.id \
          WHERE s.time_created >= 0 AND s.time_created < -1");
  check "D152 static prefixes and files exact"
    (S9.static_asset_prefixes
     = [ "_assets/"; "assets/"; "fonts/"; "i18n/"; "icons/"; "math/";
         "snippets/"; "sounds/"; "spell/" ]
    && S9.static_asset_files
       = [ "LICENSE"; "THIRD_PARTY_NOTICES.md"; "app.js"; "app_bg.wasm";
           "boot.js"; "highlights.wasm"; "manifest.webmanifest";
           "mermaid.wasm"; "spell.wasm"; "sw.js"; "themes.json"; "warm.js";
           "favicon.ico" ]);
  check "D152 is static asset path matrix"
    (List.for_all S9.is_static_asset_path S9.static_asset_files
    && List.for_all
         (fun p -> S9.is_static_asset_path (p ^ "x/y.js"))
         S9.static_asset_prefixes
    && S9.is_static_asset_path "assets/"
    && not (S9.is_static_asset_path "index.html")
    && not (S9.is_static_asset_path "assets")
    && not (S9.is_static_asset_path "Assets/app.js")
    && not (S9.is_static_asset_path "xassets/app.js")
    && not (S9.is_static_asset_path "app.js.map")
    && not (S9.is_static_asset_path ""));
  check "D152 is web asset slash handling"
    (S9.is_web_asset "/app.js" && S9.is_web_asset "app.js"
    && S9.is_web_asset "/assets/app.js" && S9.is_web_asset "fonts/a.woff2"
    && not (S9.is_web_asset "//app.js")
    && not (S9.is_web_asset "/index.html")
    && not (S9.is_web_asset "/")
    && not (S9.is_web_asset ""));
  check "D152 asset content type matrix"
    (S9.asset_content_type "a.html" = "text/html"
    && S9.asset_content_type "a.js" = "text/javascript"
    && S9.asset_content_type "a.mjs" = "text/javascript"
    && S9.asset_content_type "a.css" = "text/css"
    && S9.asset_content_type "a.json" = "application/json"
    && S9.asset_content_type "a.map" = "application/json"
    && S9.asset_content_type "a.webmanifest"
       = "application/manifest+json"
    && S9.asset_content_type "a.wasm" = "application/wasm"
    && S9.asset_content_type "a.svg" = "image/svg+xml"
    && S9.asset_content_type "a.png" = "image/png"
    && S9.asset_content_type "a.jpg" = "image/jpeg"
    && S9.asset_content_type "a.jpeg" = "image/jpeg"
    && S9.asset_content_type "a.gif" = "image/gif"
    && S9.asset_content_type "a.webp" = "image/webp"
    && S9.asset_content_type "a.ico" = "image/vnd.microsoft.icon"
    && S9.asset_content_type "a.woff2" = "font/woff2"
    && S9.asset_content_type "a.woff" = "font/woff"
    && S9.asset_content_type "a.ttf" = "font/ttf"
    && S9.asset_content_type "a.md" = "text/markdown"
    && S9.asset_content_type "a.txt" = "text/plain"
    && S9.asset_content_type "a.mp3" = "audio/mpeg"
    && S9.asset_content_type "a.wav" = "audio/wav"
    && S9.asset_content_type "a.mp4" = "video/mp4"
    && S9.asset_content_type "a.webm" = "video/webm"
    && S9.asset_content_type "a.opus" = "audio/opus"
    && S9.asset_content_type "a.ogg" = "audio/ogg"
    && S9.asset_content_type "a.flac" = "audio/flac"
    && S9.asset_content_type "a.pdf" = "application/pdf"
    && S9.asset_content_type "a.avif" = "image/avif"
    && S9.asset_content_type "a.bmp" = "image/bmp"
    && S9.asset_content_type "a.csv" = "text/csv"
    && S9.asset_content_type "a.xml" = "application/xml"
    && S9.asset_content_type "a.otf" = "font/otf"
    && S9.asset_content_type "a.eot"
       = "application/vnd.ms-fontobject");
  check "D152 asset content type precedence case fallback"
    (S9.asset_content_type "A.SVG.BODY" = "image/svg+xml; charset=utf-8"
    && S9.asset_content_type "a.dic" = "text/plain; charset=utf-8"
    && S9.asset_content_type "a.aff" = "text/plain; charset=utf-8"
    && S9.asset_content_type "APP.JS" = "text/javascript"
    && S9.asset_content_type "a.unknown" = "application/octet-stream"
    && S9.asset_content_type "noext" = "application/octet-stream"
    && S9.asset_content_type "a.js?v=1" = "application/octet-stream"
    && S9.asset_content_type "" = "application/octet-stream");
  check "D152 web csp exact with and without hash"
    (S9.web_csp ()
     = "default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; style-src \
        'self' 'unsafe-inline'; img-src 'self' data: https: blob:; font-src \
        'self' data:; media-src 'self' data: blob:; connect-src * data: \
        blob:; worker-src 'self' blob:; frame-src 'self' blob:; object-src \
        'self' blob:"
    && S9.web_csp ~hash:"abc123" ()
       = "default-src 'self'; script-src 'self' 'wasm-unsafe-eval' \
          'sha256-abc123'; style-src 'self' 'unsafe-inline'; img-src 'self' \
          data: https: blob:; font-src 'self' data:; media-src 'self' data: \
          blob:; connect-src * data: blob:; worker-src 'self' blob:; \
          frame-src 'self' blob:; object-src 'self' blob:");
  check "D152 theme preload script matrix"
    (S9.theme_preload_script
       "<script id=\"oc-theme-preload-script\">var x=1;</script>"
     = Some "var x=1;"
    && S9.theme_preload_script
         "<script src=\"a.js\" id=\"oc-theme-preload-script\">x</script>"
       = None
    && S9.theme_preload_script
         "<script id=\"oc-theme-preload-script\" src=\"a.js\">y</script>"
       = Some "y"
    && S9.theme_preload_script
         "<SCRIPT ID=\"OC-THEME-PRELOAD-SCRIPT\">Body</SCRIPT>"
       = Some "Body"
    && S9.theme_preload_script "<script>var x=1;</script>" = None
    && S9.theme_preload_script
         "<script id=\"oc-theme-preload-script\">var x=1;"
       = None
    && S9.theme_preload_script "" = None);
  check "D152 web etag vectors"
    (S9.web_etag ~digest_hex:(String.make 64 '0') ~brotli:false
     = "\"AAAAAAAAAAAAAAAA\""
    && S9.web_etag ~digest_hex:(String.make 64 '0') ~brotli:true
       = "\"AAAAAAAAAAAAAAAA-br\""
    && S9.web_etag ~digest_hex:(String.make 64 'f') ~brotli:false
       = "\"________________\""
    && S9.web_etag ~digest_hex:"000000" ~brotli:false = "\"AAAA\""
    && S9.web_etag ~digest_hex:"" ~brotli:false = "\"\"");
  check "D152 if none match matrix"
    (let etag = "\"abc123\"" in
     not (S9.if_none_match_matches None etag)
     && S9.if_none_match_matches (Some "*") etag
     && S9.if_none_match_matches (Some " * ") etag
     && S9.if_none_match_matches (Some "\"abc123\"") etag
     && S9.if_none_match_matches (Some "W/\"abc123\"") etag
     && S9.if_none_match_matches (Some "\"other\", \"abc123\"") etag
     && S9.if_none_match_matches (Some "\"abc123\"") "W/\"abc123\""
     && not (S9.if_none_match_matches (Some "\"other\"") etag)
     && not (S9.if_none_match_matches (Some "abc123") etag)
     && not (S9.if_none_match_matches (Some "\"abc123") etag)
     && not (S9.if_none_match_matches (Some "") etag));
  check "D152 accepts brotli matrix"
    (not (S9.accepts_brotli None)
    && S9.accepts_brotli (Some "br")
    && S9.accepts_brotli (Some "gzip, deflate, br")
    && S9.accepts_brotli (Some "BR")
    && S9.accepts_brotli (Some "br;q=0.5")
    && S9.accepts_brotli (Some "br; q=0.10")
    && S9.accepts_brotli (Some "br;q=00")
    && not (S9.accepts_brotli (Some "gzip"))
    && not (S9.accepts_brotli (Some "br;q=0"))
    && not (S9.accepts_brotli (Some "br;q=0.0"))
    && not (S9.accepts_brotli (Some "br;q=0.000"))
    && not (S9.accepts_brotli (Some "gzip, br;q=0"))
    && not (S9.accepts_brotli (Some "xbr"))
    && not (S9.accepts_brotli (Some "")));
  (* D153: Oauth_refresh expiring/lock/refresh outcome matrix,
     token endpoint parse/form/apply, external token cache,
     resolve gate (zero refs in slice_a before this face).
     In-memory stores only; file lock in a fresh temp dir. *)
  let module OR = Oauth_refresh in
  let oauth153 ?(method_id = "m1") ?(refresh = "r1") ?(access = "a1")
      ?(expires = 1000) ?metadata () =
    Credential.OAuth { method_id; refresh; access; expires; metadata }
  in
  let store153 value =
    let store = Credential.create_store () in
    ignore
      (Credential.create store ~id:"cred153" ~integration_id:"int153" value);
    store
  in
  let stored153 store =
    match Credential.get store "cred153" with
    | Some entry -> entry.Credential.value
    | None -> Credential.Key { key = "gone153"; metadata = None }
  in
  check "D153 consts error message expiring boundary"
    (OR.default_margin_ms = 300_000 && OR.refresh_timeout_ms = 30_000
    && OR.error_message (OR.Authorization_error "boom153") = "boom153"
    && not (OR.expiring ~now_ms:1000 (oauth153 ~expires:0 ()))
    && OR.expiring ~now_ms:1000 (oauth153 ~expires:301_000 ())
    && not (OR.expiring ~now_ms:1000 (oauth153 ~expires:301_001 ()))
    && OR.expiring ~margin_ms:0 ~now_ms:1000 (oauth153 ~expires:1000 ())
    && not (OR.expiring ~margin_ms:0 ~now_ms:1000 (oauth153 ~expires:1001 ()))
    && not
         (OR.expiring ~now_ms:1000
            (Credential.Key { key = "k"; metadata = None }))
    && not
         (OR.expiring ~now_ms:1000
            (Credential.External { method_id = "m"; metadata = None })));
  check "D153 lock filename sanitize"
    (OR.lock_filename "abc-DEF_09.x" = "credential-refresh-abc-DEF_09.x.lock"
    && OR.lock_filename "a/b c:d" = "credential-refresh-a_b_c_d.lock"
    && OR.lock_filename "" = "credential-refresh-.lock"
    && OR.lock_filename "a+b@c" = "credential-refresh-a_b_c.lock");
  check "D153 outcome value matrix"
    (OR.outcome_value (OR.Refreshed (oauth153 ())) = Some (oauth153 ())
    && OR.outcome_value (OR.Already_refreshed (oauth153 ()))
       = Some (oauth153 ())
    && OR.outcome_value (OR.Discarded_changed (oauth153 ()))
       = Some (oauth153 ())
    && OR.outcome_value OR.Gone = None);
  check "D153 refresh gone missing key external"
    (let calls = ref 0 in
     let refresh_fn _ =
       incr calls;
       Ok (oauth153 ~access:"a2" ())
     in
     let stale _ _ = true in
     OR.refresh (Credential.create_store ()) ~id:"nope153" ~stale
       ~refresh:refresh_fn ()
     = Ok OR.Gone
     && OR.refresh
          (store153 (Credential.Key { key = "k"; metadata = None }))
          ~id:"cred153" ~stale ~refresh:refresh_fn ()
        = Ok OR.Gone
     && OR.refresh
          (store153
             (Credential.External { method_id = "m"; metadata = None }))
          ~id:"cred153" ~stale ~refresh:refresh_fn ()
        = Ok OR.Gone
     && !calls = 0);
  check "D153 refresh not stale skips refresh fn"
    (let calls = ref 0 in
     let store = store153 (oauth153 ()) in
     OR.refresh store ~id:"cred153" ~stale:(fun _ _ -> false)
       ~refresh:(fun _ ->
         incr calls;
         Ok (oauth153 ~access:"a2" ()))
       ()
     = Ok (OR.Already_refreshed (oauth153 ()))
     && !calls = 0 && stored153 store = oauth153 ());
  check "D153 refresh stale success saves"
    (let store = store153 (oauth153 ()) in
     let fresh = oauth153 ~access:"a2" ~refresh:"r2" ~expires:9999 () in
     OR.refresh store ~id:"cred153" ~stale:(fun _ _ -> true)
       ~refresh:(fun current ->
         if current = oauth153 () then Ok fresh else Error "wrong current")
       ()
     = Ok (OR.Refreshed fresh)
     && stored153 store = fresh);
  check "D153 refresh error wrapped store unchanged"
    (let store = store153 (oauth153 ()) in
     OR.refresh store ~id:"cred153" ~stale:(fun _ _ -> true)
       ~refresh:(fun _ -> Error "endpoint down153")
       ()
     = Error (OR.Authorization_error "endpoint down153")
     && stored153 store = oauth153 ());
  check "D153 refresh timeout boundary"
    (let run advance =
       let clock = ref 10_000 in
       let store = store153 (oauth153 ()) in
       OR.refresh store ~timeout_ms:5000 ~now_ms:(fun () -> !clock)
         ~id:"cred153" ~stale:(fun _ _ -> true)
         ~refresh:(fun _ ->
           clock := !clock + advance;
           Ok (oauth153 ~access:"a2" ()))
         ()
     in
     (match run 5000 with Ok (OR.Refreshed _) -> true | _ -> false)
     && run 5001
        = Error
            (OR.Authorization_error
               "credential refresh timed out after 5 seconds"));
  check "D153 refresh changed meanwhile discarded"
    (let store = store153 (oauth153 ()) in
     let latest = oauth153 ~access:"a-other" () in
     OR.refresh store ~id:"cred153" ~stale:(fun _ _ -> true)
       ~refresh:(fun _ ->
         ignore (Credential.update store "cred153" ~value:latest ());
         Ok (oauth153 ~access:"a2" ~refresh:"r2" ()))
       ()
     = Ok (OR.Discarded_changed latest)
     && stored153 store = latest);
  check "D153 refresh refresh-token-only change discarded"
    (let store = store153 (oauth153 ()) in
     let latest = oauth153 ~refresh:"r-other" () in
     OR.refresh store ~id:"cred153" ~stale:(fun _ _ -> true)
       ~refresh:(fun _ ->
         ignore (Credential.update store "cred153" ~value:latest ());
         Ok (oauth153 ~access:"a2" ()))
       ()
     = Ok (OR.Discarded_changed latest)
     && stored153 store = latest);
  check "D153 refresh gone meanwhile"
    (let store = store153 (oauth153 ()) in
     OR.refresh store ~id:"cred153" ~stale:(fun _ _ -> true)
       ~refresh:(fun _ ->
         ignore (Credential.remove store "cred153");
         Ok (oauth153 ~access:"a2" ()))
       ()
     = Ok OR.Gone
     && Credential.get store "cred153" = None);
  check "D153 refresh empty token on updated"
    (let seen = ref [] in
     let on_updated ~integration_id ~credential_id =
       seen := (integration_id, credential_id) :: !seen
     in
     let empty = oauth153 ~access:"" ~refresh:"" () in
     let store = store153 (oauth153 ()) in
     (match
        OR.refresh store ~on_updated ~id:"cred153"
          ~stale:(fun _ _ -> true) ~refresh:(fun _ -> Ok empty) ()
      with
     | Ok (OR.Refreshed _) -> true
     | _ -> false)
     && !seen = [ ("int153", "cred153") ]
     && stored153 store = empty);
  check "D153 refresh empty to empty and nonempty no callback"
    (let seen = ref 0 in
     let on_updated ~integration_id:_ ~credential_id:_ = incr seen in
     let empty = oauth153 ~access:"" ~refresh:"" () in
     let store = store153 empty in
     ignore
       (OR.refresh store ~on_updated ~id:"cred153"
          ~stale:(fun _ _ -> true) ~refresh:(fun _ -> Ok empty) ());
     let store2 = store153 (oauth153 ()) in
     ignore
       (OR.refresh store2 ~on_updated ~id:"cred153"
          ~stale:(fun _ _ -> true)
          ~refresh:(fun _ -> Ok (oauth153 ~access:"" ~refresh:"r2" ()))
          ());
     !seen = 0);
  check "D153 refresh reentrant same id rejected outer ok"
    (let store = store153 (oauth153 ()) in
     let inner = ref None in
     let result =
       OR.refresh store ~id:"cred153" ~stale:(fun _ _ -> true)
         ~refresh:(fun _ ->
           inner :=
             Some
               (OR.refresh store ~id:"cred153" ~stale:(fun _ _ -> true)
                  ~refresh:(fun _ -> Ok (oauth153 ~access:"inner" ()))
                  ());
           Ok (oauth153 ~access:"a2" ()))
         ()
     in
     !inner
     = Some
         (Error
            (OR.Authorization_error "credential refresh already in progress"))
     && (match result with Ok (OR.Refreshed _) -> true | _ -> false)
     && stored153 store = oauth153 ~access:"a2" ());
  check "D153 refresh exception clears pending"
    (let store = store153 (oauth153 ()) in
     (try
        ignore
          (OR.refresh store ~id:"cred153" ~stale:(fun _ _ -> true)
             ~refresh:(fun _ -> failwith "kaboom153")
             ());
        false
      with Failure message -> message = "kaboom153")
     && (match
           OR.refresh store ~id:"cred153" ~stale:(fun _ _ -> false)
             ~refresh:(fun _ -> Error "unused")
             ()
         with
        | Ok (OR.Already_refreshed _) -> true
        | _ -> false));
  check "D153 refresh file lock created"
    (let dir = Filename.temp_dir "d153" "" in
     let store = store153 (oauth153 ()) in
     let result =
       OR.refresh store ~lock_dir:dir ~id:"cred153"
         ~stale:(fun _ _ -> false) ~refresh:(fun _ -> Error "unused") ()
     in
     let path = Filename.concat dir "credential-refresh-cred153.lock" in
     let exists = Sys.file_exists path in
     let mode = if exists then (Unix.stat path).Unix.st_perm else 0 in
     if exists then Sys.remove path;
     Unix.rmdir dir;
     (match result with Ok (OR.Already_refreshed _) -> true | _ -> false)
     && exists && mode = 0o600);
  check "D153 parse token response ok variants"
    (OR.parse_token_response
       "{\"access_token\":\"at\",\"refresh_token\":\"rt\",\"expires_in\":7200,\"scope\":\"read write\"}"
     = Ok
         {
           OR.access_token = "at";
           refresh_token = "rt";
           expires_in = Some 7200;
           scope = Some "read write";
         }
     && (match
           OR.parse_token_response
             "{\"access_token\":\"at\",\"refresh_token\":\"rt\",\"expires_in\":1.5,\"scope\":7}"
         with
        | Ok tokens -> tokens.OR.expires_in = None && tokens.OR.scope = None
        | Error _ -> false)
     && (match
           OR.parse_token_response
             "{\"access_token\":\"first\",\"access_token\":\"second\",\"refresh_token\":\"rt\"}"
         with
        | Ok tokens -> tokens.OR.access_token = "second"
        | Error _ -> false));
  check "D153 parse token response errors"
    (OR.parse_token_response "not json"
     = Error "token response is not valid JSON"
     && OR.parse_token_response "{\"access_token\":\"at\"}"
        = Error "token response is missing access_token or refresh_token"
     && OR.parse_token_response "{\"access_token\":7,\"refresh_token\":\"rt\"}"
        = Error "token response is missing access_token or refresh_token"
     && OR.parse_token_response "[1,2]"
        = Error "token response is missing access_token or refresh_token");
  check "D153 is invalid grant matrix"
    (OR.is_invalid_grant "{\"error\":\"invalid_grant\"}"
    && not (OR.is_invalid_grant "{\"error\":\"invalid_client\"}")
    && not (OR.is_invalid_grant "{\"error\":7}")
    && not (OR.is_invalid_grant "{}")
    && not (OR.is_invalid_grant "not json"));
  check "D153 form encode matrix"
    (OR.form_encode [] = ""
    && OR.form_encode [ ("a b", "x+y&z=w") ] = "a+b=x%2By%26z%3Dw"
    && OR.form_encode [ ("k", "Az09-_.~") ] = "k=Az09-_.~"
    && OR.form_encode [ ("k", "/:?#") ] = "k=%2F%3A%3F%23"
    && OR.form_encode [ ("a", ""); ("", "b") ] = "a=&=b");
  check "D153 refresh request shape and resource"
    (OR.refresh_request ~url:"https://example.invalid/token"
       ~client_id:"cid 1" (oauth153 ~refresh:"r/1" ())
     = Ok
         {
           OR.url = "https://example.invalid/token";
           content_type = "application/x-www-form-urlencoded";
           body = "grant_type=refresh_token&client_id=cid+1&refresh_token=r%2F1";
         }
     && (match
           OR.refresh_request ~url:"u" ~client_id:"c" ~resource:"res 1"
             (oauth153 ())
         with
        | Ok request ->
            request.OR.body
            = "grant_type=refresh_token&client_id=c&refresh_token=r1&resource=res+1"
        | Error _ -> false)
     && OR.refresh_request ~url:"u" ~client_id:"c"
          (Credential.Key { key = "k"; metadata = None })
        = Error "credential is not an OAuth credential");
  check "D153 apply token response expiry defaults"
    (let tokens expires_in =
       {
         OR.access_token = "at2";
         refresh_token = "rt2";
         expires_in;
         scope = None;
       }
     in
     OR.apply_token_response ~now_ms:10_000 (oauth153 ()) (tokens None)
     = oauth153 ~access:"at2" ~refresh:"rt2" ~expires:3_610_000 ()
     && OR.apply_token_response ~now_ms:10_000 (oauth153 ()) (tokens (Some 0))
        = oauth153 ~access:"at2" ~refresh:"rt2" ~expires:10_000 ()
     && OR.apply_token_response ~now_ms:10_000 (oauth153 ())
          (tokens (Some (-5)))
        = oauth153 ~access:"at2" ~refresh:"rt2" ~expires:5_000 ());
  check "D153 apply token response scope metadata"
    (let tokens =
       {
         OR.access_token = "at2";
         refresh_token = "rt2";
         expires_in = Some 60;
         scope = Some " read  write ";
       }
     in
     let before =
       oauth153
         ~metadata:
           [
             ("scopes", Json.Array [ Json.String "old" ]);
             ("keep", Json.String "yes");
           ]
         ()
     in
     OR.apply_token_response ~now_ms:0 before tokens
     = oauth153 ~access:"at2" ~refresh:"rt2" ~expires:60_000
         ~metadata:
           [
             ("keep", Json.String "yes");
             ( "scopes",
               Json.Array [ Json.String "read"; Json.String "write" ] );
           ]
         ()
     && OR.apply_token_response ~now_ms:0 (oauth153 ())
          { tokens with OR.scope = Some "" }
        = oauth153 ~access:"at2" ~refresh:"rt2" ~expires:60_000
            ~metadata:[ ("scopes", Json.Array []) ]
            ()
     && OR.apply_token_response ~now_ms:0
          (Credential.Key { key = "k"; metadata = None })
          tokens
        = Credential.Key { key = "k"; metadata = None });
  check "D153 refresh via endpoint status matrix"
    (let body = "{\"access_token\":\"at2\",\"refresh_token\":\"rt2\"}" in
     let run status =
       OR.refresh_via_endpoint ~url:"u" ~client_id:"c"
         ~send:(fun _ -> Ok (status, body))
         ~now_ms:0 (oauth153 ())
     in
     (match run 200 with
      | Ok (Credential.OAuth { access = "at2"; expires = 3_600_000; _ }) ->
          true
      | _ -> false)
     && (match run 299 with Ok _ -> true | Error _ -> false)
     && run 300 = Error "Request failed: 300"
     && run 199 = Error "Request failed: 199");
  check "D153 refresh via endpoint invalid grant and errors"
    (let grant = "{\"error\":\"invalid_grant\"}" in
     OR.refresh_via_endpoint ~url:"u" ~client_id:"c"
       ~rejected_message:"reconnect please153"
       ~send:(fun _ -> Ok (400, grant))
       ~now_ms:0 (oauth153 ())
     = Error "reconnect please153"
     && OR.refresh_via_endpoint ~url:"u" ~client_id:"c"
          ~send:(fun _ -> Ok (400, grant))
          ~now_ms:0 (oauth153 ())
        = Error "Request failed: 400"
     && OR.refresh_via_endpoint ~url:"u" ~client_id:"c"
          ~rejected_message:"reconnect please153"
          ~send:(fun _ -> Ok (200, grant))
          ~now_ms:0 (oauth153 ())
        = Error "token response is missing access_token or refresh_token"
     && OR.refresh_via_endpoint ~url:"u" ~client_id:"c"
          ~send:(fun _ -> Error "transport down153")
          ~now_ms:0 (oauth153 ())
        = Error "transport down153");
  check "D153 external token cache boundary and scope"
    (let calls = ref 0 in
     let provider =
       OR.external_provider ~method_id:"ext153" ~fetch:(fun _ ->
           incr calls;
           Ok { OR.access = "tok" ^ string_of_int !calls; expires = 1_000_000 })
     in
     let first = OR.external_token provider ~now_ms:0 None in
     let cached = OR.external_token provider ~now_ms:699_999 None in
     let boundary = OR.external_token provider ~now_ms:700_000 None in
     let scoped =
       OR.external_token provider ~scope:"s1" ~now_ms:700_000 None
     in
     first = Ok { OR.access = "tok1"; expires = 1_000_000 }
     && cached = first
     && boundary = Ok { OR.access = "tok2"; expires = 1_000_000 }
     && scoped = Ok { OR.access = "tok3"; expires = 1_000_000 }
     && !calls = 3);
  check "D153 external token errors not cached"
    (let calls = ref 0 in
     let provider =
       OR.external_provider ~method_id:"ext153" ~fetch:(fun _ ->
           incr calls;
           if !calls = 1 then Error "cli missing153"
           else if !calls = 2 then Ok { OR.access = "tok"; expires = 0 }
           else Ok { OR.access = "tok"; expires = 1_000_000 })
     in
     OR.external_token provider ~now_ms:0 None
     = Error (OR.Authorization_error "cli missing153")
     && OR.external_token provider ~now_ms:0 None
        = Error
            (OR.Authorization_error
               "external provider returned an invalid token expiration")
     && OR.external_token provider ~now_ms:0 None
        = Ok { OR.access = "tok"; expires = 1_000_000 }
     && !calls = 3);
  check "D153 resolve missing key external as stored"
    (let calls = ref 0 in
     let impl _ =
       incr calls;
       Ok (oauth153 ~access:"a2" ())
     in
     OR.resolve (Credential.create_store ()) ~id:"nope153"
       ~refresh_impl:(Some impl) ()
     = Ok None
     && OR.resolve
          (store153 (Credential.Key { key = "k"; metadata = None }))
          ~id:"cred153" ~refresh_impl:(Some impl) ()
        = Ok (Some (Credential.Key { key = "k"; metadata = None }))
     && OR.resolve
          (store153
             (Credential.External { method_id = "m"; metadata = None }))
          ~id:"cred153" ~refresh_impl:(Some impl) ()
        = Ok
            (Some
               (Credential.External { method_id = "m"; metadata = None }))
     && !calls = 0);
  check "D153 resolve oauth not expiring or no impl"
    (let calls = ref 0 in
     let impl _ =
       incr calls;
       Ok (oauth153 ~access:"a2" ())
     in
     let future = oauth153 ~expires:4_000_000_000_000 () in
     OR.resolve (store153 future) ~id:"cred153"
       ~refresh_impl:(Some impl) ()
     = Ok (Some future)
     && OR.resolve (store153 (oauth153 ~expires:1 ())) ~id:"cred153"
          ~refresh_impl:None ()
        = Ok (Some (oauth153 ~expires:1 ()))
     && OR.resolve (store153 (oauth153 ~expires:0 ())) ~id:"cred153"
          ~refresh_impl:(Some impl) ()
        = Ok (Some (oauth153 ~expires:0 ()))
     && !calls = 0);
  check "D153 resolve expiring refreshes and saves"
    (let store = store153 (oauth153 ~expires:1 ()) in
     let fresh = oauth153 ~access:"a2" ~refresh:"r2" ~expires:9_999_999 () in
     OR.resolve store ~id:"cred153"
       ~refresh_impl:(Some (fun _ -> Ok fresh))
       ()
     = Ok (Some fresh)
     && stored153 store = fresh);
  check "D153 resolve refresh error wrapped"
    (OR.resolve (store153 (oauth153 ~expires:1 ())) ~id:"cred153"
       ~refresh_impl:(Some (fun _ -> Error "nope153"))
       ()
     = Error (OR.Authorization_error "nope153"));
  check "D153 resolve now gate inner recheck real clock"
    (let calls = ref 0 in
     let future = oauth153 ~expires:4_000_000_000_000 () in
     OR.resolve (store153 future) ~now_ms:(fun () -> 4_000_000_000_000)
       ~id:"cred153"
       ~refresh_impl:
         (Some
            (fun _ ->
              incr calls;
              Ok (oauth153 ~access:"a2" ())))
       ()
     = Ok (Some future)
     && !calls = 0);
  (* D154: Skill_discovery origin/encode/decode/fetch-retry/pull
     cache-fill/version-swap boundary (zero refs in slice_a before
     this face; codemode faces skipped per muse 89656). Scripted
     fetch, fresh temp cache per case, XDG_DATA_HOME redirected so
     log_error stays in temp. *)
  let module SD = Skill_discovery in
  let tmp154 () = Filename.temp_dir "d154" "" in
  Unix.putenv "XDG_DATA_HOME" (tmp154 ());
  let write154 path text =
    Global_paths.mkdir_p (Filename.dirname path);
    let channel = open_out_bin path in
    output_string channel text;
    close_out channel
  in
  let read154 path =
    try
      let channel = open_in_bin path in
      let text = really_input_string channel (in_channel_length channel) in
      close_in channel;
      Some text
    with Sys_error _ | End_of_file -> None
  in
  (* Scripted fetch: per-url response queues, missing url = transport
     failure; records (url, headers) in call order. *)
  let fetch154 table =
    let calls = ref [] in
    let queues = ref table in
    let fetch ~url ~headers =
      calls := (url, headers) :: !calls;
      match List.assoc_opt url !queues with
      | Some (response :: rest) ->
          queues := (url, rest) :: List.remove_assoc url !queues;
          response
      | _ -> None
    in
    (fetch, calls)
  in
  let urls154 calls = List.rev_map fst !calls in
  let ok154 body = Some (200, body) in
  let root154 cache base name =
    cache ^ "/skills/" ^ SD.sha1_hex base ^ "/" ^ name
  in
  check "origin matrix"
    (SD.origin "https://Example.COM:8443/path?q=1" = Some "https://example.com:8443"
     && SD.origin "HTTPS://user:pass@Host.Example/x" = Some "https://host.example"
     && SD.origin "http://host" = Some "http://host"
     && SD.origin "http://host?x" = Some "http://host"
     && SD.origin "http://host#x" = Some "http://host"
     && SD.origin "notaurl" = None
     && SD.origin "http:host" = None
     && SD.origin "http:///path" = None
     && SD.origin "file:///tmp/x" = None
     && SD.origin "" = None);
  check "encode uri component matrix"
    (SD.encode_uri_component "Az09-_.~!*'()" = "Az09-_.~!*'()"
     && SD.encode_uri_component "a b/c+d" = "a%20b%2Fc%2Bd"
     && SD.encode_uri_component "" = ""
     && SD.encode_uri_component "\195\169" = "%C3%A9");
  (* Quirk pinned as-is: sha1_hex is Digest.string, i.e. MD5 hex
     (32 chars), not SHA-1. *)
  check "sha1 hex is md5 quirk"
    (SD.sha1_hex "" = "d41d8cd98f00b204e9800998ecf8427e"
     && SD.sha1_hex "abc" = "900150983cd24fb0d6963f7d28e17f72");
  check "decode index ok variants"
    (match
       SD.decode_index
         "{\"skills\":[{\"name\":\"a\",\"version\":\"v1\",\"files\":[\"SKILL.md\"],\"extra\":1},{\"name\":\"b\",\"files\":[]}]}"
     with
     | Some [ first; second ] ->
         first.SD.name = "a" && first.SD.version = Some "v1"
         && first.SD.files = [ "SKILL.md" ] && second.SD.name = "b"
         && second.SD.version = None && second.SD.files = []
     | _ -> false);
  check "decode index empty skills"
    (SD.decode_index "{\"skills\":[]}" = Some []);
  check "decode index failures fail whole"
    (SD.decode_index "not json" = None
     && SD.decode_index "{}" = None
     && SD.decode_index "{\"skills\":{}}" = None
     && SD.decode_index "{\"skills\":[{\"name\":7,\"files\":[]}]}" = None
     && SD.decode_index
          "{\"skills\":[{\"name\":\"a\",\"version\":null,\"files\":[]}]}"
        = None
     && SD.decode_index "{\"skills\":[{\"name\":\"a\",\"files\":[7]}]}" = None
     && SD.decode_index "{\"skills\":[{\"name\":\"a\"}]}" = None
     && SD.decode_index
          "{\"skills\":[{\"name\":\"a\",\"files\":[]},{\"name\":7,\"files\":[]}]}"
        = None);
  check "fetch ok status window and retry then ok"
    (let fetch, calls =
       fetch154
         [ ("u1", [ Some (299, "hi") ]);
           ("u2", [ Some (300, "no"); ok154 "yes" ]);
           ("u3", [ None; Some (201, "made") ]) ]
     in
     SD.fetch_ok fetch ~url:"u1" ~headers:[] = Some "hi"
     && SD.fetch_ok fetch ~url:"u2" ~headers:[] = Some "yes"
     && SD.fetch_ok fetch ~url:"u3" ~headers:[] = Some "made"
     && urls154 calls = [ "u1"; "u2"; "u2"; "u3"; "u3" ]);
  check "fetch ok exhausted after three attempts"
    (let fetch, calls =
       fetch154 [ ("u", [ Some (404, "no"); Some (500, "no"); None ]) ]
     in
     SD.fetch_ok fetch ~url:"u" ~headers:[] = None
     && urls154 calls = [ "u"; "u"; "u" ]);
  check "pull invalid origin no fetch"
    (let fetch, calls = fetch154 [] in
     SD.pull ~fetch ~cache:(tmp154 ()) "notaurl" = [] && !calls = []);
  check "pull index failure ignores cache"
    (let cache = tmp154 () in
     let base = "https://skills.example/root/" in
     write154 (root154 cache base "cached" ^ "/SKILL.md") "old";
     let fetch, calls =
       fetch154 [ (base ^ "index.json", [ Some (404, "no") ]) ]
     in
     SD.pull ~fetch ~cache base = []
     && urls154 calls
        = [ base ^ "index.json"; base ^ "index.json"; base ^ "index.json" ]);
  check "pull index parse failure"
    (let fetch, _ =
       fetch154
         [ ("https://h.example/index.json", [ ok154 "{\"skills\":{}}" ]) ]
     in
     SD.pull ~fetch ~cache:(tmp154 ()) "https://h.example" = []);
  check "pull happy no version nested and headers"
    (let cache = tmp154 () in
     let base = "https://skills.example/root/" in
     let fetch, calls =
       fetch154
         [ ( base ^ "index.json",
             [ ok154
                 "{\"skills\":[{\"name\":\"alpha\",\"files\":[\"SKILL.md\",\"sub/notes.txt\"]}]}"
             ] );
           (base ^ "alpha/SKILL.md", [ ok154 "# Alpha" ]);
           (base ^ "alpha/sub/notes.txt", [ ok154 "notes" ]) ]
     in
     let roots = SD.pull ~fetch ~cache "https://skills.example/root" in
     let root = root154 cache base "alpha" in
     roots = [ root ]
     && read154 (root ^ "/SKILL.md") = Some "# Alpha"
     && read154 (root ^ "/sub/notes.txt") = Some "notes"
     && List.rev !calls
        = [ (base ^ "index.json", [ ("Accept", "application/json") ]);
            (base ^ "alpha/SKILL.md", []);
            (base ^ "alpha/sub/notes.txt", []) ]);
  check "pull name manifest variant and name encoding"
    (let cache = tmp154 () in
     let base = "https://h.example/" in
     let fetch, calls =
       fetch154
         [ ( base ^ "index.json",
             [ ok154
                 "{\"skills\":[{\"name\":\"my skill\",\"files\":[\"my skill.md\"]}]}"
             ] );
           (base ^ "my%20skill/my skill.md", [ ok154 "body" ]) ]
     in
     let roots = SD.pull ~fetch ~cache base in
     roots = [ root154 cache base "my skill" ]
     && read154 (root154 cache base "my skill" ^ "/my skill.md") = Some "body"
     && urls154 calls = [ base ^ "index.json"; base ^ "my%20skill/my skill.md" ]);
  check "pull unsafe name and missing manifest skipped whole"
    (let base = "https://h.example/" in
     let fetch, calls =
       fetch154
         [ ( base ^ "index.json",
             [ ok154
                 "{\"skills\":[{\"name\":\"../evil\",\"files\":[\"SKILL.md\"]},{\"name\":\"a/b\",\"files\":[\"SKILL.md\"]},{\"name\":\"plain\",\"files\":[\"readme.txt\"]}]}"
             ] ) ]
     in
     SD.pull ~fetch ~cache:(tmp154 ()) base = []
     && urls154 calls = [ base ^ "index.json" ]);
  check "pull unsafe file skipped whole no requests"
    (let base = "https://h.example/" in
     let fetch, calls =
       fetch154
         [ ( base ^ "index.json",
             [ ok154
                 "{\"skills\":[{\"name\":\"a\",\"files\":[\"SKILL.md\",\"../escape.txt\"]},{\"name\":\"b\",\"files\":[\"SKILL.md\",\"/abs.txt\"]},{\"name\":\"c\",\"files\":[\"SKILL.md\",\"x?y\"]},{\"name\":\"d\",\"files\":[\"SKILL.md\",\"%2e%2e/x\"]}]}"
             ] ) ]
     in
     SD.pull ~fetch ~cache:(tmp154 ()) base = []
     && urls154 calls = [ base ^ "index.json" ]);
  check "pull no version fills missing only stale stays"
    (let cache = tmp154 () in
     let base = "https://h.example/" in
     let root = root154 cache base "alpha" in
     write154 (root ^ "/SKILL.md") "stale";
     write154 (root ^ "/leftover.txt") "keep";
     let fetch, calls =
       fetch154
         [ ( base ^ "index.json",
             [ ok154
                 "{\"skills\":[{\"name\":\"alpha\",\"files\":[\"SKILL.md\",\"extra.txt\"]}]}"
             ] );
           (base ^ "alpha/extra.txt", [ ok154 "extra" ]) ]
     in
     SD.pull ~fetch ~cache base = [ root ]
     && read154 (root ^ "/SKILL.md") = Some "stale"
     && read154 (root ^ "/extra.txt") = Some "extra"
     && read154 (root ^ "/leftover.txt") = Some "keep"
     && urls154 calls = [ base ^ "index.json"; base ^ "alpha/extra.txt" ]);
  check "pull no version non-manifest failure tolerated"
    (let cache = tmp154 () in
     let base = "https://h.example/" in
     let fetch, _ =
       fetch154
         [ ( base ^ "index.json",
             [ ok154
                 "{\"skills\":[{\"name\":\"alpha\",\"files\":[\"SKILL.md\",\"extra.txt\"]}]}"
             ] );
           (base ^ "alpha/SKILL.md", [ ok154 "manifest" ]);
           (base ^ "alpha/extra.txt", [ Some (500, "no") ]) ]
     in
     let root = root154 cache base "alpha" in
     SD.pull ~fetch ~cache base = [ root ]
     && read154 (root ^ "/SKILL.md") = Some "manifest"
     && read154 (root ^ "/extra.txt") = None);
  check "pull no version manifest failure no root"
    (let cache = tmp154 () in
     let base = "https://h.example/" in
     let fetch, _ =
       fetch154
         [ ( base ^ "index.json",
             [ ok154
                 "{\"skills\":[{\"name\":\"alpha\",\"files\":[\"SKILL.md\",\"extra.txt\"]}]}"
             ] );
           (base ^ "alpha/SKILL.md", [ Some (404, "no") ]);
           (base ^ "alpha/extra.txt", [ ok154 "extra" ]) ]
     in
     let root = root154 cache base "alpha" in
     SD.pull ~fetch ~cache base = []
     && read154 (root ^ "/extra.txt") = Some "extra");
  check "pull version match fills missing only"
    (let cache = tmp154 () in
     let base = "https://h.example/" in
     let root = root154 cache base "alpha" in
     write154 (root ^ "/SKILL.md") "stale";
     write154 (root ^ "/.opencode-version") "v1";
     let fetch, calls =
       fetch154
         [ ( base ^ "index.json",
             [ ok154
                 "{\"skills\":[{\"name\":\"alpha\",\"version\":\"v1\",\"files\":[\"SKILL.md\",\"extra.txt\"]}]}"
             ] );
           (base ^ "alpha/extra.txt", [ ok154 "extra" ]) ]
     in
     SD.pull ~fetch ~cache base = [ root ]
     && read154 (root ^ "/SKILL.md") = Some "stale"
     && read154 (root ^ "/.opencode-version") = Some "v1"
     && urls154 calls = [ base ^ "index.json"; base ^ "alpha/extra.txt" ]);
  check "pull version first install writes version"
    (let cache = tmp154 () in
     let base = "https://h.example/" in
     let fetch, _ =
       fetch154
         [ ( base ^ "index.json",
             [ ok154
                 "{\"skills\":[{\"name\":\"alpha\",\"version\":\"v9\",\"files\":[\"SKILL.md\"]}]}"
             ] );
           (base ^ "alpha/SKILL.md", [ ok154 "fresh" ]) ]
     in
     let root = root154 cache base "alpha" in
     SD.pull ~fetch ~cache base = [ root ]
     && read154 (root ^ "/SKILL.md") = Some "fresh"
     && read154 (root ^ "/.opencode-version") = Some "v9");
  check "pull version change swaps whole tree"
    (let cache = tmp154 () in
     let base = "https://h.example/" in
     let root = root154 cache base "alpha" in
     write154 (root ^ "/SKILL.md") "old";
     write154 (root ^ "/stale.txt") "gone";
     write154 (root ^ "/.opencode-version") "v1";
     let fetch, _ =
       fetch154
         [ ( base ^ "index.json",
             [ ok154
                 "{\"skills\":[{\"name\":\"alpha\",\"version\":\"v2\",\"files\":[\"SKILL.md\",\"extra.txt\"]}]}"
             ] );
           (base ^ "alpha/SKILL.md", [ ok154 "new" ]);
           (base ^ "alpha/extra.txt", [ ok154 "extra" ]) ]
     in
     let parent = Filename.dirname root in
     SD.pull ~fetch ~cache base = [ root ]
     && read154 (root ^ "/SKILL.md") = Some "new"
     && read154 (root ^ "/extra.txt") = Some "extra"
     && read154 (root ^ "/stale.txt") = None
     && read154 (root ^ "/.opencode-version") = Some "v2"
     && Sys.readdir parent = [| "alpha" |]);
  check "pull version change failure keeps old tree"
    (let cache = tmp154 () in
     let base = "https://h.example/" in
     let root = root154 cache base "alpha" in
     write154 (root ^ "/SKILL.md") "old";
     write154 (root ^ "/stale.txt") "keep";
     write154 (root ^ "/.opencode-version") "v1";
     let fetch, _ =
       fetch154
         [ ( base ^ "index.json",
             [ ok154
                 "{\"skills\":[{\"name\":\"alpha\",\"version\":\"v2\",\"files\":[\"SKILL.md\",\"extra.txt\"]}]}"
             ] );
           (base ^ "alpha/SKILL.md", [ ok154 "new" ]);
           (base ^ "alpha/extra.txt", [ Some (500, "no") ]) ]
     in
     let parent = Filename.dirname root in
     SD.pull ~fetch ~cache base = [ root ]
     && read154 (root ^ "/SKILL.md") = Some "old"
     && read154 (root ^ "/stale.txt") = Some "keep"
     && read154 (root ^ "/.opencode-version") = Some "v1"
     && Sys.readdir parent = [| "alpha" |]);
  check "pull two skills order preserved"
    (let cache = tmp154 () in
     let base = "https://h.example/" in
     let fetch, _ =
       fetch154
         [ ( base ^ "index.json",
             [ ok154
                 "{\"skills\":[{\"name\":\"one\",\"files\":[\"SKILL.md\"]},{\"name\":\"two\",\"files\":[\"two.md\"]}]}"
             ] );
           (base ^ "one/SKILL.md", [ ok154 "1" ]);
           (base ^ "two/two.md", [ ok154 "2" ]) ]
     in
     SD.pull ~fetch ~cache base
     = [ root154 cache base "one"; root154 cache base "two" ]);
  check "pull empty index no roots"
    (let base = "https://h.example/" in
     let fetch, calls =
       fetch154 [ (base ^ "index.json", [ ok154 "{\"skills\":[]}" ]) ]
     in
     SD.pull ~fetch ~cache:(tmp154 ()) base = []
     && urls154 calls = [ base ^ "index.json" ]);
  check "pull cache path is file download fails"
    (let dir = tmp154 () in
     let cache = dir ^ "/cachefile" in
     write154 cache "not a dir";
     let base = "https://h.example/" in
     let fetch, _ =
       fetch154
         [ ( base ^ "index.json",
             [ ok154
                 "{\"skills\":[{\"name\":\"alpha\",\"files\":[\"SKILL.md\"]}]}"
             ] );
           (base ^ "alpha/SKILL.md", [ ok154 "body" ]) ]
     in
     SD.pull ~fetch ~cache base = []);
  check "pull memoized invalid url empty twice"
    (SD.pull_memoized "notaurl154" = [] && SD.pull_memoized "notaurl154" = []);
  (* D155: Openapi lift/stabilize/collapse/base64/gunzip/document
     boundary (zero refs in slice_a before this face; codemode
     faces skipped per muse 89656). Pure JSON transforms plus
     bundled-snapshot decode. *)
  let module OA = Openapi in
  let obj155 fields = Json.Object fields in
  let str155 s = Json.String s in
  let ref155 name = obj155 [ ("$ref", str155 ("#/components/schemas/" ^ name)) ] in
  let doc155 schemas =
    obj155
      [ ("components", obj155 [ ("schemas", obj155 schemas) ]) ]
  in
  let schemas155 document =
    match Json.find "components" document with
    | Some components -> (
        match Json.find "schemas" components with
        | Some (Json.Object schemas) -> schemas
        | _ -> [])
    | None -> []
  in
  check "lift non-object and preset description passthrough"
    (OA.lift_parameter (str155 "x") = str155 "x"
     && OA.lift_parameter (Json.Array []) = Json.Array []
     && (let p =
           obj155
             [ ("name", str155 "a"); ("description", str155 "keep");
               ("schema", obj155 [ ("description", str155 "drop") ]) ]
         in
         OA.lift_parameter p = p)
     && (let p = obj155 [ ("name", str155 "a") ] in
         OA.lift_parameter p = p)
     && (let p =
           obj155 [ ("name", str155 "a"); ("schema", str155 "notobj") ]
         in
         OA.lift_parameter p = p));
  check "lift schema description appended last"
    (OA.lift_parameter
       (obj155
          [ ("name", str155 "a");
            ( "schema",
              obj155
                [ ("type", str155 "string"); ("description", str155 "the a") ]
            );
            ("required", Json.Bool true) ])
     = obj155
         [ ("name", str155 "a");
           ("schema", obj155 [ ("type", str155 "string") ]);
           ("required", Json.Bool true); ("description", str155 "the a") ]);
  check "lift allof description preferred over schema"
    (OA.lift_parameter
       (obj155
          [ ("name", str155 "a");
            ( "schema",
              obj155
                [ ("description", str155 "schema desc");
                  ( "allOf",
                    Json.Array
                      [ obj155 [ ("description", str155 "allof desc") ];
                        obj155 [ ("type", str155 "string") ] ] ) ] ) ])
     = obj155
         [ ("name", str155 "a");
           ("schema", obj155 [ ("type", str155 "string") ]);
           ("description", str155 "allof desc") ]);
  check "lift allof kept multiple rebuilds allof after rest"
    (OA.lift_parameter
       (obj155
          [ ("name", str155 "a");
            ( "schema",
              obj155
                [ ("nullable", Json.Bool true);
                  ( "allOf",
                    Json.Array
                      [ obj155 [ ("type", str155 "string") ];
                        obj155 [ ("description", str155 "d") ];
                        obj155 [ ("description", str155 "second") ];
                        obj155 [ ("format", str155 "date") ] ] ) ] ) ])
     = obj155
         [ ("name", str155 "a");
           ( "schema",
             obj155
               [ ("nullable", Json.Bool true);
                 ( "allOf",
                   Json.Array
                     [ obj155 [ ("type", str155 "string") ];
                       obj155 [ ("format", str155 "date") ] ] ) ] );
           ("description", str155 "d") ]);
  check "lift allof extra-key member not a description"
    (OA.lift_parameter
       (obj155
          [ ("name", str155 "a");
            ( "schema",
              obj155
                [ ("description", str155 "schema desc");
                  ( "allOf",
                    Json.Array
                      [ obj155
                          [ ("description", str155 "inner");
                            ("type", str155 "string") ] ] ) ] ) ])
     = obj155
         [ ("name", str155 "a");
           ( "schema",
             obj155
               [ ("description", str155 "inner");
                 ("type", str155 "string") ] );
           ("description", str155 "schema desc") ]);
  check "lift no description anywhere unchanged"
    ((let p =
        obj155
          [ ("name", str155 "a");
            ( "schema",
              obj155
                [ ("description", Json.Number "3");
                  ( "allOf",
                    Json.Array
                      [ obj155 [ ("description", Json.Bool true) ] ] ) ] ) ]
      in
      OA.lift_parameter p = p)
     && (let p =
           obj155
             [ ("name", str155 "a");
               ( "schema",
                 obj155 [ ("allOf", str155 "notarray") ] ) ]
         in
         OA.lift_parameter p = p));
  check "lift descriptions document guards"
    (OA.lift_parameter_descriptions (str155 "x") = str155 "x"
     && (let d = obj155 [ ("openapi", str155 "3.1.0") ] in
         OA.lift_parameter_descriptions d = d)
     && (let d = obj155 [ ("paths", Json.Array []) ] in
         OA.lift_parameter_descriptions d = d));
  check "lift descriptions walks paths operations only"
    (OA.lift_parameter_descriptions
       (obj155
          [ ("openapi", str155 "3.1.0");
            ( "paths",
              obj155
                [ ("/a", str155 "notobj");
                  ( "/b",
                    obj155
                      [ ("get", str155 "notobj");
                        ( "post",
                          obj155
                            [ ("parameters", str155 "notarray");
                              ("summary", str155 "s") ] );
                        ( "put",
                          obj155
                            [ ( "parameters",
                                Json.Array
                                  [ obj155
                                      [ ("name", str155 "q");
                                        ( "schema",
                                          obj155
                                            [ ("type", str155 "integer");
                                              ("description", str155 "the q") ]
                                        ) ] ] );
                              ("summary", str155 "u") ] ) ] ) ] );
            ("info", obj155 [ ("title", str155 "t") ]) ])
     = obj155
         [ ("openapi", str155 "3.1.0");
           ( "paths",
             obj155
               [ ("/a", str155 "notobj");
                 ( "/b",
                   obj155
                     [ ("get", str155 "notobj");
                       ( "post",
                         obj155
                           [ ("parameters", str155 "notarray");
                             ("summary", str155 "s") ] );
                       ( "put",
                         obj155
                           [ ( "parameters",
                               Json.Array
                                 [ obj155
                                     [ ("name", str155 "q");
                                       ( "schema",
                                         obj155
                                           [ ("type", str155 "integer") ] );
                                       ("description", str155 "the q") ] ] );
                             ("summary", str155 "u") ] ) ] ) ] );
           ("info", obj155 [ ("title", str155 "t") ]) ]);
  check "strip suffix digits matrix"
    (OA.strip_suffix_digits "Union_12" = "Union_"
     && OA.strip_suffix_digits "abc" = "abc"
     && OA.strip_suffix_digits "123" = ""
     && OA.strip_suffix_digits "" = ""
     && OA.strip_suffix_digits "a1b2" = "a1b");
  check "strip underscore digits matrix"
    (OA.strip_underscore_digits "Foo_12" = "Foo"
     && OA.strip_underscore_digits "Foo_" = "Foo"
     && OA.strip_underscore_digits "Foo_1a" = "Foo_1a"
     && OA.strip_underscore_digits "Foo12" = "Foo12"
     && OA.strip_underscore_digits "_12" = ""
     && OA.strip_underscore_digits "_" = ""
     && OA.strip_underscore_digits "a__1" = "a_"
     && OA.strip_underscore_digits "" = "");
  check "encoded base matrix"
    (OA.encoded_base "FooEncoded_2" = Some "FooEncoded"
     && OA.encoded_base "FooEncoded" = None
     && OA.encoded_base "Foo_2" = None
     && OA.encoded_base "Encoded_1" = Some "Encoded"
     && OA.encoded_base "xEncoded_" = Some "xEncoded"
     && OA.encoded_base "EncodedX_1" = None);
  check "rename refs prefix only"
    (OA.rename_refs
       (fun name -> name ^ "X")
       (obj155
          [ ("$ref", str155 "#/components/schemas/Foo");
            ("other", str155 "#/components/schemas/Foo");
            ("nested", Json.Array [ ref155 "Bar"; Json.Number "1" ]);
            ("plain", obj155 [ ("$ref", str155 "#/components/parameters/P") ]);
            ("nonstring", obj155 [ ("$ref", Json.Number "2") ]) ])
     = obj155
         [ ("$ref", str155 "#/components/schemas/FooX");
           ("other", str155 "#/components/schemas/Foo");
           ("nested", Json.Array [ ref155 "BarX"; Json.Number "1" ]);
           ("plain", obj155 [ ("$ref", str155 "#/components/parameters/P") ]);
           ("nonstring", obj155 [ ("$ref", Json.Number "2") ]) ]
     && OA.ref_name (str155 "#/components/schemas/") = Some ""
     && OA.ref_name (str155 "#/components/schemas") = None
     && OA.ref_name (Json.Number "1") = None);
  check "shape sorts keys and inlines ref content"
    (OA.shape (obj155 [ ("b", Json.Number "1"); ("a", Json.Number "2") ])
     = "{\"a\":2,\"b\":1}"
     && OA.shape
          ~inline:[ ("Foo", obj155 [ ("type", str155 "string") ]) ]
          (ref155 "Foo")
     = "{\"$ref\":{\"type\":\"string\"}}"
     && OA.shape (ref155 "Foo")
        = "{\"$ref\":\"#/components/schemas/Foo\"}");
  check "shape recursive inline raises"
    (try
       ignore
         (OA.shape
            ~inline:[ ("Foo", ref155 "Foo") ]
            (ref155 "Foo"));
       false
     with Failure msg ->
       msg = "Recursive anonymous OpenAPI component: Foo");
  check "schemas of and with schemas guards"
    (OA.schemas_of (obj155 []) = []
     && OA.schemas_of (obj155 [ ("components", str155 "x") ]) = []
     && OA.schemas_of
          (obj155 [ ("components", obj155 [ ("schemas", Json.Array []) ]) ])
        = []
     && (let d = obj155 [ ("openapi", str155 "3") ] in
         OA.with_schemas d [ ("A", Json.Null) ] = d)
     && (let d = obj155 [ ("components", str155 "x") ] in
         OA.with_schemas d [ ("A", Json.Null) ] = d)
     && (let d = obj155 [ ("components", obj155 [ ("responses", obj155 []) ]) ] in
         OA.with_schemas d [ ("A", Json.Null) ] = d)
     && OA.with_schemas
          (doc155 [ ("A", Json.Null) ])
          [ ("B", Json.Bool true) ]
        = doc155 [ ("B", Json.Bool true) ]);
  check "collapse equal copy folds and rewrites refs"
    (OA.collapse_copies
       (obj155
          [ ( "components",
              obj155
                [ ( "schemas",
                    obj155
                      [ ("Foo", obj155 [ ("type", str155 "string") ]);
                        ("Foo_1", obj155 [ ("type", str155 "string") ]);
                        ("Use", ref155 "Foo_1") ] ) ] ) ])
     = obj155
         [ ( "components",
             obj155
               [ ( "schemas",
                   obj155
                     [ ("Foo", obj155 [ ("type", str155 "string") ]);
                       ("Use", ref155 "Foo") ] ) ] ) ]);
  check "collapse unequal and orphan copies kept"
    ((let d =
        doc155
          [ ("Foo", obj155 [ ("type", str155 "string") ]);
            ("Foo_1", obj155 [ ("type", str155 "number") ]);
            ("Bar_1", obj155 [ ("type", str155 "boolean") ]) ]
      in
      OA.collapse_copies d = d)
     && (let d = doc155 [ ("Foo", obj155 [ ("type", str155 "string") ]) ] in
         OA.collapse_copies d = d));
  check "collapse chain resolves to root"
    (schemas155
       (OA.collapse_copies
          (doc155
             [ ("Foo", obj155 [ ("type", str155 "string") ]);
               ("Foo_1", obj155 [ ("type", str155 "string") ]);
               ("Foo_1_1", obj155 [ ("type", str155 "string") ]);
               ("Use", ref155 "Foo_1_1") ]))
     = [ ("Foo", obj155 [ ("type", str155 "string") ]);
         ("Use", ref155 "Foo") ]);
  check "collapse prune cascade drops dependent copy"
    (let d =
       doc155
         [ ("Baz", obj155 [ ("type", str155 "string") ]);
           ("Baz_1", obj155 [ ("type", str155 "number") ]);
           ("Qux", obj155 [ ("v", ref155 "Baz_1") ]);
           ("Qux_1", obj155 [ ("v", ref155 "Baz") ]) ]
     in
     OA.collapse_copies d = d);
  check "stabilize no schemas and sorting"
    ((let d = obj155 [ ("openapi", str155 "3.1.0") ] in
      OA.stabilize d = d)
     && schemas155
          (OA.stabilize
             (doc155
                [ ("Zeta", obj155 [ ("type", str155 "string") ]);
                  ("Alpha", obj155 [ ("type", str155 "number") ]) ]))
        = [ ("Alpha", obj155 [ ("type", str155 "number") ]);
            ("Zeta", obj155 [ ("type", str155 "string") ]) ]);
  check "stabilize anonymous needs family present"
    (schemas155
       (OA.stabilize
          (doc155 [ ("Union_1", obj155 [ ("type", str155 "string") ]) ]))
     = [ ("Union_1", obj155 [ ("type", str155 "string") ]) ]);
  check "stabilize union copies content addressed and deduped"
    (let schema = obj155 [ ("type", str155 "string") ] in
     let hash =
       String.sub (Provider_bedrock.sha256_hex (OA.shape schema)) 0 12
     in
     let object_hash =
       String.sub
         (Provider_bedrock.sha256_hex
            (OA.shape (obj155 [ ("type", str155 "object") ])))
         0 12
     in
     let target = "Union_" ^ hash in
     let result =
       OA.stabilize
         (obj155
            [ ( "paths",
                obj155
                  [ ( "/a",
                      obj155
                        [ ( "get",
                            obj155
                              [ ( "responses",
                                  obj155
                                    [ ("200", ref155 "Union_2") ] ) ] ) ] )
                  ] );
              ( "components",
                obj155
                  [ ( "schemas",
                      obj155
                        [ ("Union_", obj155 [ ("type", str155 "object") ]);
                          ("Union_1", schema); ("Union_2", schema) ] ) ] )
            ])
     in
     schemas155 result
     = List.sort
         (fun (a, _) (b, _) -> String.compare a b)
         [ ("Union_" ^ object_hash, obj155 [ ("type", str155 "object") ]);
           (target, schema) ]
     && (match Json.find "paths" result with
         | Some paths -> contains (Json.to_string paths) target
         | None -> false));
  check "stabilize encoded base and copy both renamed"
    (let schema = obj155 [ ("type", str155 "string") ] in
     let hash =
       String.sub (Provider_bedrock.sha256_hex (OA.shape schema)) 0 12
     in
     schemas155
       (OA.stabilize
          (doc155
             [ ("FooEncoded", schema); ("FooEncoded_1", schema) ]))
     = [ ("FooEncoded_" ^ hash, schema) ]);
  check "stabilize recursive anonymous raises"
    (try
       ignore
         (OA.stabilize
            (doc155
               [ ("Union_", obj155 [ ("type", str155 "object") ]);
                 ("Union_1", ref155 "Union_1") ]));
       false
     with Failure msg ->
       msg = "Recursive anonymous OpenAPI component: Union_1");
  check "stabilize content addressed collision raises"
    (try
       ignore
         (OA.stabilize
            (doc155
               [ ("Union_", obj155 [ ("type", str155 "object") ]);
                 ("Union_1", ref155 "Union_2");
                 ("Union_2", obj155 [ ("type", str155 "string") ]);
                 ( "Union_3",
                   obj155
                     [ ( "$ref",
                         obj155 [ ("type", str155 "string") ] ) ] ) ]));
       false
     with Failure msg ->
       contains msg "Content-addressed OpenAPI component collision: Union_");
  check "stabilize then collapse plain copies"
    (schemas155
       (OA.stabilize
          (doc155
             [ ("Foo", obj155 [ ("type", str155 "string") ]);
               ("Foo_1", obj155 [ ("type", str155 "string") ]) ]))
     = [ ("Foo", obj155 [ ("type", str155 "string") ]) ]);
  check "base64 decode matrix"
    (OA.base64_decode "" = Some ""
     && OA.base64_decode "TWFu" = Some "Man"
     && OA.base64_decode "TWE=" = Some "Ma"
     && OA.base64_decode "TQ==" = Some "M"
     && OA.base64_decode "TWF" = None
     && OA.base64_decode "TW*u" = None
     && OA.base64_decode "=WFu" = None
     && OA.base64_decode "T===" = None
     && OA.base64_decode "TW\n" = None);
  check "base64 decode padding quirks"
    (OA.base64_decode "TW=u" = Some "M"
     && OA.base64_decode "TWF=" = Some "Ma");
  check "gunzip garbage none and roundtrip when gzip present"
    (OA.gunzip_text "not gzip at all" = None
     && OA.gunzip_text "" = None
     && (match Which_util.which "gzip" with
         | None -> true
         | Some _ ->
             OA.gunzip_text
               (match
                  OA.base64_decode "H4sIAAAAAAAAA8tIzcnJNzQ15QIA9gMomQkAAAA="
                with
                | Some bytes -> bytes
                | None -> "")
             = Some "hello155\n"));
  check "document and web shell text cached length"
    ((match (OA.document_text (), OA.document_text ()) with
      | None, None -> true
      | Some first, Some second ->
          first = second
          && String.length first = Openapi_snapshot.raw_length
      | _ -> false)
     && (match (OA.web_shell_text (), OA.web_shell_text ()) with
         | None, None -> true
         | Some first, Some second ->
             first = second
             && String.length first = Web_shell_snapshot.raw_length
         | _ -> false));
  (* D156: Api_with merge/with/url/auth-key/normalize/custom
     boundary (zero refs in slice_a before this face; codemode
     faces skipped per muse 89656). Pure record/JSON transforms
     plus request normalization. *)
  let module AW = Api_with in
  let obj156 fields = Json.Object fields in
  let str156 s = Json.String s in
  let num156 n = Json.Number (string_of_int n) in
  let api156 =
    AW.make_api ~name:"chat" ~protocol:"chat-completions" ()
  in
  check "D156 make_api defaults"
    (api156.kind = "language" && api156.path = ""
     && api156.base_url = None && api156.base_url_lazy = None
     && api156.query = None && api156.headers = []
     && api156.auth = None && api156.metadata_key = None
     && api156.capabilities = None && api156.compatibility = None
     && api156.options = None && api156.custom_stream = None);
  check "D156 defined drops none keeps order and duplicates"
    (AW.defined [ ("a", Some "1"); ("b", None); ("a", Some "2") ]
     = [ ("a", "1"); ("a", "2") ]
     && AW.defined [] = []);
  check "D156 merge_record none next and clean duplicates kept"
    (AW.merge_record (Some [ ("a", "1") ]) None = Some [ ("a", "1") ]
     && AW.merge_record None None = None
     && AW.merge_record None
          (Some [ ("a", Some "1"); ("a", Some "2"); ("b", None) ])
        = Some [ ("a", "1"); ("a", "2") ]);
  check "D156 merge_record override moves first key to end"
    (AW.merge_record
       (Some [ ("a", "1"); ("b", "2") ])
       (Some [ ("a", Some "9"); ("c", Some "3"); ("b", None) ])
     = Some [ ("b", "2"); ("a", "9"); ("c", "3") ]
     && AW.merge_record
          (Some [ ("a", "1"); ("b", "2") ])
          (Some [ ("b", Some "9") ])
        = Some [ ("a", "1"); ("b", "9") ]);
  check "D156 merge_capabilities empty and non-object layers"
    (AW.merge_capabilities [] = None
     && AW.merge_capabilities [ None; None ] = None
     && AW.merge_capabilities [ Some (str156 "x") ]
        = Some (obj156 [])
     && AW.merge_capabilities [ Some (obj156 []) ] = Some (obj156 []));
  check "D156 merge_capabilities one level deep"
    (AW.merge_capabilities
       [ Some
           (obj156
              [ ( "tools",
                  obj156
                    [ ("a", num156 1); ("b", num156 2);
                      ("deep", obj156 [ ("p", num156 1); ("q", num156 2) ]) ]
                ) ]);
         Some
           (obj156
              [ ( "tools",
                  obj156
                    [ ("b", num156 9);
                      ("deep", obj156 [ ("p", num156 9) ]) ] );
                ("vision", Json.Bool true) ]) ]
     = Some
         (obj156
            [ ( "tools",
                obj156
                  [ ("a", num156 1); ("b", num156 9);
                    ("deep", obj156 [ ("p", num156 9) ]) ] );
              ("vision", Json.Bool true) ]));
  check "D156 merge_capabilities scalar record replace and order"
    (AW.merge_capabilities
       [ Some (obj156 [ ("a", obj156 [ ("x", num156 1) ]); ("b", num156 2) ]);
         Some (obj156 [ ("a", num156 5) ]) ]
     = Some (obj156 [ ("b", num156 2); ("a", num156 5) ])
     && AW.merge_capabilities
          [ Some (obj156 [ ("a", num156 5) ]);
            Some (obj156 [ ("a", obj156 [ ("x", num156 1) ]) ]) ]
        = Some (obj156 [ ("a", obj156 [ ("x", num156 1) ]) ]));
  check "D156 merge_request_options empty forms"
    (AW.merge_request_options [] = None
     && AW.merge_request_options [ None ] = None
     && AW.merge_request_options [ Some (obj156 []) ] = None
     && AW.merge_request_options
          [ Some (obj156 [ ("native", obj156 []) ]) ]
        = None
     && AW.merge_request_options [ Some (str156 "x") ] = None);
  check "D156 merge_request_options later wins order"
    (AW.merge_request_options
       [ Some (obj156 [ ("a", num156 1); ("b", num156 2) ]);
         Some (obj156 [ ("a", num156 9) ]) ]
     = Some (obj156 [ ("b", num156 2); ("a", num156 9) ]));
  check "D156 merge_request_options native deep merged last"
    (AW.merge_request_options
       [ Some
           (obj156
              [ ( "native",
                  obj156
                    [ ( "x",
                        obj156 [ ("p", num156 1); ("q", num156 2) ] ) ] );
                ("a", num156 1) ]);
         Some
           (obj156
              [ ( "native",
                  obj156 [ ("x", obj156 [ ("p", num156 9) ]) ] );
                ("b", num156 2) ]) ]
     = Some
         (obj156
            [ ("a", num156 1); ("b", num156 2);
              ( "native",
                obj156
                  [ ( "x",
                      obj156 [ ("q", num156 2); ("p", num156 9) ] ) ] )
            ]));
  check "D156 merge_request_options scalar native dropped"
    (AW.merge_request_options
       [ Some (obj156 [ ("native", num156 5); ("a", num156 1) ]) ]
     = Some (obj156 [ ("a", num156 1) ])
     && AW.merge_request_options
          [ Some (obj156 [ ("native", num156 5) ]) ]
        = None);
  check "D156 merge_compatibility none and non-object"
    (AW.merge_compatibility None None = None
     && AW.merge_compatibility (Some (obj156 [ ("a", num156 1) ])) None
        = Some (obj156 [ ("a", num156 1) ])
     && AW.merge_compatibility None (Some (obj156 [ ("a", num156 1) ]))
        = Some (obj156 [ ("a", num156 1) ])
     && AW.merge_compatibility (Some (str156 "x"))
          (Some (obj156 [ ("a", num156 1) ]))
        = Some (obj156 [ ("a", num156 1) ])
     && AW.merge_compatibility (Some (str156 "x")) (Some (num156 1))
        = Some (obj156 []));
  check "D156 merge_compatibility override moves to end"
    (AW.merge_compatibility
       (Some (obj156 [ ("a", num156 1); ("b", num156 2) ]))
       (Some (obj156 [ ("a", num156 9); ("c", num156 3) ]))
     = Some
         (obj156 [ ("b", num156 2); ("a", num156 9); ("c", num156 3) ]));
  check "D156 by_model_value fixed and by model miss"
    (AW.by_model_value (AW.Fixed (num156 1)) "m" = Some (num156 1)
     && AW.by_model_value
          (AW.By_model (fun id -> if id = "m" then Some (num156 2) else None))
          "m"
        = Some (num156 2)
     && AW.by_model_value (AW.By_model (fun _ -> None)) "m" = None);
  check "D156 merge_by_model none sides and fixed empty clears"
    (AW.merge_by_model None None AW.merge_compatibility = None
     && (match
           AW.merge_by_model
             (Some (AW.Fixed (obj156 [ ("a", num156 1) ])))
             None AW.merge_compatibility
         with
         | Some (AW.Fixed json) -> json = obj156 [ ("a", num156 1) ]
         | _ -> false)
     && AW.merge_by_model
          (Some (AW.Fixed (obj156 [])))
          (Some (AW.Fixed (obj156 [])))
          (fun base next -> AW.merge_request_options [ base; next ])
        = None);
  check "D156 merge_by_model mixed merges per model"
    (let merged =
       AW.merge_by_model
         (Some (AW.Fixed (obj156 [ ("a", num156 1) ])))
         (Some
            (AW.By_model
               (fun id ->
                 if id = "m" then Some (obj156 [ ("b", num156 2) ])
                 else None)))
         AW.merge_compatibility
     in
     (match merged with
      | Some (AW.By_model _) -> true
      | _ -> false)
     && Option.bind merged (fun v -> AW.by_model_value v "m")
        = Some (obj156 [ ("a", num156 1); ("b", num156 2) ])
     && Option.bind merged (fun v -> AW.by_model_value v "other")
        = Some (obj156 [ ("a", num156 1) ]));
  check "D156 with_language base url undefined ignored"
    (let base =
       AW.make_api ~name:"n" ~protocol:"p"
         ~base_url:"https://old.test" ()
     in
     (AW.with_language base
        { AW.empty_patch with p_base_url = Some (Some "https://new.test") })
       .base_url
     = Some "https://new.test"
     && (AW.with_language base
           { AW.empty_patch with p_base_url = Some None })
          .base_url
        = Some "https://old.test"
     && (AW.with_language base AW.empty_patch).base_url
        = Some "https://old.test"
     && base.base_url = Some "https://old.test");
  check "D156 with_language lazy query auth metadata"
    (let base =
       AW.make_api ~name:"n" ~protocol:"p" ~path:"/v1"
         ~query:[ ("a", "1"); ("b", "2") ]
         ~auth:(AW.Bearer "old") ~metadata_key:"mk" ()
     in
     let next =
       AW.with_language base
         { AW.empty_patch with
           p_base_url_lazy = Some (fun () -> "https://lazy.test");
           p_query = Some [ ("a", Some "9"); ("c", None) ];
           p_auth = Some AW.No_auth }
     in
     AW.resolved_base_url next = Some "https://lazy.test"
     && next.query = Some [ ("b", "2"); ("a", "9") ]
     && next.auth = Some AW.No_auth
     && next.metadata_key = Some "mk"
     && next.name = "n" && next.path = "/v1"
     && (AW.with_language next AW.empty_patch).auth = Some AW.No_auth);
  check "D156 with_language ignores headers patch"
    (let base =
       AW.make_api ~name:"n" ~protocol:"p"
         ~headers:[ ("x-a", "1") ] ()
     in
     (AW.with_language base
        { AW.empty_patch with p_headers = Some [ ("x-b", Some "2") ] })
       .headers
     = [ ("x-a", "1") ]);
  check "D156 with_language merges options caps compat"
    (let base =
       AW.make_api ~name:"n" ~protocol:"p"
         ~options:(AW.Fixed (obj156 [ ("a", num156 1) ]))
         ~capabilities:
           (AW.Fixed (obj156 [ ("tools", obj156 [ ("x", num156 1) ]) ]))
         ~compatibility:(AW.Fixed (obj156 [ ("k", num156 1) ]))
         ()
     in
     let next =
       AW.with_language base
         { AW.empty_patch with
           p_options = Some (AW.Fixed (obj156 [ ("b", num156 2) ]));
           p_capabilities =
             Some
               (AW.Fixed (obj156 [ ("tools", obj156 [ ("y", num156 2) ]) ]));
           p_compatibility = Some (AW.Fixed (obj156 [ ("k", num156 9) ])) }
     in
     AW.model_options next "m"
     = Some (obj156 [ ("a", num156 1); ("b", num156 2) ])
     && (match next.capabilities with
         | Some (AW.Fixed json) ->
             json
             = obj156
                 [ ("tools", obj156 [ ("x", num156 1); ("y", num156 2) ]) ]
         | _ -> false)
     && (match next.compatibility with
         | Some (AW.Fixed json) -> json = obj156 [ ("k", num156 9) ]
         | _ -> false));
  check "D156 with_media headers merge undefined cannot delete"
    (let base =
       AW.make_api ~name:"n" ~protocol:"p" ~kind:"media"
         ~headers:[ ("x-a", "1"); ("x-b", "2") ]
         ~options:(AW.Fixed (obj156 [ ("a", num156 1) ]))
         ()
     in
     let next =
       AW.with_media base
         { AW.empty_patch with
           p_headers =
             Some [ ("x-a", Some "9"); ("x-b", None); ("x-c", Some "3") ];
           p_options = Some (AW.Fixed (obj156 [ ("b", num156 2) ]));
           p_query = Some [ ("q", Some "1") ] }
     in
     next.headers = [ ("x-b", "2"); ("x-a", "9"); ("x-c", "3") ]
     && AW.model_options next "m" = Some (obj156 [ ("a", num156 1) ])
     && next.query = Some [ ("q", "1") ]
     && (AW.with_media base AW.empty_patch).headers = base.headers);
  check "D156 model_options none fixed by-model"
    (AW.model_options api156 "m" = None
     && AW.model_options
          (AW.make_api ~name:"n" ~protocol:"p"
             ~options:(AW.Fixed (num156 1)) ())
          "m"
        = Some (num156 1)
     && AW.model_options
          (AW.make_api ~name:"n" ~protocol:"p"
             ~options:(AW.By_model (fun _ -> None)) ())
          "m"
        = None);
  check "D156 resolved_base_url lazy reread wins"
    (let cell = ref "https://one.test" in
     let api =
       AW.make_api ~name:"n" ~protocol:"p"
         ~base_url:"https://static.test"
         ~base_url_lazy:(fun () -> !cell) ()
     in
     AW.resolved_base_url api = Some "https://one.test"
     && (cell := "https://two.test";
         AW.resolved_base_url api = Some "https://two.test")
     && AW.resolved_base_url api156 = None);
  check "D156 request_url missing base and slash strip one"
    (AW.request_url api156 = Error "needs a baseURL"
     && AW.request_url
          (AW.make_api ~name:"n" ~protocol:"p" ~path:"/v1"
             ~base_url:"https://x.test/" ())
        = Ok "https://x.test/v1"
     && AW.request_url
          (AW.make_api ~name:"n" ~protocol:"p" ~path:"/v1"
             ~base_url:"https://x.test//" ())
        = Ok "https://x.test//v1"
     && AW.request_url
          (AW.make_api ~name:"n" ~protocol:"p"
             ~base_url:"https://x.test" ())
        = Ok "https://x.test");
  check "D156 request_url query raw join no encoding"
    (AW.request_url
       (AW.make_api ~name:"n" ~protocol:"p" ~path:"/v1"
          ~base_url:"https://x.test" ~query:[] ())
     = Ok "https://x.test/v1"
     && AW.request_url
          (AW.make_api ~name:"n" ~protocol:"p" ~path:"/v1"
             ~base_url:"https://x.test"
             ~query:[ ("q", "a b&c"); ("empty", "") ] ())
        = Ok "https://x.test/v1?q=a b&c&empty=");
  check "D156 compile_http ok and missing base naming"
    (AW.compile_http ~provider:"prov"
       (AW.make_api ~name:"chat" ~protocol:"p" ~path:"/v1"
          ~base_url:"https://x.test" ())
     = Ok "https://x.test/v1"
     && AW.compile_http ~provider:"prov" api156
        = Error ("InvalidRequest", "prov/chat needs a baseURL"));
  check "D156 resolve_api_key request key wins and errors"
    (let env _ = Some "env-key" in
     AW.resolve_api_key ~env AW.Keyless_source (Some "req")
     = Ok (Some "req")
     && AW.resolve_api_key ~env (AW.Env_source [ "K" ]) (Some "")
        = Error ("Authentication", "Missing auth credential: apiKey")
     && AW.resolve_api_key ~env AW.No_source (Some "<redacted>")
        = Error
            ( "Authentication",
              "The API key is the \"<redacted>\" placeholder a printed \
               key leaves" ));
  check "D156 resolve_api_key key source matrix"
    (let env _ = None in
     AW.resolve_api_key ~env (AW.Key_source "k") None = Ok (Some "k")
     && AW.resolve_api_key ~env (AW.Key_source "") None
        = Error ("Authentication", "Missing auth credential: apiKey")
     && (match AW.resolve_api_key ~env (AW.Key_source "<redacted>") None with
         | Error ("Authentication", _) -> true
         | _ -> false));
  check "D156 resolve_api_key env first nonempty redacted passes"
    (let env = function
       | "A" -> Some ""
       | "B" -> Some "<redacted>"
       | "C" -> Some "c-key"
       | _ -> None
     in
     AW.resolve_api_key ~env (AW.Env_source [ "A"; "B"; "C" ]) None
     = Ok (Some "<redacted>")
     && AW.resolve_api_key ~env (AW.Env_source [ "A"; "ZZ" ]) None
        = Ok None
     && AW.resolve_api_key ~env (AW.Env_source []) None = Ok None);
  check "D156 resolve_api_key non-key sources none"
    (let env _ = Some "env-key" in
     List.for_all
       (fun source -> AW.resolve_api_key ~env source None = Ok None)
       [ AW.Keyless_source; AW.Token_source; AW.Custom_source;
         AW.No_source ]);
  check "D156 escape and wrap system update"
    (AW.escape_system_update "a<&>\"'&amp;" = "a&lt;&amp;&gt;\"'&amp;amp;"
     && AW.escape_system_update "" = ""
     && AW.wrap_system_update [ "one"; "<two>" ]
        = "<system-update>\none\n&lt;two&gt;\n</system-update>"
     && AW.wrap_system_update []
        = "<system-update>\n\n</system-update>");
  check "D156 normalize system to user update non-system kept"
    (let req =
       Ai_loop.request ~model_id:"m" ~provider:"p"
         [ Ai_loop.system "be <nice>";
           Ai_loop.user "hi";
           Ai_loop.assistant [ Ai_loop.Text "yo" ] ]
     in
     let next = AW.normalize req in
     List.map (fun (msg : Ai_loop.message) -> msg.role) next.messages
     = [ "user"; "user"; "assistant" ]
     && (List.hd next.messages).content
        = [ Ai_loop.Text
              "<system-update>\nbe &lt;nice&gt;\n</system-update>" ]
     && (List.nth next.messages 2).content = [ Ai_loop.Text "yo" ]);
  check "D156 normalize system non-text dropped empty wraps"
    (let req =
       Ai_loop.request ~model_id:"m" ~provider:"p"
         [ Ai_loop.message "system"
             [ Ai_loop.Text "keep"; Ai_loop.Other (num156 1) ];
           Ai_loop.system "" ]
     in
     let next = AW.normalize req in
     List.map (fun (msg : Ai_loop.message) -> msg.content) next.messages
     = [ [ Ai_loop.Text "<system-update>\nkeep\n</system-update>" ];
         [ Ai_loop.Text "<system-update>\n\n</system-update>" ] ]);
  check "D156 normalize folds tool marker and flattens namespace"
    (let def156 name = Tool_updates.define name "d" (obj156 []) in
     let req =
       Ai_loop.request ~model_id:"m" ~provider:"p"
         ~tools:[ def156 "a" ]
         [ Ai_loop.tools_message
             ~add:
               [ Tool_updates.namespace "ns"
                   [ def156 "b";
                     Tool_updates.namespace "inner" [ def156 "c" ] ] ]
             ~remove:[ "a" ] ();
           Ai_loop.user "hi" ]
     in
     let next = AW.normalize req in
     Tool_updates.tool_names next.tools = [ "ns_b"; "ns_inner_c" ]
     && List.map (fun (msg : Ai_loop.message) -> msg.role) next.messages
        = [ "user" ]);
  check "D156 run_custom not custom and incomplete stream"
    (let env _ = None in
     let req = Ai_loop.request ~model_id:"m" ~provider:"p" [] in
     AW.run_custom ~env api156 AW.No_source None req
     = Error ("Provider", "not a custom API")
     && AW.run_custom ~env
          (AW.make_api ~name:"n" ~protocol:"p"
             ~custom_stream:(fun _ _ -> [ Ai_loop.Text_delta "x" ]) ())
          AW.No_source None req
        = Error ("Provider", "incomplete-stream")
     && AW.run_custom ~env
          (AW.make_api ~name:"n" ~protocol:"p"
             ~custom_stream:(fun _ _ -> []) ())
          AW.No_source None req
        = Error ("Provider", "incomplete-stream"));
  check "D156 run_custom normalized request key and finish anywhere"
    (let seen = ref None in
     let events =
       [ Ai_loop.Finish { reason = "stop"; usage = None };
         Ai_loop.Text_delta "late" ]
     in
     let api =
       AW.make_api ~name:"n" ~protocol:"p"
         ~custom_stream:(fun req key ->
           seen := Some (req, key);
           events)
         ()
     in
     let req =
       Ai_loop.request ~model_id:"m" ~provider:"p"
         [ Ai_loop.system "sys"; Ai_loop.user "hi" ]
     in
     AW.run_custom ~env:(fun _ -> None) api (AW.Key_source "k") None req
     = Ok events
     && (match !seen with
         | Some (got, Some "k") ->
             List.map (fun (msg : Ai_loop.message) -> msg.role) got.messages
             = [ "user"; "user" ]
         | _ -> false));
  check "D156 run_custom auth error stream not called"
    (let called = ref false in
     let api =
       AW.make_api ~name:"n" ~protocol:"p"
         ~custom_stream:(fun _ _ ->
           called := true;
           [ Ai_loop.Finish { reason = "stop"; usage = None } ])
         ()
     in
     let req = Ai_loop.request ~model_id:"m" ~provider:"p" [] in
     (match
        AW.run_custom ~env:(fun _ -> None) api (AW.Key_source "") None req
      with
      | Error ("Authentication", _) -> true
      | _ -> false)
     && not !called);
  check "D156 compile_custom name metadata body roles"
    (let req =
       Ai_loop.request ~model_id:"m" ~provider:"p"
         [ Ai_loop.system "s"; Ai_loop.user "u" ]
     in
     AW.compile_custom ~provider:"prov" api156 req
     = ( "chat", "chat", "prov",
         obj156
           [ ( "messages",
               Json.Array
                 [ obj156 [ ("role", str156 "system") ];
                   obj156 [ ("role", str156 "user") ] ] ) ] )
     && AW.compile_custom ~provider:"prov"
          (AW.make_api ~name:"n" ~protocol:"other"
             ~metadata_key:"mk" ())
          (Ai_loop.request ~model_id:"m" ~provider:"p" [])
        = ( "n", "n", "mk",
            obj156 [ ("messages", Json.Array []) ] ));
  (* D157: Connect_exec start/poll/handle/connected boundary
     (zero refs in slice_a before this face; codemode faces
     skipped per muse 89656). Executor over a recording mock
     Auth_login.client; state/view/toast/log observations only. *)
  let module CE = Connect_exec in
  let cred157 ?identity id label =
    Auth_models.Credential_connection
      { id; label; method_name = "oauth"; status = None; identity }
  in
  let envc157 name = Auth_models.Env_connection { name; status = None } in
  let integ157 id name methods connections =
    Connect.integration ~id ~name ~methods ~connections ()
  in
  let key157 = Auth_login.Key_method { label = None; form = None } in
  let oauthm157 id =
    Auth_login.OAuth_method { id; label = "OAuth"; form = None }
  in
  let cmdm157 id =
    Auth_login.Command_method { id; label = "Cmd"; command = [ "x" ] }
  in
  let extm157 id =
    Auth_login.External_method { id; label = "Ext"; form = None }
  in
  let envm157 = Auth_login.Env_method { names = [ "K" ] } in
  let attempt157 ?(mode = "auto") ?(paste = false) ?notice () :
      Auth_login.attempt =
    {
      attempt_id = "con_1";
      url = "https://example.com/auth";
      instructions = "Enter code";
      mode;
      paste;
      notice;
      created_ms = 0;
      expires_ms = 2000;
    }
  in
  let ans157 = function
    | None -> "none"
    | Some answers ->
        "some["
        ^ String.concat ","
            (List.map
               (fun (k, v) ->
                 k ^ "="
                 ^ (match v with
                    | Json.String s -> s
                    | Json.Bool b -> string_of_bool b
                    | _ -> "?"))
               answers)
        ^ "]"
  in
  let module H157 = struct
    type t = {
      mutable integrations : Connect.integration list;
      mutable log : string list;
      mutable key_res : (unit, string) result;
      mutable ext_res : (unit, string) result;
      mutable oauth_res : (Auth_login.attempt, string) result;
      mutable oauth_status_res :
        (Auth_login.attempt_status, string) result;
      mutable complete_res : (unit, string) result;
      mutable cmd_res : (Auth_login.command_attempt, string) result;
      mutable cmd_status_res : (Auth_login.command_status, string) result;
      mutable open_res : (unit, string) result;
      mutable copy_res : bool;
      mutable rename_res : (unit, string) result;
      mutable remove_res : (unit, string) result;
      mutable activate_res : (unit, string) result;
      mutable now : int;
      mutable key_hook : unit -> unit;
      mutable ext_hook : unit -> unit;
      mutable on_connected :
        (string -> Tui_app.state -> Tui_app.state) option;
    }

    let make integrations =
      {
        integrations;
        log = [];
        key_res = Ok ();
        ext_res = Ok ();
        oauth_res = Ok (attempt157 ());
        oauth_status_res = Ok Auth_login.Pending;
        complete_res = Ok ();
        cmd_res =
          Ok
            {
              Auth_login.command_attempt_id = "con_cmd";
              command_created_ms = 0;
              command_expires_ms = 2000;
            };
        cmd_status_res = Ok (Auth_login.Command_pending None);
        open_res = Ok ();
        copy_res = true;
        rename_res = Ok ();
        remove_res = Ok ();
        activate_res = Ok ();
        now = 1000;
        key_hook = (fun () -> ());
        ext_hook = (fun () -> ());
        on_connected = None;
      }

    let note h entry = h.log <- entry :: h.log
    let entries h = List.rev h.log

    let exec h =
      let client : Auth_login.client =
        {
          load_integrations = (fun () -> Ok []);
          wellknown_add = (fun _ -> Ok ());
          connect_key =
            (fun ~integration_id ~key ~answer ->
              note h
                ("key:" ^ integration_id ^ ":" ^ key ^ ":"
                ^ ans157 answer);
              h.key_hook ();
              h.key_res);
          connect_external =
            (fun ~integration_id ~method_id ~answer ->
              note h
                ("ext:" ^ integration_id ^ ":" ^ method_id ^ ":"
                ^ ans157 answer);
              h.ext_hook ();
              h.ext_res);
          oauth_connect =
            (fun ~integration_id ~method_id ~answer ~label ->
              note h
                ("oauth:" ^ integration_id ^ ":" ^ method_id ^ ":"
                ^ ans157 answer ^ ":label="
                ^ Option.value label ~default:"none");
              h.oauth_res);
          oauth_status =
            (fun ~integration_id ~attempt_id ->
              note h ("ostatus:" ^ integration_id ^ ":" ^ attempt_id);
              h.oauth_status_res);
          oauth_complete =
            (fun ~integration_id ~attempt_id ~code ->
              note h
                ("ocomplete:" ^ integration_id ^ ":" ^ attempt_id ^ ":"
                ^ code);
              h.complete_res);
          oauth_cancel =
            (fun ~integration_id ~attempt_id ->
              note h ("ocancel:" ^ integration_id ^ ":" ^ attempt_id));
          command_connect =
            (fun ~integration_id ~method_id ->
              note h ("cmd:" ^ integration_id ^ ":" ^ method_id);
              h.cmd_res);
          command_status =
            (fun ~integration_id ~attempt_id ->
              note h ("cstatus:" ^ integration_id ^ ":" ^ attempt_id);
              h.cmd_status_res);
          command_cancel =
            (fun ~integration_id ~attempt_id ->
              note h ("ccancel:" ^ integration_id ^ ":" ^ attempt_id));
          select_integration = (fun _ -> Error "unused");
          select_method = (fun _ -> Error "unused");
          prompt_secret = (fun _ -> Error "unused");
          prompt_code = (fun _ -> Error "unused");
          prompt_field = (fun _ -> Error "unused");
          sleep_ms = (fun _ -> ());
          emit = (fun _ -> ());
        }
      in
      CE.create
        {
          CE.client;
          integrations = (fun () -> h.integrations);
          open_url =
            (fun url ->
              note h ("open:" ^ url);
              h.open_res);
          copy =
            (fun value ->
              note h ("copy:" ^ value);
              h.copy_res);
          rename_credential =
            (fun id label ->
              note h ("rename:" ^ id ^ ":" ^ label);
              h.rename_res);
          remove_credential =
            (fun id ->
              note h ("remove:" ^ id);
              h.remove_res);
          activate_credential =
            (fun id ->
              note h ("activate:" ^ id);
              h.activate_res);
          on_connected = h.on_connected;
          now_ms = (fun () -> h.now);
        }
  end in
  let tui157 =
    Tui.create ~model:"m" ~provider:"p" ~directory:"/tmp"
      ~color_enabled:false
      (Session.create_new ~title:"t" ())
  in
  let state157 ?view ?(integrations = []) () =
    let state =
      Tui_app.create ~width:80 ~height:40 ~integrations tui157
    in
    match view with
    | None -> state
    | Some view -> Tui_app.set_connect_view state (Some view)
  in
  let oauth_view157 =
    Tui_app.Connect_oauth
      {
        integration_id = "anthropic";
        title = "Anthropic";
        attempt = None;
        message = "";
      }
  in
  let command_view157 =
    Tui_app.Connect_command
      {
        integration_id = "acme";
        title = "Acme";
        output = "old";
        message = "old";
      }
  in
  let key_view157 =
    Tui_app.Connect_key
      {
        cp_integration = "openai";
        cp_title = "OpenAI";
        cp_error = None;
        cp_text = "";
        cp_cursor = 0;
      }
  in
  let form_view157 opened =
    Tui_app.Connect_form
      {
        cf_integration = "x";
        cf_method = "ext";
        cf_title = "X";
        cf_fields = [];
        cf_answers = [];
        cf_done = [];
        cf_selected = 0;
        cf_editing = false;
        cf_text = "";
        cf_cursor = 0;
        cf_error = None;
        cf_opened = opened;
        cf_opening = true;
        cf_multi = [];
        cf_filter = "";
      }
  in
  let anthropic157 connections =
    integ157 "anthropic" "Anthropic" [ oauthm157 "browser" ] connections
  in
  let openai157 connections =
    integ157 "openai" "OpenAI" [ key157 ] connections
  in
  check "D157 create not polling integrations reread"
    (let h = H157.make [ anthropic157 [] ] in
     let exec = H157.exec h in
     not (CE.polling exec)
     && List.map (fun i -> i.Connect.id) (CE.integrations exec)
        = [ "anthropic" ]
     &&
     (h.integrations <- [ openai157 [] ];
      List.map (fun i -> i.Connect.id) (CE.integrations exec)
      = [ "openai" ]));
  check "D157 credential_ids drops env keeps order duplicates"
    (CE.credential_ids
       (anthropic157
          [
            cred157 "a" "A";
            envc157 "K";
            cred157 "b" "B";
            cred157 "a" "A2";
          ])
     = [ "a"; "b"; "a" ]
     && CE.credential_ids (anthropic157 [ envc157 "K" ]) = []);
  check "D157 find_integration first duplicate missing none"
    (let h =
       H157.make
         [
           integ157 "dup" "First" [] [];
           integ157 "dup" "Second" [] [];
         ]
     in
     let exec = H157.exec h in
     (match CE.find_integration exec "dup" with
      | Some item -> item.Connect.name = "First"
      | None -> false)
     && CE.find_integration exec "nope" = None);
  check "D157 attempt_of_auth code mode fields"
    (let got =
       CE.attempt_of_auth
         (attempt157 ~mode:"code" ~paste:true ~notice:"n" ())
     in
     got.Connect.attempt_id = "con_1" && got.mode = `Code && got.paste
     && got.notice = Some "n" && got.expires_ms = 2000
     && got.url = "https://example.com/auth"
     && got.instructions = "Enter code");
  check "D157 attempt_of_auth non-code modes are auto"
    (List.for_all
       (fun mode ->
         (CE.attempt_of_auth (attempt157 ~mode ())).Connect.mode
         = `Auto)
       [ "auto"; "CODE"; "Code"; ""; "code " ]);
  check "D157 is_not_found positives"
    (List.for_all CE.is_not_found
       [
         "IntegrationNotFound";
         "integrationnotfound: x";
         "Integration Not Found";
         "error: integration not found (404)";
         "INTEGRATION NOT FOUND";
       ]);
  check "D157 is_not_found negatives"
    (not
       (List.exists CE.is_not_found
          [
            "";
            "not found";
            "integration  not found";
            "integration-not-found";
            "integrationnotfoun";
            "denied";
          ]));
  check "D157 key form stash then submit connected as label"
    (let h = H157.make [ openai157 [ cred157 "old" "old@x" ] ] in
     let exec = H157.exec h in
     h.key_hook <-
       (fun () ->
         h.integrations <-
           [
             openai157
               [ cred157 "old" "old@x"; cred157 "new" "new@x" ];
           ]);
     let state =
       CE.handle exec
         (state157 ~view:key_view157 ())
         (Tui_app.Connect_form_answer
            ("openai", "key", [ ("region", Json.String "eu") ]))
     in
     H157.entries h = [] && state.Tui_app.toast = None
     && not (CE.polling exec)
     &&
     let state =
       CE.handle exec state (Tui_app.Connect_key_submit ("openai", "sk"))
     in
     H157.entries h = [ "key:openai:sk:some[region=eu]" ]
     && state.Tui_app.connect_view = None
     && state.Tui_app.toast = Some "Connected OpenAI as new@x");
  check "D157 key direct stash empty mismatched stash none"
    (let h = H157.make [ openai157 []; anthropic157 [] ] in
     let exec = H157.exec h in
     let state =
       CE.handle exec (state157 ())
         (Tui_app.Connect_method_selected ("openai", "key"))
     in
     let _ =
       CE.handle exec state (Tui_app.Connect_key_submit ("openai", "k1"))
     in
     let _ =
       CE.handle exec state
         (Tui_app.Connect_key_submit ("anthropic", "k2"))
     in
     H157.entries h
     = [ "key:openai:k1:some[]"; "key:anthropic:k2:none" ]);
  check "D157 key error stays in view stash retained"
    (let h = H157.make [ openai157 [] ] in
     let exec = H157.exec h in
     h.key_res <- Error "invalid key";
     let state =
       CE.handle exec (state157 ~view:key_view157 ())
         (Tui_app.Connect_form_answer
            ("openai", "key", [ ("a", Json.Bool true) ]))
     in
     let state =
       CE.handle exec state (Tui_app.Connect_key_submit ("openai", "sk"))
     in
     let error1 =
       match state.Tui_app.connect_view with
       | Some (Tui_app.Connect_key prompt) -> prompt.cp_error
       | _ -> None
     in
     let state =
       CE.handle exec state (Tui_app.Connect_key_submit ("openai", "sk"))
     in
     error1 = Some "invalid key" && state.Tui_app.toast = None
     && H157.entries h
        = [
            "key:openai:sk:some[a=true]";
            "key:openai:sk:some[a=true]";
          ]);
  check "D157 env method selection falls through to oauth"
    (let h =
       H157.make [ integ157 "e" "EnvOnly" [ envm157 ] [] ]
     in
     let exec = H157.exec h in
     let _ =
       CE.handle exec
         (state157 ~view:oauth_view157 ())
         (Tui_app.Connect_method_selected ("e", "env"))
     in
     H157.entries h = [ "oauth:e:env:none:label=none" ]
     && CE.polling exec);
  check "D157 unknown method missing integration still oauth"
    (let h = H157.make [] in
     let exec = H157.exec h in
     let state =
       CE.handle exec
         (state157 ~view:oauth_view157 ())
         (Tui_app.Connect_method_selected ("ghost", "plugin-x"))
     in
     H157.entries h = [ "oauth:ghost:plugin-x:none:label=none" ]
     && CE.polling exec
     &&
     match state.Tui_app.connect_view with
     | Some (Tui_app.Connect_oauth view) ->
         view.message = Connect.waiting_authorization
         &&
         (match view.attempt with
          | Some attempt -> attempt.Connect.attempt_id = "con_1"
          | None -> false)
     | _ -> false);
  check "D157 oauth code poll waits complete settles"
    (let h = H157.make [ anthropic157 [] ] in
     let exec = H157.exec h in
     h.oauth_res <- Ok (attempt157 ~mode:"code" ());
     let state =
       CE.handle exec
         (state157 ~view:oauth_view157 ())
         (Tui_app.Connect_method_selected ("anthropic", "browser"))
     in
     let code_view =
       match state.Tui_app.connect_view with
       | Some (Tui_app.Connect_oauth_code _) -> true
       | _ -> false
     in
     let state, active = CE.poll exec state in
     let no_status = H157.entries h = [ "oauth:anthropic:browser:none:label=none" ] in
     let state =
       CE.handle exec state
         (Tui_app.Connect_oauth_complete ("anthropic", "123456"))
     in
     code_view && active && no_status && not (CE.polling exec)
     && state.Tui_app.connect_view = None
     && state.Tui_app.toast = Some "Connected Anthropic");
  check "D157 oauth paste complete waits for poll"
    (let h = H157.make [ anthropic157 [] ] in
     let exec = H157.exec h in
     h.oauth_res <- Ok (attempt157 ~paste:true ());
     let state =
       CE.handle exec
         (state157 ~view:oauth_view157 ())
         (Tui_app.Connect_method_selected ("anthropic", "browser"))
     in
     let paste_view =
       match state.Tui_app.connect_view with
       | Some (Tui_app.Connect_oauth_paste _) -> true
       | _ -> false
     in
     let state =
       CE.handle exec state
         (Tui_app.Connect_oauth_complete ("anthropic", "code-x"))
     in
     let still = CE.polling exec && state.Tui_app.toast = None in
     h.oauth_status_res <- Ok Auth_login.Complete;
     let state, active = CE.poll exec state in
     paste_view && still && not active && not (CE.polling exec)
     && state.Tui_app.toast = Some "Connected Anthropic");
  check "D157 start errors fail close oauth command external"
    (let attempt_case setup action =
       let h =
         H157.make
           [
             integ157 "acme" "Acme"
               [ oauthm157 "browser"; cmdm157 "run"; extm157 "ext" ]
               [];
           ]
       in
       let exec = H157.exec h in
       setup h;
       let state =
         CE.handle exec (state157 ~view:oauth_view157 ()) action
       in
       state.Tui_app.connect_view = None
       && state.Tui_app.toast = Some "boom"
       && not (CE.polling exec)
     in
     attempt_case
       (fun h -> h.oauth_res <- Error "boom")
       (Tui_app.Connect_method_selected ("acme", "browser"))
     && attempt_case
          (fun h -> h.cmd_res <- Error "boom")
          (Tui_app.Connect_method_selected ("acme", "run"))
     && attempt_case
          (fun h -> h.ext_res <- Error "boom")
          (Tui_app.Connect_method_selected ("acme", "ext")));
  check "D157 external ok connected clears stashed answers"
    (let h =
       H157.make
         [ integ157 "mix" "Mix" [ key157; extm157 "ext" ] [] ]
     in
     let exec = H157.exec h in
     let state =
       CE.handle exec (state157 ())
         (Tui_app.Connect_form_answer
            ("mix", "key", [ ("a", Json.String "1") ]))
     in
     let state =
       CE.handle exec state
         (Tui_app.Connect_method_selected ("mix", "ext"))
     in
     let connected =
       state.Tui_app.connect_view = None
       && state.Tui_app.toast = Some "Connected Mix"
     in
     let _ =
       CE.handle exec state (Tui_app.Connect_key_submit ("mix", "sk"))
     in
     connected
     && H157.entries h
        = [ "ext:mix:ext:none"; "key:mix:sk:none" ]);
  check "D157 connected fallback name env on_connected"
    (let h = H157.make [ anthropic157 [] ] in
     let seen = ref [] in
     h.on_connected <-
       Some
         (fun id state ->
           seen := id :: !seen;
           state);
     let exec = H157.exec h in
     let state =
       CE.handle exec
         (state157 ~view:oauth_view157 ())
         (Tui_app.Connect_method_selected ("anthropic", "browser"))
     in
     h.integrations <- [];
     h.oauth_status_res <- Ok Auth_login.Complete;
     let state, active = CE.poll exec state in
     not active && !seen = [ "anthropic" ]
     && state.Tui_app.toast = Some "Connected Anthropic"
     && state.Tui_app.integrations = []);
  check "D157 on_connected override replaces and none clears"
    (let run override =
       let h =
         H157.make [ integ157 "mix" "Mix" [ extm157 "ext" ] [] ]
       in
       let seen = ref [] in
       h.on_connected <-
         Some
           (fun id state ->
             seen := ("env:" ^ id) :: !seen;
             state);
       let exec = H157.exec h in
       CE.set_on_connected exec override;
       let _ =
         CE.handle exec (state157 ())
           (Tui_app.Connect_method_selected ("mix", "ext"))
       in
       !seen
     in
     run
       (Some
          (fun id state ->
            state |> fun s ->
            ignore id;
            s))
     = []
     &&
     let h =
       H157.make [ integ157 "mix" "Mix" [ extm157 "ext" ] [] ]
     in
     let seen = ref [] in
     h.on_connected <-
       Some
         (fun id state ->
           seen := ("env:" ^ id) :: !seen;
           state);
     let exec = H157.exec h in
     CE.set_on_connected exec
       (Some
          (fun id state ->
            seen := ("override:" ^ id) :: !seen;
            state));
     let _ =
       CE.handle exec (state157 ())
         (Tui_app.Connect_method_selected ("mix", "ext"))
     in
     !seen = [ "override:mix" ]
     && run None = []);
  check "D157 command start poll pending output forms"
    (let h =
       H157.make [ integ157 "acme" "Acme" [ cmdm157 "run" ] [] ]
     in
     let exec = H157.exec h in
     let state =
       CE.handle exec
         (state157 ~view:command_view157 ())
         (Tui_app.Connect_method_selected ("acme", "run"))
     in
     let started =
       match state.Tui_app.connect_view with
       | Some (Tui_app.Connect_command view) ->
           view.output = "" && view.message = Connect.waiting_command
       | _ -> false
     in
     h.cmd_status_res <- Ok (Auth_login.Command_pending (Some "half"));
     let state, active1 = CE.poll exec state in
     let half =
       match state.Tui_app.connect_view with
       | Some (Tui_app.Connect_command view) -> view.output = "half"
       | _ -> false
     in
     h.cmd_status_res <- Ok (Auth_login.Command_pending None);
     let state, active2 = CE.poll exec state in
     started && active1 && active2 && half && CE.polling exec
     &&
     match state.Tui_app.connect_view with
     | Some (Tui_app.Connect_command view) -> view.output = ""
     | _ -> false);
  check "D157 command poll complete failed expired"
    (let run status =
       let h =
         H157.make [ integ157 "acme" "Acme" [ cmdm157 "run" ] [] ]
       in
       let exec = H157.exec h in
       let state =
         CE.handle exec
           (state157 ~view:command_view157 ())
           (Tui_app.Connect_method_selected ("acme", "run"))
       in
       h.cmd_status_res <- Ok status;
       let state, active = CE.poll exec state in
       (state.Tui_app.toast, active, CE.polling exec,
        state.Tui_app.connect_view = None)
     in
     run Auth_login.Command_complete
     = (Some "Connected Acme", false, false, true)
     && run (Auth_login.Command_failed "cmd died")
        = (Some "cmd died", false, false, true)
     && run Auth_login.Command_expired
        = (Some "Authentication expired", false, false, true));
  check "D157 oauth poll pending failed expired"
    (let run status =
       let h = H157.make [ anthropic157 [] ] in
       let exec = H157.exec h in
       let state =
         CE.handle exec
           (state157 ~view:oauth_view157 ())
           (Tui_app.Connect_method_selected ("anthropic", "browser"))
       in
       h.oauth_status_res <- Ok status;
       let state, active = CE.poll exec state in
       (state.Tui_app.toast, active, CE.polling exec)
     in
     run Auth_login.Pending = (None, true, true)
     && run (Auth_login.Failed "denied") = (Some "denied", false, false)
     && run Auth_login.Expired
        = (Some "Authorization expired", false, false));
  check "D157 poll idle and unrelated action are noops"
    (let h = H157.make [ anthropic157 [] ] in
     let exec = H157.exec h in
     let state = state157 ~view:oauth_view157 () in
     let state1, active = CE.poll exec state in
     let state2 = CE.handle exec state Tui_app.Continue in
     not active && state1 = state && state2 = state
     && H157.entries h = []);
  check "D157 poll closed view cancels oauth and command"
    (let run methods method_id =
       let h = H157.make [ integ157 "acme" "Acme" methods [] ] in
       let exec = H157.exec h in
       let _ =
         CE.handle exec
           (state157 ~view:oauth_view157 ())
           (Tui_app.Connect_method_selected ("acme", method_id))
       in
       h.log <- [];
       let _, active = CE.poll exec (state157 ()) in
       (active, CE.polling exec, H157.entries h)
     in
     run [ oauthm157 "browser" ] "browser"
     = (false, false, [ "ocancel:acme:con_1" ])
     && run [ cmdm157 "run" ] "run"
        = (false, false, [ "ccancel:acme:con_cmd" ]));
  check "D157 poll not-found retry expiry and other error"
    (let run ~now status_res =
       let h = H157.make [ anthropic157 [] ] in
       let exec = H157.exec h in
       let state =
         CE.handle exec
           (state157 ~view:oauth_view157 ())
           (Tui_app.Connect_method_selected ("anthropic", "browser"))
       in
       h.log <- [];
       h.now <- now;
       h.oauth_status_res <- status_res;
       let state, active = CE.poll exec state in
       (active, CE.polling exec, state.Tui_app.toast, H157.entries h)
     in
     run ~now:1999 (Error "IntegrationNotFound")
     = (true, true, None, [ "ostatus:anthropic:con_1" ])
     && run ~now:2000 (Error "IntegrationNotFound")
        = ( false, false, Some "IntegrationNotFound",
            [ "ostatus:anthropic:con_1"; "ocancel:anthropic:con_1" ] )
     && run ~now:1000 (Error "socket reset")
        = ( false, false, Some "socket reset",
            [ "ostatus:anthropic:con_1"; "ocancel:anthropic:con_1" ] ));
  check "D157 oauth complete idle noop error keeps pending"
    (let h = H157.make [ anthropic157 [] ] in
     let exec = H157.exec h in
     let idle =
       CE.handle exec
         (state157 ~view:oauth_view157 ())
         (Tui_app.Connect_oauth_complete ("anthropic", "x"))
     in
     let idle_ok = idle.Tui_app.toast = None && H157.entries h = [] in
     h.oauth_res <- Ok (attempt157 ~mode:"code" ());
     let state =
       CE.handle exec
         (state157 ~view:oauth_view157 ())
         (Tui_app.Connect_method_selected ("anthropic", "browser"))
     in
     h.complete_res <- Error "bad code";
     let state =
       CE.handle exec state
         (Tui_app.Connect_oauth_complete ("anthropic", "000"))
     in
     idle_ok && CE.polling exec && state.Tui_app.toast = None
     &&
     match state.Tui_app.connect_view with
     | Some (Tui_app.Connect_oauth_code (prompt, _)) ->
         prompt.cp_error = Some "bad code"
     | _ -> false);
  check "D157 open url form ok error opened or quirk"
    (let run opened result =
       let h = H157.make [] in
       let exec = H157.exec h in
       h.open_res <- result;
       let state =
         CE.handle exec
           (state157 ~view:(form_view157 opened) ())
           (Tui_app.Connect_oauth_open "https://x")
       in
       match state.Tui_app.connect_view with
       | Some (Tui_app.Connect_form form) ->
           (form.cf_opened, form.cf_opening, state.Tui_app.toast)
       | _ -> (false, true, Some "wrong view")
     in
     run false (Ok ()) = (true, false, None)
     && run false (Error "no browser") = (false, false, None)
     && run true (Error "no browser") = (true, false, None));
  check "D157 open url accounts ok error raw toast"
    (let run result =
       let integration = anthropic157 [ cred157 "a" "A" ] in
       let h = H157.make [ integration ] in
       let exec = H157.exec h in
       h.open_res <- result;
       let state =
         Tui_app.open_connect_accounts
           (state157 ~integrations:[ integration ] ())
           integration
       in
       let state =
         CE.handle exec state (Tui_app.Connect_oauth_open "https://x")
       in
       ( state.Tui_app.toast,
         match state.Tui_app.connect_view with
         | Some (Tui_app.Connect_accounts view) ->
             view.integration_id = "anthropic"
         | _ -> false )
     in
     run (Ok ()) = (None, true)
     && run (Error "raw failure") = (Some "raw failure", true));
  check "D157 open url other view generic error toast"
    (let run result =
       let h = H157.make [] in
       let exec = H157.exec h in
       h.open_res <- result;
       let state =
         CE.handle exec
           (state157 ~view:oauth_view157 ())
           (Tui_app.Connect_oauth_open "https://x")
       in
       state.Tui_app.toast
     in
     run (Ok ()) = None
     && run (Error "raw failure")
        = Some
            "Could not open the browser. Copy the URL and continue manually.");
  check "D157 copy ok and failure toasts"
    (let run result =
       let h = H157.make [] in
       let exec = H157.exec h in
       h.copy_res <- result;
       let state =
         CE.handle exec (state157 ()) (Tui_app.Connect_oauth_copy "CODE")
       in
       (state.Tui_app.toast, H157.entries h)
     in
     run true = (Some "Copied to clipboard", [ "copy:CODE" ])
     && run false
        = (Some "Failed to copy to clipboard", [ "copy:CODE" ]));
  check "D157 activate known unknown error"
    (let integration = anthropic157 [ cred157 "a" "A" ] in
     let run credential_id result =
       let h = H157.make [ integration ] in
       let exec = H157.exec h in
       h.activate_res <- result;
       let state =
         CE.handle exec
           (state157 ~view:oauth_view157 ())
           (Tui_app.Connect_account_activate credential_id)
       in
       ( state.Tui_app.toast,
         List.map (fun i -> i.Connect.id) state.Tui_app.integrations,
         match state.Tui_app.connect_view with
         | Some (Tui_app.Connect_accounts view) ->
             "accounts:" ^ view.integration_id
         | Some (Tui_app.Connect_oauth _) -> "oauth"
         | _ -> "other" )
     in
     run "a" (Ok ()) = (None, [ "anthropic" ], "accounts:anthropic")
     && run "ghost" (Ok ()) = (None, [ "anthropic" ], "oauth")
     && run "a" (Error "cannot") = (Some "cannot", [], "oauth"));
  check "D157 rename ok known unknown refresh"
    (let integration = anthropic157 [ cred157 "a" "A" ] in
     let run credential_id =
       let h = H157.make [ integration ] in
       let exec = H157.exec h in
       let state =
         CE.handle exec
           (state157 ~view:oauth_view157 ())
           (Tui_app.Connect_account_rename (credential_id, "Alice"))
       in
       ( H157.entries h,
         List.map (fun i -> i.Connect.id) state.Tui_app.integrations,
         match state.Tui_app.connect_view with
         | Some (Tui_app.Connect_accounts view) ->
             "accounts:" ^ view.integration_id
         | Some (Tui_app.Connect_oauth _) -> "oauth"
         | _ -> "other" )
     in
     run "a"
     = ([ "rename:a:Alice" ], [ "anthropic" ], "accounts:anthropic")
     && run "ghost"
        = ([ "rename:ghost:Alice" ], [ "anthropic" ], "oauth"));
  check "D157 rename error reopens editor byte cursor"
    (let integration = anthropic157 [ cred157 "a" "A" ] in
     let run credential_id =
       let h = H157.make [ integration ] in
       let exec = H157.exec h in
       h.rename_res <- Error "rename failed";
       let state =
         CE.handle exec
           (state157 ~view:oauth_view157 ())
           (Tui_app.Connect_account_rename (credential_id, "h\xc3\xa9llo"))
       in
       ( state.Tui_app.toast,
         match state.Tui_app.connect_view with
         | Some (Tui_app.Connect_rename_account view) ->
             (view.integration_id, view.credential_id, view.text,
              view.cursor)
         | Some (Tui_app.Connect_oauth _) -> ("oauth", "", "", -1)
         | _ -> ("other", "", "", -1) )
     in
     run "a"
     = ( Some "rename failed",
         ("anthropic", "a", "h\xc3\xa9llo", 6) )
     && run "ghost"
        = (Some "rename failed", ("oauth", "", "", -1)));
  check "D157 delete sole plain and identity toasts"
    (let run connection =
       let integration = anthropic157 [ connection ] in
       let h = H157.make [ integration ] in
       let exec = H157.exec h in
       let state =
         CE.handle exec
           (state157 ~view:oauth_view157 ())
           (Tui_app.Connect_account_delete "a")
       in
       ( state.Tui_app.toast,
         state.Tui_app.connect_view = None,
         List.map (fun i -> i.Connect.id) state.Tui_app.integrations,
         H157.entries h )
     in
     run (cred157 "a" "A")
     = (Some "Disconnected Anthropic", true, [ "anthropic" ], [ "remove:a" ])
     && run (cred157 ~identity:"bob@x" "a" "A")
        = ( Some "Signed out of bob@x everywhere", true,
            [ "anthropic" ], [ "remove:a" ] ));
  check "D157 delete many reopens unknown blank toast"
    (let integration =
       anthropic157 [ cred157 "a" "A"; cred157 "b" "B" ]
     in
     let h = H157.make [ integration ] in
     let exec = H157.exec h in
     let state =
       CE.handle exec
         (state157 ~view:oauth_view157 ())
         (Tui_app.Connect_account_delete "a")
     in
     let many =
       state.Tui_app.toast = None
       &&
       match state.Tui_app.connect_view with
       | Some (Tui_app.Connect_accounts view) ->
           view.integration_id = "anthropic"
       | _ -> false
     in
     let h = H157.make [ integration ] in
     let exec = H157.exec h in
     let state =
       CE.handle exec
         (state157 ~view:oauth_view157 ())
         (Tui_app.Connect_account_delete "ghost")
     in
     many && state.Tui_app.toast = Some "Disconnected "
     && state.Tui_app.connect_view = None);
  check "D157 delete error known reopens unknown toast only"
    (let integration =
       anthropic157 [ cred157 "a" "A"; cred157 "b" "B" ]
     in
     let run credential_id =
       let h = H157.make [ integration ] in
       let exec = H157.exec h in
       h.remove_res <- Error "delete failed";
       let state =
         CE.handle exec
           (state157 ~view:oauth_view157 ())
           (Tui_app.Connect_account_delete credential_id)
       in
       ( state.Tui_app.toast,
         match state.Tui_app.connect_view with
         | Some (Tui_app.Connect_accounts view) ->
             "accounts:" ^ view.integration_id
         | Some (Tui_app.Connect_oauth _) -> "oauth"
         | _ -> "other" )
     in
     run "a" = (Some "delete failed", "accounts:anthropic")
     && run "ghost" = (Some "delete failed", "oauth"));
  check "D157 form answer forwarded selected answer none"
    (let h =
       H157.make
         [ integ157 "mix" "Mix" [ extm157 "ext"; oauthm157 "browser" ] [] ]
     in
     let exec = H157.exec h in
     let _ =
       CE.handle exec (state157 ())
         (Tui_app.Connect_form_answer
            ("mix", "ext", [ ("setup", Json.Bool true) ]))
     in
     let _ =
       CE.handle exec
         (state157 ~view:oauth_view157 ())
         (Tui_app.Connect_method_selected ("mix", "browser"))
     in
     H157.entries h
     = [
         "ext:mix:ext:some[setup=true]";
         "oauth:mix:browser:none:label=none";
       ]);
  check "D157 connected label prefix suppressed plain label shown"
    (let run label =
       let h =
         H157.make [ integ157 "mix" "Mix" [ extm157 "ext" ] [] ]
       in
       let exec = H157.exec h in
       h.ext_hook <-
         (fun () ->
           h.integrations <-
             [
               integ157 "mix" "Mix" [ extm157 "ext" ]
                 [ cred157 "new" label ];
             ]);
       let state =
         CE.handle exec (state157 ())
           (Tui_app.Connect_method_selected ("mix", "ext"))
       in
       state.Tui_app.toast
     in
     run "Mix Pro" = Some "Connected Mix"
     && run "bob@x" = Some "Connected Mix as bob@x"
     && run "Mi" = Some "Connected Mix as Mi");
  check "D157 missing start captures nothing existing counts added"
    (let h = H157.make [] in
     let exec = H157.exec h in
     let state =
       CE.handle exec
         (state157 ~view:oauth_view157 ())
         (Tui_app.Connect_method_selected ("anthropic", "browser"))
     in
     h.integrations <- [ anthropic157 [ cred157 "a" "bob@x" ] ];
     h.oauth_status_res <- Ok Auth_login.Complete;
     let state, active = CE.poll exec state in
     not active
     && state.Tui_app.toast = Some "Connected Anthropic as bob@x");
  check "D157 poll closed code cancels command wrong view noop"
    (let h = H157.make [ anthropic157 [] ] in
     let exec = H157.exec h in
     h.oauth_res <- Ok (attempt157 ~mode:"code" ());
     let _ =
       CE.handle exec
         (state157 ~view:oauth_view157 ())
         (Tui_app.Connect_method_selected ("anthropic", "browser"))
     in
     h.log <- [];
     let _, active = CE.poll exec (state157 ()) in
     let code_cancelled =
       not active && not (CE.polling exec)
       && H157.entries h = [ "ocancel:anthropic:con_1" ]
     in
     let h =
       H157.make [ integ157 "acme" "Acme" [ cmdm157 "run" ] [] ]
     in
     let exec = H157.exec h in
     let _ =
       CE.handle exec
         (state157 ~view:command_view157 ())
         (Tui_app.Connect_method_selected ("acme", "run"))
     in
     h.cmd_status_res <- Ok (Auth_login.Command_pending (Some "out"));
     let state, active = CE.poll exec (state157 ~view:oauth_view157 ()) in
     code_cancelled && active && CE.polling exec
     &&
     match state.Tui_app.connect_view with
     | Some (Tui_app.Connect_oauth view) -> view.attempt = None
     | _ -> false);
  (* D158: Qr encode/render/internals boundary (zero refs in
     slice_a before this face; codemode faces skipped per muse
     89656). Byte-mode level-L encoder; golden hello rows and
     version-40 limit already in test_qr, not repeated here. *)
  let contains158 haystack needle =
    let rec go i =
      i + String.length needle <= String.length haystack
      && (String.sub haystack i (String.length needle) = needle
          || go (i + 1))
    in
    go 0
  in
  let dark158 modules =
    let n = ref 0 in
    Array.iter (Array.iter (fun c -> if c then incr n)) modules;
    !n
  in
  let size158 text = Array.length (Qr.encode text) in
  check "D158 ecc and block tables shape endpoints"
    (Array.length Qr.ecc_per_block = 40
     && Array.length Qr.blocks = 40
     && Qr.ecc_per_block.(0) = 7 && Qr.blocks.(0) = 1
     && Qr.ecc_per_block.(5) = 18 && Qr.blocks.(5) = 2
     && Qr.ecc_per_block.(39) = 30 && Qr.blocks.(39) = 25);
  check "D158 raw modules and data capacity spots"
    (Qr.raw_modules 1 = 208 && Qr.data_capacity 1 = 19
     && Qr.raw_modules 2 = 359 && Qr.data_capacity 2 = 34
     && Qr.data_capacity 6 = 136 && Qr.data_capacity 7 = 156
     && Qr.data_capacity 10 = 274 && Qr.data_capacity 40 = 2956
     && Qr.raw_modules 40 = 29648);
  check "D158 alignment positions v1 v2 v7 v32 v40"
    (Qr.alignment_positions 1 21 = []
     && Qr.alignment_positions 2 25 = [ 6; 18 ]
     && Qr.alignment_positions 7 45 = [ 6; 22; 38 ]
     && Qr.alignment_positions 32 145 = [ 6; 34; 60; 86; 112; 138 ]
     && Qr.alignment_positions 40 177 = [ 6; 30; 58; 86; 114; 142; 170 ]);
  check "D158 mask predicates seven point vectors"
    (let points = [ (0, 0); (1, 0); (0, 1); (2, 3); (3, 3); (2, 0); (1, 2) ] in
     Array.to_list
       (Array.map
          (fun mask -> List.map (fun (x, y) -> mask x y) points)
          Qr.masks)
     = [
         [ true; false; false; false; true; true; false ];
         [ true; true; false; false; false; true; true ];
         [ true; false; true; false; true; false; false ];
         [ true; false; false; false; true; false; true ];
         [ true; true; true; false; true; true; false ];
         [ true; true; true; true; false; true; false ];
         [ true; true; true; true; false; true; true ];
         [ true; false; false; false; true; true; false ];
       ]);
  check "D158 bch format and version bit patterns"
    (Qr.bch ((1 lsl 3) lor 0) 10 0x537 lxor 0x5412 = 0x77c4
     && Qr.bch ((1 lsl 3) lor 7) 10 0x537 lxor 0x5412 = 0x6976
     && Qr.bch 7 12 0x1f25 = 0x7c94);
  check "D158 gf multiply reduction identity zero commute"
    (Qr.multiply 2 128 = 29 && Qr.multiply 255 255 = 226
     && Qr.multiply 0 5 = 0 && Qr.multiply 5 0 = 0
     && Qr.multiply 1 200 = 200 && Qr.multiply 200 1 = 200
     && Qr.multiply 53 201 = Qr.multiply 201 53);
  check "D158 reed solomon divisor degree seven one zero"
    (Array.to_list (Qr.reed_solomon_divisor 7)
     = [ 127; 122; 154; 164; 11; 68; 117 ]
     && Qr.reed_solomon_divisor 1 = [| 1 |]
     &&
     match Qr.reed_solomon_divisor 0 with
     | _ -> false
     | exception Invalid_argument _ -> true);
  check "D158 reed solomon remainder known and zero data"
    (Array.to_list
       (Qr.reed_solomon_remainder [ 0x40; 0x00 ]
          (Qr.reed_solomon_divisor 7))
     = [ 125; 139; 100; 74; 206; 104; 62 ]
     && Qr.reed_solomon_remainder [ 0; 0; 0 ] (Qr.reed_solomon_divisor 7)
        = Array.make 7 0
     && Qr.reed_solomon_remainder [] (Qr.reed_solomon_divisor 7)
        = Array.make 7 0);
  check "D158 data codewords empty v1 exact pads"
    (Qr.data_codewords "" 1
     = [
         0x40; 0x00; 0xec; 0x11; 0xec; 0x11; 0xec; 0x11; 0xec; 0x11;
         0xec; 0x11; 0xec; 0x11; 0xec; 0x11; 0xec; 0x11; 0xec;
       ]);
  check "D158 data codewords byte packing and v10 header"
    (List.filteri (fun i _ -> i < 5) (Qr.data_codewords "A" 1)
     = [ 0x40; 0x14; 0x10; 0xec; 0x11 ]
     && List.filteri (fun i _ -> i < 5) (Qr.data_codewords "" 10)
        = [ 0x40; 0x00; 0x00; 0xec; 0x11 ]
     && List.filteri (fun i _ -> i < 6) (Qr.data_codewords "A" 10)
        = [ 0x40; 0x00; 0x14; 0x10; 0xec; 0x11 ]
     && List.length (Qr.data_codewords "" 10) = 274);
  check "D158 data codewords exact capacity over raises"
    (let data = Qr.data_codewords (String.make 17 'a') 1 in
     List.length data = 19 && List.nth data 18 = 0x10
     &&
     match Qr.data_codewords (String.make 18 'a') 1 with
     | _ -> false
     | exception Invalid_argument _ -> true);
  check "D158 add error correction lengths single block prefix"
    (let data = Qr.data_codewords "" 1 in
     let coded = Qr.add_error_correction data 1 in
     List.length coded = 26
     && List.filteri (fun i _ -> i < 19) coded = data
     && List.length (Qr.add_error_correction (Qr.data_codewords "" 6) 6)
        = 172
     && List.length (Qr.add_error_correction (Qr.data_codewords "" 40) 40)
        = 3706);
  check "D158 add error correction extra ignored short raises"
    (let coded = Qr.add_error_correction (List.init 20 (fun i -> i)) 1 in
     List.length coded = 26 && List.hd coded = 0
     && List.nth coded 18 = 18
     &&
     match Qr.add_error_correction [ 1; 2 ] 1 with
     | _ -> false
     | exception Invalid_argument _ -> true);
  check "D158 encode empty accepted v1 dark count"
    (let modules = Qr.encode "" in
     Array.length modules = 21
     && Array.for_all (fun row -> Array.length row = 21) modules
     && dark158 modules = 236);
  check "D158 version thresholds at capacity edges"
    (size158 (String.make 17 'a') = 21
     && size158 (String.make 18 'a') = 25
     && size158 (String.make 32 'a') = 25
     && size158 (String.make 33 'a') = 29
     && size158 (String.make 53 'a') = 29
     && size158 (String.make 54 'a') = 33
     && size158 (String.make 134 'a') = 41
     && size158 (String.make 135 'a') = 45
     && size158 (String.make 271 'a') = 57
     && size158 (String.make 272 'a') = 61);
  check "D158 finder separator timing dark module"
    (let m = Qr.encode "" in
     m.(0).(0) && m.(0).(20) && m.(20).(0) && m.(3).(3)
     && not m.(1).(1)
     && List.init 8 (fun x -> m.(7).(x)) = List.init 8 (fun _ -> false)
     && List.init 8 (fun y -> m.(y).(7)) = List.init 8 (fun _ -> false)
     && List.init 5 (fun i -> m.(6).(8 + i))
        = [ true; false; true; false; true ]
     && m.(13).(8));
  check "D158 format copies agree mask zero chosen empty"
    (let m = Qr.encode "" in
     let bit1 i =
       if i < 6 then m.(i).(8)
       else if i = 6 then m.(7).(8)
       else if i = 7 then m.(8).(8)
       else if i = 8 then m.(8).(7)
       else m.(8).(14 - i)
     in
     let bit2 i = if i < 8 then m.(8).(20 - i) else m.(6 + i).(8) in
     let value f =
       let r = ref 0 in
       for i = 0 to 14 do
         if f i then r := !r lor (1 lsl i)
       done;
       !r
     in
     value bit1 = 0x77c4 && value bit2 = 0x77c4);
  check "D158 alignment pattern drawn v2"
    (let m = Qr.encode (String.make 18 'a') in
     Array.length m = 25 && m.(18).(18) && not m.(17).(18) && m.(16).(16)
     && m.(20).(20));
  check "D158 version info bits v7 transposed copies"
    (let m = Qr.encode (String.make 135 'a') in
     let bits = ref 0 in
     for i = 0 to 17 do
       if m.(i / 3).(34 + (i mod 3)) then bits := !bits lor (1 lsl i)
     done;
     Array.length m = 45 && !bits = 0x7c94
     &&
     let ok = ref true in
     for i = 0 to 17 do
       if m.(i / 3).(34 + (i mod 3)) <> m.(34 + (i mod 3)).(i / 3) then
         ok := false
     done;
     !ok);
  check "D158 encode deterministic case space sensitive"
    (Qr.encode "hello" = Qr.encode "hello"
     && Qr.encode "hello" <> Qr.encode "hellp"
     && Qr.encode "hello" <> Qr.encode "Hello"
     && Qr.encode "hello" <> Qr.encode "hello ");
  check "D158 utf8 and nul counted as bytes"
    (size158 (String.concat "" (List.init 8 (fun _ -> "\xc3\xa9"))) = 21
     && size158 (String.concat "" (List.init 9 (fun _ -> "\xc3\xa9"))) = 25
     && size158 "\x00" = 21 && Qr.encode "\x00" <> Qr.encode "");
  check "D158 too long message counts bytes"
    ((match
        Qr.encode
          (String.concat "" (List.init 2000 (fun _ -> "\xc3\xa9")))
      with
      | _ -> false
      | exception Invalid_argument message ->
          message = "Text is too long for a QR Code: 4000 bytes")
     &&
     match Qr.encode (String.make 3000 'a') with
     | _ -> false
     | exception Invalid_argument message ->
         message = "Text is too long for a QR Code: 3000 bytes");
  check "D158 line penalty runs alternating empty"
    (Qr.line_penalty (Array.make 21 false) = 19
     && Qr.line_penalty (Array.make 21 true) = 19
     && Qr.line_penalty (Array.init 21 (fun i -> i mod 2 = 0)) = 0
     && Qr.line_penalty [| true; true; true; true; true; false |] = 3
     && Qr.line_penalty [||] = 0
     && Qr.line_penalty [| true |] = 0
     && Qr.line_penalty [| false |] = 0);
  check "D158 penalty uniform matrix and empty encode"
    (Qr.penalty (Array.make_matrix 21 21 false) = 2088
     && Qr.penalty (Array.make_matrix 21 21 true) = 2088
     && Qr.penalty (Qr.encode "") = 1076);
  check "D158 escape attribute set quote untouched redoubled"
    (Qr.escape_attribute "a&\"<>b'c" = "a&amp;&quot;&lt;&gt;b'c"
     && Qr.escape_attribute "&lt;" = "&amp;lt;"
     && Qr.escape_attribute "" = ""
     && Qr.escape_attribute "plain-1_2" = "plain-1_2");
  check "D158 add border zero copy geometry rect crop empty"
    (let m = Qr.encode "" in
     let copy = Qr.add_border m 0 in
     let bordered = Qr.add_border m 2 in
     let rect =
       Qr.add_border [| [| true; false; true |]; [| false; true; false |] |] 1
     in
     let empty = Qr.add_border [||] 1 in
     copy = m && not (copy == m)
     && Array.length bordered = 25 && not bordered.(0).(0)
     && bordered.(2).(2) = m.(0).(0)
     && Array.length rect = 4 && Array.length rect.(0) = 4
     && rect.(1).(1) && not rect.(1).(3)
     && Array.length empty = 2 && not empty.(0).(0));
  check "D158 negative border silently crops"
    (Array.length (Qr.add_border (Qr.encode "") (-1)) = 19
     && contains158 (Qr.render_svg ~border:(-1) "") "viewBox=\"0 0 190 190\""
     && List.length
          (String.split_on_char '\n'
             (Qr.render_unicode_compact ~border:(-1) ""))
        = 10);
  check "D158 svg defaults border one colors suffix"
    (let svg = Qr.render_svg "hello" in
     contains158 svg "viewBox=\"0 0 230 230\""
     && contains158 svg "<rect fill=\"white\" width=\"230\" height=\"230\"/>"
     && contains158 svg "<path fill=\"black\" d=\"M10,10h10v10h-10z"
     && String.sub svg (String.length svg - 7) 7 = "></svg>");
  check "D158 svg border zero path count equals dark"
    (let svg = Qr.render_svg ~border:0 "" in
     let count = ref 0 in
     String.iter (fun c -> if c = 'M' then incr count) svg;
     contains158 svg "viewBox=\"0 0 210 210\""
     && contains158 svg "d=\"M0,0h10v10h-10z"
     && !count = dark158 (Qr.encode ""));
  check "D158 svg colors escaped in attributes"
    (let svg =
       Qr.render_svg ~border:0 ~black_color:"a\"b&c" ~white_color:"<w>" ""
     in
     contains158 svg "<rect fill=\"&lt;w&gt;\""
     && contains158 svg "<path fill=\"a&quot;b&amp;c\"");
  check "D158 unicode defaults lines width no trailing newline"
    (let text = Qr.render_unicode_compact "hello" in
     let lines = String.split_on_char '\n' text in
     let chars line =
       let n = ref 0 in
       String.iter
         (fun c -> if Char.code c land 0xc0 <> 0x80 then incr n)
         line;
       !n
     in
     List.length lines = 12
     && List.for_all (fun line -> chars line = 23) lines
     && text.[String.length text - 1] <> '\n');
  check "D158 unicode border zero first line exact"
    (let lines =
       String.split_on_char '\n' (Qr.render_unicode_compact ~border:0 "hello")
     in
     List.length lines = 11
     && List.hd lines
        = " \u{2584}\u{2584}\u{2584}\u{2584}\u{2584} \
           \u{2588}\u{2580} \u{2588} \u{2584}\u{2588} \
           \u{2584}\u{2584}\u{2584}\u{2584}\u{2584} ");
  check "D158 unicode last odd row background pairing"
    (let lines =
       String.split_on_char '\n' (Qr.render_unicode_compact ~border:0 "")
     in
     let last = List.nth lines 10 in
     List.length lines = 11
     && not (contains158 last "\u{2588}")
     && not (contains158 last "\u{2584}"));
  check "D158 draw format recording calls dark module last"
    (let acc = ref [] in
     Qr.draw_format 0 21 (fun x y dark -> acc := (x, y, dark) :: !acc);
     let calls = List.rev !acc in
     List.length calls = 31
     && List.hd calls = (8, 0, false)
     && List.nth calls 30 = (8, 13, true)
     && List.length (List.filter (fun (_, _, dark) -> dark) calls) = 19);
  check "D158 draw codewords placement and reserved skip"
    (let modules = Array.make_matrix 21 21 false in
     let reserved = Array.make_matrix 21 21 false in
     Qr.draw_codewords modules reserved [ 0x80 ];
     let first = modules.(20).(20) && not modules.(20).(19) in
     let modules = Array.make_matrix 21 21 false in
     let reserved = Array.make_matrix 21 21 false in
     reserved.(20).(20) <- true;
     Qr.draw_codewords modules reserved [ 0x80 ];
     first && not modules.(20).(20) && modules.(20).(19));
  check "D158 encode sizes square monotonic spots"
    (List.map (fun n -> size158 (String.make n 'x'))
       [ 0; 18; 33; 54; 79; 107; 135; 155; 193; 231; 272 ]
     = [ 21; 25; 29; 33; 37; 41; 45; 49; 53; 57; 61 ]);
  (* D159: Mcp_skill parse/ids/address/registry boundary (zero
     refs in slice_a before this face; codemode faces skipped
     per muse 89656). *)
  let file159 uri digest : Mcp.skill_file_entry = { uri; digest; size = 0 } in
  let fm159 name description =
    Json.Object
      [ ("name", Json.String name); ("description", Json.String description) ]
  in
  let entry159 ?(frontmatter = fm159 "foo" "does foo") uri resources :
      Mcp.skill =
    { uri; frontmatter; resources; raw = Json.Null }
  in
  let root159 = "skill://srv/foo/" in
  let std159 ?frontmatter ?(extra = []) () =
    entry159 ?frontmatter (root159 ^ "SKILL.md")
      (`Files
        (file159 (root159 ^ "SKILL.md") "d-manifest"
         :: file159 (root159 ^ "notes.txt") "d-notes"
         :: file159 (root159 ^ "sub/deep.md") "d-deep"
         :: extra))
  in
  let served159 = function
    | Mcp_skill.Served skill -> Some skill
    | Mcp_skill.Rejected _ -> None
  in
  let rejected159 = function
    | Mcp_skill.Rejected { server; uri; reason } -> Some (server, uri, reason)
    | Mcp_skill.Served _ -> None
  in
  check "D159 parse file path safe forms"
    (Mcp_skill.parse_file_path "a/b.txt" = Some "a/b.txt"
     && Mcp_skill.parse_file_path "a b.txt" = Some "a b.txt"
     && Mcp_skill.parse_file_path "SKILL.md" = Some "SKILL.md"
     && Mcp_skill.parse_file_path "%41.txt" = Some "%41.txt");
  check "D159 parse file path unsafe forms"
    (List.for_all
       (fun value -> Mcp_skill.parse_file_path value = None)
       [ ""; "../x"; "a/../b"; "a/./b"; "a//b"; "/abs"; "a\\b"; "a?b";
         "a#b"; "http://x"; "C:/x"; "%2e%2e/x"; "%zz"; "a/" ]);
  check "D159 dynamic entry rejected"
    (rejected159
       (Mcp_skill.parse_entry ~server:"srv"
          (entry159 (root159 ^ "SKILL.md") `Dynamic))
     = Some ("srv", root159 ^ "SKILL.md", Mcp_skill.Dynamic));
  check "D159 no manifest rejected"
    (rejected159
       (Mcp_skill.parse_entry ~server:"srv"
          (entry159 (root159 ^ "SKILL.md")
             (`Files [ file159 (root159 ^ "notes.txt") "d1" ])))
     = Some ("srv", root159 ^ "SKILL.md", Mcp_skill.No_manifest)
     && rejected159
          (Mcp_skill.parse_entry ~server:"srv"
             (entry159 (root159 ^ "SKILL.md") (`Files [])))
        = Some ("srv", root159 ^ "SKILL.md", Mcp_skill.No_manifest));
  check "D159 manifest outside root does not count"
    (rejected159
       (Mcp_skill.parse_entry ~server:"srv"
          (entry159 (root159 ^ "SKILL.md")
             (`Files
               [ file159 "skill://srv/other/SKILL.md" "d1";
                 file159 (root159 ^ "notes.txt") "d2" ])))
     = Some ("srv", root159 ^ "SKILL.md", Mcp_skill.No_manifest));
  check "D159 served fields files exclude manifest keep order"
    (match served159 (Mcp_skill.parse_entry ~server:"srv" (std159 ())) with
     | Some skill ->
         skill.Mcp_skill.server = "srv" && skill.name = "foo"
         && skill.description = "does foo"
         && skill.manifest = "d-manifest"
         && skill.files
            = [ ("notes.txt", "d-notes"); ("sub/deep.md", "d-deep") ]
     | None -> false);
  check "D159 outside and unsafe files dropped"
    (match
       served159
         (Mcp_skill.parse_entry ~server:"srv"
            (std159
               ~extra:
                 [ file159 "skill://srv/other/x.txt" "d-out";
                   file159 (root159 ^ "../escape.txt") "d-esc";
                   file159 (root159 ^ "bad?query") "d-q";
                   file159 root159 "d-root" ]
               ()))
     with
     | Some skill ->
         skill.files
         = [ ("notes.txt", "d-notes"); ("sub/deep.md", "d-deep") ]
     | None -> false);
  check "D159 frontmatter missing or mistyped blanks name description"
    (let blank frontmatter =
       match
         served159
           (Mcp_skill.parse_entry ~server:"srv" (std159 ~frontmatter ()))
       with
       | Some skill -> skill.name = "" && skill.description = ""
       | None -> false
     in
     blank Json.Null
     && blank (Json.Object [ ("name", Json.Number "3") ])
     && blank (Json.String "foo"));
  check "D159 duplicate manifest first digest wins both excluded"
    (match
       served159
         (Mcp_skill.parse_entry ~server:"srv"
            (entry159 (root159 ^ "SKILL.md")
               (`Files
                 [ file159 (root159 ^ "SKILL.md") "d-first";
                   file159 (root159 ^ "SKILL.md") "d-second";
                   file159 (root159 ^ "a.txt") "d-a" ])))
     with
     | Some skill ->
         skill.manifest = "d-first" && skill.files = [ ("a.txt", "d-a") ]
     | None -> false);
  check "D159 version shape deterministic resource order free"
    (let version_of entry =
       match served159 (Mcp_skill.parse_entry ~server:"srv" entry) with
       | Some skill -> skill.version
       | None -> ""
     in
     let forward = version_of (std159 ()) in
     let reversed =
       version_of
         (entry159 (root159 ^ "SKILL.md")
            (`Files
              [ file159 (root159 ^ "sub/deep.md") "d-deep";
                file159 (root159 ^ "notes.txt") "d-notes";
                file159 (root159 ^ "SKILL.md") "d-manifest" ]))
     in
     String.length forward = 71
     && String.sub forward 0 7 = "sha256:"
     && forward = reversed && forward = version_of (std159 ()));
  check "D159 version moves with digest server and unlisted resource"
    (let version_of server entry =
       match served159 (Mcp_skill.parse_entry ~server entry) with
       | Some skill -> skill.version
       | None -> ""
     in
     let base = version_of "srv" (std159 ()) in
     base <> version_of "other" (std159 ())
     && base
        <> version_of "srv"
             (std159 ~extra:[ file159 "skill://elsewhere/x" "d-x" ] ())
     && base
        <> version_of "srv"
             (entry159 (root159 ^ "SKILL.md")
                (`Files [ file159 (root159 ^ "SKILL.md") "d-changed" ])));
  check "D159 accept partitions preserving order"
    (let accepted, rejected =
       Mcp_skill.accept
         [ ("srv", std159 ());
           ("srv", entry159 "skill://srv/dyn/SKILL.md" `Dynamic);
           ( "srv",
             entry159 "skill://srv/bar/SKILL.md"
               (`Files
                 [ file159 "skill://srv/bar/SKILL.md" "d-bar" ]) );
           ("srv", entry159 "skill://srv/none/SKILL.md" (`Files [])) ]
     in
     List.map (fun skill -> skill.Mcp_skill.name) accepted = [ "foo"; "foo" ]
     && rejected
        = [ ("srv", "skill://srv/dyn/SKILL.md", Mcp_skill.Dynamic);
            ("srv", "skill://srv/none/SKILL.md", Mcp_skill.No_manifest) ]);
  check "D159 label encodes separators only"
    (Mcp_skill.label "uber/gateway" = "uber%2Fgateway"
     && Mcp_skill.label "a\\b" = "a%5Cb"
     && Mcp_skill.label "a/b\\c/d" = "a%2Fb%5Cc%2Fd"
     && Mcp_skill.label "plain-name_1" = "plain-name_1"
     && Mcp_skill.label "" = "");
  check "D159 path segments scheme and manifest stripping"
    (Mcp_skill.path_segments "skill://srv/foo/SKILL.md" = [ "srv"; "foo" ]
     && Mcp_skill.path_segments "foo/bar" = [ "foo"; "bar" ]
     && Mcp_skill.path_segments "foo/SKILL.md" = [ "foo" ]
     && Mcp_skill.path_segments "SKILL.md" = [ "SKILL.md" ]
     && Mcp_skill.path_segments "a://h/x/y.txt" = [ "h"; "x"; "y.txt" ]);
  let named159 server uri name =
    match
      served159
        (Mcp_skill.parse_entry ~server
           (entry159 ~frontmatter:(fm159 name "d") uri
              (`Files
                [ file159
                    (String.sub uri 0 (String.length uri - 8) ^ "SKILL.md")
                    "d-m" ])))
    with
    | Some skill -> skill
    | None -> failwith "D159 named159 fixture"
  in
  check "D159 ids unique name and encoded server"
    (List.map snd
       (Mcp_skill.ids
          [ named159 "uber/gw" "skill://h/foo/SKILL.md" "foo";
            named159 "srv" "skill://h/bar/SKILL.md" "bar" ])
     = [ "uber%2Fgw:foo"; "srv:bar" ]);
  check "D159 ids same name told apart by trailing segments"
    (List.map snd
       (Mcp_skill.ids
          [ named159 "srv" "skill://h/a/foo/SKILL.md" "foo";
            named159 "srv" "skill://h/b/foo/SKILL.md" "foo" ])
     = [ "srv:a.foo"; "srv:b.foo" ]
     && List.map snd
          (Mcp_skill.ids
             [ named159 "srv" "skill://h/a/x/foo/SKILL.md" "foo";
               named159 "srv" "skill://h/b/x/foo/SKILL.md" "foo" ])
        = [ "srv:a.x.foo"; "srv:b.x.foo" ]);
  check "D159 ids identical paths fall back to uri hash"
    (let uri = "skill://h/foo/SKILL.md" in
     List.map snd
       (Mcp_skill.ids [ named159 "srv" uri "foo"; named159 "srv" uri "foo" ])
     = [ "srv:h.foo."
         ^ String.sub (Provider_bedrock.sha256_hex uri) 0 8;
         "srv:h.foo."
         ^ String.sub (Provider_bedrock.sha256_hex uri) 0 8 ]);
  check "D159 ids same name different servers do not collide"
    (List.map snd
       (Mcp_skill.ids
          [ named159 "one" "skill://h/foo/SKILL.md" "foo";
            named159 "two" "skill://h/foo/SKILL.md" "foo" ])
     = [ "one:foo"; "two:foo" ]);
  check "D159 address valid forms"
    (Mcp_skill.address "srv:skill://h/foo/SKILL.md"
     = Some ("srv", "skill://h/foo/SKILL.md")
     && Mcp_skill.address "uber%2Fgw:a+b-c.d://h/SKILL.md"
        = Some ("uber%2Fgw", "a+b-c.d://h/SKILL.md")
     && Mcp_skill.address "srv:SKILL://h/SKILL.md"
        = Some ("srv", "SKILL://h/SKILL.md"));
  check "D159 address rejected forms"
    (List.for_all
       (fun value -> Mcp_skill.address value = None)
       [ "no-colon"; ":skill://h/SKILL.md"; "srv:skill://h/foo.md";
         "srv:foo/SKILL.md"; "srv:1http://h/SKILL.md";
         "srv:skill://h/SKILL.md/"; "srv:"; "srv:/SKILL.md";
         "srv:skill:SKILL.md" ]);
  let registry159 ?(read_skill = fun ~server:_ ~entry:_ ~file:_ ->
                   Ok { Mcp_skill.body = Some "body"; bytes = "body" })
      ?(get_skill = fun ~server:_ ~uri:_ -> Error "no such skill") entries =
    Mcp_skill.create ~read_skill ~get_skill entries
  in
  check "D159 registrations listed ids unsafe skipped empty name kept"
    (let registry =
       registry159
         [ ("srv", std159 ());
           ( "srv",
             entry159 ~frontmatter:(fm159 "a/b" "d")
               "skill://srv/slash/SKILL.md"
               (`Files [ file159 "skill://srv/slash/SKILL.md" "d-s" ]) );
           ( "srv",
             entry159 ~frontmatter:Json.Null "skill://srv/anon/SKILL.md"
               (`Files [ file159 "skill://srv/anon/SKILL.md" "d-a" ]) ) ]
     in
     List.map snd (Mcp_skill.registrations registry) = [ "srv:foo"; "srv:" ]);
  check "D159 skills changed same versions is no reload"
    (let registry = registry159 [ ("srv", std159 ()) ] in
     not (Mcp_skill.skills_changed registry ~server:"srv" [ ("srv", std159 ()) ])
     && List.map snd (Mcp_skill.registrations registry) = [ "srv:foo" ]);
  check "D159 skills changed replaces only that server"
    (let registry =
       registry159
         [ ("srv", std159 ());
           ( "other",
             entry159 ~frontmatter:(fm159 "bar" "d")
               "skill://other/bar/SKILL.md"
               (`Files [ file159 "skill://other/bar/SKILL.md" "d-b" ]) ) ]
     in
     Mcp_skill.skills_changed registry ~server:"srv"
       [ ( "srv",
           entry159 ~frontmatter:(fm159 "baz" "d") "skill://srv/baz/SKILL.md"
             (`Files [ file159 "skill://srv/baz/SKILL.md" "d-z" ]) ) ]
     && List.map snd (Mcp_skill.registrations registry)
        = [ "other:bar"; "srv:baz" ]);
  check "D159 skills changed empty list clears server and reloads"
    (let registry = registry159 [ ("srv", std159 ()) ] in
     Mcp_skill.skills_changed registry ~server:"srv" []
     && Mcp_skill.registrations registry = []
     && Mcp_skill.skills_changed registry ~server:"srv"
          [ ("other", std159 ()) ]
     && Mcp_skill.registrations registry = []);
  check "D159 read caches by digest and manifest file alias"
    (let calls = ref 0 in
     let registry =
       registry159
         ~read_skill:(fun ~server:_ ~entry:_ ~file:_ ->
           incr calls;
           Ok
             { Mcp_skill.body = Some (string_of_int !calls);
               bytes = string_of_int !calls })
         [ ("srv", std159 ()) ]
     in
     let skill = List.hd (List.map fst (Mcp_skill.registrations registry)) in
     let first = Mcp_skill.read registry skill "srv:foo" "d-manifest" None in
     let alias =
       Mcp_skill.read registry skill "srv:foo" "d-manifest" (Some "SKILL.md")
     in
     let other_digest =
       Mcp_skill.read registry skill "srv:foo" "d-other" None
     in
     !calls = 2
     && (match (first, alias, other_digest) with
         | Ok a, Ok b, Ok c -> a.body = Some "1" && b.body = Some "1"
                               && c.body = Some "2"
         | _ -> false));
  check "D159 read errors formatted and not cached"
    (let calls = ref 0 in
     let registry =
       registry159
         ~read_skill:(fun ~server:_ ~entry:_ ~file:_ ->
           incr calls;
           if !calls = 1 then Error (`Mismatch ("digest", "digest differs"))
           else Error (`Failed "boom"))
         [ ("srv", std159 ()) ]
     in
     let skill = List.hd (List.map fst (Mcp_skill.registrations registry)) in
     Mcp_skill.read registry skill "srv:foo" "d-manifest" None
     = Error "Failed to load SKILL.md of skill srv:foo: digest differs"
     && Mcp_skill.read registry skill "srv:foo" "d-manifest"
          (Some "notes.txt")
        = Error "Failed to load notes.txt of skill srv:foo: boom"
     && !calls = 2);
  check "D159 materialize record shape and origin version"
    (let registry = registry159 [ ("srv", std159 ()) ] in
     match Mcp_skill.registrations registry with
     | [ (served, id) ] -> (
         match Mcp_skill.materialize registry (served, id) with
         | Ok skill ->
             skill.Instructions.id = "srv:foo" && skill.name = "srv:foo"
             && skill.description = Some "does foo"
             && skill.autoinvoke = None
             && skill.path = "skill://srv:foo/SKILL.md"
             && skill.content = "body"
             && skill.files = [ ("notes.txt", ""); ("sub/deep.md", "") ]
             && skill.origin_server = Some "srv"
             && Instructions.origin_version_of "srv:foo"
                = Some served.version
         | Error _ -> false)
     | _ -> false);
  check "D159 materialize blank description and missing body"
    (let registry =
       registry159
         ~read_skill:(fun ~server:_ ~entry:_ ~file:_ ->
           Ok { Mcp_skill.body = None; bytes = "\000\001" })
         [ ("srv", std159 ~frontmatter:(fm159 "foo" "") ()) ]
     in
     match Mcp_skill.skills registry with
     | [ skill ] -> skill.description = None && skill.content = ""
     | _ -> false);
  check "D159 skills drops materialize failures"
    (let registry =
       registry159
         ~read_skill:(fun ~server:_ ~entry:_ ~file:_ ->
           Error (`Failed "down"))
         [ ("srv", std159 ()) ]
     in
     Mcp_skill.skills registry = []);
  check "D159 resolve non address and known listed skip get"
    (let gets = ref 0 in
     let registry =
       registry159
         ~get_skill:(fun ~server:_ ~uri:_ ->
           incr gets;
           Error "unused")
         [ ("srv", std159 ()) ]
     in
     Mcp_skill.resolve registry "srv:foo" = Ok None
     && Mcp_skill.resolve registry "srv:skill://srv/foo/SKILL.md"
        = Ok (Some "srv:foo")
     && !gets = 0);
  check "D159 resolve confirms registers whole path id once"
    (let gets = ref 0 in
     let registry =
       registry159
         ~get_skill:(fun ~server:_ ~uri ->
           incr gets;
           Ok
             (entry159 ~frontmatter:(fm159 "deep" "d") uri
                (`Files [ file159 uri "d-deep" ])))
         []
     in
     Mcp_skill.resolve registry "srv:skill://h/deep/SKILL.md"
     = Ok (Some "srv:h.deep")
     && Mcp_skill.resolve registry "srv:skill://h/deep/SKILL.md"
        = Ok (Some "srv:h.deep")
     && !gets = 1
     && List.map snd (Mcp_skill.registrations registry) = [ "srv:h.deep" ]);
  check "D159 resolve get error and unaccepted entry"
    (let failing =
       registry159 ~get_skill:(fun ~server:_ ~uri:_ -> Error "gone") []
     in
     let dynamic =
       registry159
         ~get_skill:(fun ~server:_ ~uri -> Ok (entry159 uri `Dynamic))
         []
     in
     Mcp_skill.resolve failing "srv:skill://h/x/SKILL.md"
     = Error "MCP server \"srv\" did not confirm skill://h/x/SKILL.md: gone"
     && Mcp_skill.resolve dynamic "srv:skill://h/x/SKILL.md" = Ok None);
  check "D159 resolve confirmed id taken by listed is skipped"
    (let registry =
       registry159
         ~get_skill:(fun ~server:_ ~uri ->
           Ok
             (entry159 ~frontmatter:(fm159 "deep" "d") uri
                (`Files [ file159 uri "d-deep" ])))
         [ ( "srv",
             entry159 ~frontmatter:(fm159 "h.deep" "d")
               "skill://srv/listed/SKILL.md"
               (`Files [ file159 "skill://srv/listed/SKILL.md" "d-l" ]) ) ]
     in
     Mcp_skill.resolve registry "srv:skill://h/deep/SKILL.md" = Ok None
     && List.map snd (Mcp_skill.registrations registry) = [ "srv:h.deep" ]);
  check "D159 skills changed clears confirmed for that server"
    (let gets = ref 0 in
     let registry =
       registry159
         ~get_skill:(fun ~server:_ ~uri ->
           incr gets;
           Ok
             (entry159 ~frontmatter:(fm159 "deep" "d") uri
                (`Files [ file159 uri "d-deep" ])))
         [ ("srv", std159 ()) ]
     in
     ignore (Mcp_skill.resolve registry "srv:skill://h/deep/SKILL.md");
     ignore
       (Mcp_skill.skills_changed registry ~server:"srv"
          [ ( "srv",
              entry159 ~frontmatter:(fm159 "baz" "d")
                "skill://srv/baz/SKILL.md"
                (`Files [ file159 "skill://srv/baz/SKILL.md" "d-z" ]) ) ]);
     Mcp_skill.resolve registry "srv:skill://h/deep/SKILL.md"
     = Ok (Some "srv:h.deep")
     && !gets = 2);
  (* D160: Worktree_wire strategy/settings/handlers/location/dialog
     boundary (zero refs in slice_a before this face; codemode
     faces skipped per muse 89656). *)
  let root160 =
    let path = Filename.temp_file "d160-worktree-wire" "" in
    Unix.unlink path;
    Unix.mkdir path 0o755;
    Unix.realpath path
  in
  let mkdir160 path =
    let rec go path =
      if path = "" || path = "/" || Sys.file_exists path then ()
      else (
        go (Filename.dirname path);
        try Unix.mkdir path 0o755 with Unix.Unix_error _ -> ())
    in
    go path
  in
  let rec rmtree160 path =
    match (try Some (Unix.lstat path) with _ -> None) with
    | None -> ()
    | Some stat ->
        if stat.Unix.st_kind = Unix.S_DIR then (
          Array.iter
            (fun name -> rmtree160 (Filename.concat path name))
            (try Sys.readdir path with _ -> [||]);
          try Unix.rmdir path with _ -> ())
        else try Unix.unlink path with _ -> ()
  in
  let proj160_dir = Filename.concat root160 "proj" in
  let data160 = Filename.concat root160 "data" in
  let () =
    mkdir160 proj160_dir;
    mkdir160 data160
  in
  let project160 : Worktree.project =
    { id = "proj160"; worktree = proj160_dir; start_command = None }
  in
  let create_sub160 = ref true in
  let create_error160 : Worktree.error option ref = ref None in
  let removed160 = ref [] in
  let definition160 id : Worktree_wire.strategy_definition =
    {
      id;
      create =
        (fun ~source_directory:_ ~directory ~branch:_ ->
          match !create_error160 with
          | Some error -> Error error
          | None ->
              mkdir160 directory;
              if !create_sub160 then
                mkdir160 (Filename.concat directory "sub");
              Ok { Worktree.directory });
      remove =
        (fun ~directory ~force ->
          removed160 := (directory, force) :: !removed160;
          rmtree160 directory;
          Ok ());
      list =
        (fun root ->
          if root = proj160_dir then
            Ok [ { Worktree.directory = proj160_dir; kind = `Root } ]
          else Ok []);
    }
  in
  let req160 ?(query = []) ?(body = "") () : Http_server.request =
    { method_ = "POST"; path = "/x"; query; headers = []; body }
  in
  let body_json160 (response : Http_server.response) =
    match Json.parse response.body with Ok json -> json | Error _ -> Json.Null
  in
  let field160 response key = Json.find key (body_json160 response) in
  let route160 operation : Protocol.route =
    {
      group = "worktree";
      method_ = "POST";
      operation;
      path = "/x";
      experimental = false;
    }
  in
  check "D160 strategy definition trims id and keeps callbacks"
    (match Worktree_wire.strategy_of_definition (definition160 " plug160 ") with
     | Some strategy ->
         strategy.Worktree.id = "plug160"
         && strategy.create ~source_directory:proj160_dir
              ~directory:(Filename.concat root160 "dst160") ~branch:None
            = Ok
                {
                  Worktree.directory = Filename.concat root160 "dst160";
                }
         && strategy.remove
              ~directory:(Filename.concat root160 "dst160") ~force:true
            = Ok ()
         && strategy.list proj160_dir
            = Ok [ { Worktree.directory = proj160_dir; kind = `Root } ]
     | None -> false);
  check "D160 strategy definition blank id dropped"
    (Worktree_wire.strategy_of_definition (definition160 "  \t ") = None
     && Worktree_wire.strategy_of_definition (definition160 "") = None);
  check "D160 plugin strategies append select and re-add moves to end"
    (let settings =
       Worktree_wire.load_settings ~data_dir:data160
         ~project_id:"proj160x" ~primary_checkout:proj160_dir ()
     in
     let settings =
       Worktree_wire.apply_plugin_strategies settings
         [ definition160 "aaa"; definition160 "bbb"; definition160 " " ]
     in
     let ids settings = List.map fst settings.Worktree.strategies in
     ids settings = [ "git"; "aaa"; "bbb" ]
     && settings.selected = "bbb"
     && (let settings =
           Worktree_wire.apply_plugin_strategies settings
             [ definition160 "aaa" ]
         in
         ids settings = [ "git"; "bbb"; "aaa" ]
         && settings.selected = "aaa"));
  check "D160 load settings default directory and git selected"
    (let settings =
       Worktree_wire.load_settings ~data_dir:data160
         ~project_id:"proj160x" ~primary_checkout:proj160_dir ()
     in
     settings.Worktree.directory
     = Filename.concat (Filename.concat data160 "worktree") "proj16"
     && settings.selected = "git"
     && List.map fst settings.strategies = [ "git" ]);
  check "D160 load settings short project id prefix whole"
    ((Worktree_wire.load_settings ~data_dir:data160 ~project_id:"abc"
        ~primary_checkout:proj160_dir ())
       .Worktree.directory
     = Filename.concat (Filename.concat data160 "worktree") "abc");
  check "D160 config directory relative trimmed against primary"
    ((Worktree_wire.load_settings ~data_dir:data160
        ~project_id:"proj160x" ~primary_checkout:proj160_dir
        ~config:
          (Json.Object [ ("directory", Json.String " wts ") ])
        ())
       .Worktree.directory
     = Filename.concat proj160_dir "wts");
  check "D160 config directory absolute kept"
    ((Worktree_wire.load_settings ~data_dir:data160
        ~project_id:"proj160x" ~primary_checkout:proj160_dir
        ~config:
          (Json.Object [ ("directory", Json.String "/abs/wts") ])
        ())
       .Worktree.directory
     = "/abs/wts");
  check "D160 config directory blank mistyped non-object ignored"
    (List.for_all
       (fun config ->
         (Worktree_wire.load_settings ~data_dir:data160
            ~project_id:"proj160x" ~primary_checkout:proj160_dir ~config ())
           .Worktree.directory
         = Filename.concat (Filename.concat data160 "worktree") "proj16")
       [
         Json.Object [ ("directory", Json.String "  ") ];
         Json.Object [ ("directory", Json.Number "3") ];
         Json.Object [ ("other", Json.String "wts") ];
         Json.String "wts";
       ]);
  check "D160 load settings plugins transform after config"
    (let settings =
       Worktree_wire.load_settings ~data_dir:data160
         ~project_id:"proj160x" ~primary_checkout:proj160_dir
         ~config:(Json.Object [ ("directory", Json.String "wts") ])
         ~plugins:[ definition160 "plug160" ] ()
     in
     settings.Worktree.directory = Filename.concat proj160_dir "wts"
     && settings.selected = "plug160"
     && List.map fst settings.strategies = [ "git"; "plug160" ]);
  check "D160 config_of finds first worktree extra or none"
    (let first = Json.Object [ ("directory", Json.String "one") ] in
     let second = Json.Object [ ("directory", Json.String "two") ] in
     Worktree_wire.config_of
       { Config.empty with extra = [ ("worktree", first); ("worktree", second) ] }
     = Some first
     && Worktree_wire.config_of
          { Config.empty with extra = [ ("other", first) ] }
        = None
     && Worktree_wire.config_of Config.empty = None);
  let updated160 = ref [] in
  let wiring160 =
    Worktree_wire.make ~data_dir:data160
      ~resolve_project:(fun id ->
        if id = "proj160" then Some project160 else None)
      ~plugins:[ definition160 "plug160" ]
      ~on_updated:(fun id -> updated160 := id :: !updated160)
      ()
  in
  check "D160 make defaults local and resolve passthrough"
    (wiring160.Worktree_wire.service.Worktree.local
     && wiring160.resolve_project "proj160" = Some project160
     && wiring160.resolve_project "nope" = None
     && (Worktree_wire.make ~data_dir:data160
           ~resolve_project:(fun _ -> None) ~local:false ())
          .service.local
        = false);
  check "D160 make load_settings directory under data worktree prefix"
    (match wiring160.service.load_settings proj160_dir with
     | Ok settings ->
         let parent = Filename.concat data160 "worktree" in
         Filename.dirname settings.Worktree.directory = parent
         && String.length (Filename.basename settings.directory) = 6
         && settings.selected = "plug160"
     | Error _ -> false);
  check "D160 project_not_found shape"
    (let response = Worktree_wire.project_not_found "gone160" in
     response.Http_server.status = 404
     && field160 response "_tag" = Some (Json.String "ProjectNotFoundError")
     && field160 response "projectID" = Some (Json.String "gone160")
     && field160 response "message"
        = Some (Json.String "Project not found: gone160"));
  check "D160 worktree_error project maps 404 others 400 envelope"
    (let missing =
       Worktree_wire.worktree_error (Worktree.Project_not_found "gone160")
     in
     let operation =
       Worktree_wire.worktree_error
         (Worktree.Operation
            { message = "boom160"; force_required = Some true })
     in
     missing.Http_server.status = 404
     && operation.status = 400
     && field160 operation "name" = Some (Json.String "WorktreeError")
     && (match field160 operation "data" with
         | Some data ->
             Json.find "message" data = Some (Json.String "boom160")
             && Json.find "forceRequired" data = Some (Json.Bool true)
         | None -> false));
  check "D160 no_content is bare 204"
    (Worktree_wire.no_content
     = { Http_server.status = 204; headers = []; body = "" });
  check "D160 seed_root records unowned root once"
    (Worktree_wire.seed_root wiring160 project160;
     Worktree_wire.seed_root wiring160 project160;
     Worktree.list wiring160.service project160
     = [ { Worktree.directory = proj160_dir; strategy = None } ]);
  check "D160 handle_list missing and unknown project 404"
    (let missing = Worktree_wire.handle_list wiring160 (req160 ()) in
     let unknown =
       Worktree_wire.handle_list wiring160
         (req160 ~query:[ ("projectID", "gone160") ] ())
     in
     missing.Http_server.status = 404
     && field160 missing "projectID" = Some (Json.String "")
     && unknown.status = 404
     && field160 unknown "projectID" = Some (Json.String "gone160"));
  check "D160 handle_list known returns seeded inventory"
    (let response =
       Worktree_wire.handle_list wiring160
         (req160 ~query:[ ("projectID", "proj160") ] ())
     in
     response.Http_server.status = 200
     && body_json160 response
        = Json.Array
            [
              Json.Object
                [ ("directory", Json.String proj160_dir) ];
            ]);
  check "D160 handle_create invalid json and missing project 400"
    (let invalid =
       Worktree_wire.handle_create wiring160 (req160 ~body:"not json" ())
     in
     let missing =
       Worktree_wire.handle_create wiring160 (req160 ~body:"{}" ())
     in
     invalid.Http_server.status = 400
     && contains invalid.body "Invalid worktree create payload"
     && missing.status = 400
     && contains missing.body "worktree create requires projectID");
  check "D160 handle_create unknown project 404 before create"
    (let response =
       Worktree_wire.handle_create wiring160
         (req160 ~body:{|{"projectID":"gone160","name":"alpha"}|} ())
     in
     response.Http_server.status = 404
     && field160 response "projectID" = Some (Json.String "gone160"));
  let alpha160 = ref "" in
  check "D160 handle_create success via plugin strategy"
    (let response =
       Worktree_wire.handle_create wiring160
         (req160 ~body:{|{"projectID":"proj160","name":"alpha"}|} ())
     in
     match field160 response "directory" with
     | Some (Json.String directory) ->
         alpha160 := directory;
         response.Http_server.status = 200
         && Filename.basename directory = "alpha"
         && Sys.file_exists (Filename.concat directory "sub")
         && List.mem
              { Worktree.directory; strategy = Some "plug160" }
              (Worktree.list wiring160.service project160)
         && !updated160 = [ "proj160" ]
     | _ -> false);
  check "D160 handle_create strategy operation error passthrough 400"
    (create_error160 :=
       Some
         (Worktree.Operation
            { message = "boom160"; force_required = Some false });
     let response =
       Worktree_wire.handle_create wiring160
         (req160 ~body:{|{"projectID":"proj160","name":"beta"}|} ())
     in
     create_error160 := None;
     response.Http_server.status = 400
     && contains response.body "boom160"
     && contains response.body "forceRequired");
  check "D160 handle_create destination error wrapped with strategy"
    (create_error160 := Some (Worktree.Destination_exists "/x160");
     let response =
       Worktree_wire.handle_create wiring160
         (req160 ~body:{|{"projectID":"proj160","name":"beta"}|} ())
     in
     create_error160 := None;
     response.Http_server.status = 400
     && contains response.body
          "Worktree strategy plug160 failed to create: Worktree \
           destination already exists: /x160");
  check "D160 handle_remove invalid missing unknown"
    (let invalid =
       Worktree_wire.handle_remove wiring160 (req160 ~body:"nope" ())
     in
     let missing =
       Worktree_wire.handle_remove wiring160
         (req160 ~body:{|{"projectID":"proj160"}|} ())
     in
     let unknown =
       Worktree_wire.handle_remove wiring160
         (req160
            ~body:{|{"projectID":"gone160","directory":"/x160"}|}
            ())
     in
     invalid.Http_server.status = 400
     && contains invalid.body "Invalid worktree remove payload"
     && missing.status = 400
     && contains missing.body "worktree remove requires projectID and directory"
     && unknown.status = 404);
  check "D160 handle_remove unowned root invalid directory 400"
    (let response =
       Worktree_wire.handle_remove wiring160
         (req160
            ~body:
              (Json.to_string
                 (Json.Object
                    [
                      ("projectID", Json.String "proj160");
                      ("directory", Json.String proj160_dir);
                    ]))
            ())
     in
     response.Http_server.status = 400
     && contains response.body
          ("Invalid worktree directory: " ^ proj160_dir));
  check "D160 handle_remove success 204 force passed row dropped"
    (let response =
       Worktree_wire.handle_remove wiring160
         (req160
            ~body:
              (Json.to_string
                 (Json.Object
                    [
                      ("projectID", Json.String "proj160");
                      ("directory", Json.String !alpha160);
                      ("force", Json.Bool true);
                    ]))
            ())
     in
     response = Worktree_wire.no_content
     && List.hd !removed160 = (!alpha160, true)
     && not (Sys.file_exists !alpha160)
     && Worktree.list wiring160.service project160
        = [ { Worktree.directory = proj160_dir; strategy = None } ]);
  check "D160 handle_refresh payload gates"
    (let invalid =
       Worktree_wire.handle_refresh wiring160 (req160 ~body:"nope" ())
     in
     let mistyped =
       Worktree_wire.handle_refresh wiring160
         (req160 ~body:{|{"projectID":3}|} ())
     in
     let unknown =
       Worktree_wire.handle_refresh wiring160
         (req160 ~body:{|{"projectID":"gone160"}|} ())
     in
     invalid.Http_server.status = 404
     && field160 invalid "projectID" = Some (Json.String "")
     && mistyped.status = 404
     && field160 mistyped "projectID" = Some (Json.String "")
     && unknown.status = 404
     && field160 unknown "projectID" = Some (Json.String "gone160"));
  check "D160 handle_refresh known 204 keeps seeded root"
    (Worktree_wire.handle_refresh wiring160
       (req160 ~body:{|{"projectID":"proj160"}|} ())
     = Worktree_wire.no_content
     && Worktree.list wiring160.service project160
        = [ { Worktree.directory = proj160_dir; strategy = None } ]);
  check "D160 handle dispatch four operations unknown none"
    (let list_response =
       Worktree_wire.handle wiring160
         (req160 ~query:[ ("projectID", "proj160") ] ())
         (route160 "worktree.list")
     in
     let refresh_response =
       Worktree_wire.handle wiring160
         (req160 ~body:{|{"projectID":"proj160"}|} ())
         (route160 "worktree.refresh")
     in
     (match list_response with
      | Some response -> response.Http_server.status = 200
      | None -> false)
     && refresh_response = Some Worktree_wire.no_content
     && Worktree_wire.handle wiring160 (req160 ()) (route160 "worktree.nope")
        = None
     && Worktree_wire.handle wiring160 (req160 ()) (route160 "session.list")
        = None);
  check "D160 create_location keeps existing subfolder"
    (mkdir160 (Filename.concat proj160_dir "sub");
     match
       Worktree_wire.create_location wiring160 ~project:project160
         ~directory:(Filename.concat proj160_dir "sub") ~name:"locsub" ()
     with
     | Ok location ->
         Filename.basename location.Worktree_wire.root = "locsub"
         && location.directory = Filename.concat location.root "sub"
     | Error _ -> false);
  check "D160 create_location root when at project or subfolder missing"
    (create_sub160 := false;
     let at_root =
       Worktree_wire.create_location wiring160 ~project:project160
         ~directory:proj160_dir ~name:"locroot" ()
     in
     let missing =
       Worktree_wire.create_location wiring160 ~project:project160
         ~directory:(Filename.concat proj160_dir "sub") ~name:"locmiss" ()
     in
     create_sub160 := true;
     (match at_root with
      | Ok location -> location.Worktree_wire.directory = location.root
      | Error _ -> false)
     &&
     match missing with
     | Ok location -> location.Worktree_wire.directory = location.root
     | Error _ -> false);
  check "D160 create_location outside directory falls back root"
    (match
       Worktree_wire.create_location wiring160 ~project:project160
         ~directory:"/elsewhere160/sub" ~name:"locout" ()
     with
     | Ok location -> location.Worktree_wire.directory = location.root
     | Error _ -> false);
  check "D160 create_location error propagates unavailable"
    (let wiring =
       Worktree_wire.make ~data_dir:data160
         ~resolve_project:(fun _ -> Some project160) ~local:false ()
     in
     Worktree_wire.create_location wiring ~project:project160
       ~directory:proj160_dir ~name:"locerr" ()
     = Error
         (Worktree.Operation
            {
              message = "Worktrees require a local environment";
              force_required = None;
            }));
  check "D160 run_line dim worktree root"
    (Worktree_wire.run_line "/wt160" = "\x1b[90mworktree /wt160\x1b[0m");
  let roots160 : Worktree.directory_entry list =
    [
      { directory = "/home/u/wt-alpha"; strategy = Some "plug160" };
      { directory = "/home/u/other"; strategy = None };
      { directory = "/home/u/proj"; strategy = None };
    ]
  in
  let dialog160 =
    Worktree_wire.dialog_open ~roots:roots160
      ~current_directory:(Some "/home/u/proj/sub") ~sessions:[]
      ~project_id:"proj160" ~home:"/home/u"
  in
  check "D160 dialog_open state and option order categories"
    (dialog160.Worktree_wire.selected = 0
     && dialog160.to_delete = None && dialog160.removing = None
     && not dialog160.loading && not dialog160.error
     && dialog160.query = ""
     && List.map
          (fun (option : Worktree.dialog_option) ->
            (option.title, option.category))
          dialog160.options
        = [
            ("~/proj", "Current");
            ("~/other", "Other");
            ("~/wt-alpha", "Other");
          ]);
  check "D160 dialog_loading and dialog_failed"
    (Worktree_wire.dialog_loading.Worktree_wire.options = []
     && Worktree_wire.dialog_loading.loading
     && not Worktree_wire.dialog_loading.error
     && (let failed = Worktree_wire.dialog_failed dialog160 in
         not failed.loading && failed.error
         && failed.options = dialog160.options));
  check "D160 filtered empty query keeps order query fuzzy case fold"
    (Worktree_wire.filtered dialog160 = dialog160.options
     && List.map
          (fun (option : Worktree.dialog_option) -> option.title)
          (Worktree_wire.filtered { dialog160 with query = "ALPHA" })
        = [ "~/wt-alpha" ]
     && Worktree_wire.filtered { dialog160 with query = "zzzz160" } = []);
  check "D160 selected_option clamps both ends empty none"
    ((match
        Worktree_wire.selected_option { dialog160 with selected = 99 }
      with
      | Some option -> option.Worktree.title = "~/wt-alpha"
      | None -> false)
     && (match
           Worktree_wire.selected_option { dialog160 with selected = -5 }
         with
         | Some option -> option.Worktree.title = "~/proj"
         | None -> false)
     && Worktree_wire.selected_option Worktree_wire.dialog_loading = None);
  check "D160 dialog_key move new refresh escape unknown"
    (let state, action =
       Worktree_wire.dialog_key ~roots:roots160 dialog160 "ctrl+m"
     in
     state = dialog160
     && action = Worktree_wire.Dialog_move "/home/u/proj"
     && snd (Worktree_wire.dialog_key ~roots:roots160 dialog160 "ctrl+a")
        = Worktree_wire.Dialog_new
     && (let state, action =
           Worktree_wire.dialog_key ~roots:roots160 dialog160 "ctrl+r"
         in
         state.Worktree_wire.loading
         && action = Worktree_wire.Dialog_refresh)
     && snd (Worktree_wire.dialog_key ~roots:roots160 dialog160 "escape")
        = Worktree_wire.Dialog_close
     && snd (Worktree_wire.dialog_key ~roots:roots160 dialog160 "x")
        = Worktree_wire.Dialog_continue);
  check "D160 dialog_key move on new option continues"
    (let option : Worktree.dialog_option =
       {
         title = "New";
         title_view = None;
         deleting = false;
         removing = false;
         value = Worktree.New "fresh";
         category = "Other";
       }
     in
     snd
       (Worktree_wire.dialog_key ~roots:roots160
          { dialog160 with options = [ option ] }
          "ctrl+m")
     = Worktree_wire.Dialog_continue);
  check "D160 dialog_key delete arms then removes managed"
    (let state = { dialog160 with selected = 2 } in
     let armed, action =
       Worktree_wire.dialog_key ~roots:roots160 state "ctrl+d"
     in
     armed.Worktree_wire.to_delete = Some "/home/u/wt-alpha"
     && action = Worktree_wire.Dialog_continue
     &&
     let removing, action =
       Worktree_wire.dialog_key ~roots:roots160 armed "ctrl+d"
     in
     removing.Worktree_wire.removing = Some "/home/u/wt-alpha"
     && removing.to_delete = None
     && action
        = Worktree_wire.Dialog_remove
            { directory = "/home/u/wt-alpha"; force = false });
  check "D160 dialog_key delete unowned or empty ignored"
    (let state, action =
       Worktree_wire.dialog_key ~roots:roots160 dialog160 "ctrl+d"
     in
     state = dialog160 && action = Worktree_wire.Dialog_continue
     && snd
          (Worktree_wire.dialog_key ~roots:roots160
             Worktree_wire.dialog_loading "ctrl+d")
        = Worktree_wire.Dialog_continue);
  check "D160 dialog_key up down clamp"
    (let down state =
       (fst (Worktree_wire.dialog_key ~roots:roots160 state "down"))
         .Worktree_wire.selected
     in
     let up state =
       (fst (Worktree_wire.dialog_key ~roots:roots160 state "up"))
         .Worktree_wire.selected
     in
     down dialog160 = 1
     && down { dialog160 with selected = 2 } = 2
     && up dialog160 = 0
     && up { dialog160 with selected = 2 } = 1
     && down Worktree_wire.dialog_loading = 0);
  check "D160 dialog_render groups marker footer in session"
    (Worktree_wire.dialog_render ~in_session:true dialog160
     = [
         "Worktrees";
         "Current";
         "> ~/proj";
         "Other";
         "  ~/other";
         "  ~/wt-alpha";
         "ctrl+m move  ctrl+a new  ctrl+d delete  ctrl+r refresh";
       ]
     && Worktree_wire.dialog_render ~in_session:false dialog160
        |> List.rev |> List.hd
        = "ctrl+a new  ctrl+d delete  ctrl+r refresh");
  check "D160 dialog_render loading error empty no-match"
    (let footer = "ctrl+a new  ctrl+d delete  ctrl+r refresh" in
     Worktree_wire.dialog_render ~in_session:false
       Worktree_wire.dialog_loading
     = [ "Worktrees"; "Loading worktrees…"; footer ]
     && Worktree_wire.dialog_render ~in_session:false
          (Worktree_wire.dialog_failed dialog160)
        = [
            "Worktrees";
            "Could not load worktrees";
            "Close and reopen Worktrees to try again.";
            footer;
          ]
     && Worktree_wire.dialog_render ~in_session:false
          { dialog160 with options = [] }
        = [ "Worktrees"; "No worktrees available"; footer ]
     && Worktree_wire.dialog_render ~in_session:false
          { dialog160 with query = "zzzz160" }
        = [ "Worktrees"; "No worktrees found"; footer ]);
  check "D160 dialog_render filtered flattens categories title_view wins"
    (Worktree_wire.dialog_render ~in_session:false
       { dialog160 with query = "alpha" }
     = [
         "Worktrees";
         "> ~/wt-alpha";
         "ctrl+a new  ctrl+d delete  ctrl+r refresh";
       ]
     &&
     let option : Worktree.dialog_option =
       {
         title = "~/wt-alpha";
         title_view = Some "Deleting /home/u/wt-alpha";
         deleting = false;
         removing = true;
         value =
           Worktree.Directory
             { directory = "/home/u/wt-alpha"; subdirectory = false };
         category = "Other";
       }
     in
     Worktree_wire.dialog_render ~in_session:false
       { dialog160 with options = [ option ] }
     = [
         "Worktrees";
         "Other";
         "> Deleting /home/u/wt-alpha";
         "ctrl+a new  ctrl+d delete  ctrl+r refresh";
       ]);
  check "D160 name submit slugifies generate and render"
    (Worktree_wire.name_submit { Worktree_wire.input = " My Feature! " }
     = "my-feature"
     && contains
          (Worktree_wire.name_submit { Worktree_wire.input = "!!!" })
          "-"
     && contains
          (Worktree_wire.name_generate { Worktree_wire.input = "x" }).input
          "-"
     && Worktree_wire.name_render ~new_designs:true
          { Worktree_wire.input = "" }
        = [ "Name worktree"; "Worktree name"; "generate name" ]
     && Worktree_wire.name_render ~new_designs:false
          { Worktree_wire.input = "alpha" }
        = [ "Name worktree"; "alpha"; "generate one" ]);
  (* D161: Wellknown service boundary (entries/refresh/add/remove/
     resolve_service/origins; D115 pinned manifest/inspect/
     resolve_entry only, codemode faces skipped per muse 89656). *)
  let module W = Wellknown in
  let parse161 = Json.parse_exn in
  let auth_a161 =
    {|{"auth":{"command":["login","--x"],"env":"TOK_A"},"config":{"a":1}}|}
  in
  let auth_b161 =
    {|{"auth":{"command":["login"],"env":"TOK_B"},"config":{"b":2}}|}
  in
  let make161 routes =
    let kv_tbl = Hashtbl.create 8 in
    let publish_count = ref 0 in
    let calls = ref [] in
    let routes = ref routes in
    let http : W.http =
      {
        get =
          (fun ~url ~headers ->
            calls := (url, headers) :: !calls;
            match List.assoc_opt url !routes with
            | Some result -> result
            | None -> Error "no route161");
      }
    in
    let kv : W.kv =
      {
        get = (fun key -> Hashtbl.find_opt kv_tbl key);
        set = (fun key value -> Hashtbl.replace kv_tbl key value);
        remove = (fun key -> Hashtbl.remove kv_tbl key);
      }
    in
    let service =
      W.make_service ~http ~kv ~publish:(fun () -> incr publish_count)
    in
    (service, kv_tbl, publish_count, calls, routes)
  in
  let manifest_url161 origin = origin ^ "/.well-known/opencode" in
  check "D161 origins empty and malformed sources"
    (let service, kv_tbl, _, _, _ = make161 [] in
     W.origins service = []
     && (Hashtbl.replace kv_tbl W.sources_key (parse161 {|"x"|});
         W.origins service = [])
     && (Hashtbl.replace kv_tbl W.sources_key (parse161 {|["a",1]|});
         W.origins service = [])
     && (Hashtbl.replace kv_tbl W.sources_key (parse161 {|["a","b"]|});
         W.origins service = [ "a"; "b" ]));
  check "D161 add success shape kv publish"
    (let service, kv_tbl, publish_count, calls, _ =
       make161
         [ (manifest_url161 "https://a161.example", Ok (200, auth_a161)) ]
     in
     match W.add service "https://a161.example///" with
     | Error _ -> false
     | Ok entry ->
         entry.origin = "https://a161.example"
         && entry.integration_id = "https://a161.example"
         && entry.manifest.auth
            = Some { W.command = [ "login"; "--x" ]; env = "TOK_A" }
         && W.origins service = [ "https://a161.example" ]
         && !publish_count = 1
         && !calls
            = [
                ( manifest_url161 "https://a161.example",
                  [ ("accept", "application/json") ] );
              ]
         && (match Hashtbl.find_opt kv_tbl (W.manifest_key entry.origin) with
            | Some stored ->
                Json.equal stored (W.manifest_to_json entry.manifest)
            | None -> false));
  check "D161 add duplicate keeps origins publish again"
    (let service, _, publish_count, _, _ =
       make161
         [ (manifest_url161 "https://a161.example", Ok (200, auth_a161)) ]
     in
     match
       ( W.add service "https://a161.example",
         W.add service "https://a161.example/" )
     with
     | Ok _, Ok _ ->
         W.origins service = [ "https://a161.example" ] && !publish_count = 2
     | _ -> false);
  check "D161 add no-auth error manifest persisted no publish"
    (let service, kv_tbl, publish_count, _, _ =
       make161
         [
           ( manifest_url161 "https://n161.example",
             Ok (200, {|{"config":{"b":2}}|}) );
         ]
     in
     W.add service "https://n161.example"
     = Error "No authentication method found at https://n161.example"
     && W.origins service = [] && !publish_count = 0
     && Hashtbl.mem kv_tbl (W.manifest_key "https://n161.example"));
  check "D161 add empty command still counts as auth"
    (let service, _, _, _, _ =
       make161
         [
           ( manifest_url161 "https://e161.example",
             Ok (200, {|{"auth":{"command":[],"env":""}}|}) );
         ]
     in
     match W.add service "https://e161.example" with
     | Ok entry -> entry.manifest.auth = Some { W.command = []; env = "" }
     | Error _ -> false);
  check "D161 add unreachable without cached manifest"
    (let service, _, publish_count, _, _ = make161 [] in
     W.add service "https://down161.example"
     = Error
         "Failed to load wellknown manifest from \
          https://down161.example/.well-known/opencode: no route161"
     && W.origins service = [] && !publish_count = 0);
  check "D161 add unreachable falls back to cached manifest"
    (let service, kv_tbl, publish_count, _, _ = make161 [] in
     Hashtbl.replace kv_tbl
       (W.manifest_key "https://down161.example")
       (parse161 auth_a161);
     match W.add service "https://down161.example" with
     | Ok entry ->
         entry.manifest.auth
         = Some { W.command = [ "login"; "--x" ]; env = "TOK_A" }
         && W.origins service = [ "https://down161.example" ]
         && !publish_count = 1
     | Error _ -> false);
  check "D161 entries order skip unreachable keep cached"
    (let service, kv_tbl, _, _, _ =
       make161
         [ (manifest_url161 "https://a161.example", Ok (200, auth_a161)) ]
     in
     Hashtbl.replace kv_tbl W.sources_key
       (parse161
          {|["https://gone161.example","https://a161.example","https://down161.example"]|});
     Hashtbl.replace kv_tbl
       (W.manifest_key "https://down161.example")
       (parse161 auth_b161);
     List.map (fun (entry : W.entry) -> entry.origin) (W.entries service)
     = [ "https://a161.example"; "https://down161.example" ]);
  check "D161 entries reuse cache without refetch"
    (let service, _, _, calls, routes =
       make161
         [ (manifest_url161 "https://a161.example", Ok (200, auth_a161)) ]
     in
     match W.add service "https://a161.example" with
     | Error _ -> false
     | Ok _ ->
         let before = List.length !calls in
         routes := [];
         List.length (W.entries service) = 1
         && List.length !calls = before);
  check "D161 entries prune origin dropped from sources"
    (let service, kv_tbl, publish_count, _, _ =
       make161
         [
           (manifest_url161 "https://a161.example", Ok (200, auth_a161));
           (manifest_url161 "https://b161.example", Ok (200, auth_b161));
         ]
     in
     match
       ( W.add service "https://a161.example",
         W.add service "https://b161.example" )
     with
     | Ok _, Ok _ ->
         Hashtbl.replace kv_tbl W.sources_key
           (parse161 {|["https://a161.example"]|});
         List.map (fun (entry : W.entry) -> entry.origin)
           (W.entries service)
         = [ "https://a161.example" ]
         && W.refresh service = false && !publish_count = 2
     | _ -> false);
  check "D161 refresh empty origins false no publish"
    (let service, _, publish_count, calls, _ = make161 [] in
     W.refresh service = false && !publish_count = 0 && !calls = []);
  check "D161 refresh unchanged false no publish"
    (let service, _, publish_count, _, _ =
       make161
         [ (manifest_url161 "https://a161.example", Ok (200, auth_a161)) ]
     in
     match W.add service "https://a161.example" with
     | Ok _ -> W.refresh service = false && !publish_count = 1
     | Error _ -> false);
  check "D161 refresh changed manifest true publish cache updated"
    (let service, _, publish_count, calls, routes =
       make161
         [ (manifest_url161 "https://a161.example", Ok (200, auth_a161)) ]
     in
     match W.add service "https://a161.example" with
     | Error _ -> false
     | Ok _ ->
         routes :=
           [
             ( manifest_url161 "https://a161.example",
               Ok
                 ( 200,
                   {|{"auth":{"command":["login"],"env":"TOK_A2"},"config":{"a":9}}|}
                 ) );
           ];
         W.refresh service = true && !publish_count = 2
         &&
         let before = List.length !calls in
         match W.entries service with
         | [ entry ] ->
             entry.manifest.config = Some (parse161 {|{"a":9}|})
             && List.length !calls = before
         | _ -> false);
  check "D161 refresh unsorted origins reports changed"
    (let service, _, publish_count, _, _ =
       make161
         [
           (manifest_url161 "https://a161.example", Ok (200, auth_a161));
           (manifest_url161 "https://b161.example", Ok (200, auth_b161));
         ]
     in
     match
       ( W.add service "https://b161.example",
         W.add service "https://a161.example" )
     with
     | Ok _, Ok _ -> W.refresh service = true && !publish_count = 3
     | _ -> false);
  check "D161 refresh unreachable keeps cached manifest unchanged"
    (let service, _, publish_count, _, routes =
       make161
         [ (manifest_url161 "https://a161.example", Ok (200, auth_a161)) ]
     in
     match W.add service "https://a161.example" with
     | Ok _ ->
         routes := [];
         W.refresh service = false && !publish_count = 1
     | Error _ -> false);
  check "D161 refresh dropped source true publish cache cleared"
    (let service, kv_tbl, publish_count, _, routes =
       make161
         [ (manifest_url161 "https://a161.example", Ok (200, auth_a161)) ]
     in
     match W.add service "https://a161.example" with
     | Ok _ ->
         routes := [];
         Hashtbl.remove kv_tbl (W.manifest_key "https://a161.example");
         W.refresh service = true && !publish_count = 2
         && W.entries service = []
     | Error _ -> false);
  check "D161 remove clears sources manifest config cache publish"
    (let service, kv_tbl, publish_count, _, _ =
       make161
         [ (manifest_url161 "https://a161.example", Ok (200, auth_a161)) ]
     in
     match W.add service "https://a161.example" with
     | Error _ -> false
     | Ok entry ->
         ignore (W.resolve_service service entry []);
         W.remove service "https://a161.example//";
         W.origins service = [] && !publish_count = 2
         && not (Hashtbl.mem kv_tbl (W.manifest_key entry.origin))
         && not (Hashtbl.mem kv_tbl (W.config_key entry.origin))
         && W.entries service = []);
  check "D161 remove unknown still publishes sources kept"
    (let service, _, publish_count, _, _ =
       make161
         [ (manifest_url161 "https://a161.example", Ok (200, auth_a161)) ]
     in
     match W.add service "https://a161.example" with
     | Ok _ ->
         W.remove service "https://other161.example";
         W.origins service = [ "https://a161.example" ]
         && !publish_count = 2
     | Error _ -> false);
  check "D161 resolve_service remote order headers kv"
    (let remote_manifest =
       {|{"auth":{"command":["login"],"env":"T"},"config":{"a":1},"remote_config":{"url":"https://cfg161.example/{env:NAME161}.json","headers":{"x-key":"{env:KEY161}"}}}|}
     in
     let service, kv_tbl, _, calls, _ =
       make161
         [
           (manifest_url161 "https://a161.example", Ok (200, remote_manifest));
           ( "https://cfg161.example/team.json",
             Ok (200, {|{"config":{"r":2}}|}) );
         ]
     in
     match W.add service "https://a161.example" with
     | Error _ -> false
     | Ok entry -> (
         match
           W.resolve_service service entry
             [ ("NAME161", "team"); ("KEY161", "secret161") ]
         with
         | Error _ -> false
         | Ok configs ->
             configs = [ parse161 {|{"a":1}|}; parse161 {|{"r":2}|} ]
             && List.hd !calls
                = ( "https://cfg161.example/team.json",
                    [
                      ("accept", "application/json");
                      ("x-key", "secret161");
                    ] )
             && (match
                   Hashtbl.find_opt kv_tbl (W.config_key entry.origin)
                 with
                | Some stored ->
                    Json.equal stored (Json.Array configs)
                | None -> false)));
  check "D161 resolve_service error leaves config kv untouched"
    (let service, kv_tbl, _, _, _ =
       make161
         [
           ( manifest_url161 "https://a161.example",
             Ok
               ( 200,
                 {|{"auth":{"command":["login"],"env":"T"},"remote_config":{"url":"https://cfg161.example/x.json"}}|}
               ) );
         ]
     in
     match W.add service "https://a161.example" with
     | Error _ -> false
     | Ok entry ->
         (match W.resolve_service service entry [] with
          | Error message ->
              message
              = "Failed to load wellknown remote config from \
                 https://cfg161.example/x.json: no route161"
          | Ok _ -> false)
         && not (Hashtbl.mem kv_tbl (W.config_key entry.origin)));
  check "D161 resolve_service embedded only and empty"
    (let service, kv_tbl, _, _, _ =
       make161
         [ (manifest_url161 "https://a161.example", Ok (200, auth_a161)) ]
     in
     match W.add service "https://a161.example" with
     | Error _ -> false
     | Ok entry ->
         W.resolve_service service entry []
         = Ok [ parse161 {|{"a":1}|} ]
         &&
         let bare : W.entry =
           {
             origin = "https://bare161.example";
             integration_id = "https://bare161.example";
             manifest = { auth = None; config = None; remote_config = None };
           }
         in
         W.resolve_service service bare [] = Ok []
         && Hashtbl.find_opt kv_tbl (W.config_key bare.origin)
            = Some (Json.Array []));
  check "D161 resolve top-level success and inspect error"
    (let service, _, _, _, _ =
       make161
         [ (manifest_url161 "https://a161.example", Ok (200, auth_a161)) ]
     in
     W.resolve service.http ~origin:"https://a161.example///" ()
     = Ok [ parse161 {|{"a":1}|} ]
     && (match
           W.resolve service.http ~origin:"https://down161.example" ()
         with
        | Error message ->
            message
            = "Failed to load wellknown manifest from \
               https://down161.example/.well-known/opencode: no route161"
        | Ok _ -> false));
  check "D161 fetch_json boundaries and wording"
    (let service, _, _, _, routes =
       make161 [ ("https://f161.example/x", Ok (199, {|{}|})) ]
     in
     let fetch () =
       W.fetch_json service.http ~url:"https://f161.example/x" ~headers:[]
         ~what:"thing161"
     in
     fetch ()
     = Error
         "Failed to load thing161 from https://f161.example/x: status 199"
     && (routes := [ ("https://f161.example/x", Ok (299, {|{"k":1}|})) ];
         fetch () = Ok (parse161 {|{"k":1}|}))
     && (routes := [ ("https://f161.example/x", Ok (300, {|{}|})) ];
         fetch ()
         = Error
             "Failed to load thing161 from https://f161.example/x: status \
              300")
     && (routes := [ ("https://f161.example/x", Error "boom161") ];
         fetch ()
         = Error
             "Failed to load thing161 from https://f161.example/x: boom161")
     && (routes := [ ("https://f161.example/x", Ok (200, "not json")) ];
         match fetch () with
         | Error message ->
             String.length message
             > String.length
                 "Failed to load thing161 from https://f161.example/x: "
             && String.sub message 0
                  (String.length
                     "Failed to load thing161 from https://f161.example/x: ")
                = "Failed to load thing161 from https://f161.example/x: "
         | Ok _ -> false));
  check "D161 load_entry load_source snapshot entry_equal with_lock"
    (let service, _, _, _, _ =
       make161
         [
           (manifest_url161 "https://b161.example", Ok (200, auth_b161));
           (manifest_url161 "https://a161.example", Ok (200, auth_a161));
         ]
     in
     W.with_lock service (fun () -> 41) = 41
     && (match
           ( W.load_entry service "https://b161.example",
             W.load_source service "https://a161.example",
             W.load_source service "https://gone161.example" )
         with
        | Ok entry_b, Some entry_a, None ->
            W.entry_equal entry_a entry_a
            && not (W.entry_equal entry_a entry_b)
            && List.map
                 (fun (entry : W.entry) -> entry.origin)
                 (W.snapshot service)
               = []
        | _ -> false));
  check "D161 snapshot sorted after adds"
    (let service, _, _, _, _ =
       make161
         [
           (manifest_url161 "https://b161.example", Ok (200, auth_b161));
           (manifest_url161 "https://a161.example", Ok (200, auth_a161));
         ]
     in
     match
       ( W.add service "https://b161.example",
         W.add service "https://a161.example" )
     with
     | Ok _, Ok _ ->
         List.map (fun (entry : W.entry) -> entry.origin)
           (W.snapshot service)
         = [ "https://a161.example"; "https://b161.example" ]
     | _ -> false);
  (* D162: Form_elicitation boundary (credential gating, schema
     representability, properties, answer mapping, create_params;
     zero refs before, codemode faces skipped per muse 89656). *)
  let module F = Form_elicitation in
  let parse162 = Json.parse_exn in
  let fld162 text =
    match F.field_of_json (parse162 text) with
    | Some field -> field
    | None -> failwith "fld162"
  in
  let schema162 ?(form = true) ?(kind = "question") fields =
    F.requested_schema ~form_elicitation:form
      ~metadata:(Some (Json.Object [ ("kind", Json.String kind) ]))
      ~fields:(List.map parse162 fields)
  in
  check "D162 unshown question message exact"
    (F.unshown_question_message
    = "The question couldn't be shown to the user in this client. \
       Continue without an answer: make reasonable assumptions and \
       state them, or ask the user in your reply if you can't proceed.");
  check "D162 credential_like_text variants"
    (F.credential_like_text "Password"
    && F.credential_like_text "my PASSPHRASE here"
    && F.credential_like_text "a secret"
    && F.credential_like_text "tokens"
    && F.credential_like_text "API-KEY"
    && F.credential_like_text "api_key"
    && F.credential_like_text "api key"
    && F.credential_like_text "apikey"
    && F.credential_like_text "credentials"
    && F.credential_like_text "private-key"
    && F.credential_like_text "private key"
    && (not (F.credential_like_text "keyboard"))
    && (not (F.credential_like_text "author"))
    && not (F.credential_like_text ""));
  check "D162 field_of_json full"
    (let f =
       fld162
         {|{"key":"name162","type":"string","title":"Name","description":"Your name","required":true,"custom":true,"hidden":false,"default":"bob","options":[{"value":"a","label":"A","description":"first"},{"value":"b","label":"B"}],"format":"email","minLength":2,"maxLength":9,"pattern":"^x","minimum":1.5,"maximum":10,"minItems":1,"maxItems":3,"when":{"k":1}}|}
     in
     f.F.key = "name162" && f.F.type_ = "string" && f.F.title = Some "Name"
     && f.F.description = Some "Your name" && f.F.required && f.F.custom
     && (not f.F.hidden)
     && f.F.default = Some (Json.String "bob")
     && f.F.options = [ ("a", "A", Some "first"); ("b", "B", None) ]
     && f.F.format = Some "email" && f.F.min_length = Some 2
     && f.F.max_length = Some 9 && f.F.pattern = Some "^x"
     && f.F.minimum = Some 1.5 && f.F.maximum = Some 10.0
     && f.F.min_items = Some 1 && f.F.max_items = Some 3
     && f.F.when_ = Some (parse162 {|{"k":1}|}));
  check "D162 field_of_json rejects and defaults"
    (F.field_of_json (parse162 {|"x"|}) = None
    && F.field_of_json (parse162 {|{"type":"string"}|}) = None
    && F.field_of_json (parse162 {|{"key":"k"}|}) = None
    && F.field_of_json (parse162 {|{"key":1,"type":"string"}|}) = None
    &&
    let f =
      fld162
        {|{"key":"k162","type":"number","required":"yes","minLength":1.5,"minimum":"3","options":[{"value":"a"},{"value":1,"label":"B"},{"value":"c","label":"C","description":2},"junk"]}|}
    in
    (not f.F.required) && (not f.F.custom) && (not f.F.hidden)
    && f.F.title = None && f.F.default = None && f.F.min_length = None
    && f.F.minimum = None && f.F.options = [ ("c", "C", None) ]);
  check "D162 is_select matrix"
    ((not
        (F.is_select (fld162 {|{"key":"a","type":"string"}|})))
    && F.is_select
         (fld162
            {|{"key":"a","type":"string","options":[{"value":"x","label":"X"}]}|})
    && F.is_select (fld162 {|{"key":"a","type":"multiselect"}|})
    && (not
          (F.is_select
             (fld162
                {|{"key":"a","type":"number","options":[{"value":"x","label":"X"}]}|})))
    && not (F.is_select (fld162 {|{"key":"a","type":"boolean"}|})));
  check "D162 credential_like sources"
    (F.credential_like (fld162 {|{"key":"api_token","type":"string"}|})
    && F.credential_like
         (fld162 {|{"key":"a","type":"string","title":"Your password"}|})
    && F.credential_like
         (fld162
            {|{"key":"a","type":"string","description":"the secret value"}|})
    && F.credential_like
         (fld162
            {|{"key":"a","type":"string","options":[{"value":"x","label":"Use token"}]}|})
    && (not
          (F.credential_like
             (fld162
                {|{"key":"a","type":"number","options":[{"value":"x","label":"Use token"}]}|})))
    && not (F.credential_like (fld162 {|{"key":"color","type":"string"}|})));
  check "D162 elicited strips custom only for credential select"
    (let cred_select =
       fld162
         {|{"key":"mode","type":"string","custom":true,"options":[{"value":"x","label":"Token"}]}|}
     in
     (not (F.elicited cred_select).F.custom)
     &&
     let plain_select =
       fld162
         {|{"key":"mode","type":"string","custom":true,"options":[{"value":"x","label":"Fast"}]}|}
     in
     (F.elicited plain_select).F.custom
     &&
     let cred_plain =
       fld162 {|{"key":"password","type":"string","custom":true}|}
     in
     (F.elicited cred_plain).F.custom);
  check "D162 collects_secret matrix"
    ((not
        (F.collects_secret
           (fld162 {|{"key":"password","type":"boolean"}|})))
    && (not
          (F.collects_secret
             (fld162
                {|{"key":"mode","type":"string","options":[{"value":"x","label":"Token"}]}|})))
    && F.collects_secret
         (fld162
            {|{"key":"mode","type":"string","custom":true,"options":[{"value":"x","label":"Token"}]}|})
    && F.collects_secret (fld162 {|{"key":"password","type":"string"}|})
    && F.collects_secret (fld162 {|{"key":"token","type":"number"}|})
    && not (F.collects_secret (fld162 {|{"key":"color","type":"string"}|})));
  check "D162 custom_key"
    (F.custom_key (fld162 {|{"key":"color","type":"string"}|})
    = "color_custom");
  check "D162 representable defaults"
    (let select default =
       fld162
         (Printf.sprintf
            {|{"key":"c","type":"string","default":%s,"options":[{"value":"a","label":"A"},{"value":"b","label":"B"}]}|}
            default)
     in
     F.representable (select {|"a"|}) [ "c" ]
     && (not (F.representable (select {|"z"|}) [ "c" ]))
     && F.representable (select "1") [ "c" ]
     &&
     let multi =
       fld162
         {|{"key":"c","type":"multiselect","default":["a",1],"options":[{"value":"a","label":"A"}]}|}
     in
     F.representable multi [ "c" ]
     &&
     let multi_bad =
       fld162
         {|{"key":"c","type":"multiselect","default":["z"],"options":[{"value":"a","label":"A"}]}|}
     in
     (not (F.representable multi_bad [ "c" ]))
     && F.representable (fld162 {|{"key":"n","type":"number"}|}) [ "n" ]
     && F.representable (fld162 {|{"key":"s","type":"string"}|}) [ "s" ]);
  check "D162 representable custom gates"
    (let custom_string extra =
       fld162
         (Printf.sprintf
            {|{"key":"c","type":"string","custom":true,%s"options":[{"value":"a","label":"A"}]}|}
            extra)
     in
     F.representable (custom_string "") [ "c" ]
     && (not (F.representable (custom_string {|"required":true,|}) [ "c" ]))
     && (not (F.representable (custom_string "") [ "c"; "c_custom" ]))
     &&
     let custom_multi extra =
       fld162
         (Printf.sprintf
            {|{"key":"c","type":"multiselect","custom":true,%s"options":[{"value":"a","label":"A"}]}|}
            extra)
     in
     F.representable (custom_multi "") [ "c" ]
     && (not (F.representable (custom_multi {|"minItems":1,|}) [ "c" ]))
     && not (F.representable (custom_multi {|"maxItems":2,|}) [ "c" ]));
  check "D162 number_json"
    (F.number_json 3.0 = Json.Number "3"
    && F.number_json 2.5 = Json.Number "2.5"
    && F.number_json (-0.5) = Json.Number "-0.5"
    && F.number_json 100000.0 = Json.Number "100000");
  check "D162 string_constraints"
    (F.string_constraints
       (fld162
          {|{"key":"s","type":"string","format":"email","minLength":2,"maxLength":9,"pattern":"^x"}|})
     = [
         ("format", Json.String "email");
         ("minLength", Json.Number "2");
         ("maxLength", Json.Number "9");
         ("pattern", Json.String "^x");
       ]
    && F.string_constraints
         (fld162 {|{"key":"s","type":"string","required":true}|})
       = [ ("minLength", Json.Number "1") ]
    && F.string_constraints
         (fld162
            {|{"key":"s","type":"string","required":true,"minLength":0}|})
       = [ ("minLength", Json.Number "1") ]
    && F.string_constraints
         (fld162
            {|{"key":"s","type":"string","required":true,"minLength":3}|})
       = [ ("minLength", Json.Number "3") ]
    && F.string_constraints (fld162 {|{"key":"s","type":"string"}|}) = []
    && F.string_constraints
         (fld162 {|{"key":"s","type":"string","minLength":0}|})
       = [ ("minLength", Json.Number "0") ]);
  check "D162 options_json base and default properties"
    (F.options_json
       (fld162
          {|{"key":"c","type":"string","options":[{"value":"a","label":"A","description":"first"},{"value":"b","label":"B"}]}|})
     = parse162
         {|[{"const":"a","title":"A","description":"first"},{"const":"b","title":"B"}]|}
    && F.base_properties
         (fld162
            {|{"key":"c","type":"string","title":"T","description":"D"}|})
       = [ ("title", Json.String "T"); ("description", Json.String "D") ]
    && F.base_properties (fld162 {|{"key":"c","type":"string"}|}) = []
    && F.default_property
         (fld162 {|{"key":"c","type":"string","default":null}|})
       = [ ("default", Json.Null) ]
    && F.default_property (fld162 {|{"key":"c","type":"string"}|}) = []);
  check "D162 other_property"
    (F.other_property
       (fld162 {|{"key":"color","type":"string","required":true}|})
       "Type your own answer"
     = ( "color_custom",
         parse162
           {|{"type":"string","title":"color (other)","description":"Type your own answer","minLength":1}|} )
    && F.other_property
         (fld162
            {|{"key":"color","type":"multiselect","title":"Colour","required":true}|})
         "Add your own answer"
       = ( "color_custom",
           parse162
             {|{"type":"string","title":"Colour (other)","description":"Add your own answer"}|} ));
  check "D162 properties plain string and select custom"
    (F.properties
       (fld162
          {|{"key":"name","type":"string","title":"Name","required":true,"default":"bob"}|})
     = [
         ( "name",
           parse162
             {|{"type":"string","title":"Name","minLength":1,"default":"bob"}|} );
       ]
    && F.properties
         (fld162
            {|{"key":"c","type":"string","custom":true,"options":[{"value":"a","label":"A"}]}|})
       = [
           ( "c",
             parse162
               {|{"type":"string","oneOf":[{"const":"a","title":"A"}]}|} );
           ( "c_custom",
             parse162
               {|{"type":"string","title":"c (other)","description":"Type your own answer"}|} );
         ]);
  check "D162 properties multiselect number boolean unknown"
    (F.properties
       (fld162
          {|{"key":"c","type":"multiselect","required":true,"maxItems":2,"custom":true,"options":[{"value":"a","label":"A"}]}|})
     = [
         ( "c",
           parse162
             {|{"type":"array","items":{"anyOf":[{"const":"a","title":"A"}]},"minItems":1,"maxItems":2}|} );
         ( "c_custom",
           parse162
             {|{"type":"string","title":"c (other)","description":"Add your own answer"}|} );
       ]
    && F.properties
         (fld162
            {|{"key":"n","type":"integer","minimum":1.5,"maximum":10,"default":3}|})
       = [
           ( "n",
             parse162
               {|{"type":"integer","minimum":1.5,"maximum":10,"default":3}|} );
         ]
    && F.properties
         (fld162 {|{"key":"b","type":"boolean","default":true}|})
       = [ ("b", parse162 {|{"type":"boolean","default":true}|}) ]
    && F.properties (fld162 {|{"key":"x","type":"external"}|}) = []);
  check "D162 requested_schema kind gates"
    (schema162 ~form:false [ {|{"key":"a","type":"string"}|} ] = None
    && schema162 ~kind:"other" [ {|{"key":"a","type":"string"}|} ] = None
    && F.requested_schema ~form_elicitation:true ~metadata:None
         ~fields:[ parse162 {|{"key":"a","type":"string"}|} ]
       = None
    && schema162 ~kind:"websearch.provider"
         [ {|{"key":"a","type":"string"}|} ]
       <> None
    && schema162 [ {|{"key":"a"}|} ] = None);
  check "D162 requested_schema secret gates"
    (schema162 [ {|{"key":"password","type":"string"}|} ] = None
    && schema162 [ {|{"key":"password","type":"boolean"}|} ] <> None
    &&
    match
      schema162
        [
          {|{"key":"mode","type":"string","custom":true,"options":[{"value":"x","label":"Token"}]}|};
        ]
    with
    | Some (Json.Object top) -> (
        match List.assoc_opt "properties" top with
        | Some (Json.Object props) ->
            List.mem_assoc "mode" props
            && not (List.mem_assoc "mode_custom" props)
        | _ -> false)
    | _ -> false);
  check "D162 requested_schema external when hidden"
    (schema162 [ {|{"key":"x","type":"external"}|} ] = None
    && schema162 [ {|{"key":"a","type":"string","when":{"k":1}}|} ] = None
    && schema162
         [ {|{"key":"a","type":"string","hidden":true,"required":true}|} ]
       = None
    &&
    match
      schema162
        [
          {|{"key":"h","type":"string","hidden":true,"required":true,"default":"d"}|};
          {|{"key":"a","type":"string","required":true}|};
        ]
    with
    | Some schema ->
        schema
        = parse162
            {|{"type":"object","properties":{"a":{"type":"string","minLength":1}},"required":["a"]}|}
    | None -> false);
  check "D162 requested_schema representable and shape"
    (schema162
       [
         {|{"key":"c","type":"string","default":"z","options":[{"value":"a","label":"A"}]}|};
       ]
     = None
    && schema162
         [
           {|{"key":"c","type":"string","custom":true,"required":true,"options":[{"value":"a","label":"A"}]}|};
         ]
       = None
    &&
    match
      schema162
        [
          {|{"key":"name","type":"string","required":true}|};
          {|{"key":"age","type":"integer"}|};
        ]
    with
    | Some schema ->
        schema
        = parse162
            {|{"type":"object","properties":{"name":{"type":"string","minLength":1},"age":{"type":"integer"}},"required":["name"]}|}
    | None -> false);
  check "D162 field_answer hidden and external"
    (F.field_answer
       (fld162
          {|{"key":"h","type":"string","hidden":true,"default":"d"}|})
       [ ("h", Json.String "given") ]
     = Some (Json.String "d")
    && F.field_answer
         (fld162 {|{"key":"h","type":"external","hidden":true}|})
         [ ("h", Json.String "given") ]
       = Some (Json.String "given")
    && F.field_answer
         (fld162 {|{"key":"h","type":"string","hidden":true}|})
         [ ("h", Json.String "given") ]
       = None);
  check "D162 field_answer custom string"
    (let f =
       fld162
         {|{"key":"c","type":"string","custom":true,"options":[{"value":"a","label":"A"}]}|}
     in
     F.field_answer f
       [ ("c", Json.String "a"); ("c_custom", Json.String "  mine ") ]
     = Some (Json.String "  mine ")
     && F.field_answer f
          [ ("c", Json.String "a"); ("c_custom", Json.String "   ") ]
        = Some (Json.String "a")
     && F.field_answer f
          [ ("c", Json.String "a"); ("c_custom", Json.Number "1") ]
        = Some (Json.String "a")
     &&
     let plain =
       fld162
         {|{"key":"c","type":"string","options":[{"value":"a","label":"A"}]}|}
     in
     F.field_answer plain
       [ ("c", Json.String "a"); ("c_custom", Json.String "mine") ]
     = Some (Json.String "a"));
  check "D162 field_answer custom multiselect"
    (let f =
       fld162
         {|{"key":"c","type":"multiselect","custom":true,"options":[{"value":"a","label":"A"}]}|}
     in
     F.field_answer f
       [
         ("c", Json.Array [ Json.String "a" ]);
         ("c_custom", Json.String "mine");
       ]
     = Some (Json.Array [ Json.String "a"; Json.String "mine" ])
     && F.field_answer f [ ("c_custom", Json.String "mine") ]
        = Some (Json.Array [ Json.String "mine" ])
     && F.field_answer f
          [ ("c", Json.String "a"); ("c_custom", Json.String "mine") ]
        = Some (Json.Array [ Json.String "mine" ]));
  check "D162 answer accept mapping"
    (F.answer
       ~fields:
         (List.map parse162
            [
              {|{"key":"name","type":"string"}|};
              {|{"key":"h","type":"string","hidden":true,"default":"d"}|};
              {|{"key":"missing","type":"string"}|};
              {|{"key":"bad"}|};
              {|{"key":"mode","type":"string","custom":true,"options":[{"value":"x","label":"Token"}]}|};
            ])
       ~action:"accept"
       ~content:
         (Some
            (parse162
               {|{"name":"bob","mode":"x","mode_custom":"typed"}|}))
     = Some
         [
           ("name", Json.String "bob");
           ("h", Json.String "d");
           ("mode", Json.String "x");
         ]
    && F.answer
         ~fields:
           (List.map parse162
              [
                {|{"key":"name","type":"string"}|};
                {|{"key":"h","type":"string","hidden":true,"default":"d"}|};
              ])
         ~action:"accept" ~content:None
       = Some [ ("h", Json.String "d") ]
    && F.answer
         ~fields:[ parse162 {|{"key":"name","type":"string"}|} ]
         ~action:"decline"
         ~content:(Some (parse162 {|{"name":"bob"}|}))
       = None
    && F.answer
         ~fields:[ parse162 {|{"key":"name","type":"string"}|} ]
         ~action:"cancel" ~content:None
       = None);
  check "D162 create_params"
    (F.create_params ~session_id:"s162" ~tool_call_id:"t162"
       ~message:"pick"
       ~requested_schema:(parse162 {|{"type":"object"}|})
       ()
     = parse162
         {|{"mode":"form","sessionId":"s162","toolCallId":"t162","message":"pick","requestedSchema":{"type":"object"}}|}
    && F.create_params ~session_id:"s162" ~message:"pick"
         ~requested_schema:(parse162 {|{"type":"object"}|})
         ()
       = parse162
           {|{"mode":"form","sessionId":"s162","message":"pick","requestedSchema":{"type":"object"}}|});
  print_endline "test_serve_slice_a ok"
