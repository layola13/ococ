(* Slice 10 oracle probe: pin semantics before porting. *)
let p label v = Printf.printf "%s [%s]\n" label v
let po label = function None -> p label "-" | Some v -> p label v
let env_of pairs name = List.assoc_opt name pairs

let () =
  (* global_paths *)
  p "join1" (Global_paths.join "" "x");
  p "join2" (Global_paths.join "a/" "/x");
  p "join3" (Global_paths.join "a" "");
  p "resolve1" (Global_paths.resolve_path "/a/b" "../c/./d//e");
  p "resolve2" (Global_paths.resolve_path "/a" "");
  p "resolve3" (Global_paths.resolve_path "" "x");
  p "resolve4" (Global_paths.resolve_path "rel" "/abs/../y");
  p "resolve5" (Global_paths.resolve_path "/" "..");
  p "db1" (Global_paths.database_path (env_of [("OPENCODE_DB","")]) "/data");
  p "db2" (Global_paths.database_path (env_of [("OPENCODE_DB",":memory:")]) "/data");
  p "db3" (Global_paths.database_path (env_of []) "rel/data");
  let paths = Global_paths.of_env (env_of
    [("HOME","/home/u");("OPENCODE_TEST_HOME","");("XDG_DATA_HOME","");
     ("OPENCODE_CONFIG_DIR","");("TMPDIR","");("OPENCODE_DB","sub/x.db")]) in
  List.iter (fun (k,v) -> p ("ofenv-"^k) v) (Global_paths.entries paths);
  let paths2 = Global_paths.of_env (env_of
    [("HOME","");("XDG_CACHE_HOME","relcache");("OPENCODE_CONFIG_DIR","/cfg")]) in
  p "ofenv2-home-is-passwd" (string_of_bool
    (paths2.Global_paths.home = (Unix.getpwuid (Unix.getuid ())).Unix.pw_dir));
  p "ofenv2-cache" paths2.Global_paths.cache;
  p "ofenv2-config" paths2.Global_paths.config;
  p "names" (String.concat "," Global_paths.names);
  po "get-db" (Global_paths.get paths "db");
  po "get-bad" (Global_paths.get paths "DB");
  (* handoff *)
  p "ttl" (string_of_int Handoff_signal.ttl_ms);
  p "refused" Handoff_signal.refused;
  let clock = ref 1000 in
  let h = Handoff_signal.make ~ttl_ms:500 ~now:(fun () -> !clock) () in
  p "h-before" (string_of_bool (Handoff_signal.active h));
  Handoff_signal.begin_ h;
  clock := 1499; p "h-1499" (string_of_bool (Handoff_signal.active h));
  clock := 1500; p "h-1500-eq" (string_of_bool (Handoff_signal.active h));
  Handoff_signal.clear h; clock := 0;
  p "h-cleared" (string_of_bool (Handoff_signal.active h));
  let h2 = Handoff_signal.make ~ttl_ms:(-5) ~now:(fun () -> 100) () in
  Handoff_signal.begin_ h2;
  p "h-negttl" (string_of_bool (Handoff_signal.active h2));
  let h3 = Handoff_signal.make ~ttl_ms:10 ~now:(fun () -> max_int) () in
  Handoff_signal.begin_ h3;
  p "h-wrap-active" (string_of_bool (Handoff_signal.active h3));
  (* bun_path *)
  let show_dirs label env =
    p label (String.concat "," (Bun_path.common_dirs ~getenv:(env_of env) ())) in
  show_dirs "bun-common1" [("HOME","/h");("BUN_INSTALL","/bi")];
  show_dirs "bun-common2" [("HOME","");("BUN_INSTALL","")];
  show_dirs "bun-common3" [];
  show_dirs "bun-common4" [("HOME","/")];
  p "bun-pathdirs-none" (string_of_int (List.length (Bun_path.path_dirs None)));
  p "bun-pathdirs-empty" (String.concat "," (Bun_path.path_dirs (Some "")));
  p "bun-pathdirs-colons" (String.concat "|" (Bun_path.path_dirs (Some "a::b:")));
  (* fs_util *)
  let fail tag code = { Fs_util.tag; code; method_ = "realpath"; path = "/x" } in
  List.iter (fun (t,c) ->
    p ("fs-rec-"^t^"-"^(Option.value c ~default:"-"))
      (string_of_bool (Fs_util.recoverable (fail t c))))
    [("NotFound",None);("PermissionDenied",None);("Unknown",Some "EPERM");
     ("Unknown",Some "EACCES");("Unknown",None);("AlreadyExists",Some "EPERM")];
  p "fs-resolve1" (Fs_util.path_resolve "/a/../b/./c//");
  p "fs-resolve2" (Fs_util.path_resolve "/");
  p "fs-resolve3" (Fs_util.path_resolve "");
  po "fs-win-case" (Some (Fs_util.resolve ~platform:"win32"
    ~real_path:(fun _ -> Fs_util.Ok "/A/B") "/a/b"));
  po "fs-win-diff" (Some (Fs_util.resolve ~platform:"win32"
    ~real_path:(fun _ -> Fs_util.Ok "/a/c") "/a/b"));
  (try ignore (Fs_util.resolve ~real_path:(fun _ -> Fs_util.Failed (fail "Unknown" (Some "EIO"))) "/a")
   with Failure m -> p "fs-fatal" m);
  (try ignore (Fs_util.resolve ~real_path:(fun _ -> Fs_util.Failed (fail "Unknown" None)) "/a")
   with Failure m -> p "fs-fatal-nocode" m);
  (try ignore (Fs_util.read_file_string_safe
      ~read_file:(fun _ -> Fs_util.Failed (fail "Unknown" (Some "EIO"))) "/a")
   with Failure m -> p "fs-read-fatal-tag" m);
  (* npm_config pure parts via temp files in run script *)
  p "camel1" (Npm_config.camel "foo-bar-baz");
  p "camel2" (Npm_config.camel "-foo--bar-");
  p "camel3" (Npm_config.camel "foo-1bar");
  p "camel4" (Npm_config.camel "FOO-bar");
  p "camel5" (Npm_config.camel "");
  p "camel6" (Npm_config.camel "a-b_c-d");
  List.iter (fun v -> p ("pv-"^v) (Json.to_string (Npm_config.parse_value v)))
    [" true ";"false";"null";"True";"";"  x y "];
  p "pv-trim-ff" (Json.to_string (Npm_config.parse_value "\012true\012"));
  (* command_service *)
  let svc = Command_service.create () in
  let editor_ref = ref None in
  Command_service.transform svc (fun editor ->
    editor_ref := Some editor;
    editor.Command_service.add { Command_service.name = "a";
      description = Some "first"; execute = (fun _ -> Ok ()) };
    editor.Command_service.add { Command_service.name = "b";
      description = None; execute = (fun inv -> Error ("bad:" ^ inv.Command_service.prompt_text)) };
    editor.Command_service.add { Command_service.name = "a";
      description = Some "second"; execute = (fun _ -> Error "a2") });
  p "cmd-list" (String.concat "," (List.map (fun i ->
    i.Command_service.name ^ "=" ^ Option.value i.Command_service.description ~default:"-")
    (Command_service.list svc)));
  (* escaped editor still adds *)
  (match !editor_ref with Some e -> e.Command_service.add
     { Command_service.name = "c"; description = None; execute = (fun _ -> Ok ()) }
   | None -> ());
  p "cmd-list-escaped" (String.concat ","
    (List.map (fun i -> i.Command_service.name) (Command_service.list svc)));
  let inv = { Command_service.session_id = "s"; prompt_text = "hi";
              prompt_files = ["f"]; delivery = "d" } in
  (match Command_service.execute svc ~name:"b" inv with
   | Error e -> p "cmd-err" (Command_service.error_tag e ^ " " ^ Command_service.error_message e)
   | Ok () -> p "cmd-err" "ok");
  (match Command_service.execute svc ~name:"zz" inv with
   | Error e -> p "cmd-notfound" (Command_service.error_tag e ^ " " ^ Command_service.error_message e)
   | Ok () -> p "cmd-notfound" "ok");
  (* gateway *)
  List.iter (fun (u,s) -> po ("gw-"^u^"|"^s)
      (Provider_gateway.gateway_url (Some (Json.String u)) s))
    [(" https://h.example/v1/ ","/v1");("https://h.example/v1/v1","/v1");
     ("https://","");("https:///path","");("HTTP://h","");("http://h?x=1#f","");
     ("http://h/a?b","/a");("https://h.example","h.example");
     ("https://h.example/","/");("ftp://h","");("","");(" http://h ","")];
  po "gw-nonstring" (Provider_gateway.gateway_url (Some (Json.Number "1")) "");
  po "gw-none" (Provider_gateway.gateway_url None "");
  p "fp-empty" (Provider_gateway.fingerprint (Some ""));
  p "fp-none" (Provider_gateway.fingerprint None);
  p "fp-abc" (Provider_gateway.fingerprint (Some "abc"));
  (* location_watcher_policy *)
  let pol = Location_watcher_policy.create () in
  let log = ref [] in
  let listener tag patterns =
    log := !log @ [tag ^ ":" ^ String.concat "," patterns] in
  let dispose1 = Location_watcher_policy.observe pol (listener "L1") in
  let _dispose2 = Location_watcher_policy.observe pol (listener "L2") in
  let undo = Location_watcher_policy.transform pol
    (fun e -> e.Location_watcher_policy.add ["a"; "b"]) in
  p "loc-after-add" (String.concat ";" !log);
  p "loc-current" (String.concat "," (Location_watcher_policy.current pol));
  Location_watcher_policy.reload pol;
  p "loc-after-reload" (String.concat ";" !log);
  undo ();
  p "loc-after-undo" (String.concat ";" !log);
  p "loc-current2" (String.concat "," (Location_watcher_policy.current pol));
  dispose1 (); dispose1 ();
  ignore (Location_watcher_policy.transform pol
    (fun e -> e.Location_watcher_policy.add ["c"]));
  p "loc-after-dispose1" (String.concat ";" !log);
  (* same closure observed twice: dispose removes both? *)
  let pol2 = Location_watcher_policy.create () in
  let hits = ref 0 in
  let same _ = incr hits in
  let d_a = Location_watcher_policy.observe pol2 same in
  let _d_b = Location_watcher_policy.observe pol2 same in
  ignore (Location_watcher_policy.transform pol2
    (fun e -> e.Location_watcher_policy.add ["x"]));
  p "loc-same-hits1" (string_of_int !hits);
  d_a ();
  ignore (Location_watcher_policy.transform pol2
    (fun e -> e.Location_watcher_policy.add ["y"]));
  p "loc-same-hits2" (string_of_int !hits);
  (* reentrant transform inside first listener *)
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
  let _ = Location_watcher_policy.observe pol3 (fun ps ->
    log3 := !log3 @ ["second:" ^ String.concat "," ps]) in
  ignore (Location_watcher_policy.transform pol3
    (fun e -> e.Location_watcher_policy.add ["outer"]));
  p "loc-reentrant" (String.concat ";" !log3);
  p "loc-reentrant-current" (String.concat "," (Location_watcher_policy.current pol3));
  (* batch coalesces; dispose inside batch *)
  let pol4 = Location_watcher_policy.create () in
  let log4 = ref [] in
  let _ = Location_watcher_policy.observe pol4 (fun ps ->
    log4 := !log4 @ [String.concat "," ps]) in
  Plugin_transform.State.batch (fun () ->
    ignore (Location_watcher_policy.transform pol4
      (fun e -> e.Location_watcher_policy.add ["1"]));
    ignore (Location_watcher_policy.transform pol4
      (fun e -> e.Location_watcher_policy.add ["2"]));
    p "loc-batch-inside" (String.concat ";" !log4 ^ " cur=" ^
      String.concat "," (Location_watcher_policy.current pol4)));
  p "loc-batch-after" (String.concat ";" !log4);
  (* shutdown closes *)
  Plugin_transform.State.shutdown (fun () ->
    ignore (Location_watcher_policy.transform pol4
      (fun e -> e.Location_watcher_policy.add ["3"])));
  p "loc-shutdown-log" (String.concat ";" !log4);
  p "loc-shutdown-current" (String.concat "," (Location_watcher_policy.current pol4));
  ignore (Location_watcher_policy.transform pol4
    (fun e -> e.Location_watcher_policy.add ["4"]));
  p "loc-after-shutdown-log" (String.concat ";" !log4);
  p "loc-after-shutdown-current" (String.concat "," (Location_watcher_policy.current pol4))
