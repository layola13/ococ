(* Oracle nontermination witnesses, run under timeout/ulimit:
   1. parent cycle a<->b: root() tail-loops forever.
   2. duplicated root id with parent=root: walk() re-expands
      children(root) forever (memory blowup).
   Select by argv. *)
open Tui_util
let node id parent_id = { id; parent_id }
let () =
  match Sys.argv.(1) with
  | "root-cycle" ->
      let r = session_family [ node "a" (Some "b"); node "b" (Some "a") ] "a" in
      Printf.printf "terminated %d\n" (List.length r)
  | "self-parent" ->
      let r = session_family [ node "a" (Some "a") ] "a" in
      Printf.printf "terminated %d\n" (List.length r)
  | _ ->
      let r =
        session_family
          [ node "root" None; node "root" (Some "root"); node "a" (Some "root") ]
          "a"
      in
      Printf.printf "terminated %d\n" (List.length r)
