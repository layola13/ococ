(* Oracle substitute: Snapshot subset for config_observers
   differential (slice 18, reused slice 20). Full lib/snapshot.ml is 837 lines
   (git capture, Tool_edit dependency); config_observers uses
   only Snapshot.transform. type t / create / reload /
   transform / enabled below are copied verbatim from
   lib/snapshot.ml lines 12-48. *)

type t = {
  directory : string;
  project_directory : string;
  data : string;
  project_id : string;
  vcs_git : bool;
  local : bool;
  mutable enabled : bool;
  mutable transforms : (bool ref -> unit) list;
  (* discovered (worktree, git_dir, common_dir), resolved lazily *)
  mutable discovered : (string * string * string) option option;
}

let create ~directory ~project_directory ~data ~project_id ~vcs_git
    ?(local = true) () =
  {
    directory;
    project_directory;
    data;
    project_id;
    vcs_git;
    local;
    enabled = true;
    transforms = [];
    discovered = None;
  }

let reload t =
  let editor = ref true in
  List.iter (fun transform -> transform editor) t.transforms;
  t.enabled <- !editor

let transform t editor =
  t.transforms <- t.transforms @ [ (fun cell -> editor (fun v -> cell := v)) ];
  reload t

let enabled t = t.local && t.vcs_git && t.enabled
