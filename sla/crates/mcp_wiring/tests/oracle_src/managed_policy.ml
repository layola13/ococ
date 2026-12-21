(* Oracle face: decision/denied verbatim from lib/managed_policy.ml. *)

let decision statements action resource =
  Permission.managed_decision statements action resource

let denied statements action resource =
  decision statements action resource = "deny"
