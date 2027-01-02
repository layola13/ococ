(* Differential driver, slice 23: tui_slash /
   background_jobs / debug_log (full modules). Generated
   by gen_drivers.py from the *_oracle.inc fragments;
   scenario-for-scenario mirror of src/main23.rt.
   Fixture /tmp/xhj_rattle23_fix reset by run_diff23.sh
   before each side. Oracle substitutes: tui_input.ml is
   the verbatim lib/tui_input.ml 61-91 subset extract;
   other .ml copied verbatim from cat-sla/lib. *)
let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b
let p l s = Printf.printf "%s %s\n" l (hex s)
let pi l i = Printf.printf "%s %d\n" l i
let pb l b = Printf.printf "%s %b\n" l b

(* Slice23 scenario fragment: tui_slash. Spliced into
   oracle_main23.ml after p/pi/pb helpers (p label string prints
   hex). Mirror of tui_slash_rattle.inc; entry ts_run. *)

let ts_opt = function None -> "N:" | Some s -> "S:" ^ s
let ts_bool b = if b then "1" else "0"

let ts_ctx = function
  | Tui_slash.App -> "App"
  | Tui_slash.Prompt -> "Prompt"
  | Tui_slash.Session -> "Session"
  | Tui_slash.Feature -> "Feature"

let ts_kind = function
  | Tui_input.OFile -> "OFile"
  | Tui_input.OAgent -> "OAgent"
  | Tui_input.OSkill -> "OSkill"
  | Tui_input.OReference -> "OReference"
  | Tui_input.OCommand -> "OCommand"

let ts_cmd_line (c : Tui_slash.command) =
  String.concat "|"
    [
      c.id; c.title; ts_opt c.description; c.group; c.name;
      String.concat "," c.aliases; ts_bool c.arguments;
      ts_ctx c.context; ts_bool c.conditional;
    ]

let ts_opt_line (o : Tui_input.completion_option) =
  String.concat "|"
    [
      o.display; o.value; ts_opt o.description; ts_kind o.kind;
      ts_bool o.is_directory; String.concat "," o.aliases;
      ts_bool o.queueable; ts_bool o.takes_arguments;
      ts_opt o.command_id;
    ]

let ts_dump_options ts_label ts_opts =
  pi (ts_label ^ ".count") (List.length ts_opts);
  List.iteri
    (fun ts_i ts_o ->
      p (ts_label ^ "." ^ string_of_int ts_i) (ts_opt_line ts_o))
    ts_opts

let ts_dump_mini ts_label ts_opts =
  pi (ts_label ^ ".count") (List.length ts_opts);
  List.iteri
    (fun ts_i (ts_o : Tui_slash.mini_option) ->
      p
        (ts_label ^ "." ^ string_of_int ts_i)
        (String.concat "|"
           [ ts_o.mini_name; ts_o.mini_display; ts_o.mini_description ]))
    ts_opts

let ts_srv ts_name ts_desc : Tui_slash.server_command =
  { server_name = ts_name; server_description = ts_desc }

let ts_plug ts_id ts_name ts_aliases ts_desc ts_args :
    Tui_slash.plugin_command =
  {
    plugin_id = ts_id;
    plugin_name = ts_name;
    plugin_aliases = ts_aliases;
    plugin_description = ts_desc;
    plugin_arguments = ts_args;
  }

let ts_run () =
  pi "ts.reg.count" (List.length Tui_slash.registry);
  List.iteri
    (fun ts_i ts_c ->
      p ("ts.reg." ^ string_of_int ts_i) (ts_cmd_line ts_c))
    Tui_slash.registry;
  let ts_names =
    [
      "sessions"; "resume"; "continue"; "session"; "new"; "clear";
      "open"; "projects"; "project"; "models"; "model"; "agents";
      "agent"; "usage"; "mcps"; "variants"; "thinking"; "effort";
      "connect"; "login"; "auth"; "highlights"; "settings"; "status";
      "update"; "pair"; "web"; "restart"; "reload"; "debug"; "themes";
      "theme"; "help"; "exit"; "quit"; "q"; "cd"; "editor"; "skills";
      "worktrees"; "worktree"; "rename"; "timeline"; "find"; "fork";
      "compact"; "undo"; "redo"; "copy"; "export"; "terminal"; "btw";
      "diff"; "plugins"; "stats"; ""; "New"; "NEW"; "Sessions";
      "SESSION"; "Model"; "MODEL"; "Q"; "Quit"; "EXIT"; "/new";
      " new"; "new "; "new\t"; "unknown"; "fmt"; "form"; "permission";
      "goal"; "automation"; "review"; "init"; "mcp"; "variant";
      "setting"; "stat"; "plugin"; "new\x00"; "\xffnew"; "n\xc3\xa9w";
    ]
  in
  List.iteri
    (fun ts_i ts_n ->
      let ts_found, ts_id, ts_cname, ts_cctx =
        match Tui_slash.resolve ts_n with
        | None -> ("0", "", "", "")
        | Some ts_c -> ("1", ts_c.id, ts_c.name, ts_ctx ts_c.context)
      in
      p
        ("ts.resolve." ^ string_of_int ts_i)
        (String.concat "|"
           [
             ts_n; ts_found; ts_id; ts_cname; ts_cctx;
             ts_bool (Tui_slash.is_slash_name ts_n);
             ts_bool (Tui_slash.is_session_command_name ts_n);
           ]))
    ts_names;
  pi "ts.builtin.count" (List.length Tui_slash.builtin_server_commands);
  List.iteri
    (fun ts_i (ts_n, ts_d) ->
      p ("ts.builtin." ^ string_of_int ts_i) (ts_n ^ "|" ^ ts_d))
    Tui_slash.builtin_server_commands;
  List.iteri
    (fun ts_i ts_n ->
      p
        ("ts.isbuiltin." ^ string_of_int ts_i)
        (ts_n ^ "|"
        ^ ts_bool (Tui_slash.is_builtin_server_command ts_n)))
    [
      "goal"; "automation"; "review"; "init"; "Goal"; "GOAL"; "";
      "/goal"; " goal"; "new"; "goals";
    ];
  p "ts.goalcmd"
    (Tui_slash.goal_server_command.server_name ^ "|"
    ^ ts_opt Tui_slash.goal_server_command.server_description);
  pi "ts.minibuiltin.count" (List.length Tui_slash.mini_builtins);
  List.iteri
    (fun ts_i (ts_n, ts_d) ->
      p ("ts.minibuiltin." ^ string_of_int ts_i) (ts_n ^ "|" ^ ts_d))
    Tui_slash.mini_builtins;
  (* Tui_input completion_option constructor subset *)
  p "ts.ctor.0"
    (ts_opt_line
       (Tui_input.completion_option ~kind:Tui_input.OFile
          ~display:"@x" "x"));
  p "ts.ctor.1"
    (ts_opt_line
       (Tui_input.completion_option ~description:"d"
          ~is_directory:true ~aliases:[ "a1"; "a2" ] ~queueable:true
          ~takes_arguments:true ~command_id:"cid"
          ~kind:Tui_input.OReference ~display:"@y" "y"));
  ts_dump_options "ts.comp.default" (Tui_slash.completion_options ());
  ts_dump_options "ts.comp.nosession"
    (Tui_slash.completion_options ~in_session:false ());
  ts_dump_options "ts.comp.condall"
    (Tui_slash.completion_options ~highlights:true ~update:true
       ~restart:true ());
  ts_dump_options "ts.comp.highlights"
    (Tui_slash.completion_options ~highlights:true ());
  ts_dump_options "ts.comp.update"
    (Tui_slash.completion_options ~update:true ());
  ts_dump_options "ts.comp.restart"
    (Tui_slash.completion_options ~restart:true ());
  ts_dump_options "ts.comp.goaloff"
    (Tui_slash.completion_options ~goal_enabled:false ());
  ts_dump_options "ts.comp.goaloff-nosession"
    (Tui_slash.completion_options ~goal_enabled:false
       ~in_session:false ());
  ts_dump_options "ts.comp.server-override"
    (Tui_slash.completion_options
       ~server:
         [
           ts_srv "goal" None;
           ts_srv "custom" (Some "custom desc");
           ts_srv "goal" (Some "second goal");
           ts_srv "new" (Some "server new dup builtin");
           ts_srv "automation" (Some "custom automation");
           ts_srv "custom" (Some "custom again");
         ]
       ());
  ts_dump_options "ts.comp.server-override-goaloff"
    (Tui_slash.completion_options ~goal_enabled:false
       ~server:[ ts_srv "goal" (Some "my goal") ] ());
  ts_dump_options "ts.comp.plugin-ties"
    (Tui_slash.completion_options
       ~server:
         [ ts_srv "new" (Some "server new"); ts_srv "zeta" None ]
       ~plugin:
         [
           ts_plug "p.new" "new" [] None false;
           ts_plug "p.new2" "new" [ "nn" ] (Some "second plugin new")
             true;
           ts_plug "p.zeta" "zeta" [] (Some "plugin zeta") false;
           ts_plug "p.long" "a" [ "averyverylongaliasname" ] None true;
         ]
       ());
  ts_dump_options "ts.comp.sort-bytes"
    (Tui_slash.completion_options ~goal_enabled:false
       ~in_session:false
       ~server:
         [
           ts_srv "apple" None; ts_srv "Apple" None;
           ts_srv "Zebra" None; ts_srv "0abc" None; ts_srv "_x" None;
           ts_srv "" (Some "empty name"); ts_srv "\xc3\xa9clair" None;
           ts_srv "apple" (Some "apple dup"); ts_srv "app" None;
           ts_srv "apple-pie" None;
         ]
       ());
  ts_dump_mini "ts.mini.default" (Tui_slash.mini_options ());
  ts_dump_mini "ts.mini.mix"
    (Tui_slash.mini_options
       ~server:
         [
           ("editor", "hidden editor", "server");
           ("new", "hidden new", "mcp");
           ("q", "hidden q", "server");
           ("Editor", "case not hidden", "server");
           ("goal", "goal desc", "server");
           ("foo", "foo mcp", "mcp");
           ("foo", "foo plain dup", "server");
           ("foo-bar", "foo-bar desc", "server");
           ("bar", "bar MCP upper", "MCP");
           ("baz", "baz mcp space", "mcp ");
           ("", "empty name", "server");
           ("", "empty mcp", "mcp");
           ("compact", "hidden compact", "server");
           ("exit", "hidden exit", "server");
           ("quit", "hidden quit", "server");
           ("settings", "hidden settings", "server");
           ("Zebra", "zebra", "mcp");
           ("apple", "apple", "server");
         ]
       ())

(* Differential scenario: background_jobs (slice 23).
   Mirror of background_jobs_rattle.inc, line for line.
   Assumes p/pi/pb helpers and Background_jobs + Json
   modules. Global oracle state: bj_reset between groups,
   unique sessions, watch threads driven to exit. *)
let bj_ids bj_jobs =
  match bj_jobs with
  | [] -> "[]"
  | _ -> String.concat "," (List.map (fun bj_j -> bj_j.Background_jobs.id) bj_jobs)
let bj_pairs bj_ps =
  match bj_ps with
  | [] -> "[]"
  | _ -> String.concat ","
           (List.map (fun (bj_t, bj_ti) -> bj_t ^ ":" ^ bj_ti) bj_ps)
let bj_outcome = function
  | Background_jobs.Cancelled_now -> "cancelled_now"
  | Background_jobs.Already_finished -> "already_finished"
  | Background_jobs.Missing -> "missing"
let bj_reset () =
  Background_jobs.clear ();
  Background_jobs.updated_hook := None;
  Background_jobs.notify_hook := None
let bj_wait bj_f =
  let rec bj_go bj_n =
    if bj_f () then true
    else if bj_n <= 0 then false
    else (Thread.delay 0.05; bj_go (bj_n - 1))
  in
  bj_go 60

let bj_probe () =
  p "bj.kind.shell" (Background_jobs.kind_to_string Background_jobs.Shell);
  p "bj.kind.image" (Background_jobs.kind_to_string Background_jobs.Image);
  p "bj.kind.video" (Background_jobs.kind_to_string Background_jobs.Video);
  p "bj.status.running" (Background_jobs.status_to_string Background_jobs.Running);
  p "bj.status.completed" (Background_jobs.status_to_string Background_jobs.Completed);
  p "bj.status.error" (Background_jobs.status_to_string Background_jobs.Error_status);
  p "bj.status.cancelled" (Background_jobs.status_to_string Background_jobs.Cancelled);

  (* register: auto ids, shared counter, explicit no bump *)
  bj_reset ();
  let bj_a = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell () in
  let bj_b = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Image () in
  let bj_c = Background_jobs.register ~session_id:"s2" ~kind:Background_jobs.Video ~id:"mine" () in
  let bj_d = Background_jobs.register ~session_id:"s2" ~kind:Background_jobs.Shell () in
  p "bj.reg.auto1" bj_a.Background_jobs.id;
  p "bj.reg.auto2" bj_b.Background_jobs.id;
  p "bj.reg.explicit" bj_c.Background_jobs.id;
  p "bj.reg.auto3" bj_d.Background_jobs.id;
  pi "bj.reg.counter" !Background_jobs.counter;
  p "bj.reg.status" (Background_jobs.status_to_string bj_a.Background_jobs.status);
  p "bj.reg.body" (Printf.sprintf "[%s]" bj_a.Background_jobs.body);
  pb "bj.reg.quiet" bj_a.Background_jobs.quiet_cancelled;
  pb "bj.reg.claimed" bj_a.Background_jobs.claimed;
  pb "bj.reg.completed-none" (bj_a.Background_jobs.completed_at = None);
  pb "bj.reg.started-pos" (bj_a.Background_jobs.started_at > 0.0);
  pb "bj.reg.command-none" (bj_a.Background_jobs.command = None);
  pb "bj.reg.metadata-empty" (!(bj_a.Background_jobs.notice_metadata) = []);
  p "bj.reg.list-s1" (bj_ids (Background_jobs.list "s1"));
  p "bj.reg.list-s2" (bj_ids (Background_jobs.list "s2"));
  p "bj.reg.list-empty" (bj_ids (Background_jobs.list "nope"));
  pb "bj.reg.find-none" (Background_jobs.find "s1" "nope" = None);
  pb "bj.reg.find-wrong-session" (Background_jobs.find "s2" bj_a.Background_jobs.id = None);

  (* explicit fields + shared notice_metadata *)
  bj_reset ();
  let bj_meta = ref [("truncated", Json.Bool true)] in
  let bj_e = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell
      ~command:"ls -la" ~path:"/tmp/x" ~model:"m1" ~id:"e1"
      ~notice_metadata:bj_meta () in
  let bj_f = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Image
      ~id:"f1" ~notice_metadata:bj_meta () in
  p "bj.fields.command" (Option.value bj_e.Background_jobs.command ~default:"-");
  p "bj.fields.path" (Option.value bj_e.Background_jobs.path ~default:"-");
  p "bj.fields.model" (Option.value bj_e.Background_jobs.model ~default:"-");
  pb "bj.fields.meta-shared"
    (bj_e.Background_jobs.notice_metadata == bj_f.Background_jobs.notice_metadata);
  bj_meta := ("exit", Json.Number "3") :: !bj_meta;
  pi "bj.fields.meta-len" (List.length !(bj_e.Background_jobs.notice_metadata));
  let bj_g = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Video ~id:"g1" () in
  pb "bj.fields.meta-fresh" (not (bj_g.Background_jobs.notice_metadata == bj_meta));

  (* duplicate id replaces across sessions; auto collides *)
  bj_reset ();
  let bj_upd = ref [] in
  Background_jobs.updated_hook :=
    Some (fun bj_j -> bj_upd := bj_j.Background_jobs.id :: !bj_upd);
  let _bj_x1 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"dup" () in
  let _bj_y = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"other" () in
  let bj_x2 = Background_jobs.register ~session_id:"s2" ~kind:Background_jobs.Image ~id:"dup" () in
  p "bj.dup.list-s1" (bj_ids (Background_jobs.list "s1"));
  p "bj.dup.list-s2" (bj_ids (Background_jobs.list "s2"));
  p "bj.dup.all" (bj_ids (Background_jobs.all_jobs ()));
  pb "bj.dup.find-is-new"
    (match Background_jobs.find "s2" "dup" with
     | Some bj_j -> bj_j == bj_x2 | None -> false);
  bj_reset ();
  let bj_coll = Printf.sprintf "job_shell_%d" (!Background_jobs.counter + 1) in
  let _bj_pre = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Video ~id:bj_coll () in
  let bj_auto = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell () in
  p "bj.dup.collide-id" bj_auto.Background_jobs.id;
  p "bj.dup.collide-list" (bj_ids (Background_jobs.list "s1"));
  pb "bj.dup.collide-kind" (bj_auto.Background_jobs.kind = Background_jobs.Shell);

  (* refresh: poll settles / raises / returns Running *)
  bj_reset ();
  let bj_polls = ref 0 in
  let bj_r1 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"r1"
      ~poll:(fun () -> incr bj_polls;
             if !bj_polls < 3 then None
             else Some (Background_jobs.Completed, "done")) () in
  Background_jobs.refresh bj_r1;
  p "bj.refresh.1-status" (Background_jobs.status_to_string bj_r1.Background_jobs.status);
  Background_jobs.refresh bj_r1;
  pi "bj.refresh.polls2" !bj_polls;
  Background_jobs.refresh bj_r1;
  p "bj.refresh.3-status" (Background_jobs.status_to_string bj_r1.Background_jobs.status);
  p "bj.refresh.3-body" bj_r1.Background_jobs.body;
  pb "bj.refresh.completed-some" (bj_r1.Background_jobs.completed_at <> None);
  pb "bj.refresh.completed-ge-started"
    (match bj_r1.Background_jobs.completed_at with
     | Some bj_t -> bj_t >= bj_r1.Background_jobs.started_at | None -> false);
  Background_jobs.refresh bj_r1;
  pi "bj.refresh.no-repoll" !bj_polls;
  let bj_boom = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"boom"
      ~poll:(fun () -> failwith "poll-boom") () in
  Background_jobs.refresh bj_boom;
  p "bj.refresh.exc-status" (Background_jobs.status_to_string bj_boom.Background_jobs.status);
  pb "bj.refresh.exc-completed-none" (bj_boom.Background_jobs.completed_at = None);
  let bj_run_polls = ref 0 in
  let bj_rp = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"rp"
      ~poll:(fun () -> incr bj_run_polls;
             Some (Background_jobs.Running,
                   Printf.sprintf "partial%d" !bj_run_polls)) () in
  bj_upd := [];
  Background_jobs.updated_hook :=
    Some (fun bj_j -> bj_upd := bj_j.Background_jobs.id :: !bj_upd);
  Background_jobs.refresh bj_rp;
  p "bj.refresh.running-status" (Background_jobs.status_to_string bj_rp.Background_jobs.status);
  p "bj.refresh.running-body" bj_rp.Background_jobs.body;
  pb "bj.refresh.running-completed" (bj_rp.Background_jobs.completed_at <> None);
  p "bj.refresh.running-notified" (String.concat "," (List.rev !bj_upd));
  Background_jobs.refresh bj_rp;
  p "bj.refresh.running-body2" bj_rp.Background_jobs.body;
  pi "bj.refresh.running-polls" !bj_run_polls;
  bj_reset ();
  let bj_order = ref [] in
  let bj_mk bj_id = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell
      ~id:bj_id ~poll:(fun () -> bj_order := bj_id :: !bj_order; None) () in
  let _bj_o1 = bj_mk "o1" in
  let _bj_o2 = bj_mk "o2" in
  let _bj_o3 = bj_mk "o3" in
  p "bj.refresh.list-order" (bj_ids (Background_jobs.list "s1"));
  p "bj.refresh.poll-order" (String.concat "," (List.rev !bj_order));
  bj_order := [];
  let _bj_found = Background_jobs.find "s1" "o1" in
  p "bj.refresh.find-poll-order" (String.concat "," (List.rev !bj_order));
  bj_order := [];
  let _bj_missing = Background_jobs.find "s1" "missing" in
  pi "bj.refresh.find-missing-polls" (List.length !bj_order);

  (* settle state machine *)
  bj_reset ();
  bj_upd := [];
  Background_jobs.updated_hook :=
    Some (fun bj_j -> bj_upd := bj_j.Background_jobs.id :: !bj_upd);
  let bj_s1 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"s1" () in
  Background_jobs.settle bj_s1 Background_jobs.Error_status "bad";
  p "bj.settle.status" (Background_jobs.status_to_string bj_s1.Background_jobs.status);
  p "bj.settle.body" bj_s1.Background_jobs.body;
  Background_jobs.settle bj_s1 Background_jobs.Completed "later";
  p "bj.settle.again-status" (Background_jobs.status_to_string bj_s1.Background_jobs.status);
  p "bj.settle.again-body" bj_s1.Background_jobs.body;
  p "bj.settle.notified" (String.concat "," (List.rev !bj_upd));
  let bj_s2 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"s2" () in
  Background_jobs.settle bj_s2 Background_jobs.Running "wip";
  p "bj.settle.running-status" (Background_jobs.status_to_string bj_s2.Background_jobs.status);
  p "bj.settle.running-body" bj_s2.Background_jobs.body;
  pb "bj.settle.running-completed" (bj_s2.Background_jobs.completed_at <> None);
  Background_jobs.settle bj_s2 Background_jobs.Completed "fin";
  p "bj.settle.running-then-done" (Background_jobs.status_to_string bj_s2.Background_jobs.status);
  let bj_s3 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"s3" () in
  Background_jobs.settle bj_s3 Background_jobs.Cancelled "cx";
  pb "bj.settle.cancelled-not-quiet" (not bj_s3.Background_jobs.quiet_cancelled);
  p "bj.settle.claimable" (bj_ids (Background_jobs.claimable "s1"));

  (* cancel outcomes *)
  bj_reset ();
  bj_upd := [];
  Background_jobs.updated_hook :=
    Some (fun bj_j -> bj_upd := bj_j.Background_jobs.id :: !bj_upd);
  let bj_cancels = ref 0 in
  let bj_c1 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"c1"
      ~cancel:(fun () -> incr bj_cancels) () in
  Background_jobs.settle bj_c1 Background_jobs.Running "keepme";
  bj_upd := [];
  p "bj.cancel.outcome" (bj_outcome (Background_jobs.cancel "s1" "c1"));
  pi "bj.cancel.callbacks" !bj_cancels;
  p "bj.cancel.status" (Background_jobs.status_to_string bj_c1.Background_jobs.status);
  pb "bj.cancel.quiet" bj_c1.Background_jobs.quiet_cancelled;
  p "bj.cancel.body-kept" bj_c1.Background_jobs.body;
  pb "bj.cancel.completed" (bj_c1.Background_jobs.completed_at <> None);
  p "bj.cancel.notified" (String.concat "," (List.rev !bj_upd));
  p "bj.cancel.again" (bj_outcome (Background_jobs.cancel "s1" "c1"));
  pi "bj.cancel.callbacks-again" !bj_cancels;
  p "bj.cancel.unknown" (bj_outcome (Background_jobs.cancel "s1" "nope"));
  let bj_c2 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"c2"
      ~cancel:(fun () -> incr bj_cancels) () in
  Background_jobs.settle bj_c2 Background_jobs.Completed "done";
  p "bj.cancel.finished" (bj_outcome (Background_jobs.cancel "s1" "c2"));
  pb "bj.cancel.finished-not-quiet" (not bj_c2.Background_jobs.quiet_cancelled);
  pi "bj.cancel.finished-callbacks" !bj_cancels;
  let bj_c3 = Background_jobs.register ~session_id:"s2" ~kind:Background_jobs.Shell ~id:"c3"
      ~cancel:(fun () -> incr bj_cancels) () in
  p "bj.cancel.wrong-session" (bj_outcome (Background_jobs.cancel "s1" "c3"));
  p "bj.cancel.wrong-session-status" (Background_jobs.status_to_string bj_c3.Background_jobs.status);
  let bj_c4 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"c4"
      ~cancel:(fun () -> failwith "cancel-boom") () in
  p "bj.cancel.raising" (bj_outcome (Background_jobs.cancel "s1" "c4"));
  p "bj.cancel.raising-status" (Background_jobs.status_to_string bj_c4.Background_jobs.status);
  pb "bj.cancel.raising-quiet" bj_c4.Background_jobs.quiet_cancelled;
  let bj_c5cancels = ref 0 in
  let bj_c5 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"c5"
      ~cancel:(fun () -> incr bj_c5cancels)
      ~poll:(fun () -> Some (Background_jobs.Completed, "polled")) () in
  p "bj.cancel.poll-settles-first" (bj_outcome (Background_jobs.cancel "s1" "c5"));
  pi "bj.cancel.poll-settles-callbacks" !bj_c5cancels;
  p "bj.cancel.poll-settles-status" (Background_jobs.status_to_string bj_c5.Background_jobs.status);
  pb "bj.cancel.poll-settles-not-quiet" (not bj_c5.Background_jobs.quiet_cancelled);
  bj_reset ();
  bj_upd := [];
  Background_jobs.updated_hook :=
    Some (fun bj_j -> bj_upd := bj_j.Background_jobs.id :: !bj_upd);
  let bj_c6ref = ref None in
  let bj_c6 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"c6"
      ~cancel:(fun () -> match !bj_c6ref with
        | Some bj_j -> Background_jobs.settle bj_j Background_jobs.Completed "inner"
        | None -> ()) () in
  bj_c6ref := Some bj_c6;
  bj_upd := [];
  p "bj.cancel.reenter-outcome" (bj_outcome (Background_jobs.cancel "s1" "c6"));
  p "bj.cancel.reenter-status" (Background_jobs.status_to_string bj_c6.Background_jobs.status);
  pb "bj.cancel.reenter-quiet" bj_c6.Background_jobs.quiet_cancelled;
  p "bj.cancel.reenter-body" bj_c6.Background_jobs.body;
  p "bj.cancel.reenter-notified" (String.concat "," (List.rev !bj_upd));

  (* claimable / claim *)
  bj_reset ();
  let bj_k1 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"k1" () in
  let _bj_k2 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"k2" () in
  let bj_k3 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"k3" () in
  let _bj_k4 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"k4" () in
  Background_jobs.settle bj_k1 Background_jobs.Completed "1";
  ignore (Background_jobs.cancel "s1" "k2");
  Background_jobs.settle bj_k3 Background_jobs.Error_status "3";
  p "bj.claimable.list" (bj_ids (Background_jobs.claimable "s1"));
  Background_jobs.claim bj_k1;
  p "bj.claimable.after-claim" (bj_ids (Background_jobs.claimable "s1"));
  Background_jobs.claim bj_k1;
  pb "bj.claim.idempotent" bj_k1.Background_jobs.claimed;
  let bj_k5 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"k5" () in
  Background_jobs.claim bj_k5;
  Background_jobs.settle bj_k5 Background_jobs.Completed "5";
  p "bj.claimable.claimed-running" (bj_ids (Background_jobs.claimable "s1"));

  (* updated hook raising swallowed; unset; re-enter *)
  bj_reset ();
  Background_jobs.updated_hook := Some (fun _bj_j -> failwith "hook-boom");
  let bj_h1 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"h1" () in
  p "bj.hook.register-survives" bj_h1.Background_jobs.id;
  Background_jobs.settle bj_h1 Background_jobs.Completed "x";
  p "bj.hook.settle-survives" (Background_jobs.status_to_string bj_h1.Background_jobs.status);
  let bj_h2 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"h2"
      ~poll:(fun () -> Some (Background_jobs.Completed, "p")) () in
  Background_jobs.refresh bj_h2;
  p "bj.hook.refresh-survives" (Background_jobs.status_to_string bj_h2.Background_jobs.status);
  let _bj_h3 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"h3" () in
  p "bj.hook.cancel-survives" (bj_outcome (Background_jobs.cancel "s1" "h3"));
  let _bj_h4 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"h4" () in
  Background_jobs.settle_by_id "h4" Background_jobs.Completed "y";
  p "bj.hook.settle-by-id-survives"
    (match Background_jobs.find "s1" "h4" with
     | Some bj_j -> Background_jobs.status_to_string bj_j.Background_jobs.status
     | None -> "gone");
  bj_reset ();
  bj_upd := [];
  Background_jobs.updated_hook :=
    Some (fun bj_j -> bj_upd := bj_j.Background_jobs.id :: !bj_upd);
  let _bj_u1 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"u1" () in
  Background_jobs.updated_hook := None;
  let _bj_u2 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"u2" () in
  p "bj.hook.unset" (String.concat "," (List.rev !bj_upd));
  bj_reset ();
  let bj_depth = ref 0 in
  Background_jobs.updated_hook := Some (fun bj_j ->
    if bj_j.Background_jobs.id = "outer" && !bj_depth = 0 then begin
      incr bj_depth;
      ignore (Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Image ~id:"inner" ())
    end);
  let _bj_outer = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"outer" () in
  p "bj.hook.reenter-list" (bj_ids (Background_jobs.list "s1"));
  bj_reset ();
  let bj_seen = ref [] in
  Background_jobs.updated_hook := Some (fun bj_j ->
    bj_seen := (bj_j.Background_jobs.id ^ "="
                ^ Background_jobs.status_to_string bj_j.Background_jobs.status
                ^ (if bj_j.Background_jobs.quiet_cancelled then "/quiet" else "")
                ^ (if List.exists (fun bj_x -> bj_x == bj_j)
                      (Background_jobs.list bj_j.Background_jobs.session_id)
                   then "/listed" else "/unlisted")) :: !bj_seen);
  let bj_hv = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"hv" () in
  Background_jobs.settle bj_hv Background_jobs.Completed "x";
  let _bj_hv2 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"hv2" () in
  ignore (Background_jobs.cancel "s1" "hv2");
  p "bj.hook.observes" (String.concat "," (List.rev !bj_seen));

  (* poll re-entering *)
  bj_reset ();
  bj_upd := [];
  Background_jobs.updated_hook :=
    Some (fun bj_j -> bj_upd := bj_j.Background_jobs.id :: !bj_upd);
  let bj_p1ref = ref None in
  let bj_p1 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"p1"
      ~poll:(fun () -> (match !bj_p1ref with
        | Some bj_j -> Background_jobs.settle bj_j Background_jobs.Completed "self"
        | None -> ());
        Some (Background_jobs.Error_status, "poll-result")) () in
  bj_p1ref := Some bj_p1;
  bj_upd := [];
  Background_jobs.refresh bj_p1;
  p "bj.poll.reenter-status" (Background_jobs.status_to_string bj_p1.Background_jobs.status);
  p "bj.poll.reenter-body" bj_p1.Background_jobs.body;
  p "bj.poll.reenter-notified" (String.concat "," (List.rev !bj_upd));
  bj_reset ();
  let bj_p2 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"p2"
      ~poll:(fun () ->
        ignore (Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Image ~id:"p2" ());
        Some (Background_jobs.Completed, "old")) () in
  Background_jobs.refresh bj_p2;
  p "bj.poll.replace-old-status" (Background_jobs.status_to_string bj_p2.Background_jobs.status);
  p "bj.poll.replace-list" (bj_ids (Background_jobs.list "s1"));
  pb "bj.poll.replace-listed-running"
    (match Background_jobs.find "s1" "p2" with
     | Some bj_j -> bj_j.Background_jobs.status = Background_jobs.Running
                    && bj_j != bj_p2
     | None -> false);
  bj_reset ();
  let bj_cleared = ref false in
  let bj_mkc bj_id = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell
      ~id:bj_id
      ~poll:(fun () -> if not !bj_cleared then
               (bj_cleared := true; Background_jobs.clear ());
             Some (Background_jobs.Completed, bj_id)) () in
  let _bj_q1 = bj_mkc "q1" in
  let _bj_q2 = bj_mkc "q2" in
  let bj_qlisted = Background_jobs.list "s1" in
  p "bj.poll.clear-list-result" (bj_ids bj_qlisted);
  p "bj.poll.clear-list-statuses"
    (String.concat ","
       (List.map (fun bj_j -> Background_jobs.status_to_string bj_j.Background_jobs.status)
          bj_qlisted));
  p "bj.poll.clear-registry" (bj_ids (Background_jobs.list "s1"));

  (* clear keeps counter / blocking / hooks *)
  bj_reset ();
  let bj_flag0 = Background_jobs.register_blocking ~session_id:"s1" ~id:"blk0"
      ~type_:"shell" ~title:"t0" in
  bj_upd := [];
  Background_jobs.updated_hook :=
    Some (fun bj_j -> bj_upd := bj_j.Background_jobs.id :: !bj_upd);
  let bj_before = !Background_jobs.counter in
  let _bj_pre2 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell () in
  let bj_old = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"old" () in
  Background_jobs.clear ();
  p "bj.clear.list" (bj_ids (Background_jobs.list "s1"));
  pi "bj.clear.counter-kept" (!Background_jobs.counter - bj_before);
  let bj_post = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell () in
  p "bj.clear.auto-continues" bj_post.Background_jobs.id;
  Background_jobs.settle bj_old Background_jobs.Completed "ghost";
  p "bj.clear.old-settles" (Background_jobs.status_to_string bj_old.Background_jobs.status);
  p "bj.clear.hook-still-fires" (String.concat "," (List.rev !bj_upd));
  p "bj.clear.blocking-survives" (bj_pairs (Background_jobs.background_all "s1"));
  pb "bj.clear.blocking-flag" !bj_flag0;
  Background_jobs.unregister_blocking "blk0";

  (* settle_by_id *)
  bj_reset ();
  bj_upd := [];
  Background_jobs.updated_hook :=
    Some (fun bj_j -> bj_upd := bj_j.Background_jobs.id :: !bj_upd);
  let bj_d1 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"d1" () in
  let bj_d2 = Background_jobs.register ~session_id:"s2" ~kind:Background_jobs.Shell ~id:"d2" () in
  Background_jobs.settle_by_id "d2" Background_jobs.Error_status "e2";
  p "bj.byid.cross-session" (Background_jobs.status_to_string bj_d2.Background_jobs.status);
  Background_jobs.settle_by_id "d2" Background_jobs.Completed "again";
  p "bj.byid.settled-noop" bj_d2.Background_jobs.body;
  Background_jobs.settle_by_id "nope" Background_jobs.Completed "x";
  p "bj.byid.unknown-noop" (Background_jobs.status_to_string bj_d1.Background_jobs.status);
  p "bj.byid.notified" (String.concat "," (List.rev !bj_upd));
  let bj_dpolls = ref 0 in
  let _bj_d3 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"d3"
      ~poll:(fun () -> incr bj_dpolls; Some (Background_jobs.Completed, "p")) () in
  Background_jobs.settle_by_id "d3" Background_jobs.Cancelled "cx";
  pi "bj.byid.no-poll" !bj_dpolls;

  (* all_running / all_jobs *)
  bj_reset ();
  let bj_aorder = ref [] in
  let bj_mka bj_sess bj_id bj_res =
    Background_jobs.register ~session_id:bj_sess ~kind:Background_jobs.Shell ~id:bj_id
      ~poll:(fun () -> bj_aorder := bj_id :: !bj_aorder; bj_res) () in
  let _bj_a1 = bj_mka "s1" "a1" None in
  let _bj_a2 = bj_mka "s2" "a2" (Some (Background_jobs.Completed, "done")) in
  let _bj_a3 = bj_mka "s1" "a3" None in
  let _bj_a4 = bj_mka "s2" "a4" (Some (Background_jobs.Running, "wip")) in
  p "bj.all.running" (bj_ids (Background_jobs.all_running ()));
  p "bj.all.poll-order" (String.concat "," (List.rev !bj_aorder));
  bj_aorder := [];
  p "bj.all.jobs" (bj_ids (Background_jobs.all_jobs ()));
  p "bj.all.jobs-poll-order" (String.concat "," (List.rev !bj_aorder));

  (* cancel_session *)
  bj_reset ();
  let bj_ccancels = ref [] in
  let bj_mkcs bj_sess bj_id =
    Background_jobs.register ~session_id:bj_sess ~kind:Background_jobs.Shell ~id:bj_id
      ~cancel:(fun () -> bj_ccancels := bj_id :: !bj_ccancels) () in
  let bj_v1 = bj_mkcs "s1" "v1" in
  let bj_v2 = bj_mkcs "s1" "v2" in
  let bj_v3 = bj_mkcs "s2" "v3" in
  Background_jobs.settle bj_v2 Background_jobs.Completed "done";
  Background_jobs.cancel_session "s1";
  p "bj.csession.cancel-order" (String.concat "," (List.rev !bj_ccancels));
  pb "bj.csession.v1-quiet" bj_v1.Background_jobs.quiet_cancelled;
  pb "bj.csession.v2-not-quiet" (not bj_v2.Background_jobs.quiet_cancelled);
  p "bj.csession.v3-untouched" (Background_jobs.status_to_string bj_v3.Background_jobs.status);
  Background_jobs.cancel_session "nope";
  p "bj.csession.unknown-noop" (Background_jobs.status_to_string bj_v3.Background_jobs.status);
  bj_reset ();
  let bj_w1 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"w1"
      ~cancel:(fun () ->
        ignore (Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"w2" ())) () in
  Background_jobs.cancel_session "s1";
  pb "bj.csession.w1-quiet" bj_w1.Background_jobs.quiet_cancelled;
  p "bj.csession.new-job-running"
    (match Background_jobs.find "s1" "w2" with
     | Some bj_j -> Background_jobs.status_to_string bj_j.Background_jobs.status
     | None -> "gone");

  (* cancel_any *)
  bj_reset ();
  let bj_n1polls = ref 0 in
  let bj_n1 = Background_jobs.register ~session_id:"s2" ~kind:Background_jobs.Shell ~id:"n1"
      ~poll:(fun () -> incr bj_n1polls; None) () in
  p "bj.cany.outcome" (bj_outcome (Background_jobs.cancel_any "n1"));
  pi "bj.cany.polls" !bj_n1polls;
  pb "bj.cany.quiet" bj_n1.Background_jobs.quiet_cancelled;
  p "bj.cany.unknown" (bj_outcome (Background_jobs.cancel_any "nope"));
  p "bj.cany.finished" (bj_outcome (Background_jobs.cancel_any "n1"));
  let bj_n2polls = ref 0 in
  let bj_n2 = Background_jobs.register ~session_id:"s2" ~kind:Background_jobs.Shell ~id:"n2"
      ~poll:(fun () -> incr bj_n2polls;
             if !bj_n2polls < 2 then None
             else Some (Background_jobs.Completed, "late")) () in
  p "bj.cany.second-poll-outcome" (bj_outcome (Background_jobs.cancel_any "n2"));
  pi "bj.cany.second-poll-count" !bj_n2polls;
  p "bj.cany.second-poll-status" (Background_jobs.status_to_string bj_n2.Background_jobs.status);
  pb "bj.cany.second-poll-not-quiet" (not bj_n2.Background_jobs.quiet_cancelled);

  (* watch: poll settles on 3rd refresh *)
  bj_reset ();
  let bj_notified = ref [] in
  Background_jobs.notify_hook :=
    Some (fun bj_j -> bj_notified := bj_j.Background_jobs.id :: !bj_notified);
  let bj_wpolls = ref 0 in
  let bj_wjob = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"wj"
      ~poll:(fun () -> incr bj_wpolls;
             if !bj_wpolls < 3 then None
             else Some (Background_jobs.Completed, "done")) () in
  Background_jobs.watch bj_wjob;
  pb "bj.watch.notified" (bj_wait (fun () -> !bj_notified <> []));
  p "bj.watch.notified-ids" (String.concat "," (List.rev !bj_notified));
  pb "bj.watch.claimed" bj_wjob.Background_jobs.claimed;
  pi "bj.watch.polls" !bj_wpolls;
  p "bj.watch.claimable-after" (bj_ids (Background_jobs.claimable "s1"));
  Thread.delay 0.45;
  pi "bj.watch.no-extra-polls" !bj_wpolls;
  pi "bj.watch.notify-once" (List.length !bj_notified);
  bj_reset ();
  bj_notified := [];
  Background_jobs.notify_hook :=
    Some (fun bj_j -> bj_notified := bj_j.Background_jobs.id :: !bj_notified);
  let bj_w2 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"w2" () in
  Background_jobs.settle bj_w2 Background_jobs.Error_status "e";
  Background_jobs.watch bj_w2;
  pb "bj.watch.settled-notified" (bj_wait (fun () -> !bj_notified <> []));
  pb "bj.watch.settled-claimed" bj_w2.Background_jobs.claimed;
  bj_reset ();
  bj_notified := [];
  Background_jobs.notify_hook :=
    Some (fun bj_j -> bj_notified := bj_j.Background_jobs.id :: !bj_notified);
  let bj_w3 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"w3" () in
  ignore (Background_jobs.cancel "s1" "w3");
  Background_jobs.watch bj_w3;
  Thread.delay 0.3;
  pb "bj.watch.quiet-finished" true;
  pi "bj.watch.quiet-notify-count" (List.length !bj_notified);
  pb "bj.watch.quiet-not-claimed" (not bj_w3.Background_jobs.claimed);
  bj_reset ();
  bj_notified := [];
  Background_jobs.notify_hook :=
    Some (fun bj_j -> bj_notified := bj_j.Background_jobs.id :: !bj_notified);
  let bj_w4 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"w4" () in
  Background_jobs.settle bj_w4 Background_jobs.Completed "x";
  Background_jobs.claim bj_w4;
  Background_jobs.watch bj_w4;
  Thread.delay 0.3;
  pb "bj.watch.claimed-finished" true;
  pi "bj.watch.claimed-notify-count" (List.length !bj_notified);
  bj_reset ();
  let bj_w5 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"w5" () in
  Background_jobs.watch bj_w5;
  Background_jobs.settle_by_id "w5" Background_jobs.Completed "x";
  pb "bj.watch.no-hook-claims" (bj_wait (fun () -> bj_w5.Background_jobs.claimed));
  bj_reset ();
  Background_jobs.notify_hook := Some (fun _bj_j -> failwith "notify-boom");
  let bj_w6 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"w6" () in
  Background_jobs.watch bj_w6;
  Background_jobs.settle bj_w6 Background_jobs.Completed "x";
  pb "bj.watch.raising-hook-claims" (bj_wait (fun () -> bj_w6.Background_jobs.claimed));
  Thread.delay 0.3;
  pb "bj.watch.raising-hook-still-claimed" bj_w6.Background_jobs.claimed;
  bj_reset ();
  bj_notified := [];
  Background_jobs.notify_hook :=
    Some (fun bj_j -> bj_notified := bj_j.Background_jobs.id :: !bj_notified);
  let bj_w7 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"w7" () in
  Background_jobs.watch bj_w7;
  Background_jobs.watch bj_w7;
  Background_jobs.settle bj_w7 Background_jobs.Completed "x";
  pb "bj.watch.two-notified" (bj_wait (fun () -> !bj_notified <> []));
  Thread.delay 0.45;
  pi "bj.watch.two-notify-count" (List.length !bj_notified);
  bj_reset ();
  bj_notified := [];
  Background_jobs.notify_hook :=
    Some (fun bj_j -> bj_notified := bj_j.Background_jobs.id :: !bj_notified);
  let bj_w8 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"w8" () in
  Background_jobs.watch bj_w8;
  Background_jobs.clear ();
  Background_jobs.settle bj_w8 Background_jobs.Completed "x";
  pb "bj.watch.after-clear-notified" (bj_wait (fun () -> !bj_notified <> []));
  bj_reset ();
  bj_notified := [];
  Background_jobs.notify_hook :=
    Some (fun bj_j -> bj_notified := bj_j.Background_jobs.id :: !bj_notified);
  let bj_w9polls = ref 0 in
  let bj_w9 = Background_jobs.register ~session_id:"s1" ~kind:Background_jobs.Shell ~id:"w9"
      ~poll:(fun () -> incr bj_w9polls;
             if !bj_w9polls < 2 then failwith "wp"
             else Some (Background_jobs.Completed, "ok")) () in
  Background_jobs.watch bj_w9;
  pb "bj.watch.poll-raise-notified" (bj_wait (fun () -> !bj_notified <> []));
  pi "bj.watch.poll-raise-polls" !bj_w9polls;

  (* blocking *)
  bj_reset ();
  let bj_bflag1 = Background_jobs.register_blocking ~session_id:"s1" ~id:"b1"
      ~type_:"shell" ~title:"build" in
  let bj_bflag2 = Background_jobs.register_blocking ~session_id:"s1" ~id:"b2"
      ~type_:"codemode" ~title:"" in
  let bj_bflag3 = Background_jobs.register_blocking ~session_id:"s2" ~id:"b3"
      ~type_:"shell" ~title:"other" in
  pb "bj.blocking.flags-false" (not !bj_bflag1 && not !bj_bflag2 && not !bj_bflag3);
  p "bj.blocking.background-all" (bj_pairs (Background_jobs.background_all "s1"));
  pb "bj.blocking.flags-set" (!bj_bflag1 && !bj_bflag2 && not !bj_bflag3);
  p "bj.blocking.background-again" (bj_pairs (Background_jobs.background_all "s1"));
  p "bj.blocking.background-unknown" (bj_pairs (Background_jobs.background_all "nope"));
  p "bj.blocking.raw-order"
    (String.concat ","
       (List.map (fun bj_b -> bj_b.Background_jobs.b_id) !Background_jobs.blocking_entries));
  Background_jobs.unregister_blocking "b3";
  p "bj.blocking.after-unregister" (bj_pairs (Background_jobs.background_all "s2"));
  pb "bj.blocking.unregistered-flag" (not !bj_bflag3);
  Background_jobs.unregister_blocking "b1";
  Background_jobs.unregister_blocking "b2";
  let bj_oflag = Background_jobs.register_blocking ~session_id:"s1" ~id:"bx"
      ~type_:"shell" ~title:"old" in
  let _bj_bflag4 = Background_jobs.register_blocking ~session_id:"s1" ~id:"b4"
      ~type_:"shell" ~title:"four" in
  let bj_nflag = Background_jobs.register_blocking ~session_id:"s1" ~id:"bx"
      ~type_:"image" ~title:"new" in
  p "bj.blocking.reregister-order" (bj_pairs (Background_jobs.background_all "s1"));
  pb "bj.blocking.old-flag-orphan" (not !bj_oflag);
  pb "bj.blocking.new-flag-set" !bj_nflag;
  Background_jobs.unregister_blocking "bx";
  Background_jobs.unregister_blocking "b4";
  let bj_xflag1 = Background_jobs.register_blocking ~session_id:"s1" ~id:"shared"
      ~type_:"shell" ~title:"one" in
  let _bj_xflag2 = Background_jobs.register_blocking ~session_id:"s2" ~id:"shared"
      ~type_:"shell" ~title:"two" in
  p "bj.blocking.cross-session-s1" (bj_pairs (Background_jobs.background_all "s1"));
  p "bj.blocking.cross-session-s2" (bj_pairs (Background_jobs.background_all "s2"));
  pb "bj.blocking.cross-old-orphan" (not !bj_xflag1);
  Background_jobs.unregister_blocking "shared";
  let _bj_rf1 = Background_jobs.register_blocking ~session_id:"s1" ~id:"rf1"
      ~type_:"shell" ~title:"1" in
  let _bj_rf2 = Background_jobs.register_blocking ~session_id:"s2" ~id:"rf2"
      ~type_:"shell" ~title:"2" in
  let _bj_rf3 = Background_jobs.register_blocking ~session_id:"s1" ~id:"rf3"
      ~type_:"shell" ~title:"3" in
  p "bj.blocking.reshuffle-before"
    (String.concat ","
       (List.map (fun bj_b -> bj_b.Background_jobs.b_id) !Background_jobs.blocking_entries));
  p "bj.blocking.reshuffle-return" (bj_pairs (Background_jobs.background_all "s1"));
  p "bj.blocking.reshuffle-after"
    (String.concat ","
       (List.map (fun bj_b -> bj_b.Background_jobs.b_id) !Background_jobs.blocking_entries));
  Background_jobs.unregister_blocking "rf1";
  Background_jobs.unregister_blocking "rf2";
  Background_jobs.unregister_blocking "rf3";

  p "bj.synthetic.empty" (Background_jobs.background_synthetic_text []);
  p "bj.synthetic.two"
    (Background_jobs.background_synthetic_text
       [("shell", "build"); ("codemode", "b2")]);

  (* blocking_hint: oracle sleeps, rattle advances fake clock *)
  bj_reset ();
  let _bj_hflag1 = Background_jobs.register_blocking ~session_id:"bjhint" ~id:"hb1"
      ~type_:"shell" ~title:"t" in
  pb "bj.hint.young-none" (Background_jobs.blocking_hint "bjhint" = None);
  Thread.delay 2.9;
  pb "bj.hint.under-3-none" (Background_jobs.blocking_hint "bjhint" = None);
  Thread.delay 0.2;
  p "bj.hint.at-3" (Option.value (Background_jobs.blocking_hint "bjhint") ~default:"-");
  let _bj_hflag2 = Background_jobs.register_blocking ~session_id:"bjhint" ~id:"hb2"
      ~type_:"shell" ~title:"t" in
  Thread.delay 3.1;
  p "bj.hint.newest-first" (Option.value (Background_jobs.blocking_hint "bjhint") ~default:"-");
  let _bj_hflag3 = Background_jobs.register_blocking ~session_id:"bjhint" ~id:"hb3"
      ~type_:"shell" ~title:"t" in
  p "bj.hint.young-newest-skipped"
    (Option.value (Background_jobs.blocking_hint "bjhint") ~default:"-");
  ignore (Background_jobs.background_all "bjhint");
  pb "bj.hint.flagged-none" (Background_jobs.blocking_hint "bjhint" = None);
  pb "bj.hint.other-session-none" (Background_jobs.blocking_hint "s2" = None);
  Background_jobs.unregister_blocking "hb1";
  Background_jobs.unregister_blocking "hb2";
  Background_jobs.unregister_blocking "hb3";

  bj_reset ();
  p "bj.done" "ok"

(* Differential scenario: debug_log (full module).
   Mirror of diff23/debug_log_rattle.inc, same labels in
   the same order. Assumes p/pi/pb helpers. Fixture
   /tmp/xhj_rattle23_fix reset by the run script before
   each side; real FS here, env pinned with Unix.putenv
   (unset cases first: putenv cannot unset). Timestamp,
   pid, clock, exe and osrelease are masked or bracket-
   checked; stderr is captured via dup2 so the merged
   output stays comparable. Entry: dl_probe. *)
let dl_fix = "/tmp/xhj_rattle23_fix"
let dl_mask_digits s =
  let b = Buffer.create (String.length s) in
  let in_digits = ref false in
  String.iter (fun c ->
    if c >= '0' && c <= '9' then begin
      if not !in_digits then Buffer.add_char b '#';
      in_digits := true
    end else begin
      Buffer.add_char b c; in_digits := false
    end) s;
  Buffer.contents b
let dl_find s needle =
  let n = String.length s and m = String.length needle in
  let rec go i =
    if i + m > n then None
    else if String.sub s i m = needle then Some i
    else go (i + 1) in
  go 0
let dl_norm_line s =
  let rest =
    if String.length s > 12 && s.[2] = ':' && s.[5] = ':'
       && s.[8] = '.' && s.[12] = ' '
    then String.sub s 13 (String.length s - 13) else s in
  if String.length rest >= 26
     && String.sub rest 0 26 = "debug log started version="
  then (match dl_find rest " exe=" with
        | Some i -> String.sub rest 0 i | None -> rest)
  else if String.length rest >= 8 && String.sub rest 0 8 = "os_type="
  then (match dl_find rest " wsl=" with
        | Some i -> "os" ^ String.sub rest i (String.length rest - i)
        | None -> rest)
  else rest
let dl_read_all path =
  let ic = open_in_bin path in
  let b = Buffer.create 256 in
  (try while true do Buffer.add_channel b ic 4096 done
   with End_of_file -> ());
  close_in ic; Buffer.contents b
let dl_lines content =
  match List.rev (String.split_on_char '\n' content) with
  | "" :: rest -> List.rev rest
  | ls -> ls
let dl_show_lines prefix content =
  List.iteri (fun i l ->
    p (Printf.sprintf "%s-line%d" prefix i) (dl_norm_line l))
    (dl_lines content)
let dl_show_last3 prefix content =
  let ls = dl_lines content in
  let n = List.length ls in
  List.iteri (fun i l ->
    p (Printf.sprintf "%s-last%d" prefix i) (dl_norm_line l))
    (List.filteri (fun i _ -> i >= n - 3) ls)
let dl_capture_stderr f =
  flush stderr;
  let saved = Unix.dup Unix.stderr in
  let cap = dl_fix ^ "/stderr.cap" in
  let fd = Unix.openfile cap [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC] 0o600 in
  Unix.dup2 fd Unix.stderr; Unix.close fd;
  f ();
  flush stderr;
  Unix.dup2 saved Unix.stderr; Unix.close saved;
  dl_read_all cap
let dl_path () =
  match Debug_log.path () with Some p -> p | None -> "<none>"

let dl_probe () =
  ignore (Sys.command ("mkdir -p " ^ dl_fix));
  pb "dl.env-unset" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" "1"; pb "dl.env-1" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" "true"; pb "dl.env-true" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" "TRUE"; pb "dl.env-TRUE" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" "yes"; pb "dl.env-yes" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" "True"; pb "dl.env-True" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" "YES"; pb "dl.env-YES" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" "0"; pb "dl.env-0" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" ""; pb "dl.env-empty" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" " 1"; pb "dl.env-space1" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" "1 "; pb "dl.env-trail1" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" "on"; pb "dl.env-on" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" "0";
  List.iter (fun (l, a) -> pb ("dl.args-" ^ l) (Debug_log.args_enabled a)) [
    ("empty", []);
    ("pair-debug", ["--log-level"; "debug"]);
    ("pair-all", ["--log-level"; "all"]);
    ("pair-trace", ["--log-level"; "trace"]);
    ("pair-DEBUG", ["--log-level"; "DEBUG"]);
    ("pair-Debug", ["--log-level"; "Debug"]);
    ("pair-info", ["--log-level"; "info"]);
    ("pair-warn", ["--log-level"; "warn"]);
    ("pair-error", ["--log-level"; "error"]);
    ("pair-off", ["--log-level"; "off"]);
    ("pair-empty", ["--log-level"; ""]);
    ("pair-space", ["--log-level"; " debug"]);
    ("pair-trail", ["--log-level"; "debug "]);
    ("pair-alone", ["--log-level"]);
    ("pair-later", ["serve"; "--port"; "1"; "--log-level"; "debug"]);
    ("first-wins-off", ["--log-level"; "info"; "--log-level"; "debug"]);
    ("first-wins-on", ["--log-level"; "debug"; "--log-level"; "info"]);
    ("eq-debug", ["--log-level=debug"]);
    ("eq-all", ["--log-level=all"]);
    ("eq-trace", ["--log-level=trace"]);
    ("eq-ALL", ["--log-level=ALL"]);
    ("eq-info", ["--log-level=info"]);
    ("eq-empty", ["--log-level="]);
    ("eq-empty-then-debug", ["--log-level="; "--log-level=debug"]);
    ("eq-double", ["--log-level==debug"]);
    ("eq-space", ["--log-level= debug"]);
    ("eq-trail", ["--log-level=debug "]);
    ("eq-first-wins-off", ["--log-level=info"; "--log-level=debug"]);
    ("eq-then-pair-off", ["--log-level=info"; "--log-level"; "debug"]);
    ("pair-then-eq-off", ["--log-level"; "info"; "--log-level=debug"]);
    ("upper-flag", ["--LOG-LEVEL=debug"]);
    ("upper-flag-pair", ["--LOG-LEVEL"; "debug"]);
    ("single-dash", ["-log-level=debug"]);
    ("bare-debug", ["debug"]);
    ("debug-flag", ["--debug"]);
    ("log-level-prefix", ["--log-levelx=debug"]);
    ("value-is-flag", ["--log-level"; "--log-level=debug"]);
    ("eq-in-value", ["--log-level=debug=1"]);
  ];
  List.iter (fun (l, s) -> p ("dl.redact-" ^ l) (Debug_log.redact s)) [
    ("plain", "hello world, nothing here");
    ("empty", "");
    ("bearer", "Authorization: Bearer abc123XYZ");
    ("bearer-lower", "bearer abc123");
    ("bearer-upper", "BEARER abc123");
    ("bearer-tab", "bearer\tabc123");
    ("bearer-nospace", "Bearerabc123");
    ("bearer-end", "bearer ");
    ("bearer-punct", "bearer !abc");
    ("bearer-two-spaces", "bearer  abc");
    ("sk", "key is sk-abc123DEF456 end");
    ("sk-upper", "SK-ABC123");
    ("sk-underscore", "sk_live_abc123");
    ("sk-empty", "sk- end");
    ("sk-at", "sk-abc@def.example");
    ("sk-tokenchars", "sk-a/b+c=d~e.f_g-h end");
    ("sk-colon", "sk-abc:def");
    ("sk-in-word", "ask-foo bar");
    ("ghp", "ghp_abc123");
    ("gho", "gho_abc123");
    ("github-pat", "github_pat_abc123");
    ("xoxb", "xoxb-123-abc");
    ("xoxp", "xoxp-123-abc");
    ("akia", "AKIAIOSFODNN7EXAMPLE");
    ("akia-lower", "akia1234");
    ("akia-in-word", "xakia1234");
    ("url-creds", "https://user:pass123@example.com/path?x=1");
    ("url-token-q", "https://example.com/?token=abc123&y=2");
    ("kv-token", "token=abc123");
    ("kv-token-space", "token = abc123 done");
    ("kv-token-colon", "token: abc123");
    ("kv-token-quoted", "\"token\": \"abc123\"");
    ("kv-token-squote", "token='abc123'");
    ("kv-TOKEN", "TOKEN=abc123");
    ("kv-api-key", "api_key=abc123");
    ("kv-api-dash", "api-key: abc123");
    ("kv-apikey", "apikey=abc123");
    ("kv-x-api-key", "x-api-key: abc123");
    ("kv-access", "access_token=abc123");
    ("kv-refresh", "refresh_token=abc123");
    ("kv-secret", "secret=abc123");
    ("kv-password", "password=hunter2");
    ("kv-authorization-raw", "authorization: abc123");
    ("kv-in-word", "mytoken=abc123");
    ("kv-tokenize", "tokenize=abc123");
    ("kv-tokenize-space", "tokenize abc");
    ("kv-no-value-end", "token:");
    ("kv-no-value-punct", "token: !abc");
    ("kv-seps-only", "token := \"' abc");
    ("kv-tab-sep", "token\t=\tabc");
    ("kv-value-tokenchars", "token=a/b+c=d~e.f_g-h rest");
    ("kv-value-at", "token=abc@def");
    ("kv-overlap", "token=secret=abc123");
    ("kv-two", "token=aaa secret=bbb");
    ("auth-basic", "authorization: Basic dXNlcjpwYXNz");
    ("auth-basic-lower", "authorization: basic abc123");
    ("auth-bearer-tab", "authorization: Bearer\tabc123");
    ("auth-bearer-multispace", "authorization: Bearer   abc123 x");
    ("auth-bearer-noval", "authorization: Bearer ");
    ("auth-bearer-punct", "authorization: Bearer !x");
    ("auth-bearer-attached", "authorization: Bearerabc123");
    ("auth-bearer-colon", "authorization: Bearer: abc123");
    ("auth-bearer-end", "authorization: Bearer");
    ("token-bearer", "token: Bearer abc123");
    ("password-basic", "password: basic abc123");
    ("auth-digest", "authorization: Digest username=\"u\", response=\"deadbeef\", uri=\"/x\"");
    ("auth-digest-nl", "authorization: Digest username=\"u\", response=\"deadbeef\"\nnext line token=zzz");
    ("auth-digest-noval", "authorization: Digest ");
    ("auth-digest-attached", "authorization: Digestabc");
    ("digest-bare", "Digest username=\"u\"");
    ("prefix-in-value", "token=sk-abc123");
    ("key-after-prefix-skip", "sk-abc token=zzz");
    ("newline-plain", "line1\nline2 token=abc\nline3");
    ("nul", "a\x00token=abc\x00b");
    ("utf8", "caf\xc3\xa9 token=abc \xe2\x82\xac");
    ("percent", "token=abc%20def");
    ("semicolon", "token=abc; other=1");
    ("comma", "token=abc,other");
    ("hash", "token=abc#frag");
    ("question", "token=abc?x");
    ("amp", "token=abc&x=1");
    ("bracket", "[token=abc]");
    ("secretary", "secretary=abc");
    ("passwords", "passwords=abc");
    ("authorizations", "authorizations: Bearer abc");
  ];
  p "dl.trunc-short" (Debug_log.truncate "abc");
  pi "dl.trunc-len500" (String.length (Debug_log.truncate (String.make 500 'a')));
  pi "dl.trunc-len501" (String.length (Debug_log.truncate (String.make 501 'a')));
  p "dl.trunc-tail501" (String.sub (Debug_log.truncate (String.make 501 'a')) 495 19);
  p "dl.trunc-max0" (Debug_log.truncate ~max:0 "abc");
  p "dl.trunc-max0-empty" (Debug_log.truncate ~max:0 "");
  p "dl.trunc-max3" (Debug_log.truncate ~max:3 "abcdef");
  (match Debug_log.truncate ~max:(-1) "abc" with
   | s -> p "dl.trunc-neg" s
   | exception Invalid_argument m -> p "dl.trunc-neg" m);
  (match Debug_log.truncate ~max:(-1) "" with
   | s -> p "dl.trunc-neg-empty" s
   | exception Invalid_argument m -> p "dl.trunc-neg-empty" m);
  List.iter (fun (l, h, n) -> pb ("dl.ci-" ^ l) (Debug_log.contains_ci h n)) [
    ("hit", "Hello World", "world");
    ("hit-upper-needle", "hello", "HELLO");
    ("miss", "hello", "z");
    ("empty-needle", "hello", "");
    ("empty-both", "", "");
    ("empty-hay", "", "x");
    ("longer", "ab", "abc");
    ("exact", "AbC", "aBc");
    ("substr-end", "xxMicrosoft", "microsoft");
    ("wsl", "5.15.0-microsoft-standard-WSL2", "wsl");
    ("nonascii", "caf\xc3\x89", "\xc3\xa9");
  ];
  let dl_fmt_ts t =
    Printf.sprintf "%04d%02d%02d-%02d%02d%02d" (t.Unix.tm_year + 1900)
      (t.Unix.tm_mon + 1) t.Unix.tm_mday t.Unix.tm_hour t.Unix.tm_min
      t.Unix.tm_sec in
  let dl_t0 = Unix.gettimeofday () in
  let dl_ts = Debug_log.timestamp () in
  let dl_t1 = Unix.gettimeofday () in
  p "dl.ts-masked" (dl_mask_digits dl_ts);
  pi "dl.ts-len" (String.length dl_ts);
  pb "dl.ts-exact" (dl_ts = dl_fmt_ts (Unix.localtime dl_t0)
                    || dl_ts = dl_fmt_ts (Unix.localtime dl_t1));
  let dl_fmt_clock now =
    let t = Unix.localtime now in
    Printf.sprintf "%02d:%02d:%02d.%03d" t.Unix.tm_hour t.Unix.tm_min
      t.Unix.tm_sec (int_of_float ((now -. floor now) *. 1000.)) in
  let dl_c0 = Unix.gettimeofday () in
  let dl_ck = Debug_log.clock () in
  let dl_c1 = Unix.gettimeofday () in
  p "dl.clock-masked" (dl_mask_digits dl_ck);
  pi "dl.clock-len" (String.length dl_ck);
  let rec dl_candidates now acc =
    if now > dl_c1 +. 0.001 then acc
    else dl_candidates (now +. 0.001) (dl_fmt_clock now :: acc) in
  pb "dl.clock-exact" (List.mem dl_ck (dl_candidates dl_c0 []));
  (* state machine: off *)
  Unix.putenv "XDG_DATA_HOME" (dl_fix ^ "/data1");
  Debug_log.reset_for_test ();
  pb "dl.off-unset-enabled" (Debug_log.enabled ());
  pb "dl.off-unset-path-none" (Debug_log.path () = None);
  Debug_log.log "before init off";
  let dl_err = dl_capture_stderr (fun () ->
    Debug_log.init ~args:[] ~version:"9.9" ()) in
  p "dl.off-stderr" (dl_mask_digits dl_err);
  pb "dl.off-enabled" (Debug_log.enabled ());
  pb "dl.off-path-none" (Debug_log.path () = None);
  Debug_log.log "after off";
  let dl_err = dl_capture_stderr (fun () ->
    Debug_log.init ~args:["--log-level"; "debug"] ()) in
  p "dl.off-idempotent-stderr" (dl_mask_digits dl_err);
  pb "dl.off-idempotent-enabled" (Debug_log.enabled ());
  Debug_log.ensure ();
  pb "dl.off-ensure-enabled" (Debug_log.enabled ());
  pb "dl.off-no-dir" (not (Sys.file_exists (dl_fix ^ "/data1")));
  (* args-only on: no announce *)
  Debug_log.reset_for_test ();
  let dl_err = dl_capture_stderr (fun () ->
    Debug_log.init ~args:["--log-level"; "debug"] ~version:"1.2.3" ()) in
  p "dl.args-on-stderr" (dl_mask_digits dl_err);
  pb "dl.args-on-enabled" (Debug_log.enabled ());
  let dl_path1 = dl_path () in
  p "dl.args-on-path" (dl_mask_digits dl_path1);
  pb "dl.args-on-path-dir"
    (Filename.dirname dl_path1 = dl_fix ^ "/data1/opencode/log");
  pb "dl.args-on-path-pid" (Filename.check_suffix dl_path1
    (Printf.sprintf "-%d.log" (Unix.getpid ())));
  pb "dl.args-on-file-mode"
    ((Unix.stat dl_path1).Unix.st_perm land 0o777 = 0o600);
  pb "dl.args-on-dir-mode"
    (let m = (Unix.stat (Filename.dirname dl_path1)).Unix.st_perm land 0o777 in
     m = 0o755 || m = 0o750);
  dl_show_lines "dl.args-on" (dl_read_all dl_path1);
  pi "dl.args-on-lines" (List.length (dl_lines (dl_read_all dl_path1)));
  Debug_log.log "hello token=abc123 world";
  Debug_log.logf "fmt %s %d" "x" 42;
  Debug_log.log "multi\nline secret=zzz end";
  Debug_log.log "authorization: Digest username=\"u\", response=\"deadbeef\"\nafter digest";
  dl_show_lines "dl.args-on-all" (dl_read_all dl_path1);
  pi "dl.args-on-all-lines" (List.length (dl_lines (dl_read_all dl_path1)));
  pb "dl.args-on-exe-present"
    (Debug_log.contains_ci (dl_read_all dl_path1) Sys.executable_name);
  let dl_err = dl_capture_stderr (fun () ->
    Debug_log.init ~args:[] ~version:"x" ()) in
  p "dl.args-on-reinit-stderr" (dl_mask_digits dl_err);
  pb "dl.args-on-reinit-same-path" (Debug_log.path () = Some dl_path1);
  pb "dl.args-on-enabled-env0" (Debug_log.enabled ());
  (* env on: announce, default version *)
  Debug_log.reset_for_test ();
  Unix.putenv "OPENCODE_DEBUG_LOG" "1";
  pb "dl.env-on-unset-enabled" (Debug_log.enabled ());
  pb "dl.env-on-unset-path-none" (Debug_log.path () = None);
  let dl_before = Sys.readdir (Filename.dirname dl_path1) in
  Debug_log.log "before init env on";
  pb "dl.env-on-log-before-noop"
    (Sys.readdir (Filename.dirname dl_path1) = dl_before);
  let dl_err = dl_capture_stderr (fun () -> Debug_log.init ()) in
  p "dl.env-on-stderr" (dl_mask_digits dl_err);
  pb "dl.env-on-enabled" (Debug_log.enabled ());
  dl_show_last3 "dl.env-on" (dl_read_all (dl_path ()));
  (* ensure from env only, deep dir *)
  Debug_log.reset_for_test ();
  Unix.putenv "XDG_DATA_HOME" (dl_fix ^ "/deep/a/b");
  let dl_err = dl_capture_stderr (fun () -> Debug_log.ensure ()) in
  p "dl.ensure-stderr" (dl_mask_digits dl_err);
  pb "dl.ensure-enabled" (Debug_log.enabled ());
  p "dl.ensure-path" (dl_mask_digits (dl_path ()));
  pb "dl.ensure-deep-dir"
    (Sys.file_exists (dl_fix ^ "/deep/a/b/opencode/log"));
  Debug_log.reset_for_test ();
  Unix.putenv "OPENCODE_DEBUG_LOG" "0";
  let dl_err = dl_capture_stderr (fun () -> Debug_log.ensure ()) in
  p "dl.ensure-off-stderr" (dl_mask_digits dl_err);
  pb "dl.ensure-off-enabled" (Debug_log.enabled ());
  (* transport header variants *)
  Unix.putenv "OPENCODE_TRANSPORT" "";
  Unix.putenv "OPENCODE_SQREQUEST" "/tmp/sq req";
  Debug_log.reset_for_test ();
  Unix.putenv "OPENCODE_DEBUG_LOG" "yes";
  let dl_err = dl_capture_stderr (fun () ->
    Debug_log.init ~version:"v2" ()) in
  p "dl.transport-stderr" (dl_mask_digits dl_err);
  dl_show_last3 "dl.transport-empty" (dl_read_all (dl_path ()));
  Unix.putenv "OPENCODE_TRANSPORT" "ws";
  Unix.putenv "OPENCODE_SQREQUEST" "";
  Debug_log.reset_for_test ();
  let dl_err = dl_capture_stderr (fun () ->
    Debug_log.init ~version:"v3" ()) in
  p "dl.transport2-stderr" (dl_mask_digits dl_err);
  dl_show_last3 "dl.transport-ws" (dl_read_all (dl_path ()));
  (* open failure: ancestor is a file *)
  let dl_oc = open_out (dl_fix ^ "/blocker") in close_out dl_oc;
  Unix.putenv "XDG_DATA_HOME" (dl_fix ^ "/blocker");
  Debug_log.reset_for_test ();
  Unix.putenv "OPENCODE_DEBUG_LOG" "1";
  let dl_err = dl_capture_stderr (fun () ->
    Debug_log.init ~version:"v4" ()) in
  p "dl.fail-ancestor-stderr" (dl_mask_digits dl_err);
  pb "dl.fail-ancestor-enabled" (Debug_log.enabled ());
  pb "dl.fail-ancestor-path-none" (Debug_log.path () = None);
  let dl_err = dl_capture_stderr (fun () -> Debug_log.init ()) in
  p "dl.fail-ancestor-reinit-stderr" (dl_mask_digits dl_err);
  Debug_log.ensure ();
  pb "dl.fail-ancestor-ensure-enabled" (Debug_log.enabled ());
  Debug_log.log "after fail";
  (* open failure: log dir itself is a file *)
  ignore (Sys.command ("mkdir -p " ^ dl_fix ^ "/data2/opencode"));
  let dl_oc = open_out (dl_fix ^ "/data2/opencode/log") in close_out dl_oc;
  Unix.putenv "XDG_DATA_HOME" (dl_fix ^ "/data2");
  Debug_log.reset_for_test ();
  let dl_err = dl_capture_stderr (fun () -> Debug_log.init ()) in
  p "dl.fail-logfile-stderr" (dl_mask_digits dl_err);
  pb "dl.fail-logfile-enabled" (Debug_log.enabled ());
  (* append across reset *)
  Unix.putenv "XDG_DATA_HOME" (dl_fix ^ "/data3");
  Debug_log.reset_for_test ();
  let dl_err = dl_capture_stderr (fun () ->
    Debug_log.init ~version:"a" ()) in
  p "dl.append-stderr" (dl_mask_digits dl_err);
  let dl_pa = dl_path () in
  Debug_log.log "first";
  Debug_log.reset_for_test ();
  let dl_err = dl_capture_stderr (fun () ->
    Debug_log.init ~version:"b" ()) in
  p "dl.append2-stderr" (dl_mask_digits dl_err);
  pb "dl.append-first-present"
    (Debug_log.contains_ci (dl_read_all dl_pa) " first\n");
  dl_show_last3 "dl.append" (dl_read_all (dl_path ()));
  pb "dl.append-enabled" (Debug_log.enabled ());
  (* os_description env ladder (WSL unset until here) *)
  p "dl.os-unset" (dl_norm_line (Debug_log.os_description ()));
  let dl_read1 path =
    try let ic = open_in path in
        let l = try input_line ic with End_of_file -> "" in
        close_in ic; String.trim l
    with Sys_error _ -> "" in
  pb "dl.os-exact" (Debug_log.os_description () =
    Printf.sprintf "os_type=%s ostype=%s osrelease=%s wsl=false"
      Sys.os_type (dl_read1 "/proc/sys/kernel/ostype")
      (dl_read1 "/proc/sys/kernel/osrelease"));
  Unix.putenv "WSL_INTEROP" "1";
  p "dl.os-interop" (dl_norm_line (Debug_log.os_description ()));
  Unix.putenv "WSL_DISTRO_NAME" "Ubuntu";
  p "dl.os-distro" (dl_norm_line (Debug_log.os_description ()));
  Unix.putenv "WSL_DISTRO_NAME" "";
  p "dl.os-distro-empty" (dl_norm_line (Debug_log.os_description ()));
  (* final init with distro set: header os line *)
  Unix.putenv "WSL_DISTRO_NAME" "Ubuntu";
  Unix.putenv "XDG_DATA_HOME" (dl_fix ^ "/data4");
  Debug_log.reset_for_test ();
  let dl_err = dl_capture_stderr (fun () ->
    Debug_log.init ~version:"v5" ()) in
  p "dl.final-stderr" (dl_mask_digits dl_err);
  dl_show_last3 "dl.final" (dl_read_all (dl_path ()));
  (* reset idempotence *)
  Debug_log.reset_for_test ();
  Debug_log.reset_for_test ();
  pb "dl.reset-enabled-env1" (Debug_log.enabled ());
  pb "dl.reset-path-none" (Debug_log.path () = None);
  Unix.putenv "OPENCODE_DEBUG_LOG" "0";
  pb "dl.reset-enabled-env0" (Debug_log.enabled ())

let () = ts_run (); bj_probe (); dl_probe ()
