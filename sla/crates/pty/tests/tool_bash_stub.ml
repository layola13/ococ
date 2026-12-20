(* Stub face for Tool_bash: only select_shell is reached by
   lib/pty.ml; scripted by the oracle, mirrored by PtHost
   default_shell in the SLA harness. *)
let script = ref "/bin/bash"
let select_shell () = !script
