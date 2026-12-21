(* Face for Pty (Stage B): Ticket store shape and make verbatim
   from lib/pty.ml; registries record creation parameters and
   poll counts, and poll flushes scripted events through the
   stored on_event (the record_event wiring under test). *)

type registry = {
  mutable polls : int;
  directory : string;
  on_event : string -> Json.t -> unit;
  scripted : (string * Json.t) list ref;
}

let make_registry ?(on_event = fun _ _ -> ()) ~directory () =
  { polls = 0; directory; on_event; scripted = ref [] }

let poll registry =
  registry.polls <- registry.polls + 1;
  List.iter (fun (type_, data) -> registry.on_event type_ data) !(registry.scripted);
  registry.scripted := []

module Persistent = struct
  type registry = {
    mutable polls : int;
    root : string;
    handoff : Json.t option;
    on_event : string -> Json.t -> unit;
    scripted : (string * Json.t) list ref;
  }

  let make ?(on_event = fun _ _ -> ()) ?root ?handoff () =
    {
      polls = 0;
      root = (match root with Some root -> root | None -> "");
      handoff;
      on_event;
      scripted = ref [];
    }

  let poll registry =
    registry.polls <- registry.polls + 1;
    List.iter (fun (type_, data) -> registry.on_event type_ data) !(registry.scripted);
    registry.scripted := []
end

module Ticket = struct
  type scope = {
    pty_id : string option;
    mcp_client : string option;
    directory : string option;
    workspace_id : string option;
  }

  type stored = { scope : scope; expires : float }

  type t = {
    tickets : (string, stored) Hashtbl.t;
    ttl_seconds : float;
    capacity : int;
  }

  let make ?(ttl_seconds = 60.) () =
    { tickets = Hashtbl.create 64; ttl_seconds; capacity = 10_000 }
end
