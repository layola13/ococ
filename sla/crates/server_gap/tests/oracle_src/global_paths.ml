(* Face for Global_paths: scripted data/state roots (the
   /cwd-style seam); mkdir_p records the directory. *)

type t = { data : string; state : string }

let scripted_data = ref "/gp/data"
let scripted_state = ref "/gp/state"
let mkdir_record : string list ref = ref []

let current () = { data = !scripted_data; state = !scripted_state }

let mkdir_p dir = mkdir_record := !mkdir_record @ [ dir ]
