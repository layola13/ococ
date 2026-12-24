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
       }
     = "main ↑2 ↓1");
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
  G.cwd_override := None;
  ignore (Sys.command (Printf.sprintf "rm -rf %s" (Filename.quote dir)));
  print_endline "test_cxu_gitplugin: ok"
