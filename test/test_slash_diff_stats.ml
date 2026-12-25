(* slash-diff-stats: large-repo /diff + /stats latency.
   A repo with 13k untracked files / 15 GB of build output held
   build_data for minutes (one `git diff --no-index` spawn per
   untracked file, streaming every >1MB file for its line count,
   O(n^2) file-tree/assoc lookups), so /diff and /stats sat
   empty behind it and the "Loading session" footer never
   cleared. Untracked work is now budgeted (spawn/patch-byte/
   counted-byte/deadline, header-row fallback like the
   original's capped rows), diff/stats load on targeted lanes,
   and the tree/sort paths are linear. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("slash_diff_stats: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

let () =
  (* locale key ordering == locale_compare *)
  let names =
    [ "a_b"; "a-b"; "A.txt"; "a.txt"; "dir/x.ml"; "dir-1/y"; "z9"; "z10";
      "caf\195\169.txt"; "cafe.txt"; "_x"; " x" ]
  in
  List.iter
    (fun a ->
      List.iter
        (fun b ->
          check "locale key order"
            (Fuzzy.compare_locale_key (Fuzzy.locale_key a) (Fuzzy.locale_key b)
             = Fuzzy.locale_compare a b))
        names)
    names;
  (* file tree: linear build, children sorted dirs-first *)
  let files =
    List.init 5000 (fun i ->
        {
          Tui_feature.file = Printf.sprintf "bulk/f%05d.txt" i;
          patch = "";
          additions = 1;
          deletions = 0;
          status = "added";
        })
    @ [
        {
          Tui_feature.file = "top.txt";
          patch = "";
          additions = 1;
          deletions = 0;
          status = "added";
        };
      ]
  in
  let started = Unix.gettimeofday () in
  let tree = Tui_feature.build_file_tree files in
  check "tree build fast" (Unix.gettimeofday () -. started < 2.);
  check "tree node count" (Array.length tree.nodes = 5002);
  check "tree roots dirs first"
    (match tree.roots with
     | first :: _ -> tree.nodes.(first).kind = `Directory
     | [] -> false);
  let rows = Tui_feature.flatten_file_tree tree in
  check "tree rows" (List.length rows = 5002);
  (* stats survive a full refresh that carries no stats scan *)
  let session = Session.create_new ~title:"Perf" () in
  let tui =
    Tui.create ~directory:"/tmp/proj" ~color_enabled:false session
  in
  let state = Tui_app.create ~width:120 ~height:40 tui in
  let stats : Tui_feature.stats_input =
    {
      tokens = 42.;
      streak = 1;
      active_days = 1;
      sessions = 1;
      activity = [];
      range_from_ms = 0.;
      range_to_ms = 1.;
    }
  in
  let state =
    {
      state with
      Tui_app.screens =
        {
          state.Tui_app.screens with
          Tui_screens.stats_input = Some stats;
          stats_lines = [ "poster" ];
        };
    }
  in
  let state = Tui_wiring.refresh_data state Tui_wiring.empty_data in
  check "stats preserved over full refresh"
    (state.Tui_app.screens.Tui_screens.stats_input = Some stats
     && state.Tui_app.screens.Tui_screens.stats_lines = [ "poster" ]);
  (* bounded untracked walk on a real repo *)
  let dir = Filename.temp_file "slashdiff" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  let sh cmd =
    ignore
      (Sys.command (Printf.sprintf "cd %s && %s" (Filename.quote dir) cmd))
  in
  sh "git init -q -b main && git config user.email t@t && git config user.name t";
  let write name body =
    let oc = open_out_bin (Filename.concat dir name) in
    output_string oc body;
    close_out oc
  in
  write "a.txt" "one\n";
  sh "git add . && git commit -qm base";
  write "a.txt" "two\n";
  Unix.mkdir (Filename.concat dir "bulk") 0o755;
  for i = 0 to 599 do
    write (Printf.sprintf "bulk/f%03d.txt" i) "x\ny\n"
  done;
  (* >1MB binary: additions 0 from the sniff, no full stream *)
  write "big.bin" (String.make (2 * 1024 * 1024) '\000');
  (* >1MB text: exact line count within the counted budget *)
  let big_text = String.concat "" (List.init 300000 (fun _ -> "line\n")) in
  write "big.txt" big_text;
  write "empty.txt" "";
  let started = Unix.gettimeofday () in
  let diff_files, detail =
    Tui_data.diff_files_of_source ~directory:dir ~mode:"working" ()
  in
  let elapsed = Unix.gettimeofday () -. started in
  check "diff load bounded" (elapsed < 5.);
  check "diff detail" (detail = Some "vs HEAD");
  check "all rows present" (List.length diff_files = 604);
  let find name =
    List.find_opt (fun (f : Tui_feature.diff_file) -> f.file = name) diff_files
  in
  (match find "a.txt" with
   | Some f -> check "tracked patch" (contains f.patch "+two")
   | None -> check "tracked row" false);
  (match find "bulk/f000.txt" with
   | Some f ->
       check "small untracked additions" (f.additions = 2);
       check "small untracked patch" (contains f.patch "+x")
   | None -> check "small untracked row" false);
  (match find "big.bin" with
   | Some f ->
       check "binary additions zero" (f.additions = 0);
       check "binary capped patch" (f.patch = "")
   | None -> check "binary row" false);
  (match find "big.txt" with
   | Some f ->
       check "big text additions exact" (f.additions = 300000);
       check "big text capped patch" (f.patch = "")
   | None -> check "big text row" false);
  (match find "empty.txt" with
   | Some f -> check "empty additions" (f.additions = 0)
   | None -> check "empty row" false);
  let patch_bytes =
    List.fold_left
      (fun acc (f : Tui_feature.diff_file) -> acc + String.length f.patch)
      0 diff_files
  in
  check "total patch bounded" (patch_bytes < 11_000_000);
  (* rows sorted by file (locale order) *)
  let sorted =
    List.stable_sort
      (fun (a : Tui_feature.diff_file) (b : Tui_feature.diff_file) ->
        Fuzzy.locale_compare a.file b.file)
      diff_files
  in
  check "rows sorted"
    (List.map (fun (f : Tui_feature.diff_file) -> f.file) diff_files
     = List.map (fun (f : Tui_feature.diff_file) -> f.file) sorted);
  sh ("cd / && rm -rf " ^ Filename.quote dir);
  print_endline "test_slash_diff_stats ok"
