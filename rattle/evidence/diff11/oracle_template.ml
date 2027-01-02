(* Differential oracle driver, slice 11. Generated body
   from gen_drivers.py case table; helpers + scripted
   scenarios here. Stubs: ai_core (endpoint subset
   verbatim lines 867-965). Fixtures under /tmp built by
   run_diff11.sh; TZ=UTC for date_string. *)
let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Buffer.add_string b (Printf.sprintf "%02x" (Char.code c))) s;
  Buffer.contents b
let show_opt = function None -> "-" | Some s -> hex s
let show_list xs = "[" ^ String.concat "," (List.map hex xs) ^ "]"
let show_pairs xs =
  "[" ^ String.concat "," (List.map (fun (k, v) -> hex k ^ "=" ^ hex v) xs) ^ "]"
let show_url = function Ok s -> "ok:" ^ hex s | Error e -> "err:" ^ hex e
let env_of pairs name = List.assoc_opt name pairs

let local : Instruction_builtins.local =
  { directory = "/work"; project_directory = "/proj"; git = true;
    platform = "linux"; temporary = "/tmp/x" }
let local_nogit = { local with git = false; platform = "darwin" }

let show_entries label entries =
  List.iter (fun (e : Instruction_builtins.entry) ->
    Printf.printf "%s %s value=%s initial=%s changed=%s\n" label (hex e.key)
      (hex e.value) (hex e.initial) (hex (e.changed "NEW"))) entries;
  Printf.printf "%s render-initial %s\n" label
    (hex (Instruction_builtins.render_initial entries))

let show_update label previous entries =
  let (changed, text) =
    Instruction_builtins.render_update ~previous entries in
  Printf.printf "%s update %b %s\n" label changed (hex text)

let api_scenario () =
  let api = Ai_request_transport.empty_api in
  let api = Ai_request_transport.api_with api
      ~query:[("q", ["1"]); ("r", ["2"])] ~headers:[("H", "1")] () in
  let api = Ai_request_transport.api_with api
      ~query:[("q", ["9"])] ~headers:[("h", "9")] () in
  let (url, headers) = Ai_request_transport.resolve_api api ~path:"/p"
      ~query:[("r", ["7"])] ~headers:[("H", "7")] () in
  Printf.printf "api-nobase %s headers=%s\n" (show_url url) (show_pairs headers);
  let thunk_calls = ref 0 in
  let api2 = Ai_request_transport.api_with Ai_request_transport.empty_api
      ~base_url:(fun () -> incr thunk_calls; "https://t")
      ~max_values:(fun model -> if model = "big" then Some 2 else None) () in
  Printf.printf "thunk-before %d\n" !thunk_calls;
  let (url2, _) = Ai_request_transport.resolve_api api2 ~path:"/x" () in
  Printf.printf "api-thunk %s calls=%d\n" (show_url url2) !thunk_calls;
  let api3 = Ai_request_transport.api_with api2 () in
  let (url3, _) = Ai_request_transport.resolve_api api3 ~path:"/y" () in
  Printf.printf "api-keep %s calls=%d\n" (show_url url3) !thunk_calls;
  (match api3.max_values with
   | Some pick ->
       Printf.printf "api-maxvalues %s %s\n"
         (match pick "big" with Some n -> string_of_int n | None -> "-")
         (match pick "small" with Some n -> string_of_int n | None -> "-")
   | None -> Printf.printf "api-maxvalues none\n");
  let chunks = Ai_request_transport.embedding_chunks
      ~max_values:api3.max_values ~model_id:"big" ["a"; "b"; "c"] in
  Printf.printf "api-chunks [%s]\n"
    (String.concat "|" (List.map (String.concat ",") chunks))

let git_scenario () =
  let which_calls = ref 0 in
  let which () = incr which_calls; Some "/usr/bin/git" in
  let r = Git_executable.git_executable "linux" which in
  Printf.printf "git-linux %s calls=%d\n" (hex r) !which_calls;
  let r = Git_executable.git_executable "darwin" which in
  Printf.printf "git-darwin %s calls=%d\n" (hex r) !which_calls;
  let r = Git_executable.git_executable "win32"
      (fun () -> incr which_calls; Some "git.exe") in
  Printf.printf "git-win %s calls=%d\n" (hex r) !which_calls;
  (* exists consultation order / short-circuit *)
  let calls = ref [] in
  let exists p = calls := p :: !calls; p = "/b/usr/bin/git" in
  let r = Git_executable.resolve_git_executable
      ~developer_dirs:[""; "rel"; "/a"; "/b"; "/usr"] ~exists
      "darwin" (Some "/usr/bin/git") in
  Printf.printf "git-shim %s calls=%s\n" (hex r) (show_list (List.rev !calls));
  let calls2 = ref [] in
  let r = Git_executable.resolve_git_executable
      ~developer_dirs:["/usr"; "/a"]
      ~exists:(fun p -> calls2 := p :: !calls2; true)
      "darwin" (Some "/usr/bin/git") in
  Printf.printf "git-shim-self %s calls=%s\n" (hex r)
    (show_list (List.rev !calls2));
  let calls3 = ref [] in
  let r = Git_executable.resolve_git_executable
      ~developer_dirs:["/"; "/a"]
      ~exists:(fun p -> calls3 := p :: !calls3; true)
      "darwin" (Some "/usr/bin/git") in
  Printf.printf "git-shim-skip %s calls=%s\n" (hex r)
    (show_list (List.rev !calls3))

let shell_scenario () =
  let root = "/tmp/xhj_rattle11_shell/data" in
  let now = 2000000000. in
  let cutoff = now -. Shell_cleanup.retention_seconds in
  let set_mtime path t = Unix.utimes path t t in
  let proj_a = root ^ "/shell/projA" in
  let proj_b = root ^ "/shell/projB" in
  set_mtime (proj_a ^ "/sh_aaaaaaaaaaaa.out") (cutoff -. 10.);
  set_mtime (proj_a ^ "/sh_bbbbbbbbbbbb.out") now;
  set_mtime (proj_a ^ "/sh_ccccccccccccX.out") (cutoff -. 10.);
  set_mtime (proj_a ^ "/notes.txt") (cutoff -. 10.);
  set_mtime (proj_a ^ "/sh_dddddddddddd.out") (cutoff -. 10.);
  set_mtime (proj_a ^ "/sh_eeeeeeeeeeee.out") cutoff;
  set_mtime (proj_b ^ "/sh_ffffffffffff.out") (cutoff -. 10.);
  set_mtime (proj_b ^ "/sh_999999999999.out") (cutoff -. 10.);
  let proc id path running started exited : Shell_cleanup.process =
    { id; output_path = path; running; started_at = started;
      exited_at = exited } in
  let processes = [
    proc "p-dup-run" (proj_a ^ "/sh_aaaaaaaaaaaa.out") true (cutoff -. 100.) None;
    proc "p-run" (proj_a ^ "/sh_dddddddddddd.out") true (cutoff -. 100.) None;
    proc "p-stale" (proj_b ^ "/sh_ffffffffffff.out") false (cutoff -. 100.)
      (Some (cutoff -. 1.));
    proc "p-fresh" (proj_a ^ "/sh_bbbbbbbbbbbb.out") false now (Some now);
    proc "p-gone" "/nonexistent/sh_x.out" false now (Some now);
    proc "p-boundary" (proj_a ^ "/sh_eeeeeeeeeeee.out") false cutoff
      (Some cutoff);
    proc "p-removed" (proj_b ^ "/sh_999999999999.out") false now (Some now);
    proc "p-dup-stale" (proj_a ^ "/sh_aaaaaaaaaaaa.out") false
      (cutoff -. 100.) (Some (cutoff -. 1.));
    proc "p-started-stale" (proj_a ^ "/sh_bbbbbbbbbbbb.out") false
      (cutoff -. 1.) None;
  ] in
  let terminated = ref [] in
  Shell_cleanup.cleanup ~data_dir:root ~now ~processes
    ~terminate:(fun id -> terminated := id :: !terminated) ();
  Printf.printf "shell-terminated %s\n" (show_list (List.rev !terminated));
  let remaining =
    List.filter Sys.file_exists
      [ proj_a ^ "/sh_aaaaaaaaaaaa.out"; proj_a ^ "/sh_bbbbbbbbbbbb.out";
        proj_a ^ "/sh_ccccccccccccX.out"; proj_a ^ "/notes.txt";
        proj_a ^ "/sh_dddddddddddd.out"; proj_a ^ "/sh_eeeeeeeeeeee.out";
        proj_b ^ "/sh_ffffffffffff.out"; proj_b ^ "/sh_999999999999.out";
        proj_b ^ "/sh_111111111111.out";
        root ^ "/shell/sh_222222222222.out"; root ^ "/shell/notdir" ] in
  Printf.printf "shell-remaining %s\n"
    (show_list (List.sort String.compare remaining));
  (* cleanup_files direct: missing + boundary + old *)
  let direct = root ^ "/direct.out" in
  set_mtime direct (cutoff -. 1.);
  Shell_cleanup.cleanup_files ~now
    ["/nonexistent/x.out"; proj_a ^ "/sh_eeeeeeeeeeee.out"; direct];
  Printf.printf "shell-direct %b %b\n" (Sys.file_exists direct)
    (Sys.file_exists (proj_a ^ "/sh_eeeeeeeeeeee.out"))

let cfg_paths : Global_paths.t =
  { home = "/tmp/xhj_rattle11_cfg/home"; data = "/tmp/xhj_rattle11_cfg/data";
    cache = "/tmp/xhj_rattle11_cfg/cache";
    config = "/tmp/xhj_rattle11_cfg/home/config";
    state = "/tmp/xhj_rattle11_cfg/state"; tmp = "/tmp/xhj_rattle11_cfg/tmp";
    bin = "/tmp/xhj_rattle11_cfg/bin"; log = "/tmp/xhj_rattle11_cfg/log";
    repos = "/tmp/xhj_rattle11_cfg/repos"; db = "/tmp/xhj_rattle11_cfg/db" }

let show_sources label (s : Config_discovery.sources) =
  Printf.printf "%s system=%s global=%s explicit=%s\n" label
    (match s.system with
     | None -> "-" | Some (p, d) -> hex p ^ ":" ^ string_of_bool d)
    (show_opt s.global) (show_opt s.explicit);
  Printf.printf "%s direct=%s\n" label (show_list s.direct);
  Printf.printf "%s project=[%s]\n" label
    (String.concat ","
       (List.map (fun (p, d) -> hex p ^ ":" ^ string_of_bool d) s.project));
  Printf.printf "%s claude=%s agents=%s\n" label
    (show_list s.claude) (show_list s.agents)

let config_scenario () =
  let base = "/tmp/xhj_rattle11_cfg" in
  show_sources "cfg1" (Config_discovery.discover ~paths:cfg_paths
                         ~start:(base ^ "/proj/sub") ());
  show_sources "cfg2" (Config_discovery.discover ~global_enabled:false
                         ~paths:cfg_paths ~start:(base ^ "/proj/sub") ());
  show_sources "cfg3" (Config_discovery.discover ~project_enabled:false
                         ~paths:cfg_paths ~start:(base ^ "/proj/sub") ());
  show_sources "cfg4" (Config_discovery.discover ~claude_enabled:false
                         ~explicit:"rel/../x.json" ~paths:cfg_paths
                         ~start:(base ^ "/proj/sub") ());
  show_sources "cfg5" (Config_discovery.discover ~paths:cfg_paths
                         ~start:(base ^ "/home/config") ());
  show_sources "cfg6" (Config_discovery.discover ~paths:cfg_paths
                         ~start:(base ^ "/proj/linkcfg") ());
  show_sources "cfg7" (Config_discovery.discover ~paths:cfg_paths
                         ~start:(base ^ "/proj2") ());
  Printf.printf "cfg-global-files %s\n"
    (show_list (Config_discovery.global_files cfg_paths))

let () =
  Unix.chdir "/tmp";
@@BODY@@
  api_scenario ();
  git_scenario ();
  shell_scenario ();
  config_scenario ()
