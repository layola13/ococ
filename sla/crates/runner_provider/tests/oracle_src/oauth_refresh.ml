(* oracle_src oauth_refresh.ml  *)
type error = Authorization_error of string

let error_message = function Authorization_error message -> message

(* --- Refresh lock: credential-refresh:<id> file lock (flock) plus an
   in-process pending registry. Synchronous OCaml cannot join a
   running refresh the way Effect fibers do, so a re-entrant call for
   the same id reports the in-progress refresh instead of sharing it;
   separate processes still serialize on the file lock. --- *)
