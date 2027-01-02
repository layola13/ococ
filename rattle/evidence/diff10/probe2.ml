let p l v = Printf.printf "%s [%s]\n" l v
let () =
  p "npm-load" (Json.to_string (Json.Object (Npm_config.load "probe_root/npm1")));
  p "npm-registry" (Npm_config.registry "probe_root/npm1");
  p "npm-missing" (Json.to_string (Json.Object (Npm_config.load "probe_root/empty")));
  p "npm-reg-default" (Npm_config.registry "probe_root/empty");
  (try p "npm-dir" (Json.to_string (Json.Object (Npm_config.load "probe_root/npm2")))
   with e -> p "npm-dir-exn" (Printexc.to_string e));
  p "bun-exec-dir" (match Bun_path.executable "probe_root/bunbin/bun" with Some s -> s | None -> "-");
  p "bun-exec-plain" (match Bun_path.executable "probe_root/bunbin/plain" with Some s -> s | None -> "-");
  p "bun-find-dir" (match Bun_path.find ~path:"probe_root/bunbin" ~getenv:(fun _ -> None) () with Some s -> s | None -> "-");
  p "bun-find-none-path" (match Bun_path.find ~getenv:(fun _ -> None) () with Some s -> s | None -> "-");
  (* ensure dirs: nested + file-blocked *)
  let paths = Global_paths.of_env (fun n -> List.assoc_opt n
    [("HOME","probe_root/home");("TMPDIR","probe_root/tmp")]) in
  Global_paths.ensure_dirs paths;
  p "ensure-data" (string_of_bool (Sys.file_exists paths.Global_paths.data));
  p "ensure-tmp" (string_of_bool (Sys.file_exists paths.Global_paths.tmp));
  Global_paths.ensure_directories paths;
  p "ensure2-ok" "true";
  (* command execute reentrant list *)
  let svc = Command_service.create () in
  Command_service.transform svc (fun e ->
    e.Command_service.add { Command_service.name="r"; description=None;
      execute=(fun _ -> Printf.printf "reentrant-list %d\n"
        (List.length (Command_service.list svc)); Ok ()) });
  (match Command_service.execute svc ~name:"r"
     {Command_service.session_id="s";prompt_text="";prompt_files=[];delivery=""} with
   | Ok () -> p "cmd-reentrant" "ok" | Error e -> p "cmd-reentrant" (Command_service.error_message e));
  (* location: batch dispose, raising transform *)
  let pol = Location_watcher_policy.create () in
  let log = ref [] in
  let _ = Location_watcher_policy.observe pol (fun ps -> log := !log @ [String.concat "," ps]) in
  let undo = ref (fun () -> ()) in
  Plugin_transform.State.batch (fun () ->
    undo := Location_watcher_policy.transform pol (fun e -> e.Location_watcher_policy.add ["1"]);
    !undo ());
  p "loc-batch-dispose" (String.concat ";" !log ^ " cur=" ^ String.concat "," (Location_watcher_policy.current pol));
  (try ignore (Location_watcher_policy.transform pol (fun _ -> failwith "boom"))
   with Failure m -> p "loc-raise" m);
  p "loc-raise-log" (String.concat ";" !log);
  p "loc-raise-current" (try String.concat "," (Location_watcher_policy.current pol)
    with Failure m -> "exn:" ^ m)
