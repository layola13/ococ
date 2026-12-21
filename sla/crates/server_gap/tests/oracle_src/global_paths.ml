(* Face for Global_paths: scripted data/state roots (the
   /cwd-style seam); mkdir_p records the directory. Stage F adds
   the log root (heap_dump's default directory). *)

type t = { data : string; state : string; log : string }

let scripted_data = ref "/gp/data"
let scripted_state = ref "/gp/state"
let scripted_log = ref "/gp/data/log"
let mkdir_record : string list ref = ref []

let current () =
  { data = !scripted_data; state = !scripted_state; log = !scripted_log }

let mkdir_p dir = mkdir_record := !mkdir_record @ [ dir ]
