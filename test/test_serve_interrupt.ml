open Ocaml_opencode_lib

(* Scripted serve-interrupt differential, three cases (muse 83695,
   recon evidence/serve_interrupt_0756). Seam, honestly: production
   serve has no scripted-provider injection point (slice A note), so
   the two settlement branches are replayed verbatim from lib/cli.ml
   over the real Turn.fold/complete, Message.assistant and
   Session.record_turn_failure:
   - settle_final branch (stream_turn, cli.ml:10063): on
     Error "Step interrupted", fold collected events; only
     Turn.complete Ok with content<>[] adds an assistant carrying
     the aborted error; anything else adds nothing, no idle.
   - wake/serve branch (wake_session_ids, cli.ml:10285): on Error,
     Session.record_turn_failure with the typed aborted error:
     empty-content assistant finish=error, then idle
     outcome=interrupted; collected events are never folded.
   Publisher frames are not replayed here (turn_finish Error shape
   is pinned statically in the recon: flush fragments, fail only
   uncalled unsettled tools, execution.interrupted, status idle).

   Key precondition the recon missed: Turn.complete requires a
   terminal Finish event (turn.ml:865). A mid-stream interrupt
   (transport Interrupted_stream, cli.ml:11153) collects no Finish,
   so settle_final adds NOTHING -- partial content is dropped on
   both surfaces. Partial is kept only when Finish already landed
   before the interrupt (step-boundary / tool-settle interrupt).
   Cases A/B/C are mid-stream; A2/B2 are the Finish-landed
   controls that bound the recon claim. *)

let check name cond =
  if not cond then failwith ("test_serve_interrupt: " ^ name)

let model : Message.model_ref =
  { id = "gpt-x"; providerID = "openai"; variant = None }

let aborted : Message.error =
  {
    type_ = "aborted";
    message = "Step interrupted";
    status = None;
    retryAfterMs = None;
  }

let fresh id =
  let session =
    Session.create ~agent:"build" ~model
      ~location:{ Session.directory = "/work"; workspaceID = None }
      id
  in
  Session.add_user session "ping";
  session

(* Verbatim settle_final settlement (cli.ml:10063-10092, persist
   omitted). *)
let settle_final session events =
  match Turn.complete (Turn.fold events) with
  | Ok turn when turn.Turn.content <> [] ->
      ignore
        (Session.add_message session
           (Message.assistant ~agent:"build" ~model ~error:aborted
              ~time_completed:(Message.now_ms ())
              ~finish:(Turn.finish_reason_to_string turn.Turn.finish.reason)
              ~tokens:turn.Turn.tokens turn.Turn.content))
  | _ -> ()

(* Verbatim wake/serve error settlement (cli.ml:10285). *)
let wake_error session =
  Session.record_turn_failure ~agent:"build" ~model ~error:aborted session
    "Step interrupted"

let assistants session =
  List.filter_map
    (function
      | Message.Assistant { content; finish; error; _ } ->
          Some (content, finish, error)
      | _ -> None)
    (Session.history session)

let idles session =
  List.filter_map
    (function
      | Message.Idle { outcome; error; _ } -> Some (outcome, error)
      | _ -> None)
    (Session.history session)

let text_of content =
  List.filter_map
    (function Message.Text { text; _ } -> Some text | _ -> None)
    content
  |> String.concat ""

let tool_states content =
  List.filter_map
    (function
      | Message.Tool { id; state; _ } ->
          let tag =
            match state with
            | Message.Streaming _ -> "streaming"
            | Message.Running _ -> "running"
            | Message.Completed _ -> "completed"
            | Message.Error _ -> "error"
          in
          Some (id, tag)
      | _ -> None)
    content

let finish reason =
  Turn.Finish
    {
      finish = { reason; detail = None; raw = None };
      usage = None;
      native = None;
    }

let partial_text =
  [
    Turn.Text_start { id = "t1"; native = None };
    Turn.Text_delta { id = "t1"; text = "partial ans"; native = None };
  ]

let unsettled_tool =
  [
    Turn.Tool_call
      {
        id = "call1";
        name = "read";
        namespace = None;
        input =
          Message.Object [ ("path", Message.String "hello.txt") ];
        providerExecuted = None;
        native = None;
      };
  ]

(* Wake shape is identical in every case: empty assistant
   finish=error with aborted error, idle interrupted, outcome set. *)
let check_wake name session =
  (match assistants session with
  | [ (content, finish, error) ] ->
      check (name ^ " wake content empty") (content = []);
      check (name ^ " wake finish") (finish = Some "error");
      check (name ^ " wake error") (error = Some aborted)
  | _ -> failwith ("test_serve_interrupt: " ^ name ^ " wake shape"));
  (match idles session with
  | [ (outcome, error) ] ->
      check (name ^ " wake idle outcome") (outcome = "interrupted");
      check (name ^ " wake idle error") (error = Some aborted)
  | _ -> failwith ("test_serve_interrupt: " ^ name ^ " wake idle"));
  check (name ^ " wake session outcome")
    (session.Session.outcome = Some "interrupted")

let () =
  (* Case A: partial text, mid-stream interrupt (no Finish). *)
  let a_settle = fresh "ses_a_settle" in
  settle_final a_settle partial_text;
  check "A settle adds nothing" (assistants a_settle = []);
  check "A settle no idle" (idles a_settle = []);
  let a_wake = fresh "ses_a_wake" in
  wake_error a_wake;
  check_wake "A" a_wake;
  (* A2 control: Finish(stop) landed, then interrupt. settle_final
     keeps the partial text with aborted error, no idle; wake
     still drops it. This is the only shape where the recon
     keep-partial claim holds. *)
  let a2_settle = fresh "ses_a2_settle" in
  settle_final a2_settle (partial_text @ [ finish Turn.Stop ]);
  (match assistants a2_settle with
  | [ (content, finish, error) ] ->
      check "A2 settle keeps partial" (text_of content = "partial ans");
      check "A2 settle finish" (finish = Some "stop");
      check "A2 settle error" (error = Some aborted)
  | _ -> failwith "test_serve_interrupt: A2 settle shape");
  check "A2 settle no idle" (idles a2_settle = []);
  (* Case B: unsettled tool call, mid-stream interrupt. *)
  let b_settle = fresh "ses_b_settle" in
  settle_final b_settle unsettled_tool;
  check "B settle adds nothing" (assistants b_settle = []);
  check "B settle no idle" (idles b_settle = []);
  let b_wake = fresh "ses_b_wake" in
  wake_error b_wake;
  check_wake "B" b_wake;
  (* B2 control: Finish(tool_calls) landed, interrupt during tool
     settle. settle_final keeps the tool in its folded state --
     NOT failed by fail_unsettled_tools, which this branch never
     calls -- so history carries a call with no output. *)
  let b2_settle = fresh "ses_b2_settle" in
  settle_final b2_settle (unsettled_tool @ [ finish Turn.Tool_calls ]);
  (match assistants b2_settle with
  | [ (content, _, error) ] ->
      check "B2 settle error" (error = Some aborted);
      (match tool_states content with
      | [ ("call1", tag) ] ->
          check "B2 tool not failed" (tag = "running")
      | _ -> failwith "test_serve_interrupt: B2 tool shape")
  | _ -> failwith "test_serve_interrupt: B2 settle shape");
  check "B2 settle no idle" (idles b2_settle = []);
  (* Case C: interrupt before any output. *)
  let c_settle = fresh "ses_c_settle" in
  settle_final c_settle [];
  check "C settle adds nothing" (assistants c_settle = []);
  check "C settle no idle" (idles c_settle = []);
  let c_wake = fresh "ses_c_wake" in
  wake_error c_wake;
  check_wake "C" c_wake;
  print_endline "test_serve_interrupt ok"
