(* Face for Push_sender: notification/session_info records verbatim
   from lib/push_sender.ml; watcher type only. *)

type notification = {
  id : string;
  type_ : string;
  session_id : string;
  directory : string;
  time : int;
  title : string;
  body : string;
  data : Json.t;
  attention : bool;
}

type session_info = {
  id : string;
  parent_id : string option;
  title : string;
  directory : string;
  last_text : string option;
  last_message_id : string option;
  background : (string * int) list;
}

type watcher = { token : int }
