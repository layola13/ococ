(* Oracle stub: verbatim subset of cat-sla lib/config_discovery.ml
   lines 16 (join) and 22-35 (normalize), the only parts
   Instructions.contains_directory reaches. *)
let join = Global_paths.join

let normalize path =
  let absolute =
    if String.length path > 0 && path.[0] = '/' then path
    else join (Sys.getcwd ()) path
  in
  let parts = String.split_on_char '/' absolute in
  let rec go acc = function
    | [] -> List.rev acc
    | "" :: rest | "." :: rest -> go acc rest
    | ".." :: rest -> (
        match acc with _ :: tail -> go tail rest | [] -> go [] rest)
    | part :: rest -> go (part :: acc) rest
  in
  "/" ^ String.concat "/" (go [] parts)
