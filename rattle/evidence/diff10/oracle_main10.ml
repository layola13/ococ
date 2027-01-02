(* Differential oracle driver, slice 10. Generated body
   from gen_drivers.py case table; helpers + scripted
   scenarios here. Stubs: plugin_transform (State
   verbatim), provider_plugins (gateway_url verbatim),
   shared_cache (fingerprint verbatim), provider_bedrock
   (sha256 subset from slice 7). *)
let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Buffer.add_string b (Printf.sprintf "%02x" (Char.code c))) s;
  Buffer.contents b
let show_opt = function None -> "-" | Some s -> hex s
let env_of pairs name = List.assoc_opt name pairs
let show_paths label paths =
  List.iter (fun (k, v) -> Printf.printf "%s %s %s\n" label k (hex v))
    (Global_paths.entries paths)
let fail tag code method_ =
  { Fs_util.tag; code; method_; path = "/x" }
let show_entries label entries =
  Printf.printf "%s %s\n" label (hex (Json.to_string (Json.Object entries)))

let handoff_scenario () =
  Printf.printf "ttl %d refused %s\n" Handoff_signal.ttl_ms (hex Handoff_signal.refused);
  let clock = ref 1000 in
  let h = Handoff_signal.make ~ttl_ms:500 ~now:(fun () -> !clock) () in
  Printf.printf "h0 %b\n" (Handoff_signal.active h);
  Handoff_signal.begin_ h;
  List.iter (fun t -> clock := t;
    Printf.printf "h %d %b\n" t (Handoff_signal.active h)) [1000; 1499; 1500; 2000];
  Handoff_signal.clear h; clock := 0;
  Printf.printf "hclear %b\n" (Handoff_signal.active h);
  let h2 = Handoff_signal.make ~ttl_ms:(-5) ~now:(fun () -> 100) () in
  Handoff_signal.begin_ h2;
  Printf.printf "hneg %b\n" (Handoff_signal.active h2);
  let h3 = Handoff_signal.make ~ttl_ms:10 ~now:(fun () -> max_int) () in
  Handoff_signal.begin_ h3;
  Printf.printf "hwrap %b\n" (Handoff_signal.active h3);
  let h4 = Handoff_signal.make ~now:(fun () -> 7) () in
  Handoff_signal.begin_ h4;
  Printf.printf "hdefault %b\n" (Handoff_signal.active h4)

let ensure_scenario () =
  let paths = { Global_paths.home = "root10/home"; data = "root10/a/data";
    cache = "root10/a/cache"; config = "root10/blocker/config";
    state = "root10/a/state"; tmp = "root10/tmp"; bin = "root10/a/cache/bin";
    log = "root10/a/data/log"; repos = "root10/a/data/repos";
    db = "root10/a/data/opencode.db" } in
  Global_paths.ensure_directories paths;
  let check label =
    List.iter (fun d -> Printf.printf "%s %s %b\n" label (hex d) (Sys.file_exists d))
      [paths.Global_paths.data; paths.config; paths.state; paths.log;
       paths.bin; paths.repos; paths.tmp; "root10/blocker"] in
  check "ensure1";
  Global_paths.ensure_dirs paths;
  check "ensure2";
  (* mkdir_p direct: existing file, nested, root, dot, empty *)
  Global_paths.mkdir_p "root10/blocker";
  Global_paths.mkdir_p "root10/deep/x/y";
  Global_paths.mkdir_p "/";
  Global_paths.mkdir_p ".";
  Global_paths.mkdir_p "";
  Printf.printf "mkdirp %b %b\n" (Sys.file_exists "root10/deep/x/y")
    (Sys.file_exists "root10/blocker")

let command_scenario () =
  let svc = Command_service.create () in
  let editor_ref = ref None in
  let inv = { Command_service.session_id = "s1"; prompt_text = "hi";
              prompt_files = ["f1"; "f2"]; delivery = "now" } in
  let show_list label =
    Printf.printf "%s %s\n" label (String.concat ","
      (List.map (fun i -> hex i.Command_service.name ^ "=" ^
        show_opt i.Command_service.description) (Command_service.list svc))) in
  let show_exec label name =
    match Command_service.execute svc ~name inv with
    | Ok () -> Printf.printf "%s ok\n" label
    | Error e -> Printf.printf "%s err %s %s\n" label
        (hex (Command_service.error_tag e)) (hex (Command_service.error_message e)) in
  Command_service.transform svc (fun editor ->
    editor_ref := Some editor;
    editor.Command_service.add { Command_service.name = "a";
      description = Some "first";
      execute = (fun inv -> Printf.printf "run-a %s %s %s\n"
        (hex inv.Command_service.session_id) (hex inv.Command_service.prompt_text)
        (String.concat "," (List.map hex inv.Command_service.prompt_files)); Ok ()) };
    editor.Command_service.add { Command_service.name = "b";
      description = None; execute = (fun _ -> Error "bad:b") };
    editor.Command_service.add { Command_service.name = "a";
      description = Some "second"; execute = (fun _ -> Error "a2") });
  show_list "cmd-list1";
  show_exec "cmd-exec-a" "a";
  show_exec "cmd-exec-b" "b";
  show_exec "cmd-exec-zz" "zz";
  Printf.printf "cmd-get-a %s\n" (match Command_service.get svc "a" with
    | Some i -> hex i.Command_service.name ^ "=" ^ show_opt i.Command_service.description
    | None -> "-");
  Printf.printf "cmd-get-zz %s\n" (match Command_service.get svc "zz" with
    | Some _ -> "some" | None -> "-");
  (match !editor_ref with Some e -> e.Command_service.add
     { Command_service.name = "c"; description = Some "";
       execute = (fun _ -> Ok ()) } | None -> ());
  show_list "cmd-list2";
  (* reentrant execute: list + execute other inside *)
  Command_service.transform svc (fun editor ->
    editor.Command_service.add { Command_service.name = "r";
      description = None;
      execute = (fun _ ->
        Printf.printf "reentrant-list %d\n" (List.length (Command_service.list svc));
        (match Command_service.execute svc ~name:"c" inv with
         | Ok () -> Printf.printf "reentrant-exec-c ok\n"
         | Error e -> Printf.printf "reentrant-exec-c err %s\n"
             (hex (Command_service.error_message e)));
        Ok ()) });
  show_exec "cmd-exec-r" "r";
  show_exec "cmd-exec-r2" "r"

let location_scenario () =
  let show_log label log =
    Printf.printf "%s [%s]\n" label
      (String.concat ";" (List.map (fun e -> "<" ^ e ^ ">") !log)) in
  let listener log tag patterns =
    log := !log @ [tag ^ ":" ^ String.concat "," patterns] in
  (* basic + reload + undo + dispose *)
  let pol = Location_watcher_policy.create () in
  let log = ref [] in
  let dispose1 = Location_watcher_policy.observe pol (listener log "L1") in
  let _dispose2 = Location_watcher_policy.observe pol (listener log "L2") in
  let undo = Location_watcher_policy.transform pol (fun e ->
    Printf.printf "editor-list0 [%s]\n"
      (String.concat "," (e.Location_watcher_policy.list ()));
    e.Location_watcher_policy.add ["a"; "b"];
    Printf.printf "editor-list1 [%s]\n"
      (String.concat "," (e.Location_watcher_policy.list ()))) in
  show_log "loc1" log;
  Printf.printf "loc-cur1 [%s]\n" (String.concat "," (Location_watcher_policy.current pol));
  Location_watcher_policy.reload pol;
  show_log "loc2" log;
  undo (); undo ();
  show_log "loc3" log;
  dispose1 (); dispose1 ();
  ignore (Location_watcher_policy.transform pol
    (fun e -> e.Location_watcher_policy.add ["c"]));
  show_log "loc4" log;
  (* same closure twice *)
  let pol2 = Location_watcher_policy.create () in
  let hits = ref 0 in
  let same _ = incr hits in
  let d_a = Location_watcher_policy.observe pol2 same in
  let _d_b = Location_watcher_policy.observe pol2 same in
  ignore (Location_watcher_policy.transform pol2
    (fun e -> e.Location_watcher_policy.add ["x"]));
  Printf.printf "loc-same1 %d\n" !hits;
  d_a ();
  ignore (Location_watcher_policy.transform pol2
    (fun e -> e.Location_watcher_policy.add ["y"]));
  Printf.printf "loc-same2 %d cur [%s]\n" !hits
    (String.concat "," (Location_watcher_policy.current pol2));
  (* reentrant transform in first listener *)
  let pol3 = Location_watcher_policy.create () in
  let log3 = ref [] in
  let fired = ref false in
  let _ = Location_watcher_policy.observe pol3 (fun ps ->
    log3 := !log3 @ ["first:" ^ String.concat "," ps];
    if not !fired then begin
      fired := true;
      ignore (Location_watcher_policy.transform pol3
        (fun e -> e.Location_watcher_policy.add ["inner"]))
    end) in
  let _ = Location_watcher_policy.observe pol3 (listener log3 "second") in
  ignore (Location_watcher_policy.transform pol3
    (fun e -> e.Location_watcher_policy.add ["outer"]));
  show_log "loc-reentrant" log3;
  (* observe + dispose during notify: snapshot semantics *)
  let pol5 = Location_watcher_policy.create () in
  let log5 = ref [] in
  let dispose_b = ref (fun () -> ()) in
  let armed = ref true in
  let _ = Location_watcher_policy.observe pol5 (fun ps ->
    log5 := !log5 @ ["A:" ^ String.concat "," ps];
    if !armed then begin
      armed := false;
      !dispose_b ();
      ignore (Location_watcher_policy.observe pol5 (listener log5 "C"))
    end) in
  dispose_b := Location_watcher_policy.observe pol5 (listener log5 "B");
  ignore (Location_watcher_policy.transform pol5
    (fun e -> e.Location_watcher_policy.add ["1"]));
  show_log "loc-snapshot1" log5;
  ignore (Location_watcher_policy.transform pol5
    (fun e -> e.Location_watcher_policy.add ["2"]));
  show_log "loc-snapshot2" log5;
  (* batch coalesce + dispose in batch + nested batch *)
  let pol4 = Location_watcher_policy.create () in
  let log4 = ref [] in
  let _ = Location_watcher_policy.observe pol4 (listener log4 "L") in
  Plugin_transform.State.batch (fun () ->
    ignore (Location_watcher_policy.transform pol4
      (fun e -> e.Location_watcher_policy.add ["1"]));
    Plugin_transform.State.batch (fun () ->
      ignore (Location_watcher_policy.transform pol4
        (fun e -> e.Location_watcher_policy.add ["2"])));
    show_log "loc-batch-inside" log4;
    Printf.printf "loc-batch-cur [%s]\n"
      (String.concat "," (Location_watcher_policy.current pol4)));
  show_log "loc-batch-after" log4;
  let undo4 = ref (fun () -> ()) in
  Plugin_transform.State.batch (fun () ->
    undo4 := Location_watcher_policy.transform pol4
      (fun e -> e.Location_watcher_policy.add ["3"]);
    !undo4 ());
  show_log "loc-batch-dispose" log4;
  Printf.printf "loc-batch-dispose-cur [%s]\n"
    (String.concat "," (Location_watcher_policy.current pol4));
  (* raising transform stays dirty *)
  (try ignore (Location_watcher_policy.transform pol4 (fun _ -> failwith "boom"))
   with Failure m -> Printf.printf "loc-raise %s\n" (hex m));
  show_log "loc-raise-log" log4;
  (try Printf.printf "loc-raise-cur [%s]\n"
      (String.concat "," (Location_watcher_policy.current pol4))
   with Failure m -> Printf.printf "loc-raise-cur exn %s\n" (hex m));
  (* shutdown closes; later transforms do not notify or apply *)
  let pol6 = Location_watcher_policy.create () in
  let log6 = ref [] in
  let _ = Location_watcher_policy.observe pol6 (listener log6 "L") in
  ignore (Location_watcher_policy.transform pol6
    (fun e -> e.Location_watcher_policy.add ["1"]));
  Plugin_transform.State.shutdown (fun () ->
    ignore (Location_watcher_policy.transform pol6
      (fun e -> e.Location_watcher_policy.add ["2"])));
  show_log "loc-shutdown" log6;
  Printf.printf "loc-shutdown-cur [%s]\n"
    (String.concat "," (Location_watcher_policy.current pol6));
  ignore (Location_watcher_policy.transform pol6
    (fun e -> e.Location_watcher_policy.add ["3"]));
  Location_watcher_policy.reload pol6;
  show_log "loc-after-shutdown" log6;
  Printf.printf "loc-after-shutdown-cur [%s]\n"
    (String.concat "," (Location_watcher_policy.current pol6))

let state_scenario () =
  (* changes projection dedupe *)
  let seen = ref [] in
  let notify = Plugin_transform.State.changes
    (fun n -> Json.Number (string_of_int (!n mod 2)))
    (fun n -> seen := !seen @ [!n]) in
  List.iter (fun n -> notify (ref n)) [1; 3; 2; 4; 5];
  Printf.printf "changes [%s]\n" (String.concat "," (List.map string_of_int !seen));
  (* batch: body error wins, notifications still run *)
  let pol = Location_watcher_policy.create () in
  let log = ref [] in
  let _ = Location_watcher_policy.observe pol (fun ps ->
    log := !log @ [String.concat "," ps]) in
  (try Plugin_transform.State.batch (fun () ->
      ignore (Location_watcher_policy.transform pol
        (fun e -> e.Location_watcher_policy.add ["x"]));
      failwith "body-boom")
   with Failure m -> Printf.printf "batch-body-err %s\n" (hex m));
  Printf.printf "batch-body-log [%s]\n"
    (String.concat ";" (List.map (fun e -> "<" ^ e ^ ">") !log));
  (* batch: notify error surfaces when body ok *)
  let pol2 = Location_watcher_policy.create () in
  let _ = Location_watcher_policy.observe pol2 (fun _ -> failwith "notify-boom") in
  (try Plugin_transform.State.batch (fun () ->
      ignore (Location_watcher_policy.transform pol2
        (fun e -> e.Location_watcher_policy.add ["y"])))
   with Failure m -> Printf.printf "batch-notify-err %s\n" (hex m));
  (* revision increments *)
  let st = Plugin_transform.State.create ~name:"rev"
    ~initial:(fun () -> ref 0)
    ~editor:(fun r -> r) () in
  Printf.printf "rev0 %d\n" (Plugin_transform.State.revision st);
  let undo = Plugin_transform.State.transform st (fun r -> r := 1) in
  Printf.printf "rev1 %d val %d\n" (Plugin_transform.State.revision st)
    !(Plugin_transform.State.get st);
  undo ();
  Printf.printf "rev2 %d val %d\n" (Plugin_transform.State.revision st)
    !(Plugin_transform.State.get st)

let () =
  let orig_cwd = Sys.getcwd () in Unix.chdir "/tmp";
  Printf.printf "join 0 %s\n" (hex (Global_paths.join "" "x"));
  Printf.printf "join 1 %s\n" (hex (Global_paths.join "a/" "/x"));
  Printf.printf "join 2 %s\n" (hex (Global_paths.join "a" ""));
  Printf.printf "join 3 %s\n" (hex (Global_paths.join "a" "b"));
  Printf.printf "join 4 %s\n" (hex (Global_paths.join "/" "x"));
  Printf.printf "join 5 %s\n" (hex (Global_paths.join "a//" "b"));
  Printf.printf "join 6 %s\n" (hex (Global_paths.join "" ""));
  Printf.printf "join 7 %s\n" (hex (Global_paths.join "." "x"));
  Printf.printf "join 8 %s\n" (hex (Global_paths.join "a" "."));
  Printf.printf "joinall 0 %s\n" (hex (Global_paths.join_all "/h" [".local"; "share"]));
  Printf.printf "joinall 1 %s\n" (hex (Global_paths.join_all "" ["a"; "b"]));
  Printf.printf "joinall 2 %s\n" (hex (Global_paths.join_all "a/" ["/b"; "c"]));
  Printf.printf "joinall 3 %s\n" (hex (Global_paths.join_all "/h" []));
  Printf.printf "joinall 4 %s\n" (hex (Global_paths.join_all "a" [""; "b"]));
  Printf.printf "resolve 0 %s\n" (hex (Global_paths.resolve_path "/a/b" "../c/./d//e"));
  Printf.printf "resolve 1 %s\n" (hex (Global_paths.resolve_path "/a" ""));
  Printf.printf "resolve 2 %s\n" (hex (Global_paths.resolve_path "" "x"));
  Printf.printf "resolve 3 %s\n" (hex (Global_paths.resolve_path "rel" "/abs/../y"));
  Printf.printf "resolve 4 %s\n" (hex (Global_paths.resolve_path "/" ".."));
  Printf.printf "resolve 5 %s\n" (hex (Global_paths.resolve_path "/a" "../../.."));
  Printf.printf "resolve 6 %s\n" (hex (Global_paths.resolve_path "a/b" "c"));
  Printf.printf "resolve 7 %s\n" (hex (Global_paths.resolve_path "/a/" "/"));
  Printf.printf "resolve 8 %s\n" (hex (Global_paths.resolve_path "" ""));
  Printf.printf "resolve 9 %s\n" (hex (Global_paths.resolve_path "." "x"));
  Printf.printf "resolve 10 %s\n" (hex (Global_paths.resolve_path ".." "x"));
  Printf.printf "resolve 11 %s\n" (hex (Global_paths.resolve_path "/a/b" "c/../../d"));
  Printf.printf "db 0 %s\n" (hex (Global_paths.database_path (env_of [("OPENCODE_DB", "")]) "/data"));
  Printf.printf "db 1 %s\n" (hex (Global_paths.database_path (env_of [("OPENCODE_DB", ":memory:")]) "/data"));
  Printf.printf "db 2 %s\n" (hex (Global_paths.database_path (env_of []) "rel/data"));
  Printf.printf "db 3 %s\n" (hex (Global_paths.database_path (env_of [("OPENCODE_DB", "/abs/x.db")]) "/data"));
  Printf.printf "db 4 %s\n" (hex (Global_paths.database_path (env_of [("OPENCODE_DB", "../x.db")]) "/a/b"));
  Printf.printf "db 5 %s\n" (hex (Global_paths.database_path (env_of [("OPENCODE_DB", ":MEMORY:")]) "/data"));
  show_paths "ofenv0" (Global_paths.of_env (env_of [("HOME", "/home/u")]));
  show_paths "ofenv1" (Global_paths.of_env (env_of [("HOME", "/home/u"); ("OPENCODE_TEST_HOME", ""); ("XDG_DATA_HOME", ""); ("OPENCODE_CONFIG_DIR", ""); ("TMPDIR", ""); ("OPENCODE_DB", "sub/x.db")]));
  show_paths "ofenv2" (Global_paths.of_env (env_of [("HOME", "/home/u"); ("OPENCODE_TEST_HOME", "/test/home"); ("XDG_DATA_HOME", "/xdg/data"); ("XDG_CACHE_HOME", "relcache"); ("XDG_CONFIG_HOME", "/xdg/cfg"); ("XDG_STATE_HOME", "/xdg/state"); ("OPENCODE_CONFIG_DIR", "/cfg"); ("TMPDIR", "/var/tmp"); ("OPENCODE_DB", ":memory:")]));
  show_paths "ofenv3" (Global_paths.of_env (env_of [("HOME", "/")]));
  show_paths "ofenv4" (Global_paths.of_env (env_of [("HOME", "relhome"); ("TMPDIR", "reltmp")]));
  Printf.printf "names %s\n" (String.concat "," Global_paths.names);
  Printf.printf "get 0 %s\n" (show_opt (Global_paths.get (Global_paths.of_env (env_of [("HOME", "/h")])) "db"));
  Printf.printf "get 1 %s\n" (show_opt (Global_paths.get (Global_paths.of_env (env_of [("HOME", "/h")])) "home"));
  Printf.printf "get 2 %s\n" (show_opt (Global_paths.get (Global_paths.of_env (env_of [("HOME", "/h")])) "repos"));
  Printf.printf "get 3 %s\n" (show_opt (Global_paths.get (Global_paths.of_env (env_of [("HOME", "/h")])) "DB"));
  Printf.printf "get 4 %s\n" (show_opt (Global_paths.get (Global_paths.of_env (env_of [("HOME", "/h")])) ""));
  Printf.printf "get 5 %s\n" (show_opt (Global_paths.get (Global_paths.of_env (env_of [("HOME", "/h")])) "data "));
  Printf.printf "oshome-passwd %b\n" (Global_paths.os_home (env_of [("HOME","")]) = (Unix.getpwuid (Unix.getuid ())).Unix.pw_dir);
  Printf.printf "oshome-home %s\n" (hex (Global_paths.os_home (env_of [("HOME","/hh")])));
  Unix.chdir orig_cwd;
  Printf.printf "buncommon 0 %s\n" (String.concat "," (List.map hex (Bun_path.common_dirs ~getenv:(env_of [("HOME", "/h"); ("BUN_INSTALL", "/bi")]) ())));
  Printf.printf "buncommon 1 %s\n" (String.concat "," (List.map hex (Bun_path.common_dirs ~getenv:(env_of [("HOME", ""); ("BUN_INSTALL", "")]) ())));
  Printf.printf "buncommon 2 %s\n" (String.concat "," (List.map hex (Bun_path.common_dirs ~getenv:(env_of []) ())));
  Printf.printf "buncommon 3 %s\n" (String.concat "," (List.map hex (Bun_path.common_dirs ~getenv:(env_of [("HOME", "/")]) ())));
  Printf.printf "buncommon 4 %s\n" (String.concat "," (List.map hex (Bun_path.common_dirs ~getenv:(env_of [("BUN_INSTALL", "relbi")]) ())));
  Printf.printf "buncommon 5 %s\n" (String.concat "," (List.map hex (Bun_path.common_dirs ~getenv:(env_of [("HOME", "relhome")]) ())));
  Printf.printf "bunpathdirs 0 %s\n" (String.concat "," (List.map hex (Bun_path.path_dirs None)));
  Printf.printf "bunpathdirs 1 %s\n" (String.concat "," (List.map hex (Bun_path.path_dirs (Some ""))));
  Printf.printf "bunpathdirs 2 %s\n" (String.concat "," (List.map hex (Bun_path.path_dirs (Some "a::b:"))));
  Printf.printf "bunpathdirs 3 %s\n" (String.concat "," (List.map hex (Bun_path.path_dirs (Some ":"))));
  Printf.printf "bunpathdirs 4 %s\n" (String.concat "," (List.map hex (Bun_path.path_dirs (Some "/a:/b"))));
  Printf.printf "bunfind 0 %s\n" (show_opt (Bun_path.find ~path:"bun_root/b:bun_root/a" ~getenv:(env_of [("HOME", "bun_root/home")]) ()));
  Printf.printf "bunpresent 0 %b\n" (Bun_path.present ~path:"bun_root/b:bun_root/a" ~getenv:(env_of [("HOME", "bun_root/home")]) ());
  Printf.printf "bunfind 1 %s\n" (show_opt (Bun_path.find ~path:"bun_root/b" ~getenv:(env_of [("HOME", "bun_root/home")]) ()));
  Printf.printf "bunpresent 1 %b\n" (Bun_path.present ~path:"bun_root/b" ~getenv:(env_of [("HOME", "bun_root/home")]) ());
  Printf.printf "bunfind 2 %s\n" (show_opt (Bun_path.find ~path:"" ~getenv:(env_of [("HOME", "bun_root/nohome")]) ()));
  Printf.printf "bunpresent 2 %b\n" (Bun_path.present ~path:"" ~getenv:(env_of [("HOME", "bun_root/nohome")]) ());
  Printf.printf "bunfind 3 %s\n" (show_opt (Bun_path.find ~path:"bun_root/c" ~getenv:(env_of []) ()));
  Printf.printf "bunpresent 3 %b\n" (Bun_path.present ~path:"bun_root/c" ~getenv:(env_of []) ());
  Printf.printf "bunfind 4 %s\n" (show_opt (Bun_path.find ~path:":bun_root/a" ~getenv:(env_of []) ()));
  Printf.printf "bunpresent 4 %b\n" (Bun_path.present ~path:":bun_root/a" ~getenv:(env_of []) ());
  Printf.printf "bunfind 5 %s\n" (show_opt (Bun_path.find ~getenv:(env_of []) ()));
  Printf.printf "bunpresent 5 %b\n" (Bun_path.present ~getenv:(env_of []) ());
  Printf.printf "bunfind 6 %s\n" (show_opt (Bun_path.find ~path:"bun_root/b" ~getenv:(env_of [("HOME", "bun_root/nohome"); ("BUN_INSTALL", "bun_root/bi")]) ()));
  Printf.printf "bunpresent 6 %b\n" (Bun_path.present ~path:"bun_root/b" ~getenv:(env_of [("HOME", "bun_root/nohome"); ("BUN_INSTALL", "bun_root/bi")]) ());
  Printf.printf "bunfind 7 %s\n" (show_opt (Bun_path.find ~path:"bun_root/b" ~getenv:(env_of [("HOME", "")]) ()));
  Printf.printf "bunpresent 7 %b\n" (Bun_path.present ~path:"bun_root/b" ~getenv:(env_of [("HOME", "")]) ());
  Printf.printf "bunexec 0 %s\n" (show_opt (Bun_path.executable "bun_root/a/bun"));
  Printf.printf "bunexec 1 %s\n" (show_opt (Bun_path.executable "bun_root/c/bun"));
  Printf.printf "bunexec 2 %s\n" (show_opt (Bun_path.executable "bun_root/home/.bun/bin/bun"));
  Printf.printf "bunexec 3 %s\n" (show_opt (Bun_path.executable "bun_root/bi/bin/bun"));
  Printf.printf "bunexec 4 %s\n" (show_opt (Bun_path.executable "./bun"));
  Printf.printf "bunexec 5 %s\n" (show_opt (Bun_path.executable "bun_root/b/bun"));
  Printf.printf "bunexec 6 %s\n" (show_opt (Bun_path.executable "bun_root/nope"));
  Unix.chdir "/tmp";
  Printf.printf "fsrec 0 %b %b\n" (Fs_util.is_access_denied (fail "NotFound" None "m")) (Fs_util.recoverable (fail "NotFound" None "m"));
  Printf.printf "fsrec 1 %b %b\n" (Fs_util.is_access_denied (fail "PermissionDenied" None "m")) (Fs_util.recoverable (fail "PermissionDenied" None "m"));
  Printf.printf "fsrec 2 %b %b\n" (Fs_util.is_access_denied (fail "Unknown" (Some "EPERM") "m")) (Fs_util.recoverable (fail "Unknown" (Some "EPERM") "m"));
  Printf.printf "fsrec 3 %b %b\n" (Fs_util.is_access_denied (fail "Unknown" (Some "EACCES") "m")) (Fs_util.recoverable (fail "Unknown" (Some "EACCES") "m"));
  Printf.printf "fsrec 4 %b %b\n" (Fs_util.is_access_denied (fail "Unknown" None "m")) (Fs_util.recoverable (fail "Unknown" None "m"));
  Printf.printf "fsrec 5 %b %b\n" (Fs_util.is_access_denied (fail "AlreadyExists" (Some "EPERM") "m")) (Fs_util.recoverable (fail "AlreadyExists" (Some "EPERM") "m"));
  Printf.printf "fsrec 6 %b %b\n" (Fs_util.is_access_denied (fail "notfound" None "m")) (Fs_util.recoverable (fail "notfound" None "m"));
  Printf.printf "fsrec 7 %b %b\n" (Fs_util.is_access_denied (fail "PermissionDenied" (Some "EIO") "m")) (Fs_util.recoverable (fail "PermissionDenied" (Some "EIO") "m"));
  Printf.printf "fsresolve 0 %s\n" (hex (Fs_util.path_resolve "/a/../b/./c//"));
  Printf.printf "fsresolve 1 %s\n" (hex (Fs_util.path_resolve "/"));
  Printf.printf "fsresolve 2 %s\n" (hex (Fs_util.path_resolve ""));
  Printf.printf "fsresolve 3 %s\n" (hex (Fs_util.path_resolve "rel/path"));
  Printf.printf "fsresolve 4 %s\n" (hex (Fs_util.path_resolve "../up"));
  Printf.printf "fsresolve 5 %s\n" (hex (Fs_util.path_resolve "a/../../b"));
  Printf.printf "fsresolve 6 %s\n" (hex (Fs_util.path_resolve "."));
  (try Printf.printf "fsres 0 ok %s\n" (hex (Fs_util.resolve ~platform:"linux" ~real_path:(fun _ -> Fs_util.Ok "/real/b") "/a/b")) with Failure m -> Printf.printf "fsres 0 err %s\n" (hex m));
  (try Printf.printf "fsres 1 ok %s\n" (hex (Fs_util.resolve ~platform:"win32" ~real_path:(fun _ -> Fs_util.Ok "/A/B") "/a/b")) with Failure m -> Printf.printf "fsres 1 err %s\n" (hex m));
  (try Printf.printf "fsres 2 ok %s\n" (hex (Fs_util.resolve ~platform:"win32" ~real_path:(fun _ -> Fs_util.Ok "/a/c") "/a/b")) with Failure m -> Printf.printf "fsres 2 err %s\n" (hex m));
  (try Printf.printf "fsres 3 ok %s\n" (hex (Fs_util.resolve ~platform:"win32" ~real_path:(fun _ -> Fs_util.Ok "/A/b") "/a/B")) with Failure m -> Printf.printf "fsres 3 err %s\n" (hex m));
  (try Printf.printf "fsres 4 ok %s\n" (hex (Fs_util.resolve ~platform:"linux" ~real_path:(fun _ -> Fs_util.Failed (fail "NotFound" None "realpath")) "/a/b")) with Failure m -> Printf.printf "fsres 4 err %s\n" (hex m));
  (try Printf.printf "fsres 5 ok %s\n" (hex (Fs_util.resolve ~platform:"linux" ~real_path:(fun _ -> Fs_util.Failed (fail "PermissionDenied" None "realpath")) "/a/b")) with Failure m -> Printf.printf "fsres 5 err %s\n" (hex m));
  (try Printf.printf "fsres 6 ok %s\n" (hex (Fs_util.resolve ~platform:"linux" ~real_path:(fun _ -> Fs_util.Failed (fail "Unknown" (Some "EPERM") "realpath")) "/a/b")) with Failure m -> Printf.printf "fsres 6 err %s\n" (hex m));
  (try Printf.printf "fsres 7 ok %s\n" (hex (Fs_util.resolve ~platform:"linux" ~real_path:(fun _ -> Fs_util.Failed (fail "Unknown" (Some "EIO") "realpath")) "/a/b")) with Failure m -> Printf.printf "fsres 7 err %s\n" (hex m));
  (try Printf.printf "fsres 8 ok %s\n" (hex (Fs_util.resolve ~platform:"linux" ~real_path:(fun _ -> Fs_util.Failed (fail "Unknown" None "realpath")) "rel")) with Failure m -> Printf.printf "fsres 8 err %s\n" (hex m));
  (try Printf.printf "fsres 9 ok %s\n" (hex (Fs_util.resolve ~platform:"darwin" ~real_path:(fun _ -> Fs_util.Ok "/A/B") "/a/b")) with Failure m -> Printf.printf "fsres 9 err %s\n" (hex m));
  (try Printf.printf "fsread 0 %s\n" (show_opt (Fs_util.read_file_string_safe ~read_file:(fun _ -> Fs_util.Ok "hello") "/a")) with Failure m -> Printf.printf "fsread 0 err %s\n" (hex m));
  (try Printf.printf "fsread 1 %s\n" (show_opt (Fs_util.read_file_string_safe ~read_file:(fun _ -> Fs_util.Failed (fail "NotFound" None "readFile")) "/a")) with Failure m -> Printf.printf "fsread 1 err %s\n" (hex m));
  (try Printf.printf "fsread 2 %s\n" (show_opt (Fs_util.read_file_string_safe ~read_file:(fun _ -> Fs_util.Failed (fail "Unknown" (Some "EPERM") "readFile")) "/a")) with Failure m -> Printf.printf "fsread 2 err %s\n" (hex m));
  (try Printf.printf "fsread 3 %s\n" (show_opt (Fs_util.read_file_string_safe ~read_file:(fun _ -> Fs_util.Failed (fail "Unknown" (Some "EIO") "readFile")) "/a")) with Failure m -> Printf.printf "fsread 3 err %s\n" (hex m));
  (try Printf.printf "fsread 4 %s\n" (show_opt (Fs_util.read_file_string_safe ~read_file:(fun _ -> Fs_util.Failed (fail "PermissionDenied" None "readFile")) "/a")) with Failure m -> Printf.printf "fsread 4 err %s\n" (hex m));
  Printf.printf "fsexists 0 %b\n" (Fs_util.exists_safe ~exists:(fun _ -> Fs_util.Ok true) "/a");
  Printf.printf "fsexists 1 %b\n" (Fs_util.exists_safe ~exists:(fun _ -> Fs_util.Ok false) "/a");
  Printf.printf "fsexists 2 %b\n" (Fs_util.exists_safe ~exists:(fun _ -> Fs_util.Failed (fail "NotFound" None "exists")) "/a");
  Printf.printf "fsstat 0 %b %b\n" (Fs_util.is_dir ~stat:(fun _ -> Fs_util.Ok "Directory") "/a") (Fs_util.is_file ~stat:(fun _ -> Fs_util.Ok "Directory") "/a");
  Printf.printf "fsstat 1 %b %b\n" (Fs_util.is_dir ~stat:(fun _ -> Fs_util.Ok "File") "/a") (Fs_util.is_file ~stat:(fun _ -> Fs_util.Ok "File") "/a");
  Printf.printf "fsstat 2 %b %b\n" (Fs_util.is_dir ~stat:(fun _ -> Fs_util.Ok "Symlink") "/a") (Fs_util.is_file ~stat:(fun _ -> Fs_util.Ok "Symlink") "/a");
  Printf.printf "fsstat 3 %b %b\n" (Fs_util.is_dir ~stat:(fun _ -> Fs_util.Ok "directory") "/a") (Fs_util.is_file ~stat:(fun _ -> Fs_util.Ok "directory") "/a");
  Printf.printf "fsstat 4 %b %b\n" (Fs_util.is_dir ~stat:(fun _ -> Fs_util.Failed (fail "NotFound" None "stat")) "/a") (Fs_util.is_file ~stat:(fun _ -> Fs_util.Failed (fail "NotFound" None "stat")) "/a");
  Unix.chdir orig_cwd;
  Printf.printf "camel 0 %s\n" (hex (Npm_config.camel "foo-bar-baz"));
  Printf.printf "camel 1 %s\n" (hex (Npm_config.camel "-foo--bar-"));
  Printf.printf "camel 2 %s\n" (hex (Npm_config.camel "foo-1bar"));
  Printf.printf "camel 3 %s\n" (hex (Npm_config.camel "FOO-bar"));
  Printf.printf "camel 4 %s\n" (hex (Npm_config.camel ""));
  Printf.printf "camel 5 %s\n" (hex (Npm_config.camel "a-b_c-d"));
  Printf.printf "camel 6 %s\n" (hex (Npm_config.camel "-"));
  Printf.printf "camel 7 %s\n" (hex (Npm_config.camel "--"));
  Printf.printf "camel 8 %s\n" (hex (Npm_config.camel "a-"));
  Printf.printf "camel 9 %s\n" (hex (Npm_config.camel "-a"));
  Printf.printf "camel 10 %s\n" (hex (Npm_config.camel "alreadyCamel"));
  Printf.printf "pv 0 %s\n" (hex (Json.to_string (Npm_config.parse_value " true ")));
  Printf.printf "pv 1 %s\n" (hex (Json.to_string (Npm_config.parse_value "false")));
  Printf.printf "pv 2 %s\n" (hex (Json.to_string (Npm_config.parse_value "null")));
  Printf.printf "pv 3 %s\n" (hex (Json.to_string (Npm_config.parse_value "True")));
  Printf.printf "pv 4 %s\n" (hex (Json.to_string (Npm_config.parse_value "")));
  Printf.printf "pv 5 %s\n" (hex (Json.to_string (Npm_config.parse_value "  x y ")));
  Printf.printf "pv 6 %s\n" (hex (Json.to_string (Npm_config.parse_value "\012true\012")));
  Printf.printf "pv 7 %s\n" (hex (Json.to_string (Npm_config.parse_value "0")));
  Printf.printf "pv 8 %s\n" (hex (Json.to_string (Npm_config.parse_value "[]")));
  Printf.printf "pv 9 %s\n" (hex (Json.to_string (Npm_config.parse_value " truex")));
  (try show_entries "npmload 0" (Npm_config.load "npm_root/full") with e -> Printf.printf "npmload 0 exn %s\n" (hex (Printexc.to_string e)));
  (try Printf.printf "npmreg 0 %s\n" (hex (Npm_config.registry "npm_root/full")) with e -> Printf.printf "npmreg 0 exn %s\n" (hex (Printexc.to_string e)));
  (try show_entries "npmload 1" (Npm_config.load "npm_root/empty") with e -> Printf.printf "npmload 1 exn %s\n" (hex (Printexc.to_string e)));
  (try Printf.printf "npmreg 1 %s\n" (hex (Npm_config.registry "npm_root/empty")) with e -> Printf.printf "npmreg 1 exn %s\n" (hex (Printexc.to_string e)));
  (try show_entries "npmload 2" (Npm_config.load "npm_root/regslash") with e -> Printf.printf "npmload 2 exn %s\n" (hex (Printexc.to_string e)));
  (try Printf.printf "npmreg 2 %s\n" (hex (Npm_config.registry "npm_root/regslash")) with e -> Printf.printf "npmreg 2 exn %s\n" (hex (Printexc.to_string e)));
  (try show_entries "npmload 3" (Npm_config.load "npm_root/regempty") with e -> Printf.printf "npmload 3 exn %s\n" (hex (Printexc.to_string e)));
  (try Printf.printf "npmreg 3 %s\n" (hex (Npm_config.registry "npm_root/regempty")) with e -> Printf.printf "npmreg 3 exn %s\n" (hex (Printexc.to_string e)));
  (try show_entries "npmload 4" (Npm_config.load "npm_root/regroot") with e -> Printf.printf "npmload 4 exn %s\n" (hex (Printexc.to_string e)));
  (try Printf.printf "npmreg 4 %s\n" (hex (Npm_config.registry "npm_root/regroot")) with e -> Printf.printf "npmreg 4 exn %s\n" (hex (Printexc.to_string e)));
  (try show_entries "npmload 5" (Npm_config.load "npm_root/regbool") with e -> Printf.printf "npmload 5 exn %s\n" (hex (Printexc.to_string e)));
  (try Printf.printf "npmreg 5 %s\n" (hex (Npm_config.registry "npm_root/regbool")) with e -> Printf.printf "npmreg 5 exn %s\n" (hex (Printexc.to_string e)));
  (try show_entries "npmload 6" (Npm_config.load "npm_root/dup") with e -> Printf.printf "npmload 6 exn %s\n" (hex (Printexc.to_string e)));
  (try Printf.printf "npmreg 6 %s\n" (hex (Npm_config.registry "npm_root/dup")) with e -> Printf.printf "npmreg 6 exn %s\n" (hex (Printexc.to_string e)));
  (try show_entries "npmload 7" (Npm_config.load "npm_root/crlf") with e -> Printf.printf "npmload 7 exn %s\n" (hex (Printexc.to_string e)));
  (try Printf.printf "npmreg 7 %s\n" (hex (Npm_config.registry "npm_root/crlf")) with e -> Printf.printf "npmreg 7 exn %s\n" (hex (Printexc.to_string e)));
  (try show_entries "npmload 8" (Npm_config.load "npm_root/blank") with e -> Printf.printf "npmload 8 exn %s\n" (hex (Printexc.to_string e)));
  (try Printf.printf "npmreg 8 %s\n" (hex (Npm_config.registry "npm_root/blank")) with e -> Printf.printf "npmreg 8 exn %s\n" (hex (Printexc.to_string e)));
  (try show_entries "npmload 9" (Npm_config.load "npm_root/weird") with e -> Printf.printf "npmload 9 exn %s\n" (hex (Printexc.to_string e)));
  (try Printf.printf "npmreg 9 %s\n" (hex (Npm_config.registry "npm_root/weird")) with e -> Printf.printf "npmreg 9 exn %s\n" (hex (Printexc.to_string e)));
  (try show_entries "npmload 10" (Npm_config.load "npm_root/dirrc") with e -> Printf.printf "npmload 10 exn %s\n" (hex (Printexc.to_string e)));
  (try Printf.printf "npmreg 10 %s\n" (hex (Npm_config.registry "npm_root/dirrc")) with e -> Printf.printf "npmreg 10 exn %s\n" (hex (Printexc.to_string e)));
  (try show_entries "npmload 11" (Npm_config.load "npm_root/missing") with e -> Printf.printf "npmload 11 exn %s\n" (hex (Printexc.to_string e)));
  (try Printf.printf "npmreg 11 %s\n" (hex (Npm_config.registry "npm_root/missing")) with e -> Printf.printf "npmreg 11 exn %s\n" (hex (Printexc.to_string e)));
  Printf.printf "gw 0 %s\n" (show_opt (Provider_gateway.gateway_url (Some (Json.String " https://h.example/v1/ ")) "/v1"));
  Printf.printf "gw 1 %s\n" (show_opt (Provider_gateway.gateway_url (Some (Json.String "https://h.example/v1/v1")) "/v1"));
  Printf.printf "gw 2 %s\n" (show_opt (Provider_gateway.gateway_url (Some (Json.String "https://")) ""));
  Printf.printf "gw 3 %s\n" (show_opt (Provider_gateway.gateway_url (Some (Json.String "https:///path")) ""));
  Printf.printf "gw 4 %s\n" (show_opt (Provider_gateway.gateway_url (Some (Json.String "HTTP://h")) ""));
  Printf.printf "gw 5 %s\n" (show_opt (Provider_gateway.gateway_url (Some (Json.String "http://h?x=1#f")) ""));
  Printf.printf "gw 6 %s\n" (show_opt (Provider_gateway.gateway_url (Some (Json.String "http://h/a?b")) "/a"));
  Printf.printf "gw 7 %s\n" (show_opt (Provider_gateway.gateway_url (Some (Json.String "https://h.example")) "h.example"));
  Printf.printf "gw 8 %s\n" (show_opt (Provider_gateway.gateway_url (Some (Json.String "https://h.example/")) "/"));
  Printf.printf "gw 9 %s\n" (show_opt (Provider_gateway.gateway_url (Some (Json.String "ftp://h")) ""));
  Printf.printf "gw 10 %s\n" (show_opt (Provider_gateway.gateway_url (Some (Json.String "")) ""));
  Printf.printf "gw 11 %s\n" (show_opt (Provider_gateway.gateway_url (Some (Json.String " http://h ")) ""));
  Printf.printf "gw 12 %s\n" (show_opt (Provider_gateway.gateway_url (Some (Json.String "http://h")) "http://h"));
  Printf.printf "gw 13 %s\n" (show_opt (Provider_gateway.gateway_url (Some (Json.String "https://h/v1")) "v1"));
  Printf.printf "gw 14 %s\n" (show_opt (Provider_gateway.gateway_url (Some (Json.String "https://h/v1/")) "/v1"));
  Printf.printf "gw 15 %s\n" (show_opt (Provider_gateway.gateway_url (Some (Json.String "\012https://h\012")) ""));
  Printf.printf "gw 16 %s\n" (show_opt (Provider_gateway.gateway_url (Some (Json.String "https://h#")) ""));
  Printf.printf "gw 17 %s\n" (show_opt (Provider_gateway.gateway_url (Some (Json.String "http://")) ""));
  Printf.printf "gw-nonstring %s %s %s\n" (show_opt (Provider_gateway.gateway_url (Some (Json.Number "1")) "")) (show_opt (Provider_gateway.gateway_url (Some Json.Null) "")) (show_opt (Provider_gateway.gateway_url None ""));
  Printf.printf "fp 0 %s\n" (hex (Provider_gateway.fingerprint None));
  Printf.printf "fp 1 %s\n" (hex (Provider_gateway.fingerprint (Some "")));
  Printf.printf "fp 2 %s\n" (hex (Provider_gateway.fingerprint (Some "abc")));
  Printf.printf "fp 3 %s\n" (hex (Provider_gateway.fingerprint (Some "s3cr3t-value")));
  Printf.printf "fp 4 %s\n" (hex (Provider_gateway.fingerprint (Some "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx")));
  handoff_scenario ();
  ensure_scenario ();
  command_scenario ();
  location_scenario ();
  state_scenario ();
  ()
