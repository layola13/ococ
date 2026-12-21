(* oracle_src permission.ml  *)
type effect = Allow | Deny | Ask

type rule = { action : string; resource : string; effect : effect }

type ruleset = rule list
