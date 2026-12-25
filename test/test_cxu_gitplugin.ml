(* cxu-git plugin: status parsing, labels, confirm gates,
   path safety. Standalone compile (not registered in
   test/dune yet — integration adds test_cxu_gitplugin):
   ocamlopt unix.cmxa plugins/cxu/cxu_git_common.ml
     test/test_cxu_gitplugin.ml -o /tmp/test_cxu_gitplugin *)
module G = Cxu_git_common

let check name condition =
  if not condition then failwith ("FAIL: " ^ name)

let () =
  let entries =
    G.parse_entries
      "M  staged.txt\000 M changed.txt\000?? new.txt\000R  \
       renamed.txt\000old.txt\000"
  in
  check "entry count" (List.length entries = 4);
  let staged = List.nth entries 0 in
  check "staged flag" (staged.G.staged && not staged.G.unstaged);
  check "staged label" (G.status_label staged "staged" = "M");
  let changed = List.nth entries 1 in
  check "unstaged flag" (changed.G.unstaged && not changed.G.staged);
  let untracked = List.nth entries 2 in
  check "untracked label" (G.status_label untracked "changes" = "U");
  let renamed = List.nth entries 3 in
  check "rename old path" (renamed.G.old_path = Some "old.txt");
  check "branch label sync"
    (G.branch_label
       {
         G.is_repository = true;
         repo_root = "/repo";
         branch = "main";
         upstream = "origin/main";
         ahead = 2;
         behind = 1;
         entries = [];
         error = None;
       }
     = "main ↑2 ↓1");
  (* porcelain --branch header parsing (read_status fill) *)
  check "header plain"
    (G.parse_branch_header "## main" = ("main", "", 0, 0));
  check "header upstream sync"
    (G.parse_branch_header "## main...origin/main [ahead 2, behind 1]"
     = ("main", "origin/main", 2, 1));
  check "header ahead only"
    (G.parse_branch_header "## feature/x...origin/feature/x [ahead 1]"
     = ("feature/x", "origin/feature/x", 1, 0));
  check "header gone upstream is no upstream"
    (G.parse_branch_header "## main...origin/main [gone]"
     = ("main", "", 0, 0));
  check "header detached"
    (G.parse_branch_header "## HEAD (no branch)" = ("HEAD", "", 0, 0));
  check "header no commits"
    (G.parse_branch_header "## No commits yet on main"
     = ("main", "", 0, 0));
  check "path escape rejected"
    (match G.normalize_relative "../etc/passwd" with
     | Error _ -> true
     | Ok _ -> false);
  check "absolute path rejected"
    (match G.normalize_relative "/etc/passwd" with
     | Error _ -> true
     | Ok _ -> false);
  check "relative path ok"
    (G.normalize_relative "./src/main.ml" = Ok "src/main.ml");
  check "discard needs confirm"
    (match G.exec "cxu-git-discard" "a.txt" with
     | Error message ->
         String.length message > 0
         && G.split_on_string "confirm" message |> List.length > 1
     | Ok _ -> false);
  check "stash-drop needs confirm"
    (match G.exec "cxu-git-stash-drop" "0" with
     | Error _ -> true
     | Ok _ -> false);
  check "branch-delete needs confirm"
    (match G.exec "cxu-git-branch-delete" "feature" with
     | Error _ -> true
     | Ok _ -> false);
  check "commit needs message"
    (match G.exec "cxu-git-commit" "" with
     | Error _ -> true
     | Ok _ -> false);
  check "help lists tabs"
    (List.exists
       (fun line ->
         G.split_on_string "Branches" line |> List.length > 1)
       G.help_lines);
  check "diff-remote registered"
    (List.mem_assoc "cxu-git-diff-remote" G.command_names);
  (* gitDiffToRemote against a real local repo: no upstream,
     so origin/HEAD fails and diff HEAD is the fallback *)
  let dir = Filename.temp_file "cxu-git-test" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  let sh cmd =
    let code = Sys.command (Printf.sprintf "cd %s && %s" (Filename.quote dir) cmd) in
    check ("setup: " ^ cmd) (code = 0)
  in
  sh "git init -q && git config user.email t@t && git config user.name t";
  let oc = open_out (Filename.concat dir "a.txt") in
  output_string oc "one\n"; close_out oc;
  sh "git add a.txt && git commit -qm init";
  let oc = open_out (Filename.concat dir "a.txt") in
  output_string oc "two\n"; close_out oc;
  (match G.read_diff_to_remote dir with
   | Ok (sha, diff) ->
       check "diff-remote sha" (String.length sha = 40);
       check "diff-remote fallback diff"
         (G.split_on_string "+two" diff |> List.length > 1)
   | Error message -> failwith ("diff-remote: " ^ message));
  G.cwd_override := Some dir;
  (match G.exec "cxu-git-diff-remote" "" with
   | Ok lines ->
       check "diff-remote exec sha line"
         (match lines with
          | first :: _ -> String.length first > 4 && String.sub first 0 4 = "sha "
          | [] -> false)
   | Error message -> failwith ("diff-remote exec: " ^ message));
  G.cwd_override := Some dir;
  (* checkout pathspec/tag/HEAD must be refused, change kept *)
  let oc = open_out (Filename.concat dir "a.txt") in
  output_string oc "three\n"; close_out oc;
  List.iter
    (fun branch ->
      check ("checkout refused: " ^ branch)
        (match G.exec "cxu-git-checkout" branch with
         | Error _ -> true
         | Ok _ -> false))
    [ "./a.txt"; "HEAD"; "@"; "a.txt" ];
  check "pathspec checkout kept change"
    (let ic = open_in (Filename.concat dir "a.txt") in
     let text = input_line ic in
     close_in ic;
     text = "three");
  (* stage/unstage with no path must not act on everything *)
  check "stage no arg refused"
    (match G.exec "cxu-git-stage" "" with Error _ -> true | Ok _ -> false);
  check "unstage no arg refused"
    (match G.exec "cxu-git-unstage" "" with
     | Error _ -> true
     | Ok _ -> false);
  (* show option injection refused *)
  check "show --output refused"
    (match G.exec "cxu-git-show" "--output=/tmp/cxu100-pwn" with
     | Error _ -> true
     | Ok _ -> false);
  check "show injection wrote nothing"
    (not (Sys.file_exists "/tmp/cxu100-pwn"));
  (* stash index strict *)
  check "stash-apply garbage refused"
    (match G.exec "cxu-git-stash-apply" "abc" with
     | Error _ -> true
     | Ok _ -> false);
  check "stash-drop garbage refused"
    (match G.exec "cxu-git-stash-drop" "xyz confirm" with
     | Error _ -> true
     | Ok _ -> false);
  (* slash branch is local, checkout + delete work *)
  sh "git checkout -q -- a.txt && git branch feature/foo";
  (match G.read_branches dir with
   | Ok (_, branches) ->
       check "feature/foo is local"
         (List.exists
            (fun (b : G.branch) -> b.name = "feature/foo" && not b.remote)
            branches)
   | Error message -> failwith ("branches: " ^ message));
  check "checkout feature/foo"
    (match G.exec "cxu-git-checkout" "feature/foo" with
     | Ok _ -> true
     | Error _ -> false);
  ignore (G.exec "cxu-git-checkout" (match G.read_branches dir with Ok (c, _) -> if c = "feature/foo" then "master" else c | Error _ -> "master"));
  sh "git checkout -q -";
  (* staged rename: unstage keeps both sides together *)
  sh "git mv a.txt renamed.txt";
  (match G.exec "cxu-git-diff" "renamed.txt --staged" with
   | Ok lines ->
       check "rename staged diff"
         (List.exists
            (fun line ->
              G.split_on_string "rename from a.txt" line
              |> List.length > 1)
            lines)
   | Error message -> failwith ("rename diff: " ^ message));
  ignore (G.exec "cxu-git-unstage" "renamed.txt");
  check "rename unstage cleared index"
    (match G.read_status dir with
     | status ->
         not (List.exists (fun (e : G.entry) -> e.staged) status.entries));
  G.cwd_override := None;
  ignore (Sys.command (Printf.sprintf "rm -rf %s" (Filename.quote dir)));
  (* empty repository: history empty, unstage from empty tree *)
  let empty = Filename.temp_file "cxu-git-empty" "" in
  Sys.remove empty;
  Unix.mkdir empty 0o755;
  let sh_empty cmd =
    let code =
      Sys.command
        (Printf.sprintf "cd %s && %s" (Filename.quote empty) cmd)
    in
    check ("empty setup: " ^ cmd) (code = 0)
  in
  sh_empty "git init -q && git config user.email t@t && git config user.name t";
  (match G.read_history empty 80 with
   | Ok [] -> ()
   | Ok _ -> failwith "empty history not empty"
   | Error message -> failwith ("empty history: " ^ message));
  let oc = open_out (Filename.concat empty "x.txt") in
  output_string oc "x\n"; close_out oc;
  G.cwd_override := Some empty;
  ignore (G.exec "cxu-git-stage" "x.txt");
  check "empty repo staged"
    (List.exists
       (fun (e : G.entry) -> e.staged)
       (G.read_status empty).entries);
  ignore (G.exec "cxu-git-unstage" "x.txt");
  check "empty repo unstaged"
    (not
       (List.exists
          (fun (e : G.entry) -> e.staged)
          (G.read_status empty).entries));
  G.cwd_override := None;
  ignore (Sys.command (Printf.sprintf "rm -rf %s" (Filename.quote empty)));
  (* journey D: stash pop stdout with tabs must split into
     sanitized display lines, never one blob with \t/\n *)
  let status =
    {
      G.is_repository = true;
      repo_root = "/repo";
      branch = "main";
      upstream = "";
      ahead = 0;
      behind = 0;
      entries = [];
      error = None;
    }
  in
  let lines =
    G.status_result
      ( {
          G.stdout =
            "On branch main\nChanges not staged for commit:\n\
             \tmodified:   a.txt\n\
             Dropped refs/stash@{0} (abc123)\n";
          stderr = "";
          code = 0;
        },
        status )
  in
  check "stash pop split into lines" (List.length lines >= 4);
  check "stash pop tab expanded"
    (List.exists
       (fun line -> line = "        modified:   a.txt")
       lines);
  check "no tab or newline in result lines"
    (List.for_all
       (fun line ->
         not (String.contains line '\t')
         && not (String.contains line '\n'))
       lines);
  (* tab-indented diff (Go/Makefile) + C0 controls *)
  let lines =
    G.patch_lines
      "diff --git a/Makefile b/Makefile\n+\trun:\n\
       +\t\tgo test ./...\001\007\027[31mred\127\n"
      "empty"
  in
  check "diff tab expanded"
    (List.exists (fun line -> line = "+       run:") lines);
  check "diff controls dropped"
    (List.for_all
       (fun line ->
         not (String.contains line '\t')
         && not (String.contains line '\001')
         && not (String.contains line '\027'))
       lines);
  check "display_line c1 dropped"
    (G.display_line "a\194\133b" = "ab");
  print_endline "test_cxu_gitplugin: ok"
