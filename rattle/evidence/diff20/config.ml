(* Oracle substitute: Config.t subset for config_observers
   differential (slice 18, reused slice 20). Full lib/config.ml is 1083 lines
   with Model_ref/permission/provider dependencies;
   config_observers reads only shell / snapshots / extra.
   Field names, types and order below are verbatim from
   lib/config.ml type t (lines 68-95) restricted to those
   three fields; empty mirrors lib/config.ml empty for them. *)

type t = {
  shell : string option;
  snapshots : bool option;
  extra : (string * Json.t) list;
}

let empty = { shell = None; snapshots = None; extra = [] }
