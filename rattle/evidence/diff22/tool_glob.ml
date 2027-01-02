(* Oracle stub for slice22: Tool_glob rg seam. rg_outcome type
   verbatim from lib/tool_glob.ml 167-172; find_rg/run_rg are
   deterministic doubles driven by refs so fs_search.rg_files
   branching is differentially testable. Real rg spawn is host
   IO, injected in the Rattle port under the same contract:
   find_rg () -> path option; run_rg ~cwd ~args ~max_items
   ~is_item -> (rg_outcome, string) result. *)
type rg_outcome = {
  lines : string list;
  code : int;
  stderr : string;
  timed_out : bool;
}

let rg_present = ref false
let rg_result : (rg_outcome, string) result ref =
  ref (Error "Search is not available on local yet.")
let rg_calls : (string * string list * int) list ref = ref []

let find_rg () = if !rg_present then Some "/fake/rg" else None

let run_rg ~cwd ~args ~max_items ~is_item:_ =
  rg_calls := (cwd, args, max_items) :: !rg_calls;
  !rg_result
