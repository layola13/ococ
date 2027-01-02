(* Slice 13 oracle probe: state_group / session_execution /
   plugin_ocaml semantics, printed for pinning. *)
let p fmt = Printf.printf (fmt ^^ "\n%!")

module SG = State_group

let () =
  (* state_group plain *)
  let notifies = ref 0 in
  let d =
    SG.create_domain ~name:"d" ~initial:(fun () -> ref 0)
      ~notify:(fun () -> incr notifies)
  in
  p "sg init v=%d n=%d" !(SG.get d) !notifies;
  let r1 = SG.transform_plain d (fun v -> v := !v + 1) in
  let r2 = SG.transform_plain d (fun v -> v := !v * 10) in
  p "sg plain v=%d n=%d" !(SG.get d) !notifies;
  r1.SG.dispose ();
  p "sg dispose1 v=%d n=%d" !(SG.get d) !notifies;
  r1.SG.dispose ();
  p "sg dispose1again v=%d n=%d" !(SG.get d) !notifies;
  r2.SG.dispose ();
  p "sg dispose2 v=%d n=%d" !(SG.get d) !notifies;
  (* plain failing transform: stays registered? *)
  let d2 =
    SG.create_domain ~name:"d2" ~initial:(fun () -> ref 5)
      ~notify:(fun () -> incr notifies)
  in
  let before = !notifies in
  (try
     ignore (SG.transform_plain d2 (fun _ -> failwith "boom"));
     p "sg plainfail no-raise"
   with Failure m -> p "sg plainfail raised %s v=%d ndelta=%d" m !(SG.get d2)
       (!notifies - before));
  (try SG.reload d2; p "sg reloadfail no-raise"
   with Failure m -> p "sg reloadfail raised %s" m);
  (* grouped failure disables whole group *)
  let events = ref [] in
  let log s = events := !events @ [ s ] in
  let mk name =
    SG.create_domain ~name ~initial:(fun () -> ref 0)
      ~notify:(fun () -> log ("notify:" ^ name))
  in
  let da = mk "a" and db = mk "b" in
  let g =
    SG.group (fun failure refresh ->
        log (Printf.sprintf "failure:%s:%s" failure.SG.state failure.SG.message);
        refresh ();
        log "after-refresh")
  in
  ignore (SG.transform_plain da (fun v -> v := !v + 100));
  ignore (SG.transform_grouped g da (fun v -> v := !v + 1));
  ignore (SG.transform_grouped g db (fun v -> v := !v + 2));
  p "sg grouped ok a=%d b=%d events=%s" !(SG.get da) !(SG.get db)
    (String.concat "," !events);
  events := [];
  ignore (SG.transform_grouped g db (fun _ -> failwith "bad-b"));
  p "sg grouped fail a=%d b=%d events=%s" !(SG.get da) !(SG.get db)
    (String.concat "," !events);
  (* disabled group ignores later registrations *)
  events := [];
  let r = SG.transform_grouped g da (fun v -> v := !v + 1000) in
  r.SG.dispose ();
  p "sg disabled later a=%d events=%s" !(SG.get da) (String.concat "," !events);
  (* notify failure after successful replay: no disable *)
  let dn =
    SG.create_domain ~name:"n" ~initial:(fun () -> ref 0)
      ~notify:(fun () -> failwith "notify-boom")
  in
  let g2 = SG.group (fun f _ -> log ("g2failure:" ^ f.SG.state)) in
  events := [];
  (try
     ignore (SG.transform_grouped g2 dn (fun v -> v := 7));
     p "sg notifyfail no-raise"
   with Failure m -> p "sg notifyfail raised %s v=%d events=%s" m !(SG.get dn)
       (String.concat "," !events));
  (* is g2 still enabled? register on a quiet domain *)
  let dq = mk "q" in
  ignore (SG.transform_grouped g2 dq (fun v -> v := 3));
  p "sg g2 still enabled q=%d" !(SG.get dq);
  (* reload_grouped failure disables *)
  let dr = mk "r" in
  let fail_next = ref false in
  let g3 =
    SG.group (fun f refresh ->
        log (Printf.sprintf "g3failure:%s:%s" f.SG.state f.SG.message);
        refresh ())
  in
  ignore
    (SG.transform_grouped g3 dr (fun v ->
         if !fail_next then failwith "reload-boom" else v := 9));
  fail_next := true;
  events := [];
  SG.reload_grouped g3 dr;
  p "sg reload_grouped r=%d events=%s" !(SG.get dr) (String.concat "," !events);
  (* on_failure raising *)
  let de = mk "e" in
  let g4 = SG.group (fun _ _ -> failwith "report-boom") in
  ignore (SG.transform_grouped g4 de (fun v -> v := 1));
  (try
     ignore (SG.transform_grouped g4 de (fun _ -> failwith "x"));
     p "sg reportfail no-raise e=%d" !(SG.get de)
   with Failure m -> p "sg reportfail raised %s e=%d" m !(SG.get de));
  (* same-name domains: notifier dedup by name *)
  let d1 = mk "same" and d2' = mk "same" in
  let g5 =
    SG.group (fun _ refresh -> events := []; refresh ();
        log "g5refreshed")
  in
  ignore (SG.transform_grouped g5 d1 (fun v -> v := 1));
  ignore (SG.transform_grouped g5 d2' (fun v -> v := 2));
  events := [];
  ignore (SG.transform_grouped g5 d2' (fun _ -> failwith "same-boom"));
  p "sg samename d1=%d d2=%d events=%s" !(SG.get d1) !(SG.get d2')
    (String.concat "," !events);
  (* batch *)
  let bn = ref 0 in
  let bd =
    SG.create_domain ~name:"bd" ~initial:(fun () -> ref 0)
      ~notify:(fun () -> incr bn)
  in
  SG.batch (fun () ->
      SG.notify_batched bd;
      SG.notify_batched bd;
      SG.batch (fun () -> SG.notify_batched bd);
      p "sg batch inside n=%d" !bn);
  p "sg batch after n=%d" !bn;
  (try
     SG.batch (fun () ->
         SG.notify_batched bd;
         failwith "batch-boom")
   with Failure _ -> ());
  p "sg batch exn n=%d" !bn;
  SG.batch (fun () -> ());
  p "sg batch next n=%d" !bn;
  SG.notify_batched bd;
  p "sg notify_batched outside n=%d" !bn

module SE = Session_execution

let claim_name = function
  | SE.Owned -> "Owned" | SE.Adopted -> "Adopted"
  | SE.Reentry -> "Reentry" | SE.Busy -> "Busy"

let () =
  p "se active0=%b" (SE.is_active "s1");
  p "se interrupt idle=%b" (SE.interrupt "s1");
  let b1 = SE.begin_drain "s1" in
  let b2 = SE.begin_drain "s1" in
  p "se begin=%b again=%b active=%b owner=%b" b1 b2 (SE.is_active "s1")
    (SE.is_owner "s1");
  let c1 = claim_name (SE.claim_drain "s1") in
  let c2 = claim_name (SE.claim_drain "s1") in
  p "se claim after begin=%s reclaim=%s" c1 c2;
  let i1 = SE.interrupt "s1" in
  p "se interrupt=%b isint=%b" i1 (SE.is_interrupted "s1");
  SE.finish_drain "s1";
  p "se after finish active=%b isint=%b owner=%b" (SE.is_active "s1")
    (SE.is_interrupted "s1") (SE.is_owner "s1");
  let c3 = claim_name (SE.claim_drain "s1") in
  let c4 = claim_name (SE.claim_drain "s1") in
  p "se claim fresh=%s reclaim=%s" c3 c4;
  (* other thread: Busy / not owner / begin false *)
  let other = ref "" in
  let t =
    Thread.create
      (fun () ->
        other :=
          Printf.sprintf "claim=%s owner=%b begin=%b"
            (claim_name (SE.claim_drain "s1")) (SE.is_owner "s1")
            (SE.begin_drain "s1"))
      ()
  in
  Thread.join t;
  p "se other %s" !other;
  (* await_idle blocks until finish *)
  let woke = ref false in
  let t2 =
    Thread.create (fun () -> SE.await_idle "s1"; woke := true) ()
  in
  Thread.delay 0.05;
  p "se await blocked woke=%b" !woke;
  SE.finish_drain "s1";
  Thread.join t2;
  p "se await woke=%b" !woke;
  SE.await_idle "s1";
  p "se await idle immediate ok";
  (* active list *)
  ignore (SE.begin_drain "zz");
  ignore (SE.begin_drain "aa");
  ignore (SE.begin_drain "mm");
  p "se active sorted=%s"
    (String.concat "," (List.sort String.compare (SE.active ())));
  SE.finish_drain "zz"; SE.finish_drain "aa"; SE.finish_drain "mm";
  (* hooks: order + raising swallowed *)
  let hooks = ref [] in
  SE.on_deleted (fun id -> hooks := !hooks @ [ "d1:" ^ id ]);
  SE.on_deleted (fun _ -> failwith "hook-boom");
  SE.on_deleted (fun id -> hooks := !hooks @ [ "d2:" ^ id ]);
  SE.notify_deleted "sx";
  p "se deleted hooks=%s" (String.concat "," !hooks);
  hooks := [];
  SE.on_settle_asks (fun id -> hooks := !hooks @ [ "s1:" ^ id ]);
  SE.on_settle_asks (fun _ -> failwith "settle-boom");
  SE.settle_asks "sy";
  p "se settle hooks=%s" (String.concat "," !hooks);
  (* begin clears interrupted *)
  ignore (SE.begin_drain "s9");
  ignore (SE.interrupt "s9");
  SE.finish_drain "s9";
  ignore (SE.claim_drain "s9");
  ignore (SE.interrupt "s9");
  p "se s9 isint=%b" (SE.is_interrupted "s9");
  SE.finish_drain "s9";
  ignore (SE.begin_drain "s9");
  p "se s9 after begin isint=%b" (SE.is_interrupted "s9");
  SE.finish_drain "s9"

module PO = Plugin_ocaml

let () =
  List.iter
    (fun path -> p "po js %s=%b" path (PO.has_js_extension path))
    [ "x.js"; "x.JS"; "x.mJs"; ".js"; "x.js.txt"; "x.mjsx"; "js"; "x.ts";
      "x.tsx"; "x.cjs"; "x.jsx"; "x.mts"; "x.cts"; "x.mjs"; "x.ml"; "" ];
  let dir = "/tmp/xhj_rattle13_probe" in
  ignore (Sys.command ("rm -rf " ^ dir ^ " && mkdir -p " ^ dir ^ "/sub"));
  let write name mode =
    let oc = open_out (dir ^ "/" ^ name) in
    output_string oc "#!/bin/sh\n";
    close_out oc;
    Unix.chmod (dir ^ "/" ^ name) mode
  in
  write "server" 0o755;
  write "index" 0o644;
  write "tui" 0o755;
  write "plug.ml" 0o755;
  write "plug.ML" 0o755;
  write "plug.js" 0o755;
  Unix.symlink (dir ^ "/server") (dir ^ "/linkexec");
  Unix.symlink (dir ^ "/nope") (dir ^ "/linkdead");
  let kind = function
    | PO.Ocaml_executable -> "exec" | PO.Js_entry -> "js"
    | PO.Ocaml_source -> "source" | PO.Other -> "other"
  in
  List.iter
    (fun name ->
      p "po classify %s=%s isexec=%b" name (kind (PO.classify (dir ^ "/" ^ name)))
        (PO.is_executable_file (dir ^ "/" ^ name)))
    [ "server"; "index"; "plug.ml"; "plug.ML"; "plug.js"; "sub"; "linkexec";
      "linkdead"; "missing" ];
  p "po classify bare.ml=%s" (kind (PO.classify "bare.ml"));
  p "po migration=%S" (PO.migration_error "/p/x.js");
  p "po tui_migration=%S" (PO.tui_migration_error "/p/x.ts");
  p "po source=%S" (PO.source_error "/p/x.ml");
  let show_opt = function None -> "none" | Some s -> s in
  p "po resolve_server=%s" (show_opt (PO.resolve_server_entry dir));
  p "po resolve_tui=%s" (show_opt (PO.resolve_tui_entry dir));
  p "po resolve empty bases=%s" (show_opt (PO.resolve_entry dir []));
  p "po resolve missing=%s" (show_opt (PO.resolve_entry dir [ "nope"; "index" ]));
  p "po resolve order=%s" (show_opt (PO.resolve_entry dir [ "tui"; "server" ]));
  p "po resolve emptydir=%s" (show_opt (PO.resolve_entry "" [ "server" ]));
  p "po resolve slashdir=%s" (show_opt (PO.resolve_entry (dir ^ "/") [ "server" ]))
