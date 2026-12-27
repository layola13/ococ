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

(* Null device spelling is platform-specific: opening
   "/dev/null" on native Windows fails (same caliber as
   lib/platform.ml devnull_path and swarm_common).  Only
   Win32 maps to NUL; Cygwin keeps POSIX paths.  The same
   spelling is what Windows git itself uses as DEV_NULL
   ("nul"), so it is also the diff --no-index argument
   below: a literal "/dev/null" argument is not the null
   device to native Windows git. *)
let devnull_path_for os_type =
  if os_type = "Win32" then "NUL" else "/dev/null"

let devnull_path = devnull_path_for Sys.os_type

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
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () ->
      let buf = Buffer.create 4096 in
      (try
         while true do
           Buffer.add_channel buf ic 4096
         done
       with End_of_file -> ());
      Buffer.contents buf)

(* Every git child gets null-device stdin (never the plugin
   protocol stream: a credential prompt or pager reading it
   would eat host messages), prompt suppression in the
   environment, and a hard timeout with kill. *)
(* network verbs get longer than local ones; CXU_GIT_TIMEOUT
   overrides both *)
let git_timeout_seconds args =
  let default =
    match args with
    | ("fetch" | "pull" | "push" | "clone" | "ls-remote") :: _ ->
        180.
    | _ -> 60.
  in
  match Sys.getenv_opt "CXU_GIT_TIMEOUT" with
  | Some value -> (
      match float_of_string_opt (String.trim value) with
      | Some seconds when seconds > 0. -> seconds
      | _ -> default)
  | None -> default

let run_git ~dir args =
  let out_file = Filename.temp_file "cxu-git-out" ".txt" in
  let err_file = Filename.temp_file "cxu-git-err" ".txt" in
  let close_quiet fd = try Unix.close fd with Unix.Unix_error _ -> () in
  let result =
    let out_fd = ref None in
    let err_fd = ref None in
    let null_fd = ref None in
    Fun.protect
      ~finally:(fun () ->
        Option.iter close_quiet !out_fd;
        Option.iter close_quiet !err_fd;
        Option.iter close_quiet !null_fd)
      (fun () ->
        try
          let out =
            Unix.openfile out_file [ Unix.O_WRONLY; Unix.O_TRUNC ] 0o600
          in
          out_fd := Some out;
          let err =
            Unix.openfile err_file [ Unix.O_WRONLY; Unix.O_TRUNC ] 0o600
          in
          err_fd := Some err;
          let null = Unix.openfile devnull_path [ Unix.O_RDONLY ] 0 in
          null_fd := Some null;
          let suppressed =
            [
              "LC_ALL=";
              "GIT_OPTIONAL_LOCKS=";
              "GIT_TERMINAL_PROMPT=";
              "GIT_ASKPASS=";
              "SSH_ASKPASS=";
              "GCM_INTERACTIVE=";
            ]
          in
          let env =
            Unix.environment () |> Array.to_list
            |> List.filter (fun kv ->
                   not
                     (List.exists
                        (fun prefix ->
                          String.length kv >= String.length prefix
                          && String.sub kv 0 (String.length prefix)
                             = prefix)
                        suppressed))
            |> fun base ->
            Array.of_list
              (base
              @ [
                  "LC_ALL=C";
                  "GIT_OPTIONAL_LOCKS=0";
                  "GIT_TERMINAL_PROMPT=0";
                  "GIT_ASKPASS=echo";
                  "SSH_ASKPASS=echo";
                  "GCM_INTERACTIVE=never";
                ])
          in
          (* core.fsmonitor=false on top of the original
             quotepath: Git for Windows enables the fsmonitor
             daemon in its system config, and the daemon
             inheriting the capture handles wedged the panel
             fill for the whole 60s gate wait on windows run
             52077527969 (first gate run with git on PATH;
             replay/swarm/savmtool panels painted in 0.8s).
             Same caliber as the host's server_gap git_cfg and
             snapshot store; status/diff results unchanged. *)
          let argv =
            Array.of_list
              ("git" :: "-C" :: dir :: "-c" :: "core.quotepath=false"
             :: "-c" :: "core.fsmonitor=false" :: args)
          in
          let pid = Unix.create_process_env "git" argv env null out err in
          close_quiet out;
          out_fd := None;
          close_quiet err;
          err_fd := None;
          close_quiet null;
          null_fd := None;
          let timeout = git_timeout_seconds args in
          let deadline = Unix.gettimeofday () +. timeout in
          let rec wait () =
            match Unix.waitpid [ Unix.WNOHANG ] pid with
            | 0, _ ->
                if Unix.gettimeofday () >= deadline then begin
                  (try Unix.kill pid Sys.sigterm
                   with Unix.Unix_error _ -> ());
                  let grace = Unix.gettimeofday () +. 2. in
                  let rec reap () =
                    match Unix.waitpid [ Unix.WNOHANG ] pid with
                    | 0, _ ->
                        if Unix.gettimeofday () >= grace then begin
                          (try Unix.kill pid Sys.sigkill
                           with Unix.Unix_error _ -> ());
                          ignore (Unix.waitpid [] pid)
                        end
                        else begin
                          Unix.sleepf 0.02;
                          reap ()
                        end
                    | _ -> ()
                  in
                  reap ();
                  `Timeout
                end
                else begin
                  (* 5ms poll: 20ms added up to 20ms of dead
                     time after every git child exited, and
                     read_status spawns on every panel open *)
                  Unix.sleepf 0.005;
                  wait ()
                end
            | _, status -> `Status status
          in
          (match wait () with
           | `Timeout ->
               {
                 stdout = read_file out_file;
                 stderr =
                   Printf.sprintf
                     "git %s timed out after %.0fs (killed)%s"
                     (match args with head :: _ -> head | [] -> "")
                     timeout
                     (match args with
                      | ("fetch" | "pull" | "push" | "clone"
                        | "ls-remote") :: _ ->
                          "; check the network/remote and retry"
                      | _ -> "");
                 code = 124;
               }
           | `Status status ->
               let code =
                 match status with
                 | Unix.WEXITED code -> code
                 | Unix.WSIGNALED signal -> 128 + signal
                 | Unix.WSTOPPED signal -> 128 + signal
               in
               {
                 stdout = read_file out_file;
                 stderr = read_file err_file;
                 code;
               })
        with Unix.Unix_error (error, _, _) ->
          { stdout = ""; stderr = Unix.error_message error; code = 127 })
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

(* Panel display lines: git stdout carries tabs ("\tmodified:
   a.txt" from stash pop, tab-indented diff hunks) and can
   carry other C0 controls / ANSI escapes from hooks or file
   content. The host dialog renderer rejects control
   characters, so result text is split into lines and each
   line sanitized here too (defense in depth with the host):
   tabs expand to the next multiple-of-8 stop, other C0/C1
   controls and DEL drop. UTF-8 bytes pass through. *)
let display_line line =
  let buf = Buffer.create (String.length line + 8) in
  let col = ref 0 in
  let i = ref 0 in
  let n = String.length line in
  while !i < n do
    let c = line.[!i] in
    if c = '\t' then begin
      let spaces = 8 - (!col mod 8) in
      Buffer.add_string buf (String.make spaces ' ');
      col := !col + spaces;
      incr i
    end
    else if Char.code c < 0x20 || c = '\127' then incr i
    else if
      Char.code c >= 0xc2 && Char.code c < 0xe0 && !i + 1 < n
      && Char.code line.[!i + 1] >= 0x80
      && Char.code line.[!i + 1] < 0xa0
    then i := !i + 2
    else begin
      let len =
        if Char.code c < 0x80 then 1
        else if Char.code c < 0xe0 then 2
        else if Char.code c < 0xf0 then 3
        else 4
      in
      let len = min len (n - !i) in
      Buffer.add_substring buf line !i len;
      incr col;
      i := !i + len
    end
  done;
  Buffer.contents buf

let display_lines text =
  let text = trim text in
  if text = "" then []
  else
    String.split_on_char '\n' text
    |> List.map (fun line ->
           (* CRLF git output: drop the CR before sanitizing *)
           let line =
             if
               String.length line > 0
               && line.[String.length line - 1] = '\r'
             then String.sub line 0 (String.length line - 1)
             else line
           in
           display_line line)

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

let contains_substring haystack needle =
  let haystack = String.lowercase_ascii haystack in
  let needle = String.lowercase_ascii needle in
  let hlen = String.length haystack and nlen = String.length needle in
  if nlen = 0 then true
  else
    let rec go i =
      if i + nlen > hlen then false
      else if String.sub haystack i nlen = needle then true
      else go (i + 1)
    in
    go 0

let check_branch branch =
  let segments = String.split_on_char '/' branch in
  if
    branch = "" || branch.[0] = '-' || branch.[0] = '.' || branch.[0] = '/'
    || branch = "@" || branch = "HEAD"
    || List.mem ".." segments || List.mem "." segments
    || List.mem "" segments
    || (String.length branch >= 5
       && String.sub branch (String.length branch - 5) 5 = ".lock")
    || branch.[String.length branch - 1] = '.'
  then Error (Printf.sprintf "invalid branch name: %s" branch)
  else if
    (* a name with spaces/invalid ref characters is rejected
       whole, never silently truncated to its first word *)
    String.exists
      (fun c ->
        c <= ' ' || c = '~' || c = '^' || c = ':' || c = '?' || c = '*'
        || c = '[' || c = '\\' || c = '\127')
      branch
    || contains_substring branch "@{"
  then Error (Printf.sprintf "invalid branch name: %s" branch)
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
  (* Some message when a git call behind this status failed:
     entries may be empty because status failed, never present
     that as a clean tree. *)
  error : string option;
}

let not_a_repository = "The selected workspace is not a Git repository"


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
  let result =
    run_git ~dir [ "rev-parse"; "--show-toplevel" ]
  in
  if result.code = 0 && trim result.stdout <> "" then
    Ok (trim result.stdout)
  else if
    contains_substring result.stderr "not a git repository"
    || contains_substring result.stdout "not a git repository"
  then Error not_a_repository
  else
    (* git missing / corrupt repo / dubious ownership etc: an
       explicit failure, not "not a repository" and not clean *)
    Error (git_error [ "rev-parse" ] result)

(* Porcelain v1 --branch header, the first -z record:
   "## main", "## main...origin/main [ahead 1, behind 2]",
   "## main...origin/main [gone]", "## HEAD (no branch)",
   "## No commits yet on main". Branch names cannot contain
   "..", so "..." only ever separates the upstream. A gone
   upstream reads as no upstream, matching the old
   rev-parse @{upstream} failure path. *)
let parse_branch_header record =
  let body =
    if String.length record > 3 && String.sub record 0 3 = "## "
    then String.sub record 3 (String.length record - 3)
    else record
  in
  let starts prefix =
    String.length body >= String.length prefix
    && String.sub body 0 (String.length prefix) = prefix
  in
  if starts "No commits yet on " then
    ( String.sub body 18 (String.length body - 18),
      "",
      0,
      0 )
  else if body = "HEAD (no branch)" then ("HEAD", "", 0, 0)
  else
    let count_after label text =
      match contains_substring text label with
      | false -> 0
      | true ->
          let at =
            let rec find i =
              if
                i + String.length label <= String.length text
                && String.sub text i (String.length label) = label
              then i + String.length label
              else find (i + 1)
            in
            find 0
          in
          let digits = ref "" in
          let i = ref at in
          while
            !i < String.length text
            && text.[!i] >= '0' && text.[!i] <= '9'
          do
            digits := !digits ^ String.make 1 text.[!i];
            incr i
          done;
          Option.value (int_of_string_opt !digits) ~default:0
    in
    match
      let rec find i =
        if i + 3 > String.length body then None
        else if String.sub body i 3 = "..." then Some i
        else find (i + 1)
      in
      find 0
    with
    | None -> (body, "", 0, 0)
    | Some at ->
        let branch = String.sub body 0 at in
        let rest =
          String.sub body (at + 3) (String.length body - at - 3)
        in
        let upstream, note =
          match String.index_opt rest ' ' with
          | Some space ->
              ( String.sub rest 0 space,
                String.sub rest space (String.length rest - space) )
          | None -> (rest, "")
        in
        if contains_substring note "[gone]" then (branch, "", 0, 0)
        else
          ( branch,
            upstream,
            count_after "ahead " note,
            count_after "behind " note )

(* Panel fill is two git spawns run in parallel -- root and
   status --branch (branch/upstream/ahead/behind/entries in
   one record stream; porcelain paths are root-relative
   from any cwd) -- instead of the old five serial spawns
   (rev-parse, branch, rev-parse upstream, rev-list,
   status), each paying full process-start latency on a
   loaded machine before the panel could paint. *)
let read_status dir =
  let root_result = ref None in
  let status_result = ref None in
  let spawn slot args =
    Thread.create
      (fun () ->
        slot :=
          Some
            (try run_git ~dir args
             with exn ->
               {
                 stdout = "";
                 stderr = Printexc.to_string exn;
                 code = 127;
               }))
      ()
  in
  let root_thread =
    spawn root_result [ "rev-parse"; "--show-toplevel" ]
  in
  let status_thread =
    spawn status_result
      [
        "status";
        "--porcelain=v1";
        "-z";
        "--branch";
        "--untracked-files=all";
      ]
  in
  Thread.join root_thread;
  Thread.join status_thread;
  let root_outcome =
    match !root_result with
    | Some result
      when result.code = 0 && trim result.stdout <> "" ->
        Ok (trim result.stdout)
    | Some result
      when contains_substring result.stderr "not a git repository"
           || contains_substring result.stdout
                "not a git repository" ->
        Error not_a_repository
    | Some result -> Error (git_error [ "rev-parse" ] result)
    | None -> Error "git rev-parse did not run"
  in
  match root_outcome with
  | Error message ->
      {
        is_repository = false;
        repo_root = dir;
        branch = "";
        upstream = "";
        ahead = 0;
        behind = 0;
        entries = [];
        error =
          (if message = not_a_repository then None else Some message);
      }
  | Ok root -> (
      match !status_result with
      | Some result when result.code = 0 ->
          let branch, upstream, ahead, behind, entries =
            match String.split_on_char '\000' result.stdout with
            | header :: _
              when String.length header >= 3
                   && String.sub header 0 3 = "## " ->
                let branch, upstream, ahead, behind =
                  parse_branch_header header
                in
                ( branch,
                  upstream,
                  ahead,
                  behind,
                  parse_entries
                    (String.sub result.stdout
                       (String.length header + 1)
                       (String.length result.stdout
                      - String.length header - 1)) )
            | _ -> ("HEAD", "", 0, 0, parse_entries result.stdout)
          in
          {
            is_repository = true;
            repo_root = root;
            branch;
            upstream;
            ahead;
            behind;
            entries;
            error = None;
          }
      | Some result ->
          (* never fake a clean tree on status failure *)
          {
            is_repository = true;
            repo_root = root;
            branch = "HEAD";
            upstream = "";
            ahead = 0;
            behind = 0;
            entries = [];
            error = Some (git_error [ "status" ] result);
          }
      | None ->
          {
            is_repository = true;
            repo_root = root;
            branch = "HEAD";
            upstream = "";
            ahead = 0;
            behind = 0;
            entries = [];
            error = Some "git status did not run";
          })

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
  display_line
    (Printf.sprintf "  %s  [%s]" path (status_label entry section))

let changes_lines status =
  match status.error with
  | Some message ->
      [
        Printf.sprintf "Git · %s" (branch_label status);
        status.repo_root;
        "Error: " ^ message;
      ]
  | None ->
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
        "Stage all · Unstage all · Fetch · Pull · Push · Refresh";
      ]

(* ---- diff / show (readDiff / readCommit) ---- *)

(* Paths are repo-root-relative here (status entries); the
   exec layer relativizes user input from the cwd first.
   A staged rename must pass BOTH old and new paths or git
   splits it into a delete plus an add. *)
let read_diff_paths dir paths staged =
  match repo_root dir with
  | Error _ as error -> error
  | Ok root -> (
      let rec check = function
        | [] -> Ok ()
        | path :: rest -> (
            match check_path path with
            | Ok () -> check rest
            | Error _ as error -> error)
      in
      match check paths with
      | Error _ as error -> error
      | Ok () -> (
          let args =
            [ "diff" ]
            @ (if staged then [ "--cached" ] else [])
            @ [ "--no-ext-diff"; "--binary" ]
            @ (match paths with [] -> [] | _ -> "--" :: paths)
          in
          match git_ok ~dir:root args with
          | Error _ as error -> error
          | Ok result ->
              if (not staged) && paths <> [] && trim result.stdout = ""
              then
                (* untracked: diff against the null device *)
                let rec fallback = function
                  | [] -> Ok ""
                  | p :: rest -> (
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
                                devnull_path;
                                relative;
                              ]
                          with
                          | Ok one -> (
                              match fallback rest with
                              | Ok tail -> Ok (one.stdout ^ tail)
                              | Error _ as error -> error)
                          | Error _ as error -> error))
                in
                fallback paths
              else Ok result.stdout))

let read_diff dir path staged =
  read_diff_paths dir (match path with Some p -> [ p ] | None -> []) staged

(* The sha is resolved through rev-parse --verify to a commit
   first: a value like --output=/tmp/x must never reach
   git show as an option (arbitrary file write). *)
let read_show dir sha =
  let sha = trim sha in
  if
    sha = "" || sha.[0] = '-'
    || String.exists (fun c -> c <= ' ') sha
  then Error (Printf.sprintf "invalid commit: %s" sha)
  else
    match repo_root dir with
    | Error _ as error -> error
    | Ok root -> (
        match
          git_ok ~dir:root ~allowed:[ 0; 128 ]
            [ "rev-parse"; "--verify"; "--quiet"; sha ^ "^{commit}" ]
        with
        | Ok result when result.code = 0 && trim result.stdout <> "" -> (
            let resolved = trim result.stdout in
            match
              git_ok ~dir:root
                [
                  "show";
                  "--no-ext-diff";
                  "--binary";
                  "--format=fuller";
                  "--stat";
                  "--patch";
                  resolved;
                ]
            with
            | Ok result -> Ok result.stdout
            | Error _ as error -> error)
        | _ -> Error (Printf.sprintf "unknown commit: %s" sha))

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

(* Display cap: a huge diff must not flood the panel (or the
   protocol). Truncation is always announced with counts. *)
let patch_line_limit = 2000
let patch_column_limit = 4000

let patch_lines patch empty_text =
  if trim patch = "" then [ empty_text ]
  else
    let lines = String.split_on_char '\n' patch in
    let total = List.length lines in
    let shown =
      List.filteri (fun i _ -> i < patch_line_limit) lines
      |> List.map (fun line ->
             let line = display_line line in
             if String.length line > patch_column_limit then
               String.sub line 0 patch_column_limit
               ^ Printf.sprintf " … [line truncated, %d chars]"
                   (String.length line)
             else line)
    in
    shown
    @
    if total > patch_line_limit then
      [
        Printf.sprintf
          "... diff truncated: showing first %d of %d lines"
          patch_line_limit total;
      ]
    else []

(* Shared unborn-branch helper: an empty repository has no
   HEAD commit yet. History is an empty list there (not an
   error) and unstage sources from the empty tree. *)
let empty_tree_sha = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"

let head_exists root =
  let result =
    run_git ~dir:root [ "rev-parse"; "--verify"; "--quiet"; "HEAD" ]
  in
  result.code = 0 && trim result.stdout <> ""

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
  | Ok root when not (head_exists root) -> Ok []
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
  if commits = [] then
    [ "No commits yet. Stage changes and commit to create the first." ]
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
      match git_ok ~dir:root [ "branch"; "--show-current" ] with
      | Error _ as error -> error
      | Ok current_result -> (
          let current = trim current_result.stdout in
          match
            git_ok ~dir:root
              [
                "branch";
                "--all";
                "--format=%(refname)%00%(upstream:short)%00%(objectname:short)";
              ]
          with
          | Error _ as error -> error
          | Ok result ->
              let strip_prefix prefix text =
                if
                  String.length text > String.length prefix
                  && String.sub text 0 (String.length prefix) = prefix
                then
                  Some
                    (String.sub text (String.length prefix)
                       (String.length text - String.length prefix))
                else None
              in
              let branches =
                String.split_on_char '\n' result.stdout
                |> List.map trim
                |> List.filter (fun line -> line <> "")
                |> List.filter_map (fun line ->
                       match String.split_on_char '\000' line with
                       | [ refname; upstream; short_sha ] -> (
                           (* remote is decided by the full refname:
                              a local feature/foo branch contains a
                              slash but is NOT remote. The symbolic
                              origin/HEAD is not a real branch. *)
                           match strip_prefix "refs/heads/" refname with
                           | Some name ->
                               Some
                                 {
                                   name;
                                   current = name = current;
                                   remote = false;
                                   upstream;
                                   short_sha;
                                 }
                           | None -> (
                               match
                                 strip_prefix "refs/remotes/" refname
                               with
                               | Some name
                                 when name <> ""
                                      && not
                                           (String.length name >= 5
                                           && String.sub name
                                                (String.length name - 5)
                                                5
                                              = "/HEAD") ->
                                   Some
                                     {
                                       name;
                                       current = false;
                                       remote = true;
                                       upstream;
                                       short_sha;
                                     }
                               | _ -> None))
                       | _ -> None)
              in
              Ok (current, branches)))

let branches_lines (current, branches) =
  if branches = [] then
    [
      "No branches yet.";
      "A repository with no commits has no branches; create the \
       first with cxu git branch-create <name>.";
    ]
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
  if entries = [] then
    [
      "No stash entries.";
      "Stash changes from the panel, or: cxu git stash-push [-u] [message].";
    ]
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

(* Checkout/delete only ever name an existing LOCAL branch,
   verified by full ref. Without this, `checkout ./a.txt`
   is a pathspec checkout that silently discards changes,
   and a tag/HEAD/remote name detaches or misleads. *)
let verify_local_branch dir branch =
  match check_branch branch with
  | Error _ as error -> error
  | Ok () -> (
      match repo_root dir with
      | Error _ as error -> error
      | Ok root ->
          let exists refname =
            (run_git ~dir:root
               [ "show-ref"; "--verify"; "--quiet"; refname ])
              .code
            = 0
          in
          if exists ("refs/heads/" ^ branch) then Ok ()
          else if exists ("refs/remotes/" ^ branch) then
            Error
              (Printf.sprintf
                 "%s is a remote branch; create a local branch \
                  instead (cxu git branch-create <name>)"
                 branch)
          else if exists ("refs/tags/" ^ branch) then
            Error
              (Printf.sprintf "%s is a tag, not a local branch" branch)
          else
            Error
              (Printf.sprintf
                 "not a local branch: %s (checkout only switches to \
                  existing local branches)"
                 branch))

(* Unstage works on an unborn branch too: the index is reset
   from the empty tree when there is no HEAD commit yet.
   Paths must be non-empty (no implicit whole-tree unstage). *)
let unstage_paths dir paths =
  if paths = [] then
    Error "at least one path is required (use unstage-all for everything)"
  else
    match repo_root dir with
    | Error _ as error -> error
    | Ok root ->
        let source =
          if head_exists root then "HEAD" else empty_tree_sha
        in
        mutate_paths dir
          [ "restore"; "--staged"; "--source=" ^ source; "--" ]
          paths

let entry_paths (entry : entry) =
  match entry.old_path with
  | Some old -> [ old; entry.path ]
  | None -> [ entry.path ]

let entry_title (entry : entry) =
  match entry.old_path with
  | Some old -> old ^ " -> " ^ entry.path
  | None -> entry.path

(* Naming either side of a staged rename expands to both
   paths, so unstage/diff/stage never split the rename. *)
let expand_rename_paths dir paths =
  let status = read_status dir in
  let expanded =
    List.concat_map
      (fun path ->
        match
          List.find_opt
            (fun entry ->
              entry.path = path || entry.old_path = Some path)
            status.entries
        with
        | Some entry when entry.old_path <> None -> entry_paths entry
        | _ -> [ path ])
      paths
  in
  List.fold_left
    (fun acc path -> if List.mem path acc then acc else acc @ [ path ])
    [] expanded

(* User-typed paths are relative to the cwd, status paths are
   relative to the repo root. From a subdirectory, "a.txt"
   means <subdir>/a.txt, never the root a.txt. *)
let cwd_prefix dir =
  match repo_root dir with
  | Error _ -> None
  | Ok root -> (
      try
        let root = Unix.realpath root in
        let dir = Unix.realpath dir in
        if dir = root then Some ""
        else if
          String.length dir > String.length root
          && String.sub dir 0 (String.length root + 1) = root ^ "/"
        then
          Some
            (String.sub dir (String.length root + 1)
               (String.length dir - String.length root - 1))
        else None
      with Unix.Unix_error _ -> None)

let relativize_path dir path =
  let path = String.map (fun c -> if c = '\\' then '/' else c) (trim path) in
  match repo_root dir with
  | Error _ as error -> error
  | Ok root ->
      let parts =
        if path <> "" && path.[0] = '/' then
          (* absolute: only inside the repo root *)
          let root =
            try Unix.realpath root with Unix.Unix_error _ -> root
          in
          if path = root then Some []
          else if
            String.length path > String.length root
            && String.sub path 0 (String.length root + 1) = root ^ "/"
          then
            Some
              (String.split_on_char '/'
                 (String.sub path (String.length root + 1)
                    (String.length path - String.length root - 1)))
          else None
        else
          let prefix =
            match cwd_prefix dir with
            | Some "" -> []
            | Some prefix -> String.split_on_char '/' prefix
            | None -> []
          in
          Some (prefix @ String.split_on_char '/' path)
      in
      (match parts with
       | None ->
           Error
             (Printf.sprintf "Git path is outside the repository: %s" path)
       | Some parts ->
           let rec fold acc = function
             | [] -> Ok (List.rev acc)
             | ("" | ".") :: rest -> fold acc rest
             | ".." :: rest -> (
                 match acc with
                 | [] ->
                     Error
                       (Printf.sprintf
                          "Git path is outside the repository: %s" path)
                 | _ :: acc -> fold acc rest)
             | part :: rest -> fold (part :: acc) rest
           in
           (match fold [] parts with
            | Ok [] -> Ok "."
            | Ok parts -> Ok (String.concat "/" parts)
            | Error _ as error -> error))

(* Checked recursive delete for discarding untracked paths:
   lstat so a symlink is removed, never followed. ALL child
   failures are collected and reported as a partial delete,
   never faked as success. *)
let delete_checked abs =
  let errors = ref [] in
  let rec go abs =
    try
      if (Unix.lstat abs).Unix.st_kind = Unix.S_DIR then begin
        Array.iter
          (fun name -> go (Filename.concat abs name))
          (Sys.readdir abs);
        try Unix.rmdir abs
        with Unix.Unix_error (error, _, _) ->
          errors := (abs, Unix.error_message error) :: !errors
      end
      else Sys.remove abs
    with
    | Sys_error message -> errors := (abs, message) :: !errors
    | Unix.Unix_error (error, _, _) ->
        errors := (abs, Unix.error_message error) :: !errors
  in
  go abs;
  match List.rev !errors with
  | [] -> Ok ()
  | failures ->
      Error
        (Printf.sprintf "partially deleted: %d item(s) could not be \
                         removed: %s"
           (List.length failures)
           (String.concat "; "
              (List.map
                 (fun (path, message) -> path ^ ": " ^ message)
                 failures)))

let status_result (result, status) =
  match status.error with
  | Some message -> [ "Error: " ^ display_line message ]
  | None ->
  (* split stdout/stderr into display lines: one blob element
     with embedded newlines+tabs crashed the host dialog *)
  let lines = display_lines result.stdout in
  let lines =
    if lines <> [] then lines else display_lines result.stderr
  in
  lines @ changes_lines status

(* Discard one root-relative path (panel row or CLI arg after
   relativizing). Untracked paths are removed with the checked
   delete and re-verified gone; tracked paths restore the
   worktree (both sides of a rename) and re-verify clean.
   Every failure is an Error, never a fake success. *)
let discard_path dir path =
  let status = read_status dir in
  match status.error with
  | Some message -> Error message
  | None -> (
      (* status --untracked-files=all lists files inside an
         untracked directory, never the directory itself, so
         a directory discard matches by prefix *)
      let under entry =
        entry.path = path || entry.old_path = Some path
        || (String.length entry.path > String.length path
           && String.sub entry.path 0 (String.length path + 1)
              = path ^ "/")
      in
      let matching = List.filter under status.entries in
      let entry =
        match
          List.find_opt
            (fun entry ->
              entry.path = path || entry.old_path = Some path)
            matching
        with
        | Some _ as exact -> exact
        | None -> (
            match matching with
            | [] -> None
            | first :: _ ->
                Some
                  {
                    first with
                    path;
                    old_path = None;
                    untracked =
                      List.for_all (fun entry -> entry.untracked) matching;
                    unstaged =
                      List.exists (fun entry -> entry.unstaged) matching;
                  })
      in
      match entry with
      | None -> Error (Printf.sprintf "No changes to discard in %s" path)
      | Some entry when not entry.unstaged ->
          Error
            (Printf.sprintf
               "No unstaged changes to discard in %s (staged changes \
                are kept; unstage first)"
               path)
      | Some entry when entry.untracked -> (
          match (repo_root dir, normalize_relative path) with
          | Ok root, Ok relative -> (
              let target = Filename.concat root relative in
              match delete_checked target with
              | Error message ->
                  Error
                    (Printf.sprintf "discard failed for %s: %s" path
                       message)
              | Ok () ->
                  if
                    try
                      ignore (Unix.lstat target);
                      true
                    with Unix.Unix_error (Unix.ENOENT, _, _) -> false
                  then
                    Error
                      (Printf.sprintf "discard failed for %s: still exists"
                         path)
                  else
                    let status = read_status dir in
                    (match status.error with
                     | Some message -> Error message
                     | None -> Ok (changes_lines status)))
          | Error _ as error, _ -> error
          | _, (Error _ as error) -> error)
      | Some entry -> (
          match
            mutate_paths dir [ "restore"; "--worktree"; "--" ]
              [ entry.path ]
          with
          | Ok ((_, status) as result) ->
              if
                List.exists
                  (fun e ->
                    e.unstaged
                    && (e.path = entry.path
                       || e.old_path = entry.old_path
                          && entry.old_path <> None))
                  status.entries
              then
                Error
                  (Printf.sprintf "discard failed for %s: still modified"
                     path)
              else Ok (status_result result)
          | Error _ as error -> error))

let words input =
  String.split_on_char ' ' input
  |> List.map trim
  |> List.filter (fun word -> word <> "")

let help_lines =
  [
    "cxu git — Git panel (Changes / History / Branches / Stash)";
    "In the TUI, /cxu-git opens the panel; everything is done";
    "inside it (staged/changes diff, stage, unstage, discard,";
    "commit incl. amend, branches, history 80, stash,";
    "fetch/pull/push, refresh). There are no per-action slash";
    "commands. The standalone CLI mirrors the same operations:";
    "  cxu git changes | cxu git history [limit]";
    "  cxu git branches | cxu git stash";
    "  cxu git diff [path] [--staged] | cxu git diff-remote";
    "  cxu git show <sha>";
    "  cxu git stage <path...> | cxu git unstage <path...>";
    "  cxu git stage-all | cxu git unstage-all";
    "  cxu git discard <path> confirm";
    "  cxu git commit <message> [--amend]";
    "  cxu git fetch | cxu git pull | cxu git push [-u]";
    "  cxu git checkout <branch> (existing local branch only)";
    "  cxu git branch-create <branch>";
    "  cxu git branch-delete <branch> [--force] confirm";
    "  cxu git stash-push [-u] [message]";
    "  cxu git stash-apply [index] | cxu git stash-pop [index]";
    "  cxu git stash-drop [index] confirm";
    "Paths are relative to the current directory.";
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

(* Single-value commands take the whole input as the value:
   splitting on spaces silently truncated branch names and
   paths containing spaces to their first word. Only known
   trailing flag tokens are peeled off. *)
let strip_trailing_token input token =
  let suffix = " " ^ token in
  let ilen = String.length input and slen = String.length suffix in
  if input = token then ("", true)
  else if ilen > slen && String.sub input (ilen - slen) slen = suffix then
    (trim (String.sub input 0 (ilen - slen)), true)
  else (input, false)

let strip_leading_token input token =
  let prefix = token ^ " " in
  let ilen = String.length input and plen = String.length prefix in
  if input = token then ("", true)
  else if ilen > plen && String.sub input 0 plen = prefix then
    (trim (String.sub input plen (ilen - plen)), true)
  else (input, false)

(* Stage/unstage accept several paths, but a single path with
   spaces must not be split: if the whole input (relativized
   from the cwd to the repo root) is a changed path or exists
   in the repo, it is one path; otherwise fall back to
   space-separated paths, each relativized the same way. *)
let paths_of_input dir input =
  if input = "" then []
  else
    let status = read_status dir in
    let relativized =
      match relativize_path dir input with
      | Ok relative -> Some relative
      | Error _ -> None
    in
    let whole_is_one_path =
      match relativized with
      | None -> false
      | Some relative ->
          List.exists
            (fun entry ->
              entry.path = relative || entry.old_path = Some relative)
            status.entries
          || (match repo_root dir with
              | Ok root ->
                  (try
                     ignore
                       (Unix.lstat (Filename.concat root relative));
                     true
                   with Unix.Unix_error _ -> false)
              | Error _ -> false)
    in
    if whole_is_one_path then
      match relativized with Some relative -> [ relative ] | None -> []
    else
      List.map
        (fun word ->
          match relativize_path dir word with
          | Ok relative -> relative
          | Error _ -> word)
        (words input)

(* Strict stash index: absent means 0, anything present must
   be a plain non-negative integer. Garbage must never
   silently act on stash@{0}. *)
let parse_stash_index input =
  let input = trim input in
  if input = "" then Ok 0
  else if
    String.for_all (fun c -> c >= '0' && c <= '9') input
  then
    match int_of_string_opt input with
    | Some index -> Ok index
    | None -> Error (Printf.sprintf "invalid stash index: %s" input)
  else Error (Printf.sprintf "invalid stash index: %s" input)

let exec name input =
  let dir = cwd () in
  let input = trim input in
  let args = words input in
  match name with
  | "cxu-git" | "cxu-git-changes" | "cxu-git-status" -> (
      let status = read_status dir in
      match status.error with
      | Some message -> Error message
      | None -> Ok (changes_lines status))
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
  | "cxu-git-diff" -> (
      let input, staged_leading = strip_leading_token input "--staged" in
      let input, staged_trailing = strip_trailing_token input "--staged" in
      let staged = staged_leading || staged_trailing in
      if input = "" then
        match read_diff dir None staged with
        | Ok patch ->
            Ok (patch_lines patch "Select a changed file.")
        | Error _ as error -> error
      else
        match relativize_path dir input with
        | Error _ as error -> error
        | Ok relative -> (
            match
              read_diff_paths dir
                (expand_rename_paths dir [ relative ])
                staged
            with
            | Ok patch ->
                Ok
                  (patch_lines patch
                     "No textual diff for this file.")
            | Error _ as error -> error))
  | "cxu-git-diff-remote" -> (
      match read_diff_to_remote dir with
      | Ok (sha, diff) ->
          Ok
            ((if sha = "" then [] else [ "sha " ^ sha ])
            @ patch_lines diff "No diff to remote.")
      | Error _ as error -> error)
  | "cxu-git-show" -> (
      match if input = "" then [] else [ input ] with
      | sha :: _ -> (
          match read_show dir sha with
          | Ok patch ->
              Ok (patch_lines patch "No commit diff available.")
          | Error _ as error -> error)
      | [] -> Error "sha is required")
  | "cxu-git-stage" ->
      if input = "" then
        Error
          "at least one path is required (use cxu git stage-all for            everything)"
      else
        (match
           mutate_paths dir [ "add"; "--" ]
             (expand_rename_paths dir (paths_of_input dir input))
         with
         | Ok result -> Ok (status_result result)
         | Error _ as error -> error)
  | "cxu-git-unstage" ->
      if input = "" then
        Error
          "at least one path is required (use cxu git unstage-all            for everything)"
      else
        (match
           unstage_paths dir
             (expand_rename_paths dir (paths_of_input dir input))
         with
         | Ok result -> Ok (status_result result)
         | Error _ as error -> error)
  | "cxu-git-stage-all" -> (
      let status = read_status dir in
      match status.error with
      | Some message -> Error message
      | None ->
          if not (List.exists (fun entry -> entry.unstaged) status.entries)
          then
            Ok
              ("Nothing to stage: no unstaged changes."
               :: changes_lines status)
          else
            match mutate_paths dir [ "add"; "-A" ] [] with
            | Ok result -> Ok (status_result result)
            | Error _ as error -> error)
  | "cxu-git-unstage-all" -> (
      let status = read_status dir in
      match status.error with
      | Some message -> Error message
      | None ->
          if not (List.exists (fun entry -> entry.staged) status.entries)
          then
            Ok
              ("Nothing to unstage: no staged changes."
               :: changes_lines status)
          else
            match unstage_paths dir [ "." ] with
            | Ok result -> Ok (status_result result)
            | Error _ as error -> error)
  | "cxu-git-discard" -> (
      (* confirm gate: "Discard changes in <path>? This cannot
         be undone." The path is the whole input minus a trailing
         "confirm", so paths with spaces are not truncated, and
         it is relativized from the cwd to the repo root. *)
      let path, confirmed = strip_trailing_token input "confirm" in
      if path = "" then Error "At least one path is required"
      else if not confirmed then
        Error
          (Printf.sprintf
             "Discard changes in %s? This cannot be undone. \
              Re-run with: cxu git discard %s confirm"
             path path)
      else
        match relativize_path dir path with
        | Error _ as error -> error
        | Ok relative -> discard_path dir relative)
  | "cxu-git-commit" ->
      let input, amend_leading = strip_leading_token input "--amend" in
      let message, amend_trailing = strip_trailing_token input "--amend" in
      let amend = amend_leading || amend_trailing in
      if message = "" then Error "message is required"
      else
        let status = read_status dir in
        (match status.error with
         | Some message -> Error message
         | None ->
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
           | Error _ as error -> error))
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
      match if input = "" then [] else [ input ] with
      | branch :: _ -> (
          match verify_local_branch dir branch with
          | Error _ as error -> error
          | Ok () -> (
              match mutate dir [ "checkout"; branch ] with
              | Ok result -> Ok (status_result result)
              | Error _ as error -> error))
      | [] -> Error "branch is required")
  | "cxu-git-branch-create" -> (
      match if input = "" then [] else [ input ] with
      | branch :: _ -> (
          match check_branch branch with
          | Error _ as error -> error
          | Ok () -> (
              match mutate dir [ "checkout"; "-b"; branch ] with
              | Ok result -> Ok (status_result result)
              | Error _ as error -> error))
      | [] -> Error "branch is required")
  | "cxu-git-branch-delete" -> (
      let input, confirmed = strip_trailing_token input "confirm" in
      let input, force_trailing = strip_trailing_token input "--force" in
      let input, force_short = strip_trailing_token input "-D" in
      let input, confirmed' = strip_trailing_token input "confirm" in
      let confirmed = confirmed || confirmed' in
      let force = force_trailing || force_short in
      let branch = if input = "" then None else Some input in
      match branch with
      | None -> Error "branch is required"
      | Some branch when not confirmed ->
          Error
            (Printf.sprintf
               "Delete branch %s? Re-run with: \
                cxu git branch-delete %s confirm"
               branch branch)
      | Some branch -> (
          match verify_local_branch dir branch with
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
                  | Error message -> Error message)
              | Error _ as error -> error)))
  | "cxu-git-stash-push" ->
      let input, u1 = strip_leading_token input "-u" in
      let input, u2 = strip_leading_token input "--include-untracked" in
      let message, u3 = strip_trailing_token input "-u" in
      let message, u4 =
        strip_trailing_token message "--include-untracked"
      in
      let include_untracked = u1 || u2 || u3 || u4 in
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
           | Error message -> Error message)
       | Error _ as error -> error)
  | "cxu-git-stash-apply" | "cxu-git-stash-pop" -> (
      let pop = name = "cxu-git-stash-pop" in
      match parse_stash_index input with
      | Error _ as error -> error
      | Ok index -> (
          match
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
              | Error message -> Error message)
          | Error _ as error -> error))
  | "cxu-git-stash-drop" -> (
      let input, confirmed = strip_trailing_token input "confirm" in
      match parse_stash_index input with
      | Error _ as error -> error
      | Ok index ->
          if not confirmed then
            Error
              (Printf.sprintf
                 "Drop stash@{%d}? This cannot be undone. Re-run \
                  with: cxu git stash-drop %d confirm"
                 index index)
          else
            match
              mutate dir
                [ "stash"; "drop"; Printf.sprintf "stash@{%d}" index ]
            with
            | Ok (_, status) -> (
                match read_stash dir with
                | Ok entries ->
                    Ok (stash_lines entries @ changes_lines status)
                | Error message -> Error message)
            | Error _ as error -> error)
  | _ -> Error ("unknown cxu-git command: " ^ name)

(* argv-shaped dispatch for the standalone CLI: each argument
   is one value, so paths with spaces stage/unstage/discard
   correctly. Single-value commands delegate to [exec] with
   the whole value; multi-path commands act directly. *)
let exec_args name args =
  let dir = cwd () in
  match name with
  | "cxu-git-stage" | "cxu-git-unstage" ->
      if args = [] then
        Error
          (Printf.sprintf
             "at least one path is required (use cxu git %s-all for \
              everything)"
             (if name = "cxu-git-stage" then "stage" else "unstage"))
      else
        let rec relativize acc = function
          | [] -> Ok (List.rev acc)
          | path :: rest -> (
              match relativize_path dir path with
              | Ok relative -> relativize (relative :: acc) rest
              | Error _ as error -> error)
        in
        (match relativize [] args with
         | Error _ as error -> error
         | Ok paths -> (
             let paths = expand_rename_paths dir paths in
             match
               if name = "cxu-git-stage" then
                 mutate_paths dir [ "add"; "--" ] paths
               else unstage_paths dir paths
             with
             | Ok result -> Ok (status_result result)
             | Error _ as error -> error))
  | "cxu-git-discard" -> (
      match args with
      | [ path; "confirm" ] -> (
          match relativize_path dir path with
          | Error _ as error -> error
          | Ok relative -> discard_path dir relative)
      | [ path ] ->
          Error
            (Printf.sprintf
               "Discard changes in %s? This cannot be undone. \
                Re-run with: cxu git discard %s confirm"
               path path)
      | _ -> Error "usage: cxu git discard <path> confirm")
  | "cxu-git-diff" ->
      let staged = List.mem "--staged" args in
      let paths = List.filter (fun arg -> arg <> "--staged") args in
      (match paths with
       | [] -> exec name (if staged then "--staged" else "")
       | [ path ] ->
           exec name (path ^ if staged then " --staged" else "")
       | _ -> Error "usage: cxu git diff [path] [--staged]")
  | "cxu-git-checkout" | "cxu-git-branch-create" | "cxu-git-show"
  | "cxu-git-history" -> (
      match args with
      | [] -> exec name ""
      | [ value ] -> exec name value
      | _ ->
          Error
            (Printf.sprintf "usage: cxu git %s <value>"
               (String.sub name 8 (String.length name - 8))))
  | _ -> exec name (String.concat " " args)
