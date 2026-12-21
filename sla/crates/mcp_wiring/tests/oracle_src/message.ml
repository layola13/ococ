(* Oracle face for Message: verbatim types from lib/message.ml;
   now_ms is scripted. *)

type json =
  | Null
  | Bool of bool
  | Int of int
  | Float of float
  | String of string
  | Array of json list
  | Object of (string * json) list

type error = {
  type_ : string;
  message : string;
  status : int option;
  retryAfterMs : int option;
}

type tool_content =
  | ToolText of { text : string }
  | ToolFile of { uri : string; mime : string; name : string option }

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

type assistant_content =
  | Text of { text : string; native : (string * json) list option }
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

let now_ref = ref 1700000000000L

let script_set_now ms = now_ref := ms

let now_ms () = !now_ref
