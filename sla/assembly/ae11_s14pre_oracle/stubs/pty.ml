(* AE11-S14-PRE oracle stub: Pty.unsetenv via Unix.putenv
   clearing is not equivalent; proxy_flag wraps it in try/with
   and oracle rows never call the env-mutating surfaces. *)
let unsetenv _name = ()
