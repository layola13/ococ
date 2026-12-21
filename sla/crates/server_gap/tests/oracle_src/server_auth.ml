(* Face for Server_auth: config record verbatim from
   lib/server_auth.ml; Stage A uses only the type. *)

type config = { password : string option; username : string }
