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
  Printf.printf "git-consts %s %s %s\n" (hex Git_executable.darwin_shim) (hex Git_executable.xcode_select_link) (show_list Git_executable.default_developer_dirs);
  Printf.printf "posixnorm 0 %s\n" (hex (Git_executable.posix_normalize ""));
  Printf.printf "posixnorm 1 %s\n" (hex (Git_executable.posix_normalize "/"));
  Printf.printf "posixnorm 2 %s\n" (hex (Git_executable.posix_normalize "."));
  Printf.printf "posixnorm 3 %s\n" (hex (Git_executable.posix_normalize ".."));
  Printf.printf "posixnorm 4 %s\n" (hex (Git_executable.posix_normalize "a/.."));
  Printf.printf "posixnorm 5 %s\n" (hex (Git_executable.posix_normalize "/a/../.."));
  Printf.printf "posixnorm 6 %s\n" (hex (Git_executable.posix_normalize "a//b/./c"));
  Printf.printf "posixnorm 7 %s\n" (hex (Git_executable.posix_normalize "/usr/bin/git"));
  Printf.printf "posixnorm 8 %s\n" (hex (Git_executable.posix_normalize "a/b/../../c"));
  Printf.printf "posixnorm 9 %s\n" (hex (Git_executable.posix_normalize "./x"));
  Printf.printf "posixnorm 10 %s\n" (hex (Git_executable.posix_normalize "../x"));
  Printf.printf "posixnorm 11 %s\n" (hex (Git_executable.posix_normalize "a/."));
  Printf.printf "posixnorm 12 %s\n" (hex (Git_executable.posix_normalize "//a///b//"));
  Printf.printf "posixnorm 13 %s\n" (hex (Git_executable.posix_normalize "a/b/c/../../.."));
  Printf.printf "posixnorm 14 %s\n" (hex (Git_executable.posix_normalize "/.."));
  Printf.printf "posixnorm 15 %s\n" (hex (Git_executable.posix_normalize "x/"));
  Printf.printf "posixjoin 0 %s %b\n" (hex (Git_executable.posix_join "/a/" "usr/bin/git")) (Git_executable.posix_is_absolute "/a/");
  Printf.printf "posixjoin 1 %s %b\n" (hex (Git_executable.posix_join "/" "usr/bin/git")) (Git_executable.posix_is_absolute "/");
  Printf.printf "posixjoin 2 %s %b\n" (hex (Git_executable.posix_join "/a/.." "usr/bin/git")) (Git_executable.posix_is_absolute "/a/..");
  Printf.printf "posixjoin 3 %s %b\n" (hex (Git_executable.posix_join "" "x")) (Git_executable.posix_is_absolute "");
  Printf.printf "posixjoin 4 %s %b\n" (hex (Git_executable.posix_join "a" "/b")) (Git_executable.posix_is_absolute "a");
  Printf.printf "hostresolve 0 %s\n" (hex (Git_executable.host_resolve "rel/git"));
  Printf.printf "hostresolve 1 %s\n" (hex (Git_executable.host_resolve "../git"));
  Printf.printf "hostresolve 2 %s\n" (hex (Git_executable.host_resolve ""));
  Printf.printf "hostresolve 3 %s\n" (hex (Git_executable.host_resolve "/abs/../git"));
  Printf.printf "hostresolve 4 %s\n" (hex (Git_executable.host_resolve "."));
  Printf.printf "hostresolve 5 %s\n" (hex (Git_executable.host_resolve "a/./b"));
  Unix.putenv "DEVELOPER_DIR" "";
  Printf.printf "darwindirs 0 %s\n" (show_list (Git_executable.darwin_developer_dirs ~developer_dir:"  /dev  " ~read_link:(fun _ -> None) ()));
  Unix.putenv "DEVELOPER_DIR" "";
  Printf.printf "darwindirs 1 %s\n" (show_list (Git_executable.darwin_developer_dirs ~developer_dir:"" ~read_link:(fun _ -> (Some "/sel")) ()));
  Unix.putenv "DEVELOPER_DIR" "";
  Printf.printf "darwindirs 2 %s\n" (show_list (Git_executable.darwin_developer_dirs ~read_link:(fun _ -> (Some "/sel")) ()));
  Unix.putenv "DEVELOPER_DIR" "";
  Printf.printf "darwindirs 3 %s\n" (show_list (Git_executable.darwin_developer_dirs ~read_link:(fun _ -> None) ()));
  Unix.putenv "DEVELOPER_DIR" "  /envdev\009";
  Printf.printf "darwindirs 4 %s\n" (show_list (Git_executable.darwin_developer_dirs ~read_link:(fun _ -> None) ()));
  Unix.putenv "DEVELOPER_DIR" "   ";
  Printf.printf "darwindirs 5 %s\n" (show_list (Git_executable.darwin_developer_dirs ~read_link:(fun _ -> None) ()));
  Unix.putenv "DEVELOPER_DIR" "";
  Printf.printf "darwindirs 6 %s\n" (show_list (Git_executable.darwin_developer_dirs ~read_link:(fun _ -> (Some "/sel2")) ()));
  Unix.putenv "DEVELOPER_DIR" "/env";
  Printf.printf "darwindirs 7 %s\n" (show_list (Git_executable.darwin_developer_dirs ~developer_dir:"/explicit" ~read_link:(fun _ -> (Some "/sel")) ()));
  Unix.putenv "DEVELOPER_DIR" "";
  Printf.printf "gitresolve 0 %s\n" (hex (Git_executable.resolve_git_executable ~exists:(fun p -> p = "/b/usr/bin/git") "win32" (Some "git.exe")));
  Printf.printf "gitresolve 1 %s\n" (hex (Git_executable.resolve_git_executable ~exists:(fun p -> p = "/b/usr/bin/git") "win32" None));
  Printf.printf "gitresolve 2 %s\n" (hex (Git_executable.resolve_git_executable ~exists:(fun p -> p = "/b/usr/bin/git") "win32" (Some "/abs/git.exe")));
  Printf.printf "gitresolve 3 %s\n" (hex (Git_executable.resolve_git_executable ~exists:(fun p -> p = "/b/usr/bin/git") "darwin" None));
  Printf.printf "gitresolve 4 %s\n" (hex (Git_executable.resolve_git_executable ~exists:(fun p -> p = "/b/usr/bin/git") "darwin" (Some "/opt/git")));
  Printf.printf "gitresolve 5 %s\n" (hex (Git_executable.resolve_git_executable ~developer_dirs:["/a"] ~exists:(fun p -> p = "/b/usr/bin/git") "darwin" (Some "usr/bin/git")));
  Printf.printf "gitresolve 6 %s\n" (hex (Git_executable.resolve_git_executable ~developer_dirs:["/a"; "/b"] ~exists:(fun p -> p = "/b/usr/bin/git") "darwin" (Some "/usr/bin/git")));
  Printf.printf "gitresolve 7 %s\n" (hex (Git_executable.resolve_git_executable ~developer_dirs:["/a"] ~exists:(fun p -> p = "/b/usr/bin/git") "darwin" (Some "/usr/bin/../bin/git")));
  Printf.printf "gitresolve 8 %s\n" (hex (Git_executable.resolve_git_executable ~exists:(fun p -> p = "/b/usr/bin/git") "linux" (Some "/usr/bin/git")));
  Printf.printf "gitresolve 9 %s\n" (hex (Git_executable.resolve_git_executable ~exists:(fun p -> p = "/b/usr/bin/git") "Darwin" (Some "/usr/bin/git")));
  Printf.printf "gitresolve 10 %s\n" (hex (Git_executable.resolve_git_executable ~exists:(fun p -> p = "/b/usr/bin/git") "" (Some "/usr/bin/git")));
  Printf.printf "readlink-missing %s\n" (show_opt (Git_executable.read_xcode_select_link "/nonexistent/x"));
  Printf.printf "instr-env 0 %s\n" (hex (Instruction_builtins.environment None local));
  Printf.printf "instr-env 1 %s\n" (hex (Instruction_builtins.environment (Some { Instruction_builtins.path = "/work"; machine = None }) local));
  Printf.printf "instr-env 2 %s\n" (hex (Instruction_builtins.environment (Some { Instruction_builtins.path = "/other"; machine = None }) local));
  Printf.printf "instr-env 3 %s\n" (hex (Instruction_builtins.environment (Some { Instruction_builtins.path = "/work"; machine = Some "box" }) local));
  Printf.printf "instr-env 4 %s\n" (hex (Instruction_builtins.environment (Some { Instruction_builtins.path = ""; machine = Some "" }) local));
  Printf.printf "instr-env 5 %s\n" (hex (Instruction_builtins.environment None local_nogit));
  Printf.printf "instr-date 0 %s\n" (hex (Instruction_builtins.date_string (0.0)));
  Printf.printf "instr-date 1 %s\n" (hex (Instruction_builtins.date_string (86400.0)));
  Printf.printf "instr-date 2 %s\n" (hex (Instruction_builtins.date_string (-86400.0)));
  Printf.printf "instr-date 3 %s\n" (hex (Instruction_builtins.date_string (951782400.0)));
  Printf.printf "instr-date 4 %s\n" (hex (Instruction_builtins.date_string (1767225600.0)));
  Printf.printf "instr-date 5 %s\n" (hex (Instruction_builtins.date_string (4102444800.0)));
  Printf.printf "instr-date 6 %s\n" (hex (Instruction_builtins.date_string (1709164800.0)));
  Printf.printf "instr-date 7 %s\n" (hex (Instruction_builtins.date_string (-2208988800.0)));
  let entries0 = Instruction_builtins.load ~now:0. local in
  show_entries "load0" entries0;
  let entries1 = Instruction_builtins.load ~cwd:{ Instruction_builtins.path = "/m"; machine = Some "box" } ~now:86400. local_nogit in
  show_entries "load1" entries1;
  show_update "same" entries0 entries0;
  show_update "empty-prev" [] entries0;
  show_update "empty-cur" entries0 [];
  show_update "next" entries0 entries1;
  show_update "dup-prev" (List.hd entries1 :: entries0) entries0;
  Printf.printf "render-empty %s\n" (hex (Instruction_builtins.render_initial []));
  Printf.printf "fetch %s %s\n" (match Ai_request_transport.choose_fetch ~call_fetch:true with Call_fetch -> "call" | Client_fetch -> "client") (match Ai_request_transport.choose_fetch ~call_fetch:false with Call_fetch -> "call" | Client_fetch -> "client");
  Printf.printf "merge-headers 0 %s\n" (show_pairs (Ai_request_transport.merge_headers [("A", "1"); ("b", "2"); ("A", "3")] [("a", "9"); ("C", "4"); ("c", "5")]));
  Printf.printf "merge-headers 1 %s\n" (show_pairs (Ai_request_transport.merge_headers [] []));
  Printf.printf "merge-headers 2 %s\n" (show_pairs (Ai_request_transport.merge_headers [("X", "1")] []));
  Printf.printf "merge-headers 3 %s\n" (show_pairs (Ai_request_transport.merge_headers [] [("X", "1")]));
  Printf.printf "merge-headers 4 %s\n" (show_pairs (Ai_request_transport.merge_headers [("Content-Type", "a"); ("x-1", "b")] [("content-type", "c")]));
  Printf.printf "header 0 %s\n" (show_opt (Ai_request_transport.header [("X", "1"); ("x", "2")] "X"));
  Printf.printf "header 1 %s\n" (show_opt (Ai_request_transport.header [] "X"));
  Printf.printf "header 2 %s\n" (show_opt (Ai_request_transport.header [("a", "1")] "A"));
  Printf.printf "header 3 %s\n" (show_opt (Ai_request_transport.header [("a", "1")] "b"));
  Printf.printf "url 0 %s\n" (show_url (Ai_request_transport.render_url ~base_url:"https://h/" ~path:"/p" ~query:[("a", ["1"; "2"]); ("b", [])]));
  Printf.printf "url 1 %s\n" (show_url (Ai_request_transport.render_url ~base_url:"https://h?x=1&a=old&y=2" ~path:"" ~query:[("a", ["new"])]));
  Printf.printf "url 2 %s\n" (show_url (Ai_request_transport.render_url ~base_url:"" ~path:"rel" ~query:[]));
  Printf.printf "url 3 %s\n" (show_url (Ai_request_transport.render_url ~base_url:"https://h" ~path:"/p q" ~query:[]));
  Printf.printf "url 4 %s\n" (show_url (Ai_request_transport.render_url ~base_url:"https://h" ~path:"/p?flag&=v&&a=1" ~query:[("flag", ["z"]); ("", ["e"])]));
  Printf.printf "url 5 %s\n" (show_url (Ai_request_transport.render_url ~base_url:"https://h///" ~path:"p" ~query:[("k k", ["v&=?/~*'()!-_."])]));
  Printf.printf "url 6 %s\n" (show_url (Ai_request_transport.render_url ~base_url:"ftp://h" ~path:"" ~query:[]));
  Printf.printf "url 7 %s\n" (show_url (Ai_request_transport.render_url ~base_url:"https:///p" ~path:"" ~query:[]));
  Printf.printf "url 8 %s\n" (show_url (Ai_request_transport.render_url ~base_url:"a+b-c.d://h" ~path:"" ~query:[("a", [])]));
  Printf.printf "url 9 %s\n" (show_url (Ai_request_transport.render_url ~base_url:"https://h" ~path:"/p" ~query:[("a", ["1"]); ("a", ["2"])]));
  Printf.printf "url 10 %s\n" (show_url (Ai_request_transport.render_url ~base_url:"https://h" ~path:"/p?a=1&b=2&a=3" ~query:[("a", ["9"; "8"])]));
  Printf.printf "url 11 %s\n" (show_url (Ai_request_transport.render_url ~base_url:"https://h" ~path:"/p?a=1" ~query:[("b", ["2"]); ("a", [])]));
  Printf.printf "url 12 %s\n" (show_url (Ai_request_transport.render_url ~base_url:"1http://h" ~path:"" ~query:[]));
  Printf.printf "url 13 %s\n" (show_url (Ai_request_transport.render_url ~base_url:"http://h" ~path:"" ~query:[("x", ["\195\131\194\169"; "\001\127"])]));
  Printf.printf "url 14 %s\n" (show_url (Ai_request_transport.render_url ~base_url:"https://h/" ~path:"" ~query:[]));
  Printf.printf "url 15 %s\n" (show_url (Ai_request_transport.render_url ~base_url:"https://h" ~path:"?a=1" ~query:[]));
  Printf.printf "url-opt %s %s\n" (show_url (Ai_request_transport.render_url_opt ~path:"https://h/p" ())) (show_url (Ai_request_transport.render_url_opt ~base_url:"https://h" ~path:"/p" ~query:[("a", ["1"])] ()));
  Printf.printf "trim-base 0 %s\n" (hex (Ai_core.trim_base_url "https://h///"));
  Printf.printf "trim-base 1 %s\n" (hex (Ai_core.trim_base_url "/"));
  Printf.printf "trim-base 2 %s\n" (hex (Ai_core.trim_base_url ""));
  Printf.printf "trim-base 3 %s\n" (hex (Ai_core.trim_base_url "a/b/"));
  Printf.printf "trim-base 4 %s\n" (hex (Ai_core.trim_base_url "https://h"));
  Printf.printf "encode 0 %s\n" (hex (Ai_core.encode_uri_component "abc-_.!~*'()"));
  Printf.printf "encode 1 %s\n" (hex (Ai_core.encode_uri_component "a b&c=d"));
  Printf.printf "encode 2 %s\n" (hex (Ai_core.encode_uri_component "\195\131\194\169"));
  Printf.printf "encode 3 %s\n" (hex (Ai_core.encode_uri_component "%"));
  Printf.printf "encode 4 %s\n" (hex (Ai_core.encode_uri_component ""));
  Printf.printf "valid-url 0 %b\n" (Ai_core.valid_url "https://h");
  Printf.printf "valid-url 1 %b\n" (Ai_core.valid_url "https:///p");
  Printf.printf "valid-url 2 %b\n" (Ai_core.valid_url "https://");
  Printf.printf "valid-url 3 %b\n" (Ai_core.valid_url "://h");
  Printf.printf "valid-url 4 %b\n" (Ai_core.valid_url "a://h x");
  Printf.printf "valid-url 5 %b\n" (Ai_core.valid_url "a://h/x y");
  Printf.printf "valid-url 6 %b\n" (Ai_core.valid_url "a-b+c.d://h");
  Printf.printf "valid-url 7 %b\n" (Ai_core.valid_url "a://h?x=1");
  Printf.printf "chunks 0 %d [%s]\n" (List.length (Ai_request_transport.embedding_chunks ~max_values:None ~model_id:"m" ["a"; "b"])) (String.concat "|" (List.map (String.concat ",") (Ai_request_transport.embedding_chunks ~max_values:None ~model_id:"m" ["a"; "b"])));
  Printf.printf "chunks 1 %d [%s]\n" (List.length (Ai_request_transport.embedding_chunks ~max_values:None ~model_id:"m" [])) (String.concat "|" (List.map (String.concat ",") (Ai_request_transport.embedding_chunks ~max_values:None ~model_id:"m" [])));
  Printf.printf "chunks 2 %d [%s]\n" (List.length (Ai_request_transport.embedding_chunks ~max_values:(Some (fun _ -> Some (2))) ~model_id:"m" ["a"; "b"; "c"; "d"; "e"])) (String.concat "|" (List.map (String.concat ",") (Ai_request_transport.embedding_chunks ~max_values:(Some (fun _ -> Some (2))) ~model_id:"m" ["a"; "b"; "c"; "d"; "e"])));
  Printf.printf "chunks 3 %d [%s]\n" (List.length (Ai_request_transport.embedding_chunks ~max_values:(Some (fun _ -> Some (0))) ~model_id:"m" ["a"])) (String.concat "|" (List.map (String.concat ",") (Ai_request_transport.embedding_chunks ~max_values:(Some (fun _ -> Some (0))) ~model_id:"m" ["a"])));
  Printf.printf "chunks 4 %d [%s]\n" (List.length (Ai_request_transport.embedding_chunks ~max_values:(Some (fun _ -> Some (-3))) ~model_id:"m" ["a"; "b"])) (String.concat "|" (List.map (String.concat ",") (Ai_request_transport.embedding_chunks ~max_values:(Some (fun _ -> Some (-3))) ~model_id:"m" ["a"; "b"])));
  Printf.printf "chunks 5 %d [%s]\n" (List.length (Ai_request_transport.embedding_chunks ~max_values:(Some (fun _ -> Some (99))) ~model_id:"m" ["a"])) (String.concat "|" (List.map (String.concat ",") (Ai_request_transport.embedding_chunks ~max_values:(Some (fun _ -> Some (99))) ~model_id:"m" ["a"])));
  Printf.printf "chunks 6 %d [%s]\n" (List.length (Ai_request_transport.embedding_chunks ~max_values:(Some (fun _ -> Some (2))) ~model_id:"m" [])) (String.concat "|" (List.map (String.concat ",") (Ai_request_transport.embedding_chunks ~max_values:(Some (fun _ -> Some (2))) ~model_id:"m" [])));
  Printf.printf "chunks 7 %d [%s]\n" (List.length (Ai_request_transport.embedding_chunks ~max_values:(Some (fun _ -> Some (1))) ~model_id:"m" ["a"; "b"])) (String.concat "|" (List.map (String.concat ",") (Ai_request_transport.embedding_chunks ~max_values:(Some (fun _ -> Some (1))) ~model_id:"m" ["a"; "b"])));
  Printf.printf "chunks-picknone %d [%s]\n" (List.length (Ai_request_transport.embedding_chunks ~max_values:(Some (fun _ -> None)) ~model_id:"m" ["a"; "b"])) (String.concat "|" (List.map (String.concat ",") (Ai_request_transport.embedding_chunks ~max_values:(Some (fun _ -> None)) ~model_id:"m" ["a"; "b"])));
  Printf.printf "merge-query %s\n" (String.concat "," (List.map (fun (k, vs) -> hex k ^ "=" ^ String.concat "+" (List.map hex vs)) (Ai_request_transport.merge_query [("A", ["1"]); ("b", ["2"])] [("a", ["9"])])));
  Printf.printf "outfile 0 %b\n" (Shell_cleanup.is_output_file "sh_0123456789ab.out");
  Printf.printf "outfile 1 %b\n" (Shell_cleanup.is_output_file "sh_0123456789abX.out");
  Printf.printf "outfile 2 %b\n" (Shell_cleanup.is_output_file "sh_0123456789a.out");
  Printf.printf "outfile 3 %b\n" (Shell_cleanup.is_output_file "sh_0123456789ABC.out");
  Printf.printf "outfile 4 %b\n" (Shell_cleanup.is_output_file "sh_0123456789ab.out.bak");
  Printf.printf "outfile 5 %b\n" (Shell_cleanup.is_output_file "sh_.out");
  Printf.printf "outfile 6 %b\n" (Shell_cleanup.is_output_file "xh_0123456789ab.out");
  Printf.printf "outfile 7 %b\n" (Shell_cleanup.is_output_file "sh_0123456789ab.out ");
  Printf.printf "outfile 8 %b\n" (Shell_cleanup.is_output_file "sh_0123456789ab..out");
  Printf.printf "outfile 9 %b\n" (Shell_cleanup.is_output_file "sh_zzzzzzzzzzzz.out");
  Printf.printf "outfile 10 %b\n" (Shell_cleanup.is_output_file "sh_0123456789ab.out/out");
  Printf.printf "outfile 11 %b\n" (Shell_cleanup.is_output_file "");
  Printf.printf "shell-consts %s %.17g\n" (hex Shell_cleanup.directory) Shell_cleanup.retention_seconds;
  Printf.printf "cd-normalize 0 %s\n" (hex (Config_discovery.normalize "/a/b/../c"));
  Printf.printf "cd-normalize 1 %s\n" (hex (Config_discovery.normalize "/"));
  Printf.printf "cd-normalize 2 %s\n" (hex (Config_discovery.normalize ""));
  Printf.printf "cd-normalize 3 %s\n" (hex (Config_discovery.normalize "rel/path"));
  Printf.printf "cd-normalize 4 %s\n" (hex (Config_discovery.normalize "/a//b/./c/"));
  Printf.printf "cd-normalize 5 %s\n" (hex (Config_discovery.normalize ".."));
  Printf.printf "cd-normalize 6 %s\n" (hex (Config_discovery.normalize "/../.."));
  Printf.printf "cd-normalize 7 %s\n" (hex (Config_discovery.normalize "a/../../b"));
  Printf.printf "cd-normalize 8 %s\n" (hex (Config_discovery.normalize "."));
  Printf.printf "cd-normalize 9 %s\n" (hex (Config_discovery.normalize "/a/."));
  Printf.printf "cd-up 0 %s\n" (show_list (Config_discovery.directories_up "/a/b/c"));
  Printf.printf "cd-up 1 %s\n" (show_list (Config_discovery.directories_up "/"));
  Printf.printf "cd-up 2 %s\n" (show_list (Config_discovery.directories_up "x/y"));
  Printf.printf "cd-up 3 %s\n" (show_list (Config_discovery.directories_up "/a"));
  Printf.printf "cd-dedup %s\n" (show_list (Config_discovery.dedup ["a"; "b"; "a"; "c"; "b"; ""]));
  Printf.printf "cd-parent 0 %s %s\n" (hex (Config_discovery.parent "/")) (hex (Filename.basename "/"));
  Printf.printf "cd-parent 1 %s %s\n" (hex (Config_discovery.parent "/a")) (hex (Filename.basename "/a"));
  Printf.printf "cd-parent 2 %s %s\n" (hex (Config_discovery.parent "a/b")) (hex (Filename.basename "a/b"));
  Printf.printf "cd-parent 3 %s %s\n" (hex (Config_discovery.parent "/a/b/")) (hex (Filename.basename "/a/b/"));
  Printf.printf "cd-parent 4 %s %s\n" (hex (Config_discovery.parent "")) (hex (Filename.basename ""));
  Printf.printf "basename 0 %s\n" (hex (Filename.basename "a/"));
  Printf.printf "basename 1 %s\n" (hex (Filename.basename "a/b/"));
  Printf.printf "basename 2 %s\n" (hex (Filename.basename "//a//b//"));
  Printf.printf "basename 3 %s\n" (hex (Filename.basename "."));
  Printf.printf "basename 4 %s\n" (hex (Filename.basename ".."));
  Printf.printf "basename 5 %s\n" (hex (Filename.basename "a/."));
  Printf.printf "cd-consts %s %s\n" (show_list Config_discovery.names) (hex Config_discovery.system_directory);
  api_scenario ();
  git_scenario ();
  shell_scenario ();
  config_scenario ()
