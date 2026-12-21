(* Face for Pty: Ticket store shape and make verbatim from
   lib/pty.ml; registry types are Stage B faces. *)

type registry = { mutable polls : int }

module Persistent = struct
  type registry = { mutable polls : int }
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
