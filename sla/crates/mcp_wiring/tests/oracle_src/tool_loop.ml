(* Oracle face for Tool_loop: verbatim definition/call/settlement
   pieces from lib/tool_loop.ml; a reduced context; authorize with
   an ask log; execute_call settles unknown tools like the real
   dispatch's fallthrough; execute_calls_with is sequential
   (finished tick = index) with the real decline rule. *)

type codemode_option = Direct | Codemode | Full_codemode

type definition = {
  (* Effective (direct model) name: namespace tools flatten to
     [<namespace with dots as underscores>_<leaf>] (tool/runtime.ts
     effectiveName). *)
  name : string;
  id : string;
  description : string;
  (* options.codemode.description override shown in the Code Mode
     catalog/search instead of [description] (read/edit/write/
     patch/shell under full_codemode). *)
  codemode_description : string option;
  permission_action : string;
  codemode : codemode_option;
  namespace : string option;
  leaf_name : string;
  idempotent : bool;
  pinned : bool;
  (* ToolDefinition.async / native (ai schema/tools.ts): async
     tools may answer running-then-final; native present makes a
     provider-hosted tool. Built-ins declare neither. *)
  async_ : bool option;
  native : Message.json option;
  (* ToolDefinition.freeform: patch declares lark grammar
     (tool/plugin/patch.ts); other built-ins declare none. *)
  freeform : Ai_freeform.format option;
}

let definition ~name ~id ~description ~permission_action ~codemode
    ?codemode_description ?(pinned = false) ?async_ ?native ?freeform () =
  {
    name;
    id;
    description;
    codemode_description;
    permission_action;
    codemode;
    namespace = None;
    leaf_name = name;
    idempotent = false;
    pinned;
    async_;
    native;
    freeform;
  }

(* Code Mode path: tools.<namespace>.<leaf>, or the bare name. *)
let tools_interrupted : Message.error =
  { type_ = "aborted"; message = "Tool execution interrupted"; status = None; retryAfterMs = None }

let result_missing : Message.error =
  {
    type_ = "tool.result-missing";
    message = "Provider did not return a tool result";
    status = None;
    retryAfterMs = None;
  }

let declined_error : Message.error =
  {
    type_ = "aborted";
    message = "The user declined this tool call";
    status = None;
    retryAfterMs = None;
  }

(* QuestionTool.CancelledError dismissal (form esc, no
   message): step.ts failTool aborted with the reason
   message and the turn interrupts; it must never become
   model-facing tool output the model continues from. *)
let dismissed_error : Message.error =
  {
    type_ = "aborted";
    message = "The user dismissed this question";
    status = None;
    retryAfterMs = None;
  }


type call = {
  id : string;
  name : string;
  input : Message.json;
  provider_executed : bool;
}

let call ?(provider_executed = false) ~id ~name input =
  { id; name; input; provider_executed }

type outcome =
  | Completed of {
      content : Message.tool_content list;
      metadata : (string * Message.json) list option;
      output : Message.json option;
    }
  | Failed of Message.error
  | Declined

type settled = {
  call : call;
  outcome : outcome;
  (* ToolFailure metadata on a failed call (request_secret
     cancelled/skipped), carried into the error state. *)
  error_metadata : (string * Message.json) list option;
  (* Assistant content with the tool state settled, ready to
     persist / replay. *)
  content : Message.assistant_content;
}

let input_record = function Message.Object fields -> fields | _ -> []

let declined_error_for (call : call) =
  if call.name = "question" then dismissed_error else declined_error

let settled_content ?error_metadata call outcome =
  let state =
    match outcome with
    | Completed { content; metadata; _ } ->
        Message.Completed { input = input_record call.input; content; metadata }
    | Failed error ->
        Message.Error
          {
            input = input_record call.input;
            error;
            content = None;
            metadata = error_metadata;
          }
    | Declined ->
        Message.Error
          {
            input = input_record call.input;
            error = declined_error_for call;
            content = None;
            metadata = None;
          }
  in
  let now = Message.now_ms () in
  Message.Tool
    {
      id = call.id;
      name = call.name;
      executed = (if call.provider_executed then Some true else None);
      native = None;
      state;
      time_created = now;
      time_ran = Some now;
      time_completed = Some now;
    }

let settle ?error_metadata call outcome =
  {
    call;
    outcome;
    error_metadata;
    content = settled_content ?error_metadata call outcome;
  }

let failed call type_ message =
  settle call
    (Failed { Message.type_; message; status = None; retryAfterMs = None })

(* ToolFailure metadata lands on the settled tool state's
   metadata (step.ts failTool), beside the error, and on the
   settled record's error_metadata. *)
exception Blocked_call of Permission.blocked
exception Corrected_call of string
exception Declined_call
exception Interrupted_call

type context = {
  cwd : string;
  session_id : string;
  policy : Permission.policy;
  saved : (string * string) list ref;
  ask : Permission.request -> Permission.reply * string option;
  last_step : bool;
  ends_turn_tool : string option;
  codemode : bool;
  declined : bool ref;
  message_id : string option;
  on_save : string -> string -> unit;
  ask_log : (string * string) list ref;
}

let make_context ~cwd ~session_id ?(policy = Permission.empty)
    ?(saved = ref [])
    ?(ask =
      fun _ -> (Permission.Reject, Some Permission.permission_rejected_feedback))
    ?(last_step = false) ?ends_turn_tool ?(codemode = false) ?message_id
    ?(on_save = fun _ _ -> ()) () =
  {
    cwd;
    session_id;
    policy;
    saved;
    ask;
    last_step;
    ends_turn_tool;
    codemode;
    declined = ref false;
    message_id;
    on_save;
    ask_log = ref [];
  }

let script_ask_log context = !(context.ask_log)

let authorize context call ~action ~resources ~save =
  if !(context.declined) then raise Interrupted_call;
  let source =
    Option.map
      (fun message_id -> { Permission.message_id; id = call.id })
      context.message_id
  in
  let request =
    Permission.make_request ~session_id:context.session_id ~action ~resources
      ?save ?source ~metadata:[] ~tool_name:call.name ~tool_input:call.input ()
  in
  context.ask_log :=
    !(context.ask_log) @ [ (action, String.concat "," resources) ];
  match
    Permission.decide ~policy:context.policy ~saved:!(context.saved) request
  with
  | Permission.Allowed -> true
  | Permission.Denied blocked -> raise (Blocked_call blocked)
  | Permission.Asking request -> (
      match context.ask request with
      | Permission.Once, _ -> true
      | Permission.Always, _ ->
          (match request.save with
           | Some resources ->
               List.iter
                 (fun resource ->
                   if not (List.mem (action, resource) !(context.saved)) then begin
                     context.saved :=
                       !(context.saved) @ [ (action, resource) ];
                     context.on_save action resource
                   end)
                 resources
           | None -> ());
          true
      | Permission.Reject, Some feedback -> raise (Corrected_call feedback)
      | Permission.Reject, None ->
          context.declined := true;
          raise Declined_call)

let execute_call context call =
  try
    if call.provider_executed then settle call (Failed result_missing)
    else if context.last_step && Some call.name <> context.ends_turn_tool then
      failed call "tool.execution" "Tools are disabled on the last step."
    else
      failed call "tool.execution"
        (Printf.sprintf
           "No tool named \"%s\" is currently available. Please use a tool from the available tool list."
           call.name)
  with
  | Blocked_call blocked ->
      failed call "permission.rejected" (Permission.blocked_message blocked)
  | Corrected_call feedback -> failed call "permission.rejected" feedback
  | Declined_call -> settle call Declined
  | Interrupted_call -> settle call (Failed tools_interrupted)
  | Unix.Unix_error (err, _, _) ->
      failed call "unknown" (Unix.error_message err)
  | Sys_error message -> failed call "unknown" message
  | exn -> failed call "tool.execution" (Printexc.to_string exn)

(* Sequential: finished tick = index; a decline interrupts later
   non-declined settlements. *)
let execute_calls_with execute calls =
  let results =
    List.mapi
      (fun index call ->
        let settled =
          try execute call
          with exn -> failed call "tool.execution" (Printexc.to_string exn)
        in
        (index, settled))
      calls
  in
  let decline_at =
    List.fold_left
      (fun acc (index, settled) ->
        if settled.outcome = Declined then
          match acc with None -> Some index | Some _ as kept -> kept
        else acc)
      None results
  in
  List.map
    (fun (index, settled) ->
      match decline_at with
      | Some at when settled.outcome <> Declined && index > at ->
          settle settled.call (Failed tools_interrupted)
      | _ -> settled)
    results

let reset_declined context = context.declined := false

let execute_calls context calls =
  reset_declined context;
  execute_calls_with (execute_call context) calls
