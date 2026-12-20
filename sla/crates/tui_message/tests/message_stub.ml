(* Message face stub: record/variant shapes and id/time_created/
   tool_state_status verbatim from lib/message.ml (json 64-71,
   model_ref 74, error 105-110, tokens 169-175, tool_content
   178-180, tool_state 183-200 + status 202-206,
   assistant_content 210-240, base 246-250, location_ref 311,
   shell_output 314-319, compaction_status 322-339,
   assistant_snapshot/retry 341-347, t 349-411, base_of/id/
   time_created 426-441). now_ms is scripted through the
   TM_NOW_MS environment variable (host clock injection; the
   SLA harness sets TmHost.now_ms to the same value). The
   message crate only carries the Json enum, so the full
   Message face is not ported yet. *)

type json =
  | Null
  | Bool of bool
  | Int of int
  | Float of float
  | String of string
  | Array of json list
  | Object of (string * json) list

(* Model.Ref *)
type model_ref = { id : string; providerID : string; variant : string option }
type error = {
  type_ : string;
  message : string;
  status : int option;
  retryAfterMs : int option;
}
type tokens = {
  input : float;
  output : float;
  reasoning : float;
  cache_read : float;
  cache_write : float;
}

(* Tool.Content *)
type tool_content =
  | ToolText of { text : string }
  | ToolFile of { uri : string; mime : string; name : string option }

(* Session.Message.ToolState, tagged by status *)
type tool_state =
  | Streaming of { input : string }
  | Running of {
      input : (string * json) list;
      metadata : (string * json) list;
      data : json option;
    }
  | Completed of {
      input : (string * json) list;
      content : tool_content list;
      metadata : (string * json) list option;
    }
  | Error of {
      input : (string * json) list;
      error : error;
      content : tool_content list option;
      metadata : (string * json) list option;
    }

let tool_state_status = function
  | Streaming _ -> "streaming"
  | Running _ -> "running"
  | Completed _ -> "completed"
  | Error _ -> "error"
type assistant_content =
  | Text of { text : string; native : (string * json) list option }
  | Reasoning of {
      text : string;
      native : (string * json) list option;
      time_created : int64 option;
      time_completed : int64 option;
    }
  (* Canonical compaction part (ai schema/messages.ts): an
     encrypted checkpoint (Responses) or a summary text
     (Anthropic), replayed only to its originating provider/API.
     It appears in native compaction windows, not in ordinary
     session replies. *)
  | Compaction_part of {
      provider : string;
      id : string option;
      encrypted : string option;
      text : string option;
    }
  | Tool of {
      id : string;
      name : string;
      executed : bool option;
      native : (string * json) list option;
      state : tool_state;
      time_created : int64;
      time_ran : int64 option;
      time_completed : int64 option;
    }

let assistant_content_type = function
  | Text _ -> "text"
  | Reasoning _ -> "reasoning"
  | Compaction_part _ -> "compaction"
  | Tool _ -> "tool"

type base = {
  id : string;
  metadata : (string * json) list option;
  time_created : int64;
}
let now_ms () =
  match Sys.getenv_opt "TM_NOW_MS" with
  | Some value -> (try Int64.of_string value with _ -> 0L)
  | None -> 0L

type location_ref = { directory : string; workspaceID : string option }

(* Shell.Output (schema/src/shell.ts) *)
type shell_output = {
  output : string;
  cursor : int;
  size : int;
  truncated : bool;
}

(* Session.Message.Info variants (session-message.ts). *)
type compaction_status =
  | Compaction_running of { summary : string }
  | Compaction_completed of {
      model : model_ref option;
      credentialID : string option;
      native_messages : json list option;
      (* Native record keys other than [messages], preserved so an
         export/import round trip keeps the whole native record. *)
      native_extra : (string * json) list;
      summary : string;
      cost : float option;
      tokens : tokens option;
    }
  | Compaction_failed of {
      error : error;
      cost : float option;
      tokens : tokens option;
    }
(* Session.Message.Assistant snapshot / retry (session-message.ts) *)
type assistant_snapshot = {
  start : string option;
  end_ : string option;
  files : string list option;
}

type assistant_retry = { attempt : int; at : int64; error : error }

type t =
  | User of {
      base : base;
      text : string;
      files : json list option;
      agents : json list option;
      skills : json list option;
    }
  | Assistant of {
      base : base;
      agent : string;
      model : model_ref;
      credentialID : string option;
      content : assistant_content list;
      snapshot : assistant_snapshot option;
      finish : string option;
      rawFinish : string option;
      native : (string * json) list option;
      cost : float option;
      tokens : tokens option;
      error : error option;
      retry : assistant_retry option;
      time_first_token : int64 option;
      time_streamed : int64 option;
      time_completed : int64 option;
    }
  | System of { base : base; text : string; description : string option }
  | Synthetic of { base : base; text : string; description : string option }
  | AgentSelected of {
      base : base;
      agent : string;
      previous : string option;
    }
  | ModelSelected of {
      base : base;
      model : model_ref;
      previous : model_ref option;
    }
  | Idle of { base : base; outcome : string; error : error option }
  | Compaction of {
      base : base;
      reason : string; (* auto | manual *)
      status : compaction_status;
    }
  | LocationSwitched of {
      base : base;
      location : location_ref;
      projectID : string option;
      subpath : string option;
      previous :
        (location_ref * string option * string option) option;
        (* previous location, projectID, subpath *)
    }
  | Skill of { base : base; skill : string; name : string; text : string }
  | Shell of {
      base : base;
      shellID : string;
      command : string;
      status : string; (* running | exited | timeout | killed *)
      exit : float option;
      output : shell_output option;
      time_completed : int64 option;
    }
let base_of = function
  | User m -> m.base
  | Assistant m -> m.base
  | System m -> m.base
  | Synthetic m -> m.base
  | AgentSelected m -> m.base
  | ModelSelected m -> m.base
  | Idle m -> m.base
  | Compaction m -> m.base
  | LocationSwitched m -> m.base
  | Skill m -> m.base
  | Shell m -> m.base

let id message = (base_of message).id

let time_created message = (base_of message).time_created
