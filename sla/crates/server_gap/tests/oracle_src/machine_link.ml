(* Face for Machine_link: relay_mode type verbatim from
   lib/machine_link.ml; registry records attach/configure calls
   for the Stage A differential. *)

type relay_mode = Public_relays | Custom_relays

type registry = {
  mutable attached_db : int;
  mutable relay_mode : relay_mode;
  mutable relay_configures : int;
}

let make_registry_face () =
  { attached_db = -1; relay_mode = Public_relays; relay_configures = 0 }

let attach_db registry db = registry.attached_db <- db.Sqlite_store.token

let configure_relays registry mode =
  registry.relay_mode <- mode;
  registry.relay_configures <- registry.relay_configures + 1
