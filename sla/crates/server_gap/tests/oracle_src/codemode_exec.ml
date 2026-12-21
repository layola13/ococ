(* Face for Codemode_exec (Stage F): begin_handoff/clear_handoff
   keep a call log; begin returns the scripted saved count (the
   lib suspends running programs and counts written snapshots;
   server_gap ignores the count). *)

let log : string list ref = ref []
let scripted_begin_result = ref 0

let begin_handoff () =
  log := !log @ [ "begin" ];
  !scripted_begin_result

let clear_handoff () = log := !log @ [ "clear" ]
