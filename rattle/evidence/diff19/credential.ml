(* Oracle substitute: Credential subset extract for
   slice 19. Verbatim from cat-sla lib/credential.ml
   lines 9-28 (metadata / value / entry types),
   lines 202-217 (stored / switched_subscriber / store /
   create_store) and lines 249-266 (active_entry).
   managed_policy.ml uses Credential.value metadata and
   Credential.active_entry only. *)

type metadata = (string * Json.t) list

type value =
  | Key of { key : string; metadata : metadata option }
  | OAuth of {
      method_id : string;
      refresh : string;
      access : string;
      expires : int;
      metadata : metadata option;
    }
  | External of { method_id : string; metadata : metadata option }

type entry = {
  id : string;
  integration_id : string;
  label : string;
  active : bool;
  value : value;
}

type stored = { entry : entry; seq : int }

(* Credential.Event.Switched subscribers (bus, global): a create
   that activates, an activate that changes the selection, and a
   remove of the selected credential publish the integration whose
   account changed, with the new credential id (None when none is
   left). *)
type switched_subscriber = integration_id:string -> string option -> unit

type store = {
  mutable rows : stored list;
  mutable next_seq : int;
  mutable switched_subscribers : switched_subscriber list;
}

let create_store () = { rows = []; next_seq = 0; switched_subscribers = [] }

let active_entry store integration_id =
  let candidates =
    List.filter (fun row -> row.entry.integration_id = integration_id) store.rows
  in
  (* currentActive: active desc, time_created desc, id desc. *)
  match
    List.sort
      (fun a b ->
        match (a.entry.active, b.entry.active) with
        | true, false -> -1
        | false, true -> 1
        | _ ->
            if a.seq <> b.seq then compare b.seq a.seq
            else String.compare b.entry.id a.entry.id)
      candidates
  with
  | row :: _ -> Some row.entry
  | [] -> None
