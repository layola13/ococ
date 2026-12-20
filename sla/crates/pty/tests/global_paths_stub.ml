(* Stub face for Global_paths: record shape verbatim from
   lib/global_paths.ml; current() scripted state dir. *)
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
let script_state = ref "/state"
let current () =
  { home = ""; data = ""; cache = ""; config = "";
    state = !script_state; tmp = ""; bin = ""; log = "";
    repos = ""; db = "" }
