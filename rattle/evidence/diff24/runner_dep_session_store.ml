(* Substitute stub for lib/session_store.ml, slice24.
   Extracted subset: get (391) signature only; backing is a
   plain table (no lock/touch/eviction/backend). *)
type t = (string, Session.t) Hashtbl.t

let create () : t = Hashtbl.create 8
let put store session = Hashtbl.replace store session.Session.id session

let get store session_id =
  let found = Hashtbl.find_opt store session_id in
  Message.log_add
    (Printf.sprintf "store_get %s -> %s" session_id
       (match found with Some _ -> "some" | None -> "none"));
  found
