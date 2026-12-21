(* Narrow face of lib/provider_transport.ml: the process-wide
   interrupt flag, scripted by the oracle driver. *)

let interrupted_flag = ref false

let interrupted () = !interrupted_flag
