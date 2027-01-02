(* Substitute stub for lib/session.ml, slice24.
   Extracted subset: t.model field (session.ml:37) and
   history (312); history list stored directly instead of
   messages_rev/cache. Harness: history logs its call. *)
type t = {
  id : string;
  mutable model : Message.model_ref option;
  history_list : Message.t list;
}

let make ~id ~model ~history = { id; model; history_list = history }

let history session =
  Message.log_add ("history " ^ session.id);
  session.history_list
