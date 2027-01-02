(* cxu-web right workspace panel back-end (user
   2027-01-01: right panel git/terminal/etc all do;
   Command Center is the focus).

   Real implementations behind the copied cxu front-end
   contracts:
   - Git panel: ui/git/... (status/diff/history/show/
     branches/stash + mutations incl. fetch/pull/push).
     Git subprocesses never grab a tty for credentials
     (GIT_TERMINAL_PROMPT=0, stdin /dev/null), errors
     surface verbatim.
   - Explorer: read/write/create/delete/rename/copy
     file routes (list-directory already existed).
   - Terminal transcript: command/exec (+write/
     terminate/resize) short-process track. The
     resident PTY track (terminal/..., thread/tui/...) is
     the terminal section's facade, not duplicated here.
   - Command Center orchestration store: dispatches,
     board, inbox, gates persisted in config dir;
     group chat members/messages persisted likewise.
   The setting-assistant chat loop itself lives in
   cxu_web_api (it needs session dispatch). *)

let obj fields = Json.Object fields
let s text = Json.String text
let num value = Json.Number (Printf.sprintf "%g" value)
let int_num value = Json.Number (string_of_int value)
let bool value = Json.Bool value

let str_field name json =
  match Json.find name json with
  | Some (Json.String text) -> Some text
  | _ -> None

let str_field_default name default json =
  Option.value (str_field name json) ~default

let int_field name json =
  match Json.find name json with
  | Some value -> Json.as_int value
  | None -> None

let bool_field name json =
  match Json.find name json with
  | Some (Json.Bool value) -> value
  | _ -> false

let arr_field name json =
  match Json.find name json with
  | Some (Json.Array items) -> items
  | _ -> []


let base64_encode s =
  let alphabet =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  in
  let buf = Buffer.create ((String.length s + 2) / 3 * 4) in
  let rec go i =
    if i < String.length s then begin
      let a = Char.code s.[i] in
      let b = if i + 1 < String.length s then Char.code s.[i + 1] else 0 in
      let c = if i + 2 < String.length s then Char.code s.[i + 2] else 0 in
      Buffer.add_char buf alphabet.[a lsr 2];
      Buffer.add_char buf alphabet.[((a land 3) lsl 4) lor (b lsr 4)];
      Buffer.add_char buf
        (if i + 1 < String.length s then
           alphabet.[((b land 15) lsl 2) lor (c lsr 6)]
         else '=');
      Buffer.add_char buf
        (if i + 2 < String.length s then alphabet.[c land 63] else '=');
      go (i + 3)
    end
  in
  go 0;
  Buffer.contents buf

let base64_decode text =
  let value = function
    | 'A' .. 'Z' as c -> Char.code c - Char.code 'A'
    | 'a' .. 'z' as c -> Char.code c - Char.code 'a' + 26
    | '0' .. '9' as c -> Char.code c - Char.code '0' + 52
    | '+' -> 62
    | '/' -> 63
    | _ -> -1
  in
  let clean =
    String.to_seq text
    |> Seq.filter (fun c -> value c >= 0 || c = '=')
    |> String.of_seq
  in
  let length = String.length clean in
  if length = 0 then Some ""
  else if length mod 4 <> 0 then None
  else
    let buffer = Buffer.create (length / 4 * 3) in
    let ok = ref true in
    for index = 0 to length / 4 - 1 do
      let chunk = String.sub clean (index * 4) 4 in
      let values =
        Array.init 4 (fun i ->
            if chunk.[i] = '=' then 0 else value chunk.[i])
      in
      if Array.exists (fun v -> v < 0) values then ok := false;
      Buffer.add_char buffer
        (Char.chr ((values.(0) lsl 2) lor (values.(1) lsr 4)));
      if chunk.[2] <> '=' then
        Buffer.add_char buffer
          (Char.chr
             (((values.(1) land 15) lsl 4) lor (values.(2) lsr 2)));
      if chunk.[3] <> '=' then
        Buffer.add_char buffer
          (Char.chr (((values.(2) land 3) lsl 6) lor values.(3)))
    done;
    if !ok then Some (Buffer.contents buffer) else None

let starts_with prefix text =
  String.length text >= String.length prefix
  && String.sub text 0 (String.length prefix) = prefix

let contains_sub text needle =
  let text_len = String.length text in
  let needle_len = String.length needle in
  if needle_len = 0 then true
  else
    let rec go index =
      if index + needle_len > text_len then false
      else if String.sub text index needle_len = needle then true
      else go (index + 1)
    in
    go 0

let now_ms () = Unix.gettimeofday () *. 1000.

(* --- subprocess capture --- *)

type capture = { exit_code : int; stdout : string; stderr : string }

let panel_env ?(extra = []) () =
  let base = Unix.environment () |> Array.to_list in
  let overridden =
    [ "GIT_TERMINAL_PROMPT"; "GCM_INTERACTIVE"; "TERM" ]
    @ List.map fst extra
  in
  let kept =
    List.filter
      (fun entry ->
        match String.index_opt entry '=' with
        | Some index ->
            not
              (List.mem
                 (String.sub entry 0 index)
                 overridden)
        | None -> true)
      base
  in
  Array.of_list
    (kept
    @ [ "GIT_TERMINAL_PROMPT=0"; "GCM_INTERACTIVE=never";
        "TERM=dumb" ]
    @ List.map (fun (name, value) -> name ^ "=" ^ value) extra)

let read_all_fd fd =
  let buffer = Buffer.create 4096 in
  let chunk = Bytes.create 8192 in
  (try
     let rec loop () =
       let read = Unix.read fd chunk 0 (Bytes.length chunk) in
       if read > 0 then begin
         (* keep draining past the cap: stopping the read
            fills the pipe and blocks the child until the
            timeout kill (external CLI dispatch output) *)
         if Buffer.length buffer < 8 * 1024 * 1024 then
           Buffer.add_subbytes buffer chunk 0 read;
         loop ()
       end
     in
     loop ()
   with Unix.Unix_error _ -> ());
  Buffer.contents buffer

(* Run argv in cwd, capture stdout/stderr separately,
   kill after timeout. Never inherits a tty. *)
let run_capture ?(timeout = 60.) ?stdin_data ~cwd argv =
  match argv with
  | [] -> { exit_code = 127; stdout = ""; stderr = "empty command" }
  | program :: _ ->
      let stdin_r, stdin_w = Unix.pipe () in
      let stdout_r, stdout_w = Unix.pipe () in
      let stderr_r, stderr_w = Unix.pipe () in
      List.iter Unix.set_close_on_exec
        [ stdin_r; stdin_w; stdout_r; stdout_w; stderr_r; stderr_w ];
      let pid =
        try
          Unix.create_process_env program (Array.of_list argv)
            (panel_env ()) stdin_r stdout_w stderr_w
        with Unix.Unix_error (error, _, _) ->
          List.iter
            (fun fd -> try Unix.close fd with _ -> ())
            [ stdin_r; stdin_w; stdout_r; stdout_w; stderr_r;
              stderr_w ];
          raise
            (Failure
               (program ^ ": " ^ Unix.error_message error))
      in
      ignore cwd;
      List.iter
        (fun fd -> try Unix.close fd with _ -> ())
        [ stdin_r; stdout_w; stderr_w ];
      (match stdin_data with
       | Some data ->
           (try
              let bytes = Bytes.of_string data in
              let rec write_all offset =
                if offset < Bytes.length bytes then
                  let written =
                    Unix.write stdin_w bytes offset
                      (Bytes.length bytes - offset)
                  in
                  write_all (offset + written)
              in
              write_all 0
            with Unix.Unix_error _ -> ())
       | None -> ());
      (try Unix.close stdin_w with _ -> ());
      let stdout_ref = ref "" in
      let stderr_ref = ref "" in
      let out_thread =
        Thread.create
          (fun () -> stdout_ref := read_all_fd stdout_r)
          ()
      in
      let err_thread =
        Thread.create
          (fun () -> stderr_ref := read_all_fd stderr_r)
          ()
      in
      let deadline = Unix.gettimeofday () +. timeout in
      let rec wait () =
        match Unix.waitpid [ Unix.WNOHANG ] pid with
        | 0, _ ->
            if Unix.gettimeofday () > deadline then begin
              (try Unix.kill pid Sys.sigkill with _ -> ());
              let _, status = Unix.waitpid [] pid in
              status
            end
            else begin
              Thread.delay 0.02;
              wait ()
            end
        | _, status -> status
      in
      let status = wait () in
      Thread.join out_thread;
      Thread.join err_thread;
      List.iter
        (fun fd -> try Unix.close fd with _ -> ())
        [ stdout_r; stderr_r ];
      let exit_code =
        match status with
        | Unix.WEXITED code -> code
        | Unix.WSIGNALED signal -> 128 + signal
        | Unix.WSTOPPED signal -> 128 + signal
      in
      { exit_code; stdout = !stdout_ref; stderr = !stderr_ref }

(* create_process_env has no cwd; run through a shell-free
   chdir wrapper only for git -C style callers. For a real
   cwd we fork manually. *)
let run_in ~cwd ?timeout ?stdin_data ?env_pairs argv =
  match argv with
  | [] -> { exit_code = 127; stdout = ""; stderr = "empty command" }
  | program :: _ ->
      let stdin_r, stdin_w = Unix.pipe () in
      let stdout_r, stdout_w = Unix.pipe () in
      let stderr_r, stderr_w = Unix.pipe () in
      List.iter Unix.set_close_on_exec
        [ stdin_r; stdin_w; stdout_r; stdout_w; stderr_r; stderr_w ];
      match Unix.fork () with
      | 0 ->
          (try
             Unix.chdir cwd;
             Unix.dup2 stdin_r Unix.stdin;
             Unix.dup2 stdout_w Unix.stdout;
             Unix.dup2 stderr_w Unix.stderr;
             List.iter
               (fun fd -> try Unix.close fd with _ -> ())
               [ stdin_r; stdin_w; stdout_r; stdout_w; stderr_r;
                 stderr_w ];
             Unix.execvpe program (Array.of_list argv)
               (panel_env
                  ~extra:(Option.value env_pairs ~default:[])
                  ())
           with _ -> ());
          Unix._exit 127
      | pid ->
          List.iter
            (fun fd -> try Unix.close fd with _ -> ())
            [ stdin_r; stdout_w; stderr_w ];
          (match stdin_data with
           | Some data ->
               (try
                  let bytes = Bytes.of_string data in
                  let rec write_all offset =
                    if offset < Bytes.length bytes then
                      let written =
                        Unix.write stdin_w bytes offset
                          (Bytes.length bytes - offset)
                      in
                      write_all (offset + written)
                  in
                  write_all 0
                with Unix.Unix_error _ -> ())
           | None -> ());
          (try Unix.close stdin_w with _ -> ());
          let stdout_ref = ref "" in
          let stderr_ref = ref "" in
          let out_thread =
            Thread.create
              (fun () -> stdout_ref := read_all_fd stdout_r)
              ()
          in
          let err_thread =
            Thread.create
              (fun () -> stderr_ref := read_all_fd stderr_r)
              ()
          in
          let timeout = Option.value timeout ~default:60. in
          let deadline = Unix.gettimeofday () +. timeout in
          let timed_out = ref false in
          let rec wait () =
            match Unix.waitpid [ Unix.WNOHANG ] pid with
            | 0, _ ->
                if Unix.gettimeofday () > deadline then begin
                  timed_out := true;
                  (try Unix.kill pid Sys.sigkill with _ -> ());
                  let _, status = Unix.waitpid [] pid in
                  status
                end
                else begin
                  Thread.delay 0.02;
                  wait ()
                end
            | _, status -> status
          in
          let status = wait () in
          Thread.join out_thread;
          Thread.join err_thread;
          List.iter
            (fun fd -> try Unix.close fd with _ -> ())
            [ stdout_r; stderr_r ];
          let exit_code =
            match status with
            | Unix.WEXITED code -> code
            | Unix.WSIGNALED signal -> 128 + signal
            | Unix.WSTOPPED signal -> 128 + signal
          in
          { exit_code;
            stdout = !stdout_ref;
            stderr =
              !stderr_ref
              ^ if !timed_out then
                  "\n[command timed out and was killed]"
                else "" }

(* Git panel runner: argv -> capture, executed either
   locally in cwd or on the SSH workspace host. The git
   logic below is shared verbatim; only transport
   differs. SSH argv words are shell-quoted by Web_ssh,
   credential prompts are disabled on both sides. *)
type git_runner = string list -> capture

let local_git_runner ~cwd ?timeout () : git_runner =
 fun argv -> run_in ~cwd ?timeout argv

let ssh_git_runner ~command ~cwd ?timeout () : git_runner =
 fun argv ->
  let script =
    Web_ssh.cd_prefix cwd
    ^ "export GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never; exec "
    ^ Web_ssh.argv_expr argv
  in
  match
    Web_ssh.run_remote ~command
      ~timeout:(Option.value timeout ~default:60.)
      ~stdout_cap:(32 * 1024 * 1024) script
  with
  | Ok capture ->
      { exit_code = capture.Web_ssh.exit_code;
        stdout = capture.Web_ssh.stdout;
        stderr = capture.Web_ssh.stderr }
  | Error message ->
      { exit_code = 255; stdout = ""; stderr = message }

let trim text =
  let length = String.length text in
  let first = ref 0 in
  while
    !first < length
    && (text.[!first] = ' ' || text.[!first] = '\n'
       || text.[!first] = '\r' || text.[!first] = '\t')
  do
    incr first
  done;
  let last = ref (length - 1) in
  while
    !last >= !first
    && (text.[!last] = ' ' || text.[!last] = '\n'
       || text.[!last] = '\r' || text.[!last] = '\t')
  do
    decr last
  done;
  if !last < !first then ""
  else String.sub text !first (!last - !first + 1)

let lines_of text =
  String.split_on_char '\n' text
  |> List.filter (fun line -> line <> "")

(* --- Git panel (ui/git/...) --- *)

let git_status_json ~(run : git_runner) =
  let root = run [ "git"; "rev-parse"; "--show-toplevel" ] in
  if root.exit_code <> 0 then
    obj
      [ ("isRepository", bool false); ("repoRoot", s "");
        ("branch", s ""); ("upstream", s "");
        ("ahead", int_num 0); ("behind", int_num 0);
        ("entries", Json.Array []) ]
  else
    let repo_root = trim root.stdout in
    let branch =
      trim
        (run [ "git"; "rev-parse"; "--abbrev-ref"; "HEAD" ]).stdout
    in
    let upstream =
      trim
        (run
           [ "git"; "rev-parse"; "--abbrev-ref";
             "--symbolic-full-name"; "@{upstream}" ])
          .stdout
    in
    let ahead, behind =
      if upstream = "" then (0, 0)
      else
        let counts =
          run
            [ "git"; "rev-list"; "--left-right"; "--count";
              "HEAD...@{upstream}" ]
        in
        match
          String.split_on_char '\t' (trim counts.stdout)
        with
        | [ ahead; behind ] ->
            ( Option.value (int_of_string_opt ahead) ~default:0,
              Option.value (int_of_string_opt behind) ~default:0 )
        | _ -> (0, 0)
    in
    let status =
      run
        [ "git"; "status"; "--porcelain=v1"; "-z";
          "--untracked-files=all" ]
    in
    let entries = ref [] in
    let fields =
      String.split_on_char '\x00' status.stdout
      |> List.filter (fun field -> field <> "")
    in
    let rec consume = function
      | [] -> ()
      | field :: rest when String.length field >= 4 ->
          let index_status = String.sub field 0 1 in
          let worktree_status = String.sub field 1 1 in
          let path =
            String.sub field 3 (String.length field - 3)
          in
          let renamed =
            index_status = "R" || index_status = "C"
            || worktree_status = "R" || worktree_status = "C"
          in
          let old_path, rest =
            if renamed then
              match rest with
              | old :: tail -> (Some old, tail)
              | [] -> (None, [])
            else (None, rest)
          in
          let untracked = index_status = "?" in
          let staged =
            (not untracked) && index_status <> " "
            && index_status <> "!"
          in
          let unstaged =
            untracked || worktree_status <> " "
          in
          entries :=
            obj
              ([ ("path", s path);
                 ("indexStatus", s index_status);
                 ("worktreeStatus", s worktree_status);
                 ("staged", bool staged);
                 ("unstaged", bool unstaged);
                 ("untracked", bool untracked) ]
              @
              match old_path with
              | Some old -> [ ("oldPath", s old) ]
              | None -> [])
            :: !entries;
          consume rest
      | _ :: rest -> consume rest
    in
    consume fields;
    obj
      [ ("isRepository", bool true); ("repoRoot", s repo_root);
        ("branch", s branch); ("upstream", s upstream);
        ("ahead", int_num ahead); ("behind", int_num behind);
        ("entries", Json.Array (List.rev !entries)) ]

let git_error result =
  let message = trim (result.stderr ^ result.stdout) in
  if message = "" then
    Printf.sprintf "git exited with code %d" result.exit_code
  else message

let paths_of params =
  arr_field "paths" params
  |> List.filter_map Json.as_string
  |> List.filter (fun path -> path <> "" && path.[0] <> '-')

let git_mutation ~(run : git_runner) params args =
  let result = run ("git" :: args) in
  if result.exit_code <> 0 then Error (git_error result)
  else
    Ok
      (obj
         [ ("status", git_status_json ~run);
           ("message", s (trim (result.stdout ^ result.stderr))) ])
  |> fun outcome ->
  ignore params;
  outcome

let git_rpc ~method_ ~params : (Json.t, string) result =
  let cwd =
    match str_field "cwd" params with
    | Some cwd when cwd <> "" -> cwd
    | _ -> Sys.getcwd ()
  in
  (* SSH workspace metadata routes the same git argv to
     the remote host; network operations get a longer
     budget than local panel calls *)
  let timeout =
    match method_ with
    | "ui/git/fetch" | "ui/git/pull" | "ui/git/push" -> 300.
    | _ -> 60.
  in
  let run =
    match Web_ssh.workspace_of_params params with
    | Some (command, ssh_cwd) ->
        ssh_git_runner ~command
          ~cwd:(if ssh_cwd <> "" then ssh_cwd else cwd)
          ~timeout ()
    | None -> local_git_runner ~cwd ~timeout ()
  in
  match method_ with
    | "ui/git/status" -> Ok (git_status_json ~run)
    | "ui/git/diff" ->
        let path = str_field_default "path" "" params in
        if path = "" then Error "path is required"
        else
          let staged = bool_field "staged" params in
          let args =
            [ "diff"; "--no-color" ]
            @ (if staged then [ "--cached" ] else [])
            @ [ "--"; path ]
          in
          let result = run ("git" :: args) in
          if result.exit_code <> 0 then Error (git_error result)
          else if result.stdout = "" && not staged then
            (* untracked file: diff against /dev/null *)
            let untracked =
              run
                [ "git"; "diff"; "--no-color"; "--no-index"; "--";
                  "/dev/null"; path ]
            in
            Ok (obj [ ("patch", s untracked.stdout) ])
          else Ok (obj [ ("patch", s result.stdout) ])
    | "ui/git/history" ->
        let limit =
          Option.value (int_field "limit" params) ~default:80
          |> max 1 |> min 500
        in
        let format =
          "%H%x1f%h%x1f%an%x1f%ae%x1f%at%x1f%s%x1f%D"
        in
        let result =
          run
            [ "git"; "log"; "--max-count=" ^ string_of_int limit;
              "--pretty=format:" ^ format ]
        in
        if result.exit_code <> 0 then
          (* empty repo: no commits yet is not an error *)
          Ok (obj [ ("commits", Json.Array []) ])
        else
          let commits =
            lines_of result.stdout
            |> List.filter_map (fun line ->
                   match String.split_on_char '\x1f' line with
                   | [ sha; short; author; email; stamp; subject;
                       refs ] ->
                       Some
                         (obj
                            [ ("sha", s sha);
                              ("shortSha", s short);
                              ("author", s author);
                              ("email", s email);
                              ( "timestamp",
                                num
                                  (Option.value
                                     (float_of_string_opt stamp)
                                     ~default:0.) );
                              ("subject", s subject);
                              ( "refs",
                                Json.Array
                                  (String.split_on_char ',' refs
                                  |> List.map trim
                                  |> List.filter
                                       (fun ref -> ref <> "")
                                  |> List.map s) ) ])
                   | _ -> None)
          in
          Ok (obj [ ("commits", Json.Array commits) ])
    | "ui/git/show" ->
        let sha = str_field_default "sha" "" params in
        if sha = "" || sha.[0] = '-' then
          Error "sha is required"
        else
          let result =
            run [ "git"; "show"; "--no-color"; "--stat"; sha ]
          in
          if result.exit_code <> 0 then Error (git_error result)
          else Ok (obj [ ("patch", s result.stdout) ])
    | "ui/git/branches" ->
        let format = "%(refname:short)%x1f%(HEAD)%x1f%(upstream:short)%x1f%(objectname:short)%x1f%(refname)" in
        let result =
          run
            [ "git"; "for-each-ref"; "--format=" ^ format;
              "refs/heads"; "refs/remotes" ]
        in
        if result.exit_code <> 0 then Error (git_error result)
        else
          let current =
            trim
              (run [ "git"; "rev-parse"; "--abbrev-ref"; "HEAD" ])
                .stdout
          in
          let branches =
            lines_of result.stdout
            |> List.filter_map (fun line ->
                   match String.split_on_char '\x1f' line with
                   | [ name; head; upstream; short; refname ] ->
                       if
                         String.length name >= 5
                         && String.sub name
                              (String.length name - 5) 5
                            = "/HEAD"
                       then None
                       else
                         Some
                           (obj
                              [ ("name", s name);
                                ("current", bool (head = "*"));
                                ( "remote",
                                  bool
                                    (starts_with "refs/remotes/"
                                       refname) );
                                ("upstream", s upstream);
                                ("shortSha", s short) ])
                   | _ -> None)
          in
          Ok
            (obj
               [ ("branches", Json.Array branches);
                 ("current", s current) ])
    | "ui/git/stash-list" ->
        let result =
          run
            [ "git"; "stash"; "list";
              "--pretty=format:%gd%x1f%at%x1f%s" ]
        in
        if result.exit_code <> 0 then Error (git_error result)
        else
          let entries =
            lines_of result.stdout
            |> List.mapi (fun index line ->
                   match String.split_on_char '\x1f' line with
                   | [ ref_; stamp; subject ] ->
                       obj
                         [ ("index", int_num index);
                           ("ref", s ref_);
                           ("subject", s subject);
                           ( "timestamp",
                             num
                               (Option.value
                                  (float_of_string_opt stamp)
                                  ~default:0.) ) ]
                   | _ ->
                       obj
                         [ ("index", int_num index);
                           ("ref", s "");
                           ("subject", s line);
                           ("timestamp", num 0.) ])
          in
          Ok (obj [ ("entries", Json.Array entries) ])
    | "ui/git/stage" ->
        git_mutation ~run params
          ([ "add"; "--" ] @ paths_of params)
    | "ui/git/unstage" ->
        git_mutation ~run params
          ([ "restore"; "--staged"; "--" ] @ paths_of params)
    | "ui/git/stage-all" ->
        git_mutation ~run params [ "add"; "-A" ]
    | "ui/git/unstage-all" ->
        git_mutation ~run params [ "restore"; "--staged"; "." ]
    | "ui/git/discard" ->
        let paths = paths_of params in
        if bool_field "untracked" params then
          (* delete untracked paths, confined to the repo *)
          let root =
            trim
              (run [ "git"; "rev-parse"; "--show-toplevel" ]).stdout
          in
          if root = "" then Error "not a git repository"
          else begin
            List.iter
              (fun path ->
                (* confined to the repo, lexically: no ..
                   component may escape the root, on either
                   transport *)
                let escapes =
                  String.split_on_char '/' path
                  |> List.exists (fun part -> part = "..")
                in
                let full = root ^ "/" ^ path in
                if (not escapes) && starts_with (root ^ "/") full
                then
                  ignore (run [ "rm"; "-rf"; "--"; full ]))
              paths;
            Ok
              (obj
                 [ ("status", git_status_json ~run);
                   ("message", s "") ])
          end
        else
          git_mutation ~run params
            ([ "restore"; "--" ] @ paths)
    | "ui/git/commit" ->
        let message =
          trim (str_field_default "message" "" params)
        in
        if message = "" && not (bool_field "amend" params)
        then Error "commit message is required"
        else
          git_mutation ~run params
            ([ "commit" ]
            @ (if bool_field "amend" params then [ "--amend" ]
               else [])
            @ if message = "" then [ "--no-edit" ]
              else [ "-m"; message ])
    | "ui/git/fetch" ->
        git_mutation ~run params [ "fetch"; "--all"; "--prune" ]
    | "ui/git/pull" ->
        git_mutation ~run params [ "pull"; "--ff-only" ]
    | "ui/git/push" -> git_mutation ~run params [ "push" ]
    | "ui/git/checkout" ->
        let branch = str_field_default "branch" "" params in
        if branch = "" || branch.[0] = '-' then
          Error "branch is required"
        else if bool_field "create" params then
          git_mutation ~run params [ "checkout"; "-b"; branch ]
        else git_mutation ~run params [ "checkout"; branch ]
    | "ui/git/branch-delete" ->
        let branch = str_field_default "branch" "" params in
        if branch = "" || branch.[0] = '-' then
          Error "branch is required"
        else
          git_mutation ~run params [ "branch"; "-D"; branch ]
    | "ui/git/stash-push" ->
        let message = str_field_default "message" "" params in
        git_mutation ~run params
          ([ "stash"; "push"; "--include-untracked" ]
          @ if message = "" then [] else [ "-m"; message ])
    | "ui/git/stash-apply" ->
        let index =
          Option.value (int_field "index" params) ~default:0
        in
        git_mutation ~run params
          [ "stash";
            (if bool_field "pop" params then "pop" else "apply");
            Printf.sprintf "stash@{%d}" index ]
    | "ui/git/stash-drop" ->
        let index =
          Option.value (int_field "index" params) ~default:0
        in
        git_mutation ~run params
          [ "stash"; "drop"; Printf.sprintf "stash@{%d}" index ]
    | _ -> Error ("unsupported git method: " ^ method_)

(* --- Explorer file routes --- *)

let expand_home path =
  if path = "~" then
    Option.value (Sys.getenv_opt "HOME") ~default:path
  else if starts_with "~/" path then
    match Sys.getenv_opt "HOME" with
    | Some home ->
        Filename.concat home
          (String.sub path 2 (String.length path - 2))
    | None -> path
  else path

let resolve_path ~cwd path =
  let path = expand_home path in
  if starts_with "/" path then path
  else Filename.concat cwd path

let read_file_bytes path =
  let channel = open_in_bin path in
  let length = in_channel_length channel in
  if length > 16 * 1024 * 1024 then begin
    close_in channel;
    raise (Failure "file is larger than 16 MiB")
  end;
  let bytes = Bytes.create length in
  really_input channel bytes 0 length;
  close_in channel;
  Bytes.to_string bytes

let write_file_bytes path content =
  let channel = open_out_bin path in
  output_string channel content;
  close_out channel

let rec remove_tree path =
  if Sys.is_directory path then begin
    Array.iter
      (fun name -> remove_tree (Filename.concat path name))
      (Sys.readdir path);
    Unix.rmdir path
  end
  else Sys.remove path

let rec copy_tree source destination =
  if Sys.is_directory source then begin
    Unix.mkdir destination 0o755;
    Array.iter
      (fun name ->
        copy_tree (Filename.concat source name)
          (Filename.concat destination name))
      (Sys.readdir source)
  end
  else write_file_bytes destination (read_file_bytes source)

let fs_route ~path ~body : (int * Json.t) option =
  let json =
    match Json.parse body with
    | Ok (Json.Object _ as value) -> value
    | _ -> obj []
  in
  let cwd =
    match str_field "cwd" json with
    | Some cwd when cwd <> "" -> expand_home cwd
    | _ -> Sys.getcwd ()
  in
  let error message = (400, obj [ ("error", s message) ]) in
  let ok fields = (200, obj (("data", obj fields) :: fields)) in
  let with_path name f =
    match str_field name json with
    | Some path when path <> "" -> (
        try f (resolve_path ~cwd path)
        with
        | Failure message -> error message
        | Unix.Unix_error (code, _, _) ->
            error (Unix.error_message code)
        | Sys_error message -> error message)
    | _ -> error (name ^ " is required")
  in
  match path with
  | "/api/workspace/read-file" ->
      Some
        (with_path "path" (fun full ->
             if Sys.is_directory full then
               error "path is a directory"
             else
               ok
                 [ ( "dataBase64",
                     s
                       (base64_encode
                          (read_file_bytes full)) );
                   ("path", s full) ]))
  | "/api/workspace/write-file" ->
      Some
        (with_path "path" (fun full ->
             let content =
               match str_field "dataBase64" json with
               | Some encoded -> (
                   match base64_decode encoded with
                   | Some decoded -> decoded
                   | None ->
                       raise (Failure "dataBase64 is invalid"))
               | None -> str_field_default "content" "" json
             in
             write_file_bytes full content;
             ok [ ("path", s full) ]))
  | "/api/workspace/create-file" ->
      Some
        (with_path "path" (fun full ->
             if Sys.file_exists full then
               error "path already exists"
             else begin
               write_file_bytes full "";
               ok [ ("path", s full) ]
             end))
  | "/api/workspace/create-directory" ->
      Some
        (with_path "path" (fun full ->
             let rec mkdir_p dir =
               if dir <> "/" && dir <> "." && not (Sys.file_exists dir)
               then begin
                 mkdir_p (Filename.dirname dir);
                 Unix.mkdir dir 0o755
               end
             in
             mkdir_p full;
             ok [ ("path", s full) ]))
  | "/api/workspace/delete-path" ->
      Some
        (with_path "path" (fun full ->
             if full = "/" || full = expand_home "~" then
               error "refusing to delete this path"
             else begin
               remove_tree full;
               ok [ ("path", s full) ]
             end))
  | "/api/workspace/rename-path" -> (
      match
        (str_field "source" json, str_field "destination" json)
      with
      | Some source, Some destination ->
          Some
            (try
               let source = resolve_path ~cwd source in
               let destination =
                 resolve_path ~cwd destination
               in
               if Sys.file_exists destination then
                 error "destination already exists"
               else begin
                 Sys.rename source destination;
                 ok [ ("path", s destination) ]
               end
             with
             | Unix.Unix_error (code, _, _) ->
                 error (Unix.error_message code)
             | Sys_error message -> error message)
      | _ -> Some (error "source and destination are required"))
  | "/api/workspace/copy-path" -> (
      match
        (str_field "source" json, str_field "destination" json)
      with
      | Some source, Some destination ->
          Some
            (try
               let source = resolve_path ~cwd source in
               let destination =
                 resolve_path ~cwd destination
               in
               if Sys.file_exists destination then
                 error "destination already exists"
               else begin
                 copy_tree source destination;
                 ok [ ("path", s destination) ]
               end
             with
             | Failure message -> error message
             | Unix.Unix_error (code, _, _) ->
                 error (Unix.error_message code)
             | Sys_error message -> error message)
      | _ -> Some (error "source and destination are required"))
  | "/api/workspace/search" -> (
      (* whole-workspace name + content search, confined to
         the cwd the Explorer is showing (web_search.ml:
         .gitignore-aware, bounded on every axis) *)
      match str_field "cwd" json with
      | Some root when String.trim root <> "" -> (
          let query = str_field_default "query" "" json in
          let include_hidden = bool_field "includeHidden" json in
          let limit =
            Option.value (int_field "limit" json) ~default:200
          in
          match
            Web_search.search ~root:(expand_home root) ~query
              ~include_hidden ~limit
          with
          | Error message -> Some (error message)
          | Ok outcome ->
              let hit_json (hit : Web_search.hit) =
                let fields =
                  [ ("path", s hit.path);
                    ("relativePath", s hit.relative);
                    ("name", s hit.name);
                    ("isDirectory", bool hit.is_directory);
                    ("isFile", bool (not hit.is_directory));
                    ("kind", s hit.kind) ]
                in
                let fields =
                  match hit.line with
                  | Some line ->
                      fields
                      @ [ ("line", int_num line);
                          ( "column",
                            int_num
                              (Option.value hit.column ~default:1) );
                          ( "matchLength",
                            int_num
                              (Option.value hit.match_length
                                 ~default:0) );
                          ( "preview",
                            s (Option.value hit.preview ~default:"") )
                        ]
                  | None -> fields
                in
                obj fields
              in
              Some
                ( 200,
                  obj
                    [ ( "data",
                        obj
                          [ ( "results",
                              Json.Array
                                (List.map hit_json outcome.hits) );
                            ("truncated", bool outcome.truncated);
                            ( "visitedEntries",
                              int_num outcome.visited_entries );
                            ( "scannedFiles",
                              int_num outcome.scanned_files );
                            ( "scannedBytes",
                              int_num outcome.scanned_bytes );
                            ( "skippedLargeFiles",
                              int_num outcome.skipped_large_files );
                            ("elapsedMs", int_num outcome.elapsed_ms)
                          ] )
                    ] ))
      | _ -> Some (error "cwd is required"))
  | _ -> None

let fs_rpc ~method_ ~params : (Json.t, string) result option =
  match Web_ssh.workspace_of_params params with
  | Some (command, _ssh_cwd) -> (
      (* SSH workspace: the fs RPC fallback surface reads
         and writes on the remote host *)
      match method_ with
      | "fs/readFile" -> (
          match str_field "path" params with
          | Some path ->
              Some
                (match Web_ssh.read_file ~command ~path with
                 | Ok content ->
                     Ok
                       (obj
                          [ ( "dataBase64",
                              s (Web_ssh.base64_encode content) );
                            ("path", s path) ])
                 | Error message -> Error message)
          | None -> Some (Error "path is required"))
      | "fs/writeFile" -> (
          match str_field "path" params with
          | Some path ->
              let content =
                match str_field "dataBase64" params with
                | Some encoded ->
                    Option.value
                      (Web_ssh.base64_decode encoded)
                      ~default:""
                | None -> str_field_default "content" "" params
              in
              Some
                (match
                   Web_ssh.write_file ~command ~path ~content
                 with
                 | Ok () -> Ok (obj [ ("path", s path) ])
                 | Error message -> Error message)
          | None -> Some (Error "path is required"))
      | _ -> None)
  | None ->
  let cwd =
    match str_field "cwd" params with
    | Some cwd when cwd <> "" -> expand_home cwd
    | _ -> Sys.getcwd ()
  in
  match method_ with
  | "fs/readFile" -> (
      match str_field "path" params with
      | Some path ->
          let full = resolve_path ~cwd path in
          Some
            (try
               Ok
                 (obj
                    [ ( "dataBase64",
                        s
                          (base64_encode
                             (read_file_bytes full)) );
                      ("path", s full) ])
             with
             | Failure message -> Error message
             | Sys_error message -> Error message)
      | None -> Some (Error "path is required"))
  | "fs/writeFile" -> (
      match str_field "path" params with
      | Some path ->
          let full = resolve_path ~cwd path in
          let content =
            match str_field "dataBase64" params with
            | Some encoded ->
                Option.value
                  (base64_decode encoded)
                  ~default:""
            | None -> str_field_default "content" "" params
          in
          Some
            (try
               write_file_bytes full content;
               Ok (obj [ ("path", s full) ])
             with Sys_error message -> Error message)
      | None -> Some (Error "path is required"))
  | _ -> None

(* --- Terminal transcript: command/exec --- *)

type exec_process = {
  pid : int;
  stdin_fd : Unix.file_descr;
  mutable finished : bool;
}

let exec_processes : (string, exec_process) Hashtbl.t =
  Hashtbl.create 16

let exec_lock = Mutex.create ()

let command_exec ~params ~notify : (Json.t, string) result =
  let process_id =
    str_field_default "processId" "" params
  in
  let argv =
    arr_field "command" params |> List.filter_map Json.as_string
  in
  let cwd =
    match str_field "cwd" params with
    | Some cwd when cwd <> "" -> expand_home cwd
    | _ -> Sys.getcwd ()
  in
  (* SSH workspace transcript: the local child is the ssh
     client, the command argv runs on the remote host in
     the workspace cwd. write/terminate keep working on
     the process table entry (stdin feeds ssh, terminate
     drops the connection). *)
  let argv, cwd =
    if argv = [] then (argv, cwd)
    else
    match Web_ssh.workspace_of_params params with
    | Some (command, ssh_cwd) -> (
        match Web_ssh.parse_command command with
        | Ok target ->
            let remote_cwd =
              if ssh_cwd <> "" then ssh_cwd else cwd
            in
            let script =
              Web_ssh.cd_prefix remote_cwd
              ^ "exec " ^ Web_ssh.argv_expr argv
            in
            ( Web_ssh.argv_of target ~tty:false script,
              Sys.getcwd () )
        | Error _ -> ([], cwd))
    | None -> (argv, cwd)
  in
  match argv with
  | [] ->
      Error
        (match Web_ssh.workspace_of_params params with
         | Some (command, _) -> (
             match Web_ssh.parse_command command with
             | Error message -> message
             | Ok _ -> "command is required")
         | None -> "command is required")
  | program :: _ ->
      let stdin_r, stdin_w = Unix.pipe () in
      let stdout_r, stdout_w = Unix.pipe () in
      let stderr_r, stderr_w = Unix.pipe () in
      List.iter Unix.set_close_on_exec
        [ stdin_r; stdin_w; stdout_r; stdout_w; stderr_r;
          stderr_w ];
      (match Unix.fork () with
       | 0 ->
           (try
              Unix.chdir cwd;
              Unix.dup2 stdin_r Unix.stdin;
              Unix.dup2 stdout_w Unix.stdout;
              Unix.dup2 stderr_w Unix.stderr;
              List.iter
                (fun fd -> try Unix.close fd with _ -> ())
                [ stdin_r; stdin_w; stdout_r; stdout_w; stderr_r;
                  stderr_w ];
              Unix.execvpe program (Array.of_list argv)
                (panel_env ())
            with _ -> ());
           Unix._exit 127
       | pid ->
           List.iter
             (fun fd -> try Unix.close fd with _ -> ())
             [ stdin_r; stdout_w; stderr_w ];
           let entry =
             { pid; stdin_fd = stdin_w; finished = false }
           in
           if process_id <> "" then begin
             Mutex.lock exec_lock;
             Hashtbl.replace exec_processes process_id entry;
             Mutex.unlock exec_lock
           end;
           let stdout_buffer = Buffer.create 4096 in
           let stderr_buffer = Buffer.create 1024 in
           let pump fd buffer =
             let chunk = Bytes.create 8192 in
             (try
                let rec loop () =
                  let read =
                    Unix.read fd chunk 0 (Bytes.length chunk)
                  in
                  if read > 0 then begin
                    let text = Bytes.sub_string chunk 0 read in
                    Buffer.add_string buffer text;
                    if process_id <> "" then
                      notify process_id text;
                    loop ()
                  end
                in
                loop ()
              with Unix.Unix_error _ -> ());
             try Unix.close fd with _ -> ()
           in
           let out_thread =
             Thread.create (fun () -> pump stdout_r stdout_buffer) ()
           in
           let err_thread =
             Thread.create (fun () -> pump stderr_r stderr_buffer) ()
           in
           let timeout = 300. in
           let deadline = Unix.gettimeofday () +. timeout in
           let rec wait () =
             match Unix.waitpid [ Unix.WNOHANG ] pid with
             | 0, _ ->
                 if Unix.gettimeofday () > deadline then begin
                   (try Unix.kill pid Sys.sigkill with _ -> ());
                   let _, status = Unix.waitpid [] pid in
                   status
                 end
                 else begin
                   Thread.delay 0.02;
                   wait ()
                 end
             | _, status -> status
           in
           let status = wait () in
           entry.finished <- true;
           Thread.join out_thread;
           Thread.join err_thread;
           (try Unix.close stdin_w with _ -> ());
           if process_id <> "" then begin
             Mutex.lock exec_lock;
             Hashtbl.remove exec_processes process_id;
             Mutex.unlock exec_lock
           end;
           let exit_code =
             match status with
             | Unix.WEXITED code -> code
             | Unix.WSIGNALED signal -> 128 + signal
             | Unix.WSTOPPED signal -> 128 + signal
           in
           Ok
             (obj
                [ ("exitCode", int_num exit_code);
                  ("stdout", s (Buffer.contents stdout_buffer));
                  ("stderr", s (Buffer.contents stderr_buffer)) ]))

let command_exec_write ~params : (Json.t, string) result =
  let process_id = str_field_default "processId" "" params in
  Mutex.lock exec_lock;
  let entry = Hashtbl.find_opt exec_processes process_id in
  Mutex.unlock exec_lock;
  match entry with
  | None -> Error ("unknown process: " ^ process_id)
  | Some entry ->
      let data =
        match str_field "deltaBase64" params with
        | Some encoded ->
            Option.value
              (base64_decode encoded)
              ~default:""
        | None -> str_field_default "data" "" params
      in
      (try
         let bytes = Bytes.of_string data in
         let rec write_all offset =
           if offset < Bytes.length bytes then
             let written =
               Unix.write entry.stdin_fd bytes offset
                 (Bytes.length bytes - offset)
             in
             write_all (offset + written)
         in
         write_all 0;
         Ok (obj [])
       with Unix.Unix_error (code, _, _) ->
         Error (Unix.error_message code))

let command_exec_terminate ~params : (Json.t, string) result =
  let process_id = str_field_default "processId" "" params in
  Mutex.lock exec_lock;
  let entry = Hashtbl.find_opt exec_processes process_id in
  Mutex.unlock exec_lock;
  match entry with
  | None -> Ok (obj [])
  | Some entry ->
      (try Unix.kill entry.pid Sys.sigterm with _ -> ());
      Ok (obj [])

(* --- Command Center orchestration + group store --- *)

let store_path name =
  Filename.concat (Web_backend.config_dir ()) name

let store_lock = Mutex.create ()
let store_owner = ref None
let store_depth = ref 0

let lock_store () =
  let self = Thread.id (Thread.self ()) in
  match !store_owner with
  | Some owner when owner = self -> incr store_depth
  | _ ->
      Mutex.lock store_lock;
      store_owner := Some self;
      store_depth := 1

let unlock_store () =
  decr store_depth;
  if !store_depth <= 0 then begin
    store_owner := None;
    Mutex.unlock store_lock
  end

let load_store name =
  let path = store_path name in
  if Sys.file_exists path then
    match Json.parse (read_file_bytes path) with
    | Ok (Json.Object _ as json) -> json
    | _ -> obj []
  else obj []

let save_store name json =
  let path = store_path name in
  let tmp = path ^ ".tmp" in
  write_file_bytes tmp (Json.to_string json);
  Sys.rename tmp path

let with_store name f =
  lock_store ();
  let result =
    try f (load_store name)
    with error ->
      unlock_store ();
      raise error
  in
  unlock_store ();
  result

let update_store name f =
  lock_store ();
  let outcome =
    try
      let json, result = f (load_store name) in
      save_store name json;
      result
    with error ->
      unlock_store ();
      raise error
  in
  unlock_store ();
  outcome

let set_field name value = function
  | Json.Object fields ->
      obj
        ((name, value)
        :: List.filter (fun (key, _) -> key <> name) fields)
  | _ -> obj [ (name, value) ]

let orch_name = "command-orchestration.json"
let group_name = "command-center-group.json"

let mint_id prefix =
  Printf.sprintf "%s-%d-%d" prefix
    (int_of_float (now_ms ()))
    (Random.int 1_000_000)

let dispatch_json ~id ~thread_id ~cli_backend ~model ~status
    ~kind =
  obj
    [ ("id", s id);
      ( "threadId",
        match thread_id with Some id -> s id | None -> Json.Null );
      ("cliBackend", s cli_backend);
      ( "model",
        match model with Some model -> s model | None -> Json.Null );
      ("status", s status); ("kind", s kind);
      ("createdAt", num (now_ms ())) ]

let begin_dispatch ~thread_id ~cli_backend ~model ~kind =
  let id = mint_id "dispatch" in
  update_store orch_name (fun store ->
      let dispatches = arr_field "dispatches" store in
      let entry =
        dispatch_json ~id ~thread_id ~cli_backend ~model
          ~status:"dispatched" ~kind
      in
      ( set_field "dispatches"
          (Json.Array (entry :: dispatches))
          store,
        id ))

let finish_dispatch ~id ~status ~body =
  update_store orch_name (fun store ->
      let dispatches =
        arr_field "dispatches" store
        |> List.map (fun entry ->
               if str_field "id" entry = Some id then
                 entry
                 |> set_field "status" (s status)
                 |> set_field "finishedAt" (num (now_ms ()))
               else entry)
      in
      let inbox = arr_field "inbox" store in
      let message =
        obj
          [ ("id", s (mint_id "msg"));
            ("dispatchId", s id); ("body", s body);
            ("delivered", bool false);
            ("createdAt", num (now_ms ())) ]
      in
      ( store
        |> set_field "dispatches" (Json.Array dispatches)
        |> set_field "inbox" (Json.Array (inbox @ [ message ])),
        () ))

let append_board ~thread_id ~author_backend ~kind ~title ~body =
  let entry =
    obj
      [ ("id", s (mint_id "board"));
        ( "threadId",
          match thread_id with
          | Some id -> s id
          | None -> Json.Null );
        ("authorBackend", s author_backend);
        ("kind", s kind); ("title", s title); ("body", s body);
        ("createdAt", num (now_ms ())) ]
  in
  update_store orch_name (fun store ->
      let board = arr_field "board" store in
      ( set_field "board" (Json.Array (entry :: board)) store,
        entry ))

let board_digest ?(limit = 1500) () =
  with_store orch_name (fun store ->
      let board = arr_field "board" store in
      let lines =
        board
        |> List.filteri (fun index _ -> index < 15)
        |> List.map (fun entry ->
               Printf.sprintf "- [%s·%s] %s: %s"
                 (str_field_default "kind" "note" entry)
                 (str_field_default "authorBackend" "?" entry)
                 (str_field_default "title" "" entry)
                 (str_field_default "body" "" entry))
      in
      let text = String.concat "\n" lines in
      if String.length text > limit then
        String.sub text 0 limit
      else text)

let inbox_text ~peek ~limit =
  let render store =
    let inbox = arr_field "inbox" store in
    let pending =
      List.filter
        (fun entry -> not (bool_field "acked" entry))
        inbox
    in
    let shown =
      List.filteri (fun index _ -> index < limit) pending
    in
    if shown = [] then "No messages."
    else
      shown
      |> List.map (fun entry ->
             Printf.sprintf "[%s] %s"
               (str_field_default "id" "?" entry)
               (str_field_default "body" "" entry))
      |> String.concat "\n"
  in
  if peek then with_store orch_name render
  else
    update_store orch_name (fun store ->
        let text = render store in
        let inbox =
          arr_field "inbox" store
          |> List.map (fun entry ->
                 set_field "delivered" (bool true) entry)
        in
        (set_field "inbox" (Json.Array inbox) store, text))

let ack_inbox delivery_id =
  update_store orch_name (fun store ->
      let count = ref 0 in
      let inbox =
        arr_field "inbox" store
        |> List.map (fun entry ->
               if
                 (delivery_id = ""
                 || str_field "id" entry = Some delivery_id)
                 && not (bool_field "acked" entry)
               then begin
                 incr count;
                 set_field "acked" (bool true) entry
               end
               else entry)
      in
      (set_field "inbox" (Json.Array inbox) store, !count))

let create_gate ~question ~options =
  let id = mint_id "gate" in
  update_store orch_name (fun store ->
      let gates = arr_field "gates" store in
      let gate =
        obj
          [ ("id", s id); ("question", s question);
            ( "options",
              Json.Array (List.map s options) );
            ("resolution", Json.Null);
            ("createdAt", num (now_ms ())) ]
      in
      (set_field "gates" (Json.Array (gate :: gates)) store, id))

let resolve_gate ~id ~resolution =
  update_store orch_name (fun store ->
      let found = ref false in
      let conflict = ref false in
      let gates =
        arr_field "gates" store
        |> List.map (fun gate ->
               if str_field "id" gate = Some id then begin
                 found := true;
                 match Json.find "resolution" gate with
                 | Some (Json.String existing)
                   when existing <> resolution ->
                     conflict := true;
                     gate
                 | _ -> set_field "resolution" (s resolution) gate
               end
               else gate)
      in
      ( set_field "gates" (Json.Array gates) store,
        if not !found then Error ("gate not found: " ^ id)
        else if !conflict then
          Error "gate already resolved with a different value"
        else Ok id ))

let orchestration_status () =
  with_store orch_name (fun store ->
      let dispatches = arr_field "dispatches" store in
      let board = arr_field "board" store in
      let running =
        List.filter
          (fun entry ->
            str_field "status" entry = Some "dispatched")
          dispatches
      in
      obj
        [ ( "dispatches",
            Json.Array
              (List.filteri (fun index _ -> index < 50) dispatches)
          );
          ( "summary",
            s
              (Printf.sprintf
                 "%d dispatch(es), %d running, %d board \
                  entr(ies)"
                 (List.length dispatches)
                 (List.length running) (List.length board)) );
          ("inboxPeek", s (inbox_text ~peek:true ~limit:20));
          ( "board",
            Json.Array
              (List.filteri (fun index _ -> index < 20) board) );
          ("boardDigest", s (board_digest ())) ])

let orchestration_summary () =
  with_store orch_name (fun store ->
      let dispatches = arr_field "dispatches" store in
      let inbox =
        arr_field "inbox" store
        |> List.filter (fun entry ->
               not (bool_field "acked" entry))
      in
      let gates =
        arr_field "gates" store
        |> List.filter (fun gate ->
               Json.find "resolution" gate = Some Json.Null)
      in
      Printf.sprintf
        "dispatches=%d running=%d inbox_unacked=%d \
         open_gates=%d"
        (List.length dispatches)
        (List.length
           (List.filter
              (fun entry ->
                str_field "status" entry = Some "dispatched")
              dispatches))
        (List.length inbox) (List.length gates))

(* --- Command Center external CLI dispatch ---
   Real headless execution of an installed external CLI
   (codex/claude/agy/...) for setting-assistant
   create/race/split, group-chat members, send/read on
   the synthetic thread id. cxu-relay coordination: when
   /cxu-relay-<cli> is on, its generated launcher
   (cxu-relay-clients.json wrapper: gateway env + model
   args + gateway-ensure + follow-group resolution) is
   the program, so dispatch rides the same relay route
   and never the CLI's own login flow; otherwise the
   bare binary on PATH runs with its own config. A CLI
   that is not installed is an explicit error, never a
   fake dispatch. Results return through
   finish_dispatch (inbox) + a board entry.
   kiro exception: its relay launcher forces
   [chat --v3 --tui], unusable headless, so dispatch
   runs bare kiro-cli with the cxu-export env file
   pairs injected instead (follow-group resolution at
   launch is lost there; the env file is the pinned
   route from relay on). *)

(* backend, binary names on PATH, cxu-relay client id *)
let external_cli_spec = function
  | "codex" -> Some ([ "codex" ], "codex")
  | "claude" -> Some ([ "claude" ], "claude")
  | "codebuddy" -> Some ([ "codebuddy" ], "codebuddy")
  | "agy" -> Some ([ "agy" ], "agy")
  | "auggie" -> Some ([ "auggie" ], "auggie")
  | "cline" -> Some ([ "cline" ], "cline")
  | "command-code" ->
      Some ([ "command-code"; "commandcode" ], "command-code")
  | "grok" -> Some ([ "grok" ], "grok")
  | "muse" -> Some ([ "muse" ], "meta")
  | "pi" -> Some ([ "pi" ], "pi")
  | "kilo" -> Some ([ "kilo" ], "kilo")
  | "kiro" -> Some ([ "kiro-cli"; "kiro" ], "kiro")
  | "copilot" -> Some ([ "copilot" ], "copilot")
  | _ -> None

let is_external_cli backend = external_cli_spec backend <> None

let find_on_path names =
  let dirs =
    match Sys.getenv_opt "PATH" with
    | Some path ->
        String.split_on_char (if Sys.win32 then ';' else ':') path
        |> List.filter (fun dir -> dir <> "")
    | None -> []
  in
  let suffixes =
    if Sys.win32 then [ ".exe"; ".cmd"; ".bat"; "" ] else [ "" ]
  in
  List.find_map
    (fun name ->
      List.find_map
        (fun dir ->
          List.find_map
            (fun suffix ->
              let candidate =
                Filename.concat dir (name ^ suffix)
              in
              try
                Unix.access candidate [ Unix.X_OK ];
                if Sys.is_directory candidate then None
                else Some candidate
              with _ -> None)
            suffixes)
        dirs)
    names

let relay_wrapper_of relay_id =
  let path =
    Filename.concat (Web_backend.config_dir ())
      "cxu-relay-clients.json"
  in
  match Web_backend.read_file path with
  | None -> None
  | Some text -> (
      match Json.parse text with
      | Ok json -> (
          match Json.find relay_id json with
          | Some entry -> (
              match str_field "wrapper" entry with
              | Some wrapper
                when wrapper <> ""
                     && Sys.file_exists wrapper ->
                  Some wrapper
              | _ -> None)
          | None -> None)
      | Error _ -> None)

(* cxu-export/<id>.env: [export NAME='value'] lines with
   shell_quote escaping; parse back to pairs. *)
let relay_env_pairs relay_id =
  let path =
    List.fold_left Filename.concat (Web_backend.config_dir ())
      [ "cxu-export"; relay_id ^ ".env" ]
  in
  match Web_backend.read_file path with
  | None -> []
  | Some text ->
      let unquote value =
        let length = String.length value in
        if
          length >= 2 && value.[0] = '\''
          && value.[length - 1] = '\''
        then
          let inner = String.sub value 1 (length - 2) in
          let buffer = Buffer.create (String.length inner) in
          let rec go index =
            if index < String.length inner then
              if
                index + 3 < String.length inner
                && String.sub inner index 4 = "'\\''"
              then begin
                Buffer.add_char buffer '\'';
                go (index + 4)
              end
              else begin
                Buffer.add_char buffer inner.[index];
                go (index + 1)
              end
          in
          go 0;
          Buffer.contents buffer
        else value
      in
      String.split_on_char '\n' text
      |> List.filter_map (fun line ->
             let line = trim line in
             if starts_with "export " line then
               let rest =
                 String.sub line 7 (String.length line - 7)
               in
               match String.index_opt rest '=' with
               | Some index ->
                   Some
                     ( String.sub rest 0 index,
                       unquote
                         (String.sub rest (index + 1)
                            (String.length rest - index - 1)) )
               | None -> None
             else None)

(* Headless argv per CLI (prompt last). codex exec /
   claude -p / copilot -p / pi -p / kilo run /
   kiro-cli chat --no-interactive are the documented
   non-interactive forms; agy/auggie/grok/cline/
   command-code/muse print forms follow each CLI's
   documented print flag but are unverified on a real
   binary here (only codex is installed on the dev
   box) -- a wrong flag surfaces as the CLI's own
   stderr in the inbox/board, never a fake success.
   No permission-bypass flags are added: the CLI's own
   config/defaults (or the cxu-relay route) govern. *)
let external_cli_argv ~backend ~model ~prompt =
  let model_args flag =
    match model with
    | Some model when String.trim model <> "" ->
        [ flag; String.trim model ]
    | _ -> []
  in
  match backend with
  | "codex" -> [ "exec" ] @ model_args "-m" @ [ prompt ]
  | "claude" | "codebuddy" ->
      [ "-p" ] @ model_args "--model" @ [ prompt ]
  | "agy" -> model_args "--model" @ [ "-p"; prompt ]
  | "auggie" -> model_args "--model" @ [ "--print"; prompt ]
  | "cline" -> model_args "-m" @ [ prompt ]
  | "command-code" -> model_args "-m" @ [ "-p"; prompt ]
  | "grok" -> model_args "-m" @ [ "-p"; prompt ]
  | "muse" -> [ "exec" ] @ model_args "--model" @ [ prompt ]
  | "pi" -> [ "-p" ] @ model_args "--model" @ [ prompt ]
  | "kilo" -> [ "run" ] @ model_args "--model" @ [ prompt ]
  | "kiro" ->
      [ "chat"; "--no-interactive" ]
      @ model_args "--model" @ [ prompt ]
  | "copilot" -> [ "-p" ] @ model_args "--model" @ [ prompt ]
  | _ -> [ prompt ]

type external_run = {
  backend : string;
  model : string option;
  cwd : string;
  mutable status : string; (* running|completed|failed *)
  mutable output : string;
}

let external_runs : (string, external_run) Hashtbl.t =
  Hashtbl.create 16

let external_runs_lock = Mutex.create ()

let external_run_of thread_id =
  Mutex.lock external_runs_lock;
  let run = Hashtbl.find_opt external_runs thread_id in
  Mutex.unlock external_runs_lock;
  run

let truncate_text limit text =
  if String.length text > limit then
    String.sub text 0 limit ^ "\n[truncated]"
  else text

(* Resolve program+argv+env, or an explicit
   not-installed / unknown-backend error. *)
let external_cli_command ~backend ~model ~prompt =
  match external_cli_spec backend with
  | None -> Error ("unknown CLI backend: " ^ backend)
  | Some (binaries, relay_id) -> (
      let args = external_cli_argv ~backend ~model ~prompt in
      let wrapper =
        if backend = "kiro" then None
        else relay_wrapper_of relay_id
      in
      match wrapper with
      | Some wrapper ->
          (* relay on: launcher injects gateway env/model;
             a .cmd launcher needs cmd /c on Windows *)
          if Sys.win32 then
            Ok ("cmd" :: "/c" :: wrapper :: args, [])
          else Ok (wrapper :: args, [])
      | None -> (
          match find_on_path binaries with
          | None ->
              Error
                (Printf.sprintf
                   "%s CLI is not installed on this machine \
                    (looked for %s on PATH); install it or \
                    dispatch to an installed CLI / mini"
                   backend (String.concat "/" binaries))
          | Some binary ->
              let env_pairs =
                if backend = "kiro" then relay_env_pairs relay_id
                else []
              in
              Ok (binary :: args, env_pairs)))

let external_cli_installed backend =
  match external_cli_spec backend with
  | None -> false
  | Some (binaries, relay_id) ->
      find_on_path binaries <> None
      || relay_wrapper_of relay_id <> None

(* Start a dispatch. Returns (thread_id, dispatch_id);
   the run finishes asynchronously into inbox+board.
   [thread_id] reuses a previous external thread (group
   member / send_thread follow-up); a still-running
   thread is an explicit error, not a silent queue. *)
let dispatch_external ?thread_id ~backend ~model ~cwd ~prompt
    ~kind () =
  if String.trim prompt = "" then Error "prompt is required"
  else
    let cwd =
      match cwd with
      | Some dir when String.trim dir <> "" -> String.trim dir
      | _ -> Sys.getcwd ()
    in
    if not (Sys.file_exists cwd && Sys.is_directory cwd) then
      Error ("cwd does not exist or is not a directory: " ^ cwd)
    else
      match external_cli_command ~backend ~model ~prompt with
      | Error message -> Error message
      | Ok (argv, env_pairs) -> (
          let thread_id =
            match thread_id with
            | Some id when id <> "" -> id
            | _ -> mint_id ("ext-" ^ backend)
          in
          match external_run_of thread_id with
          | Some run when run.status = "running" ->
              Error
                (Printf.sprintf
                   "%s thread %s is still running; wait for \
                    its inbox/board result before sending more"
                   backend thread_id)
          | _ ->
              let dispatch_id =
                begin_dispatch ~thread_id:(Some thread_id)
                  ~cli_backend:backend ~model ~kind
              in
              let run =
                { backend; model; cwd; status = "running";
                  output = "" }
              in
              Mutex.lock external_runs_lock;
              Hashtbl.replace external_runs thread_id run;
              Mutex.unlock external_runs_lock;
              ignore
                (Thread.create
                   (fun () ->
                     let result =
                       try
                         run_in ~cwd ~timeout:1800. ~env_pairs argv
                       with error ->
                         { exit_code = 127; stdout = "";
                           stderr = Printexc.to_string error }
                     in
                     let output =
                       let stdout = trim result.stdout in
                       let stderr = trim result.stderr in
                       if result.exit_code = 0 then
                         if stdout <> "" then stdout else stderr
                       else
                         Printf.sprintf
                           "%s exited with code %d%s%s" backend
                           result.exit_code
                           (if stdout = "" then ""
                            else "\n" ^ stdout)
                           (if stderr = "" then ""
                            else "\n" ^ stderr)
                     in
                     let status =
                       if result.exit_code = 0 then "completed"
                       else "failed"
                     in
                     run.output <- output;
                     run.status <- status;
                     finish_dispatch ~id:dispatch_id ~status
                       ~body:
                         (Printf.sprintf "thread=%s %s" thread_id
                            (truncate_text 4000 output));
                     ignore
                       (append_board
                          ~thread_id:(Some thread_id)
                          ~author_backend:backend
                          ~kind:
                            (if status = "completed" then
                               "result"
                             else "error")
                          ~title:
                            (Printf.sprintf "%s dispatch %s %s"
                               backend dispatch_id status)
                          ~body:(truncate_text 4000 output)))
                   ());
              Ok (thread_id, dispatch_id))

let external_status thread_id =
  match external_run_of thread_id with
  | None -> None
  | Some run -> Some (run.status, run.output)

let external_run_info thread_id =
  match external_run_of thread_id with
  | None -> None
  | Some run ->
      Some (run.backend, run.model, run.cwd, run.status, run.output)

let wait_external thread_id timeout_sec =
  let deadline =
    Unix.gettimeofday () +. float_of_int timeout_sec
  in
  let rec loop () =
    match external_run_of thread_id with
    | None -> (false, "")
    | Some run ->
        if run.status <> "running" then
          (run.status = "completed", run.output)
        else if Unix.gettimeofday () > deadline then
          (false, run.output)
        else begin
          Thread.delay 0.2;
          loop ()
        end
  in
  loop ()

(* --- Command Center group chat --- *)

let group_snapshot ~before ~after ~limit =
  with_store group_name (fun store ->
      let members = arr_field "members" store in
      let messages = arr_field "messages" store in
      let visible =
        messages
        |> List.filter (fun message ->
               let sequence =
                 Option.value (int_field "sequence" message)
                   ~default:0
               in
               (match before with
                | Some bound -> sequence < bound
                | None -> true)
               &&
               match after with
               | Some bound -> sequence > bound
               | None -> true)
      in
      let total = List.length visible in
      let page =
        if total <= limit then visible
        else
          List.filteri
            (fun index _ -> index >= total - limit)
            visible
      in
      let sequence_of message =
        Option.value (int_field "sequence" message) ~default:0
      in
      obj
        [ ("members", Json.Array members);
          ("messages", Json.Array page);
          ( "latestSequence",
            int_num
              (match List.rev messages with
               | last :: _ -> sequence_of last
               | [] -> 0) );
          ( "latestUpdatedAt",
            num
              (match List.rev messages with
               | last :: _ ->
                   Option.value
                     (match Json.find "createdAt" last with
                      | Some value -> Json.as_float value
                      | None -> None)
                     ~default:0.
               | [] -> 0.) );
          ( "oldestSequence",
            int_num
              (match page with
               | first :: _ -> sequence_of first
               | [] -> 0) );
          ("hasMore", bool (total > List.length page)) ])

let group_add_member ~thread_id ~name ~cli_backend ~provider_id
    ~group_id ~model ~cwd =
  update_store group_name (fun store ->
      let members = arr_field "members" store in
      if List.length members >= 12 then
        (store, Error "group is full (12 members)")
      else
        match
          List.find_opt
            (fun member ->
              str_field "threadId" member = Some thread_id)
            members
        with
        | Some existing -> (store, Ok existing)
        | None ->
            let member =
              obj
                [ ("id", s (mint_id "member"));
                  ("threadId", s thread_id);
                  ("name", s name);
                  ("cliBackend", s cli_backend);
                  ( "providerId",
                    match provider_id with
                    | Some id -> s id
                    | None -> Json.Null );
                  ( "groupId",
                    match group_id with
                    | Some id -> s id
                    | None -> Json.Null );
                  ("model", s model); ("cwd", s cwd);
                  ("canBroadcast", bool false);
                  ("createdAt", num (now_ms ())) ]
            in
            ( set_field "members"
                (Json.Array (members @ [ member ]))
                store,
              Ok member ))

let group_update_member ~id ~name ~can_broadcast =
  update_store group_name (fun store ->
      let found = ref None in
      let members =
        arr_field "members" store
        |> List.map (fun member ->
               if str_field "id" member = Some id then begin
                 let member =
                   match name with
                   | Some name -> set_field "name" (s name) member
                   | None -> member
                 in
                 let member =
                   match can_broadcast with
                   | Some value ->
                       set_field "canBroadcast" (bool value) member
                   | None -> member
                 in
                 found := Some member;
                 member
               end
               else member)
      in
      ( set_field "members" (Json.Array members) store,
        match !found with
        | Some member -> Ok member
        | None -> Error ("member not found: " ^ id) ))

let group_remove_member ~id =
  update_store group_name (fun store ->
      let members = arr_field "members" store in
      let kept =
        List.filter
          (fun member -> str_field "id" member <> Some id)
          members
      in
      ( set_field "members" (Json.Array kept) store,
        List.length kept <> List.length members ))

let group_members () =
  with_store group_name (fun store -> arr_field "members" store)

(* Original createCoordinatorMessage idempotency: the
   client's requestId becomes the message id (truncated to
   128 chars); a replay with the same id returns the
   existing message with created=false so the caller must
   not deliver again. Member replies pass no id and mint
   as before. *)
(* Original deliveries shape: one entry per recipient
   member, status queued -> running -> completed/failed,
   turnId the delivery thread once known, error the
   failure text. The message status aggregates: running
   while any delivery is pending, failed only when every
   delivery failed (so the retry affordance means the
   whole message failed), completed otherwise. Member
   replies carry no deliveries; landing a reply completes
   the originating delivery via group_update_delivery. *)
let group_delivery_json member_id =
  obj
    [ ("memberId", s member_id); ("status", s "queued");
      ("turnId", Json.Null); ("error", Json.Null) ]

let group_message_status deliveries =
  let statuses =
    List.filter_map (str_field "status") deliveries
  in
  if
    List.exists
      (fun status -> status = "queued" || status = "running")
      statuses
  then "running"
  else if
    statuses <> []
    && List.for_all (fun status -> status = "failed") statuses
  then "failed"
  else "completed"

let group_append_message_idempotent ?id
    ?(delivery_member_ids = []) ~sender_type
    ~sender_member_id ~sender_name ~thread_id ~text () =
  let requested_id =
    match id with
    | Some id when String.trim id <> "" ->
        let id = String.trim id in
        Some
          (if String.length id > 128 then String.sub id 0 128
           else id)
    | _ -> None
  in
  update_store group_name (fun store ->
      let messages = arr_field "messages" store in
      match
        Option.bind requested_id (fun id ->
            List.find_opt
              (fun message -> str_field "id" message = Some id)
              messages)
      with
      | Some existing -> (store, (existing, false))
      | None ->
          let sequence =
            (match List.rev messages with
             | last :: _ ->
                 Option.value (int_field "sequence" last)
                   ~default:0
             | [] -> 0)
            + 1
          in
          let message =
            obj
              [ ( "id",
                  s
                    (Option.value requested_id
                       ~default:(mint_id "gmsg")) );
                ("sequence", int_num sequence);
                ("senderType", s sender_type);
                ( "senderMemberId",
                  match sender_member_id with
                  | Some id -> s id
                  | None -> Json.Null );
                ("senderName", s sender_name);
                ( "threadId",
                  match thread_id with
                  | Some id -> s id
                  | None -> Json.Null );
                ("turnId", Json.Null); ("itemId", Json.Null);
                ("text", s text);
                ( "status",
                  s
                    (group_message_status
                       (List.map group_delivery_json
                          delivery_member_ids)) );
                ( "deliveries",
                  Json.Array
                    (List.map group_delivery_json
                       delivery_member_ids) );
                ("createdAt", num (now_ms ()));
                ("updatedAt", num (now_ms ())) ]
          in
          ( set_field "messages"
              (Json.Array (messages @ [ message ]))
              store,
            (message, true) ))

let group_append_message ~sender_type ~sender_member_id
    ~sender_name ~thread_id ~text =
  fst
    (group_append_message_idempotent ~sender_type
       ~sender_member_id ~sender_name ~thread_id ~text ())

(* Advance one recipient delivery (queued -> running ->
   completed/failed), persisting turnId/error and the
   aggregated message status. Returns false when the
   message or member entry is gone (member removed
   mid-delivery), never fabricates an entry. *)
let group_update_delivery ~message_id ~member_id ~status
    ~turn_id ~error =
  update_store group_name (fun store ->
      let found = ref false in
      let messages =
        arr_field "messages" store
        |> List.map (fun message ->
               if str_field "id" message <> Some message_id
               then message
               else
                 let deliveries =
                   arr_field "deliveries" message
                   |> List.map (fun delivery ->
                          if
                            str_field "memberId" delivery
                            <> Some member_id
                          then delivery
                          else begin
                            found := true;
                            delivery
                            |> set_field "status" (s status)
                            |> set_field "turnId"
                                 (match turn_id with
                                  | Some id when id <> "" ->
                                      s id
                                  | _ -> Json.Null)
                            |> set_field "error"
                                 (match error with
                                  | Some text
                                    when String.trim text <> ""
                                    ->
                                      s text
                                  | _ -> Json.Null)
                          end)
                 in
                 if not !found then message
                 else
                   message
                   |> set_field "deliveries"
                        (Json.Array deliveries)
                   |> set_field "status"
                        (s (group_message_status deliveries))
                   |> set_field "updatedAt" (num (now_ms ())))
      in
      ( set_field "messages" (Json.Array messages) store,
        !found ))
