(* Substitute stub for lib/permission.ml, slice24.
   Extracted subset: reply/source/request field names
   (22-68; Message.json payloads projected to string),
   mode + auto_reply + noninteractive_reply +
   permission_rejected_feedback verbatim (727-751).
   Harness additions: call log + raise switches. *)
type reply = Once | Always | Reject

type source = { message_id : string; id : string }

type request = {
  id : string;
  session_id : string;
  action : string;
  resources : string list;
  save : string list option;
  source : source option;
  message : string option;
  required : bool;
  metadata : (string * string) list;
  metadata_json : (string * string) list option;
  tool_name : string option;
  tool_input : string option;
  scope : string option;
  files : string option;
}

type mode = Prompt | Autoaccept

let permission_rejected_feedback =
  "This non-interactive run cannot ask the user for permission, so the \
   request was rejected. Continue without this action."

let raise_auto : string option ref = ref None
let raise_noninteractive : string option ref = ref None

let auto_reply ~mode (request : request) =
  Message.log_add
    (Printf.sprintf "auto_reply mode=%s req=%s required=%b"
       (match mode with Prompt -> "prompt" | Autoaccept -> "autoaccept")
       request.id request.required);
  (match !raise_auto with Some m -> failwith m | None -> ());
  match mode with
  | Autoaccept when not request.required -> Some Once
  | _ -> None

let noninteractive_reply ~auto (request : request) =
  Message.log_add
    (Printf.sprintf "noninteractive_reply auto=%b req=%s required=%b" auto
       request.id request.required);
  (match !raise_noninteractive with Some m -> failwith m | None -> ());
  if auto && not request.required then (Once, None)
  else (Reject, Some permission_rejected_feedback)
