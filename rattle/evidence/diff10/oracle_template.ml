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
@@BODY@@
  handoff_scenario ();
  ensure_scenario ();
  command_scenario ();
  location_scenario ();
  state_scenario ();
  ()
