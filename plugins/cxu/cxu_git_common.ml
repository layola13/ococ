(* cxu-git: Git panel semantics copied from codex-react-ui
   (cxu) freehand: apps/web/src/components/GitReviewPanel.tsx
   (Changes / History / Branches / Stash tabs) over
   apps/server/src/gitWorkspace.ts (ui/git/* RPC). Same git
   invocations: -c core.quotepath=false on every call,
   LC_ALL=C, GIT_OPTIONAL_LOCKS=0, porcelain=v1 -z status,
   diff --no-ext-diff --binary (untracked via --no-index
   /dev/null), history limit 80 in the panel, show
   --format=fuller --stat --patch, fetch --prune,
   pull --ff-only, push [-u origin HEAD], stash push/apply/
   pop/drop, checkout [-b], branch -d/-D, discard via
   restore --worktree (untracked files removed). Destructive
   actions keep the panel's confirm step: discard,
   branch-delete and stash-drop require a trailing "confirm"
   (the window.confirm equivalent). No hooks: never touches
   the system prompt or tool surface. *)

let cwd_override = ref None

let cwd () =
  match !cwd_override with
  | Some dir -> dir
  | None -> (
      match Sys.getenv_opt "CXU_GIT_CWD" with
      | Some dir when dir <> "" -> dir
      | _ -> Sys.getcwd ())

(* ---- git runner (gitWorkspace.ts runGit) ---- *)

type git_result = { stdout : string; stderr : string; code : int }

let read_file path =
  let ic = open_in_bin path in
  let buf = Buffer.create 4096 in
  (try
     while true do
       Buffer.add_channel buf ic 4096
     done
   with End_of_file -> ());
  close_in ic;
  Buffer.contents buf

let run_git ~dir args =
  let out_file = Filename.temp_file "cxu-git-out" ".txt" in
  let err_file = Filename.temp_file "cxu-git-err" ".txt" in
  let result =
    try
      let out_fd =
        Unix.openfile out_file [ Unix.O_WRONLY; Unix.O_TRUNC ] 0o600
      in
      let err_fd =
        Unix.openfile err_file [ Unix.O_WRONLY; Unix.O_TRUNC ] 0o600
      in
      let env =
        Unix.environment () |> Array.to_list
        |> List.filter (fun kv ->
               not
                 (String.length kv >= 7
                 && (String.sub kv 0 7 = "LC_ALL="
                    || String.sub kv 0 7 = "GIT_OPT")))
        |> fun base ->
        Array.of_list
          (base @ [ "LC_ALL=C"; "GIT_OPTIONAL_LOCKS=0" ])
      in
      let argv =
        Array.of_list
          ("git" :: "-C" :: dir :: "-c" :: "core.quotepath=false"
         :: args)
      in
      let pid =
        Unix.create_process_env "git" argv env Unix.stdin out_fd
          err_fd
      in
      Unix.close out_fd;
      Unix.close err_fd;
      let _, status = Unix.waitpid [] pid in
      let code =
        match status with
        | Unix.WEXITED code -> code
        | Unix.WSIGNALED signal -> 128 + signal
        | Unix.WSTOPPED signal -> 128 + signal
      in
      { stdout = read_file out_file; stderr = read_file err_file; code }
    with Unix.Unix_error (error, _, _) ->
      {
        stdout = "";
        stderr = Unix.error_message error;
        code = 127;
      }
  in
  (try Sys.remove out_file with _ -> ());
  (try Sys.remove err_file with _ -> ());
  result

let git_error args result =
  let stderr = String.trim result.stderr in
  let stdout = String.trim result.stdout in
  if stderr <> "" then stderr
  else if stdout <> "" then stdout
  else
    Printf.sprintf "git %s failed (%d)"
      (match args with head :: _ -> head | [] -> "")
      result.code

let git_ok ~dir ?(allowed = [ 0 ]) args =
  let result = run_git ~dir args in
  if List.mem result.code allowed then Ok result
  else Error (git_error args result)

let trim = String.trim

let split_on_string sep text =
  let sep_len = String.length sep in
  let rec go start acc =
    let rec find index =
      if index + sep_len > String.length text then None
      else if String.sub text index sep_len = sep then Some index
      else find (index + 1)
    in
    match find start with
    | None ->
        List.rev (String.sub text start (String.length text - start) :: acc)
    | Some index ->
        go (index + sep_len)
          (String.sub text start (index - start) :: acc)
  in
  go 0 []

(* ---- path safety (resolveRepoPath / normalizeGitRelativePath) ---- *)

let normalize_relative path =
  let path =
    String.map (fun c -> if c = '\\' then '/' else c) path
  in
  let rec strip value =
    if String.length value >= 2 && String.sub value 0 2 = "./" then
      strip (String.sub value 2 (String.length value - 2))
    else value
  in
  let path = strip path in
  if path = "" || path = "." then Ok "."
  else if
    (String.length path > 0 && path.[0] = '/')
    || List.mem ".." (String.split_on_char '/' path)
  then Error (Printf.sprintf "Git path is outside the repository: %s" path)
  else Ok path

let check_path path =
  match normalize_relative path with
  | Ok _ -> Ok ()
  | Error _ as error -> error

let check_branch branch =
  if
    branch = "" || branch.[0] = '-'
    || List.mem ".." (String.split_on_char '/' branch)
  then Error (Printf.sprintf "Git path is outside the repository: %s" branch)
  else Ok ()

(* ---- status (readStatus / parseStatusEntries) ---- *)

type entry = {
  path : string;
  old_path : string option;
  index_status : char;
  worktree_status : char;
  staged : bool;
  unstaged : bool;
  untracked : bool;
}

type status = {
  is_repository : bool;
  repo_root : string;
  branch : string;
  upstream : string;
  ahead : int;
  behind : int;
  entries : entry list;
}

let parse_entries text =
  let records = String.split_on_char '\000' text in
  let rec go acc = function
    | [] -> List.rev acc
    | record :: rest ->
        if String.length record < 4 then go acc rest
        else
          let index_status = record.[0] in
          let worktree_status = record.[1] in
          let path =
            String.sub record 3 (String.length record - 3)
          in
          let renamed =
            List.mem index_status [ 'R'; 'C' ]
            || List.mem worktree_status [ 'R'; 'C' ]
          in
          let old_path, rest =
            if renamed then
              match rest with
              | old :: tail -> (Some old, tail)
              | [] -> (None, [])
            else (None, rest)
          in
          let untracked =
            index_status = '?' && worktree_status = '?'
          in
          let entry =
            {
              path;
              old_path;
              index_status;
              worktree_status;
              staged =
                (not untracked) && index_status <> ' '
                && index_status <> '?';
              unstaged =
                untracked
                || (worktree_status <> ' ' && worktree_status <> '?');
              untracked;
            }
          in
          go (entry :: acc) rest
  in
  go [] records

let repo_root dir =
  match
    git_ok ~dir ~allowed:[ 0; 128 ]
      [ "rev-parse"; "--show-toplevel" ]
  with
  | Ok result when result.code = 0 && trim result.stdout <> "" ->
      Ok (trim result.stdout)
  | _ -> Error "The selected workspace is not a Git repository"

let read_status dir =
  match repo_root dir with
  | Error _ ->
      {
        is_repository = false;
        repo_root = dir;
        branch = "";
        upstream = "";
        ahead = 0;
        behind = 0;
        entries = [];
      }
  | Ok root ->
      let branch =
        match git_ok ~dir:root [ "branch"; "--show-current" ] with
        | Ok result ->
            let value = trim result.stdout in
            if value = "" then "HEAD" else value
        | Error _ -> "HEAD"
      in
      let upstream =
        match
          git_ok ~dir:root ~allowed:[ 0; 128 ]
            [
              "rev-parse";
              "--abbrev-ref";
              "--symbolic-full-name";
              "@{upstream}";
            ]
        with
        | Ok result when result.code = 0 -> trim result.stdout
        | _ -> ""
      in
      let ahead, behind =
        if upstream = "" then (0, 0)
        else
          match
            git_ok ~dir:root
              [
                "rev-list";
                "--left-right";
                "--count";
                "HEAD..." ^ upstream;
              ]
          with
          | Ok result -> (
              match
                String.split_on_char '\t' (trim result.stdout)
                |> List.concat_map (String.split_on_char ' ')
                |> List.filter (fun s -> s <> "")
              with
              | [ a; b ] ->
                  ( Option.value (int_of_string_opt a) ~default:0,
                    Option.value (int_of_string_opt b) ~default:0 )
              | _ -> (0, 0))
          | Error _ -> (0, 0)
      in
      let entries =
        match
          git_ok ~dir:root
            [
              "status";
              "--porcelain=v1";
              "-z";
              "--untracked-files=all";
            ]
        with
        | Ok result -> parse_entries result.stdout
        | Error _ -> []
      in
      {
        is_repository = true;
        repo_root = root;
        branch;
        upstream;
        ahead;
        behind;
        entries;
      }

let branch_label status =
  let sync =
    List.filter_map
      (fun (count, arrow) ->
        if count > 0 then Some (Printf.sprintf "%s%d" arrow count)
        else None)
      [ (status.ahead, "↑"); (status.behind, "↓") ]
  in
  match sync with
  | [] -> status.branch
  | parts -> status.branch ^ " " ^ String.concat " " parts

let status_label entry section =
  if entry.untracked then "U"
  else
    let code =
      if section = "staged" then entry.index_status
      else entry.worktree_status
    in
    match code with
    | 'M' | 'A' | 'D' | 'R' -> String.make 1 code
    | ' ' -> "?"
    | other -> String.make 1 other

let entry_line section entry =
  let path =
    match entry.old_path with
    | Some old -> old ^ " -> " ^ entry.path
    | None -> entry.path
  in
  Printf.sprintf "  %s  [%s]" path (status_label entry section)

let changes_lines status =
  if not status.is_repository then
    [ "The selected workspace is not a Git repository." ]
  else
    let staged = List.filter (fun e -> e.staged) status.entries in
    let changed = List.filter (fun e -> e.unstaged) status.entries in
    [ Printf.sprintf "Git · %s" (branch_label status) ]
    @ (if status.upstream <> "" then
         [ Printf.sprintf "upstream %s · %s" status.upstream
             status.repo_root ]
       else [ status.repo_root ])
    @ [ Printf.sprintf "STAGED CHANGES (%d)" (List.length staged) ]
    @ List.map (entry_line "staged") staged
    @ [ Printf.sprintf "CHANGES (%d)" (List.length changed) ]
    @ List.map (entry_line "changes") changed
    @ (if status.entries = [] then [ "No working tree changes." ]
       else [])
    @ [
        "Stage all · Unstage all · Fetch · Pull · Push";
        "/cxu-git <path> · /cxu-git <message> [--amend]";
      ]

(* ---- diff / show (readDiff / readCommit) ---- *)

let read_diff dir path staged =
  match repo_root dir with
  | Error _ as error -> error
  | Ok root -> (
      let args =
        [ "diff" ]
        @ (if staged then [ "--cached" ] else [])
        @ [ "--no-ext-diff"; "--binary" ]
        @ (match path with Some p -> [ "--"; p ] | None -> [])
      in
      match git_ok ~dir:root args with
      | Error _ as error -> error
      | Ok result ->
          if (not staged) && path <> None && trim result.stdout = ""
          then
            (* untracked: diff against the null device *)
            match path with
            | Some p -> (
                match normalize_relative p with
                | Error _ as error -> error
                | Ok relative -> (
                    match
                      git_ok ~dir:root ~allowed:[ 0; 1 ]
                        [
                          "diff";
                          "--no-index";
                          "--binary";
                          "--";
                          "/dev/null";
                          relative;
                        ]
                    with
                    | Ok fallback -> Ok fallback.stdout
                    | Error _ as error -> error))
            | None -> Ok result.stdout
          else Ok result.stdout)

let read_show dir sha =
  match repo_root dir with
  | Error _ as error -> error
  | Ok root -> (
      match
        git_ok ~dir:root
          [
            "show";
            "--no-ext-diff";
            "--binary";
            "--format=fuller";
            "--stat";
            "--patch";
            sha;
          ]
      with
      | Ok result -> Ok result.stdout
      | Error _ as error -> error)

(* gitWorkspace.ts gitDiffToRemote: HEAD sha plus
   diff <upstream>...HEAD, upstream falling back to
   origin/HEAD, and the diff falling back to diff HEAD when
   the three-dot form fails (no upstream / no remote). *)
let read_diff_to_remote dir =
  match repo_root dir with
  | Error _ as error -> error
  | Ok root ->
      let sha =
        match
          git_ok ~dir:root ~allowed:[ 0; 128 ] [ "rev-parse"; "HEAD" ]
        with
        | Ok result when result.code = 0 -> trim result.stdout
        | _ -> ""
      in
      let upstream =
        match
          git_ok ~dir:root ~allowed:[ 0; 128 ]
            [ "rev-parse"; "--abbrev-ref"; "@{upstream}" ]
        with
        | Ok result
          when result.code = 0 && trim result.stdout <> "" ->
            trim result.stdout
        | _ -> "origin/HEAD"
      in
      let diff =
        match
          git_ok ~dir:root ~allowed:[ 0; 128 ]
            [ "diff"; upstream ^ "...HEAD" ]
        with
        | Ok result when result.code = 0 -> result.stdout
        | _ -> (
            match git_ok ~dir:root ~allowed:[ 0; 128 ] [ "diff"; "HEAD" ] with
            | Ok result -> result.stdout
            | Error _ -> "")
      in
      Ok (sha, diff)

let patch_lines patch empty_text =
  if trim patch = "" then [ empty_text ]
  else String.split_on_char '\n' patch

(* ---- history (readHistory, panel limit 80) ---- *)

type commit = {
  sha : string;
  short_sha : string;
  author : string;
  email : string;
  timestamp : int;
  subject : string;
  refs : string list;
}

let read_history dir limit =
  match repo_root dir with
  | Error _ as error -> error
  | Ok root -> (
      let limit = max 1 (min 200 limit) in
      let format = "%H%x1f%h%x1f%an%x1f%ae%x1f%at%x1f%s%x1f%D%x1e" in
      match
        git_ok ~dir:root
          [
            "log";
            Printf.sprintf "--max-count=%d" limit;
            "--date-order";
            "--format=" ^ format;
          ]
      with
      | Error _ as error -> error
      | Ok result ->
          let commits =
            split_on_string "\x1e" result.stdout
            |> List.map trim
            |> List.filter (fun record -> record <> "")
            |> List.filter_map (fun record ->
                   match split_on_string "\x1f" record with
                   | [ sha; short_sha; author; email; timestamp; subject; refs ]
                     ->
                       Some
                         {
                           sha;
                           short_sha;
                           author;
                           email;
                           timestamp =
                             Option.value
                               (int_of_string_opt timestamp)
                               ~default:0;
                           subject;
                           refs =
                             (if refs = "" then []
                              else
                                String.split_on_char ',' refs
                                |> List.map trim
                                |> List.filter (fun s -> s <> ""));
                         }
                   | _ -> None)
          in
          Ok commits)

let format_time timestamp =
  if timestamp = 0 then ""
  else
    let tm = Unix.localtime (float_of_int timestamp) in
    let months =
      [|
        "Jan"; "Feb"; "Mar"; "Apr"; "May"; "Jun"; "Jul"; "Aug";
        "Sep"; "Oct"; "Nov"; "Dec";
      |]
    in
    Printf.sprintf "%s %d" months.(tm.Unix.tm_mon) tm.Unix.tm_mday

let history_lines commits =
  if commits = [] then [ "No commits found." ]
  else
    List.map
      (fun commit ->
        Printf.sprintf "%s  %s  (%s · %s)%s" commit.short_sha
          commit.subject commit.author
          (format_time commit.timestamp)
          (match commit.refs with
           | [] -> ""
           | refs -> "  [" ^ String.concat ", " refs ^ "]"))
      commits

(* ---- branches (readBranches) ---- *)

type branch = {
  name : string;
  current : bool;
  remote : bool;
  upstream : string;
  short_sha : string;
}

let read_branches dir =
  match repo_root dir with
  | Error _ as error -> error
  | Ok root -> (
      let current =
        match git_ok ~dir:root [ "branch"; "--show-current" ] with
        | Ok result -> trim result.stdout
        | Error _ -> ""
      in
      match
        git_ok ~dir:root
          [
            "branch";
            "--all";
            "--format=%(refname:short)%00%(upstream:short)%00%(objectname:short)";
          ]
      with
      | Error _ as error -> error
      | Ok result ->
          let branches =
            String.split_on_char '\n' result.stdout
            |> List.map trim
            |> List.filter (fun line -> line <> "")
            |> List.filter_map (fun line ->
                   match String.split_on_char '\000' line with
                   | [ name; upstream; short_sha ] ->
                       let remote =
                         String.contains name '/'
                         && not
                              (String.length name >= 4
                              && String.sub name 0 4 = "HEAD")
                       in
                       if
                         name = ""
                         || (String.length name >= 5
                            && String.sub name 0 5 = "HEAD ")
                       then None
                       else
                         Some
                           {
                             name;
                             current = name = current;
                             remote;
                             upstream;
                             short_sha;
                           }
                   | _ -> None)
          in
          Ok (current, branches))

let branches_lines (current, branches) =
  if branches = [] then
    [ "No branches found. The workspace may not be a Git repository." ]
  else
    List.map
      (fun branch ->
        Printf.sprintf "%s%s%s  %s%s"
          (if branch.current then "● " else "  ")
          branch.name
          (if branch.remote then " (remote)" else "")
          branch.short_sha
          (if branch.upstream <> "" then " -> " ^ branch.upstream
           else ""))
      branches
    @ (if current <> "" then [ "Current: " ^ current ] else [])

(* ---- stash (readStashList) ---- *)

type stash_entry = {
  index : int;
  ref_ : string;
  subject : string;
  timestamp : int;
}

let read_stash dir =
  match repo_root dir with
  | Error _ as error -> error
  | Ok root -> (
      match
        git_ok ~dir:root
          [ "stash"; "list"; "--format=%gd%x1f%gs%x1f%at" ]
      with
      | Error _ as error -> error
      | Ok result ->
          let entries =
            String.split_on_char '\n' result.stdout
            |> List.map trim
            |> List.filter (fun line -> line <> "")
            |> List.mapi (fun list_index line ->
                   match split_on_string "\x1f" line with
                   | [ ref_; subject; timestamp ] ->
                       let index =
                         (* stash@{n} *)
                         match
                           ( String.index_opt ref_ '{',
                             String.index_opt ref_ '}' )
                         with
                         | Some open_, Some close
                           when close > open_ + 1 ->
                             Option.value
                               (int_of_string_opt
                                  (String.sub ref_ (open_ + 1)
                                     (close - open_ - 1)))
                               ~default:list_index
                         | _ -> list_index
                       in
                       {
                         index;
                         ref_;
                         subject;
                         timestamp =
                           Option.value
                             (int_of_string_opt timestamp)
                             ~default:0;
                       }
                   | _ ->
                       {
                         index = list_index;
                         ref_ = line;
                         subject = "";
                         timestamp = 0;
                       })
          in
          Ok entries)

let stash_lines entries =
  if entries = [] then [ "No stash entries." ]
  else
    List.map
      (fun entry ->
        Printf.sprintf "%s: %s  (%s)  Apply · Pop · Drop" entry.ref_
          (if entry.subject = "" then "(no message)"
           else entry.subject)
          (format_time entry.timestamp))
      entries

(* ---- mutations (runMutation / syncAction) ---- *)

let mutate dir args =
  match repo_root dir with
  | Error _ as error -> error
  | Ok root -> (
      match git_ok ~dir:root args with
      | Error _ as error -> error
      | Ok result -> Ok (result, read_status dir))

let mutate_paths dir args paths =
  let paths = if paths = [] then [ "." ] else paths in
  let rec check = function
    | [] -> Ok ()
    | path :: rest -> (
        match check_path path with
        | Ok () -> check rest
        | Error _ as error -> error)
  in
  match check paths with
  | Error _ as error -> error
  | Ok () -> mutate dir (args @ paths)

let status_result (result, status) =
  let message = trim result.stdout in
  let message =
    if message <> "" then message else trim result.stderr
  in
  (if message = "" then [] else [ message ]) @ changes_lines status

let words input =
  String.split_on_char ' ' input
  |> List.map trim
  |> List.filter (fun word -> word <> "")

let help_lines =
  [
    "cxu-git — Git panel (Changes / History / Branches / Stash)";
    "/cxu-git                  open panel (Changes)";
    "/cxu-git          staged + changes, branch chip";
    "/cxu-git [limit]  commits (default 80)";
    "/cxu-git         local + remote branches";
    "/cxu-git            stash entries";
    "/cxu-git [path] [--staged]";
    "/cxu-git    diff <upstream>...HEAD";
    "/cxu-git <sha>       commit diff";
    "/cxu-git <path...>  /cxu-git <path...>";
    "/cxu-git        /cxu-git";
    "/cxu-git <path> confirm";
    "/cxu-git <message> [--amend]";
    "/cxu-git            /cxu-git  /cxu-git [-u]";
    "/cxu-git <branch>";
    "/cxu-git <name>";
    "/cxu-git <name> [--force] confirm";
    "/cxu-git [-u] [message]";
    "/cxu-git [index]  /cxu-git [index]";
    "/cxu-git [index] confirm";
  ]

let command_names =
  [
    ("cxu-git", "Git panel: Changes / History / Branches / Stash");
    ("cxu-git-changes", "Git changes (staged + unstaged)");
    ("cxu-git-history", "Git history");
    ("cxu-git-branches", "Git branches");
    ("cxu-git-stash", "Git stash list");
    ("cxu-git-diff", "Git diff [path] [--staged]");
    ("cxu-git-diff-remote", "Git diff to upstream (gitDiffToRemote)");
    ("cxu-git-show", "Git show <sha>");
    ("cxu-git-stage", "Stage paths");
    ("cxu-git-unstage", "Unstage paths");
    ("cxu-git-stage-all", "Stage all changes");
    ("cxu-git-unstage-all", "Unstage all changes");
    ("cxu-git-discard", "Discard path changes (confirm)");
    ("cxu-git-commit", "Commit staged changes [--amend]");
    ("cxu-git-fetch", "git fetch --prune");
    ("cxu-git-pull", "git pull --ff-only");
    ("cxu-git-push", "git push [-u]");
    ("cxu-git-checkout", "Checkout branch");
    ("cxu-git-branch-create", "Create and checkout branch");
    ("cxu-git-branch-delete", "Delete branch (confirm)");
    ("cxu-git-stash-push", "Stash working tree [-u] [message]");
    ("cxu-git-stash-apply", "Apply stash [index]");
    ("cxu-git-stash-pop", "Pop stash [index]");
    ("cxu-git-stash-drop", "Drop stash [index] (confirm)");
    ("cxu-git-help", "cxu-git help");
  ]

let exec name input =
  let dir = cwd () in
  let input = trim input in
  let args = words input in
  match name with
  | "cxu-git" | "cxu-git-changes" | "cxu-git-status" ->
      Ok (changes_lines (read_status dir))
  | "cxu-git-help" -> Ok help_lines
  | "cxu-git-history" ->
      let limit =
        match args with
        | value :: _ ->
            Option.value (int_of_string_opt value) ~default:80
        | [] -> 80
      in
      (match read_history dir limit with
       | Ok commits -> Ok (history_lines commits)
       | Error _ as error -> error)
  | "cxu-git-branches" -> (
      match read_branches dir with
      | Ok result -> Ok (branches_lines result)
      | Error _ as error -> error)
  | "cxu-git-stash" -> (
      match read_stash dir with
      | Ok entries -> Ok (stash_lines entries)
      | Error _ as error -> error)
  | "cxu-git-diff" ->
      let staged = List.mem "--staged" args in
      let path =
        List.find_opt (fun arg -> arg <> "--staged") args
      in
      (match read_diff dir path staged with
       | Ok patch ->
           Ok
             (patch_lines patch
                (if path = None then "Select a changed file."
                 else "No textual diff for this file."))
       | Error _ as error -> error)
  | "cxu-git-diff-remote" -> (
      match read_diff_to_remote dir with
      | Ok (sha, diff) ->
          Ok
            ((if sha = "" then [] else [ "sha " ^ sha ])
            @ patch_lines diff "No diff to remote.")
      | Error _ as error -> error)
  | "cxu-git-show" -> (
      match args with
      | sha :: _ -> (
          match read_show dir sha with
          | Ok patch ->
              Ok (patch_lines patch "No commit diff available.")
          | Error _ as error -> error)
      | [] -> Error "sha is required")
  | "cxu-git-stage" -> (
      match mutate_paths dir [ "add"; "--" ] args with
      | Ok result -> Ok (status_result result)
      | Error _ as error -> error)
  | "cxu-git-unstage" -> (
      match mutate_paths dir [ "restore"; "--staged"; "--" ] args with
      | Ok result -> Ok (status_result result)
      | Error _ as error -> error)
  | "cxu-git-stage-all" -> (
      match mutate_paths dir [ "add"; "-A" ] [] with
      | Ok result -> Ok (status_result result)
      | Error _ as error -> error)
  | "cxu-git-unstage-all" -> (
      match mutate_paths dir [ "restore"; "--staged"; "." ] [] with
      | Ok result -> Ok (status_result result)
      | Error _ as error -> error)
  | "cxu-git-discard" -> (
      (* panel confirm: "Discard changes in <path>? This cannot
         be undone." *)
      match args with
      | [ path; "confirm" ] -> (
          let status = read_status dir in
          let untracked =
            List.exists
              (fun entry -> entry.path = path && entry.untracked)
              status.entries
          in
          if untracked then
            match (repo_root dir, normalize_relative path) with
            | Ok root, Ok relative ->
                let target = Filename.concat root relative in
                (try
                   if Sys.is_directory target then
                     ignore
                       (Sys.command
                          (Printf.sprintf "rm -rf -- %s"
                             (Filename.quote target)))
                   else Sys.remove target
                 with _ -> ());
                Ok (changes_lines (read_status dir))
            | Error _ as error, _ -> error
            | _, (Error _ as error) -> error
          else
            match
              mutate_paths dir [ "restore"; "--worktree"; "--" ]
                [ path ]
            with
            | Ok result -> Ok (status_result result)
            | Error _ as error -> error)
      | [ path ] ->
          Error
            (Printf.sprintf
               "Discard changes in %s? This cannot be undone. \
                Re-run with: /cxu-git %s confirm"
               path path)
      | _ -> Error "At least one path is required")
  | "cxu-git-commit" ->
      let amend = List.mem "--amend" args in
      let message =
        args
        |> List.filter (fun arg -> arg <> "--amend")
        |> String.concat " " |> trim
      in
      if message = "" then Error "message is required"
      else
        let status = read_status dir in
        let staged =
          List.filter (fun entry -> entry.staged) status.entries
        in
        if staged = [] && not amend then
          Error "Nothing staged to commit (stage changes first, or --amend)"
        else
          (match
             mutate dir
               (if amend then [ "commit"; "--amend"; "-m"; message ]
                else [ "commit"; "-m"; message ])
           with
           | Ok result -> Ok (status_result result)
           | Error _ as error -> error)
  | "cxu-git-fetch" -> (
      match mutate dir [ "fetch"; "--prune" ] with
      | Ok result -> Ok (status_result result)
      | Error _ as error -> error)
  | "cxu-git-pull" -> (
      match mutate dir [ "pull"; "--ff-only" ] with
      | Ok result -> Ok (status_result result)
      | Error _ as error -> error)
  | "cxu-git-push" ->
      let set_upstream =
        List.mem "-u" args || List.mem "--set-upstream" args
      in
      (match
         mutate dir
           (if set_upstream then [ "push"; "-u"; "origin"; "HEAD" ]
            else [ "push" ])
       with
       | Ok result -> Ok (status_result result)
       | Error _ as error -> error)
  | "cxu-git-checkout" -> (
      match args with
      | branch :: _ -> (
          match check_branch branch with
          | Error _ as error -> error
          | Ok () -> (
              (* panel disables checkout for remote branches *)
              match read_branches dir with
              | Ok (_, branches)
                when List.exists
                       (fun b -> b.name = branch && b.remote)
                       branches
                     && not
                          (List.exists
                             (fun b ->
                               b.name = branch && not b.remote)
                             branches) ->
                  Error
                    (Printf.sprintf
                       "%s is a remote branch; create a local branch \
                        instead"
                       branch)
              | _ -> (
                  match mutate dir [ "checkout"; branch ] with
                  | Ok result -> Ok (status_result result)
                  | Error _ as error -> error)))
      | [] -> Error "branch is required")
  | "cxu-git-branch-create" -> (
      match args with
      | branch :: _ -> (
          match check_branch branch with
          | Error _ as error -> error
          | Ok () -> (
              match mutate dir [ "checkout"; "-b"; branch ] with
              | Ok result -> Ok (status_result result)
              | Error _ as error -> error))
      | [] -> Error "branch is required")
  | "cxu-git-branch-delete" -> (
      let force = List.mem "--force" args || List.mem "-D" args in
      let confirmed = List.mem "confirm" args in
      let branch =
        List.find_opt
          (fun arg ->
            arg <> "--force" && arg <> "-D" && arg <> "confirm")
          args
      in
      match branch with
      | None -> Error "branch is required"
      | Some branch when not confirmed ->
          Error
            (Printf.sprintf
               "Delete branch %s? Re-run with: \
                /cxu-git %s confirm"
               branch branch)
      | Some branch -> (
          match check_branch branch with
          | Error _ as error -> error
          | Ok () -> (
              match
                mutate dir
                  [ "branch"; (if force then "-D" else "-d"); branch ]
              with
              | Ok (_, status) -> (
                  match read_branches dir with
                  | Ok result ->
                      Ok (branches_lines result @ changes_lines status)
                  | Error _ -> Ok (changes_lines status))
              | Error _ as error -> error)))
  | "cxu-git-stash-push" ->
      let include_untracked =
        List.mem "-u" args || List.mem "--include-untracked" args
      in
      let message =
        args
        |> List.filter (fun arg ->
               arg <> "-u" && arg <> "--include-untracked")
        |> String.concat " " |> trim
      in
      (match
         mutate dir
           ([ "stash"; "push" ]
           @ (if include_untracked then [ "-u" ] else [])
           @ if message <> "" then [ "-m"; message ] else [])
       with
       | Ok (_, status) -> (
           match read_stash dir with
           | Ok entries ->
               Ok (stash_lines entries @ changes_lines status)
           | Error _ -> Ok (changes_lines status))
       | Error _ as error -> error)
  | "cxu-git-stash-apply" | "cxu-git-stash-pop" ->
      let pop = name = "cxu-git-stash-pop" in
      let index =
        match args with
        | value :: _ ->
            max 0
              (min 1024
                 (Option.value (int_of_string_opt value) ~default:0))
        | [] -> 0
      in
      (match
         mutate dir
           [
             "stash";
             (if pop then "pop" else "apply");
             Printf.sprintf "stash@{%d}" index;
           ]
       with
       | Ok (_, status) -> (
           match read_stash dir with
           | Ok entries ->
               Ok (stash_lines entries @ changes_lines status)
           | Error _ -> Ok (changes_lines status))
       | Error _ as error -> error)
  | "cxu-git-stash-drop" ->
      let confirmed = List.mem "confirm" args in
      let index =
        match
          List.find_opt (fun arg -> arg <> "confirm") args
        with
        | Some value ->
            max 0
              (min 1024
                 (Option.value (int_of_string_opt value) ~default:0))
        | None -> 0
      in
      if not confirmed then
        Error
          (Printf.sprintf
             "Drop stash@{%d}? This cannot be undone. Re-run with: \
              /cxu-git %d confirm"
             index index)
      else
        (match
           mutate dir
             [ "stash"; "drop"; Printf.sprintf "stash@{%d}" index ]
         with
         | Ok (_, status) -> (
             match read_stash dir with
             | Ok entries ->
                 Ok (stash_lines entries @ changes_lines status)
             | Error _ -> Ok (changes_lines status))
         | Error _ as error -> error)
  | _ -> Error ("unknown cxu-git command: " ^ name)
