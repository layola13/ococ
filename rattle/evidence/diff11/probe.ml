(* Slice 11 oracle probes: git_executable / instruction_builtins /
   ai_request_transport (+ Ai_core endpoint subset) / shell_cleanup /
   config_discovery. Print semantics to pin before porting. *)
let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Buffer.add_string b (Printf.sprintf "%02x" (Char.code c))) s;
  Buffer.contents b
let show l s = Printf.printf "%s %s\n" l (hex s)
let showl l xs = Printf.printf "%s [%s]\n" l (String.concat "," (List.map hex xs))

let () =
  Unix.chdir "/tmp";
  (* git_executable *)
  List.iteri (fun i p ->
    show (Printf.sprintf "posixnorm%d" i) (Git_executable.posix_normalize p))
    [ ""; "/"; "."; ".."; "a/.."; "/a/../.."; "a//b/./c"; "/usr/bin/git";
      "a/b/../../c"; "./x"; "../x"; "a/."; "//a///b//" ];
  show "posixjoin1" (Git_executable.posix_join "/a/" "usr/bin/git");
  show "posixjoin2" (Git_executable.posix_join "/" "usr/bin/git");
  show "posixjoin3" (Git_executable.posix_join "/a/.." "usr/bin/git");
  show "hostresolve-rel" (Git_executable.host_resolve "rel/git");
  show "hostresolve-dotdot" (Git_executable.host_resolve "../git");
  show "hostresolve-empty" (Git_executable.host_resolve "");
  (* darwin dirs: explicit developer_dir (untrimmed!), env trimmed *)
  showl "darwin-explicit-space"
    (Git_executable.darwin_developer_dirs ~developer_dir:"  /dev  " ());
  showl "darwin-explicit-empty"
    (Git_executable.darwin_developer_dirs ~developer_dir:""
       ~read_link:(fun _ -> Some "/sel") ());
  showl "darwin-link"
    (Git_executable.darwin_developer_dirs ~read_link:(fun _ -> Some "/sel") ());
  showl "darwin-nolink"
    (Git_executable.darwin_developer_dirs ~read_link:(fun _ -> None) ());
  Unix.putenv "DEVELOPER_DIR" "  /envdev\t";
  showl "darwin-env-trim" (Git_executable.darwin_developer_dirs ());
  Unix.putenv "DEVELOPER_DIR" "   ";
  showl "darwin-env-blank"
    (Git_executable.darwin_developer_dirs ~read_link:(fun _ -> None) ());
  (* resolve: which candidates consulted, exists short-circuit *)
  let calls = ref [] in
  let exists p = calls := p :: !calls; p = "/b/usr/bin/git" in
  show "resolve-darwin-shim"
    (Git_executable.resolve_git_executable ~developer_dirs:[""; "rel"; "/a"; "/b"; "/usr"]
       ~exists "darwin" (Some "/usr/bin/git"));
  showl "resolve-exists-calls" (List.rev !calls);
  show "resolve-darwin-nonshim"
    (Git_executable.resolve_git_executable ~exists:(fun _ -> true) "darwin"
       (Some "/opt/git"));
  show "resolve-darwin-relshim"
    (Git_executable.resolve_git_executable ~developer_dirs:["/a"]
       ~exists:(fun _ -> false) "darwin" (Some "usr/bin/git"));
  show "resolve-darwin-none"
    (Git_executable.resolve_git_executable "darwin" None);
  show "resolve-win-rel"
    (Git_executable.resolve_git_executable "win32" (Some "git.exe"));
  show "resolve-win-none" (Git_executable.resolve_git_executable "win32" None);
  show "resolve-linux"
    (Git_executable.resolve_git_executable "linux" (Some "/usr/bin/git"));
  show "resolve-case"
    (Git_executable.resolve_git_executable "Darwin" (Some "/usr/bin/git"));
  let which_calls = ref 0 in
  let which () = incr which_calls; Some "/usr/bin/git" in
  show "git-exec-linux" (Git_executable.git_executable "linux" which);
  Printf.printf "which-calls-linux %d\n" !which_calls;
  show "git-exec-darwin-defaultdirs"
    (Git_executable.git_executable "darwin" which);
  Printf.printf "which-calls-darwin %d\n" !which_calls;
  show "readlink-missing"
    (match Git_executable.read_xcode_select_link "/nonexistent/x" with
     | Some s -> s | None -> "-");
  (* instruction_builtins *)
  let local : Instruction_builtins.local =
    { directory = "/work"; project_directory = "/proj"; git = true;
      platform = "linux"; temporary = "/tmp/x" } in
  show "env-none" (Instruction_builtins.environment None local);
  show "env-same"
    (Instruction_builtins.environment
       (Some { Instruction_builtins.path = "/work"; machine = None }) local);
  show "env-diff"
    (Instruction_builtins.environment
       (Some { Instruction_builtins.path = "/other"; machine = None }) local);
  show "env-machine"
    (Instruction_builtins.environment
       (Some { Instruction_builtins.path = "/work"; machine = Some "box" }) local);
  show "env-machine-empty"
    (Instruction_builtins.environment
       (Some { Instruction_builtins.path = ""; machine = Some "" }) local);
  (* date_string under TZ=UTC (driver sets): epoch, negative, leap *)
  List.iteri (fun i t ->
    show (Printf.sprintf "date%d" i) (Instruction_builtins.date_string t))
    [ 0.; 86400.; -86400.; 951782400.; 1767225600.; 4102444800. ];
  let entries = Instruction_builtins.load ~now:0. local in
  List.iter (fun (e : Instruction_builtins.entry) ->
    show ("entry-" ^ e.key ^ "-value") e.value;
    show ("entry-" ^ e.key ^ "-initial") e.initial;
    show ("entry-" ^ e.key ^ "-changed") (e.changed "NEW")) entries;
  show "render-initial" (Instruction_builtins.render_initial entries);
  show "render-initial-empty" (Instruction_builtins.render_initial []);
  let upd prev cur =
    let (changed, text) = Instruction_builtins.render_update ~previous:prev cur in
    Printf.printf "update %b %s\n" changed (hex text) in
  upd entries entries;
  upd [] entries;
  upd entries [];
  let entries2 = Instruction_builtins.load ~now:86400. local in
  upd entries entries2;
  (* duplicate keys in previous: first match wins *)
  let dup_prev = (List.hd entries) :: entries2 in
  upd dup_prev entries;
  (* ai_request_transport *)
  let show_pairs l xs =
    Printf.printf "%s [%s]\n" l
      (String.concat "," (List.map (fun (k, v) -> hex k ^ "=" ^ hex v) xs)) in
  show_pairs "merge-headers"
    (Ai_request_transport.merge_headers
       [("A","1"); ("b","2"); ("A","3")] [("a","9"); ("C","4"); ("c","5")]);
  show_pairs "merge-headers-empty" (Ai_request_transport.merge_headers [] []);
  show "header-first"
    (match Ai_request_transport.header [("X","1"); ("x","2")] "X" with
     | Some s -> s | None -> "-");
  show "header-none"
    (match Ai_request_transport.header [] "X" with Some s -> s | None -> "-");
  let show_url l r =
    match r with Ok s -> show (l ^ "-ok") s | Error e -> show (l ^ "-err") e in
  show_url "url1" (Ai_request_transport.render_url
    ~base_url:"https://h/" ~path:"/p" ~query:[("a", ["1"; "2"]); ("b", [])]);
  show_url "url2" (Ai_request_transport.render_url
    ~base_url:"https://h?x=1&a=old&y=2" ~path:"" ~query:[("a", ["new"])]);
  show_url "url3" (Ai_request_transport.render_url
    ~base_url:"" ~path:"rel" ~query:[]);
  show_url "url4" (Ai_request_transport.render_url_opt
    ~path:"https://h/p q" ());
  show_url "url5" (Ai_request_transport.render_url
    ~base_url:"https://h" ~path:"/p?flag&=v&&a=1" ~query:[("flag", ["z"]); ("", ["e"])]);
  show_url "url6" (Ai_request_transport.render_url
    ~base_url:"https://h///" ~path:"p" ~query:[("k k", ["v&=?/~*'()!-_."])]);
  show_url "url7" (Ai_request_transport.render_url
    ~base_url:"ftp://h" ~path:"" ~query:[]);
  show_url "url8" (Ai_request_transport.render_url
    ~base_url:"https:///p" ~path:"" ~query:[]);
  show_url "url9" (Ai_request_transport.render_url
    ~base_url:"a+b-c.d://h" ~path:"" ~query:[("a", [])]);
  show_url "url10" (Ai_request_transport.render_url
    ~base_url:"https://h" ~path:"/p" ~query:[("a", ["1"]); ("a", ["2"])]);
  (* api_with / resolve_api *)
  let api = Ai_request_transport.empty_api in
  let api = Ai_request_transport.api_with api
      ~query:[("q", ["1"]); ("r", ["2"])] ~headers:[("H", "1")] () in
  let api = Ai_request_transport.api_with api
      ~query:[("q", ["9"])] ~headers:[("h", "9")] () in
  let (url, headers) = Ai_request_transport.resolve_api api ~path:"/p"
      ~query:[("r", ["7"])] ~headers:[("H", "7")] () in
  show_url "api-nobase" url; show_pairs "api-headers" headers;
  let thunk_calls = ref 0 in
  let api2 = Ai_request_transport.api_with Ai_request_transport.empty_api
      ~base_url:(fun () -> incr thunk_calls; "https://t") () in
  Printf.printf "thunk-before %d\n" !thunk_calls;
  let (url2, _) = Ai_request_transport.resolve_api api2 ~path:"/x" () in
  show_url "api-thunk" url2;
  Printf.printf "thunk-after %d\n" !thunk_calls;
  (* api_with explicit None fields keep old (undefined ignored) *)
  let api3 = Ai_request_transport.api_with api2 () in
  let (url3, _) = Ai_request_transport.resolve_api api3 ~path:"/y" () in
  show_url "api-keep" url3;
  (* embedding_chunks *)
  let show_chunks l cap values =
    let chunks = Ai_request_transport.embedding_chunks
        ~max_values:cap ~model_id:"m" values in
    Printf.printf "%s [%s]\n" l
      (String.concat "|" (List.map (String.concat ",") chunks)) in
  show_chunks "chunks-none" None ["a"; "b"];
  show_chunks "chunks-none-empty" None [];
  show_chunks "chunks-cap2" (Some (fun _ -> Some 2)) ["a"; "b"; "c"; "d"; "e"];
  show_chunks "chunks-cap0" (Some (fun _ -> Some 0)) ["a"];
  show_chunks "chunks-capneg" (Some (fun _ -> Some (-3))) ["a"; "b"];
  show_chunks "chunks-capbig" (Some (fun _ -> Some 99)) ["a"];
  show_chunks "chunks-capempty" (Some (fun _ -> Some 2)) [];
  show_chunks "chunks-picknone" (Some (fun _ -> None)) ["a"; "b"];
  (* shell_cleanup *)
  List.iteri (fun i n ->
    Printf.printf "outfile%d %b\n" i (Shell_cleanup.is_output_file n))
    [ "sh_0123456789ab.out"; "sh_0123456789abX.out"; "sh_0123456789a.out";
      "sh_0123456789ABC.out"; "sh_0123456789ab.out.bak"; "sh_.out";
      "xh_0123456789ab.out"; "sh_0123456789ab.out ";
      "sh_0123456789ab..out"; "sh_zzzzzzzzzzzz.out" ];
  Printf.printf "retention %.17g\n" Shell_cleanup.retention_seconds;
  show "shell-dir" Shell_cleanup.directory;
  (* config_discovery pure helpers *)
  List.iteri (fun i p ->
    show (Printf.sprintf "cd-normalize%d" i) (Config_discovery.normalize p))
    [ "/a/b/../c"; "/"; ""; "rel/path"; "/a//b/./c/"; ".."; "/../..";
      "a/../../b" ];
  showl "cd-up" (Config_discovery.directories_up "/a/b/c");
  showl "cd-up-root" (Config_discovery.directories_up "/");
  showl "cd-up-rel" (Config_discovery.directories_up "x/y");
  showl "cd-dedup" (Config_discovery.dedup ["a"; "b"; "a"; "c"; "b"; ""]);
  show "cd-parent-root" (Config_discovery.parent "/");
  show "cd-parent-a" (Config_discovery.parent "/a");
  show "cd-parent-rel" (Config_discovery.parent "a/b");
  showl "cd-names" Config_discovery.names;
  show "cd-system" Config_discovery.system_directory
