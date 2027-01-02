(* Oracle substitute: System_prompt.is_git_directory subset
   for config_wire differential (slice 20). Verbatim from
   lib/system_prompt.ml lines 675-682. *)

let is_git_directory directory =
  let rec up dir =
    Sys.file_exists (Filename.concat dir ".git")
    ||
    let parent = Filename.dirname dir in
    parent <> dir && up parent
  in
  up directory
