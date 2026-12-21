(* Stub face for lib/global_paths.ml: only [of_env] + [state],
   which lib/tui_sidebar.ml uses. The state dir is injected
   through the TSB_STATE environment variable so the oracle's
   real files land under the fixture root the SLA world table
   mirrors. *)
type t = { state : string }

let of_env getenv =
  let state =
    match getenv "TSB_STATE" with
    | Some value -> value
    | None -> "/tmp/ae8-tsb/state"
  in
  { state }
