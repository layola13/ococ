(* Oracle substitute: Global_paths.t subset for config_wire
   differential (slice 20). config_wire reads only home/data.
   Record verbatim from lib/global_paths.ml lines 4-15. *)

type t = {
  home : string;
  data : string;
  cache : string;
  config : string;
  state : string;
  tmp : string;
  bin : string;
  log : string;
  repos : string;
  db : string;
}
