(* Differential driver, slice 13: state_group /
   session_execution / plugin_ocaml. Mirrors
   src/main13.rt scenario for scenario. *)
let p fmt = Printf.printf (fmt ^^ "\n%!")

module SG = State_group

let () =
  let notifies = ref 0 in
  let d =
    SG.create_domain ~name:"d" ~initial:(fun () -> ref 0)
      ~notify:(fun () -> incr notifies)
  in
  let r1 = SG.transform_plain d (fun v -> v := !v + 1) in
  let r2 = SG.transform_plain d (fun v -> v := !v * 10) in
  let r3 = SG.transform_plain d (fun v -> v := !v + 5) in
  p "sg plain v=%d n=%d" !(SG.get d) !notifies;
  r2.SG.dispose ();
  p "sg dispose-mid v=%d n=%d" !(SG.get d) !notifies;
  r1.SG.dispose ();
  r1.SG.dispose ();
  p "sg dispose1 v=%d n=%d" !(SG.get d) !notifies;
  r3.SG.dispose ();
  p "sg dispose-all v=%d n=%d" !(SG.get d) !notifies;
  let d2 =
    SG.create_domain ~name:"d2" ~initial:(fun () -> ref 5)
      ~notify:(fun () -> incr notifies)
  in
  let before = !notifies in
  (try
     ignore (SG.transform_plain d2 (fun _ -> failwith "boom"));
     p "sg plainfail no-raise"
   with Failure m ->
     p "sg plainfail raised %s v=%d ndelta=%d" m !(SG.get d2)
       (!notifies - before));
  (try SG.reload d2; p "sg reloadfail no-raise"
   with Failure m -> p "sg reloadfail raised %s" m);
  (* grouped failure: detach order, refresh, plain kept *)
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
  ignore (SG.transform_plain da (fun v -> log "apply:plain"; v := !v + 100));
  ignore (SG.transform_grouped g da (fun v -> log "apply:a1"; v := !v + 1));
  ignore (SG.transform_grouped g db (fun v -> log "apply:b1"; v := !v + 2));
  p "sg grouped ok a=%d b=%d" !(SG.get da) !(SG.get db);
  events := [];
  ignore
    (SG.transform_grouped g db (fun _ -> log "apply:bad"; failwith "bad-b"));
  p "sg grouped fail a=%d b=%d events=%s" !(SG.get da) !(SG.get db)
    (String.concat "," !events);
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
   with Failure m ->
     p "sg notifyfail raised %s v=%d events=%s" m !(SG.get dn)
       (String.concat "," !events));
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
    SG.group (fun _ refresh -> refresh (); log "g5refreshed")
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
     SG.batch (fun () -> SG.notify_batched bd; failwith "batch-boom")
   with Failure _ -> ());
  p "sg batch exn n=%d" !bn;
  SG.batch (fun () -> ());
  p "sg batch next n=%d" !bn;
  SG.notify_batched bd;
  p "sg notify_batched outside n=%d" !bn;
  (* batch flush error drops the rest *)
  let order = ref [] in
  let mkb name fail =
    SG.create_domain ~name ~initial:(fun () -> ref 0)
      ~notify:(fun () ->
        order := !order @ [ name ];
        if fail then failwith "flush-boom")
  in
  let bx = mkb "x" false and by = mkb "y" true and bz = mkb "z" false in
  (try
     SG.batch (fun () ->
         SG.notify_batched bx;
         SG.notify_batched by;
         SG.notify_batched bz);
     p "sg batch flush no-raise"
   with Failure m ->
     p "sg batch flush raised %s order=%s" m (String.concat "," !order));
  SG.batch (fun () -> ());
  p "sg batch flush after order=%s" (String.concat "," !order)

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
  let i0 = SE.interrupt "s1" in
  let c1 = claim_name (SE.claim_drain "s1") in
  p "se interrupt=%b claim-adopted=%s isint=%b" i0 c1 (SE.is_interrupted "s1");
  let c2 = claim_name (SE.claim_drain "s1") in
  p "se reclaim=%s" c2;
  SE.finish_drain "s1";
  p "se after finish active=%b isint=%b owner=%b" (SE.is_active "s1")
    (SE.is_interrupted "s1") (SE.is_owner "s1");
  SE.finish_drain "s1";
  p "se finish unknown ok active=%b" (SE.is_active "s1");
  let c3 = claim_name (SE.claim_drain "s1") in
  let c4 = claim_name (SE.claim_drain "s1") in
  p "se claim fresh=%s reclaim=%s" c3 c4;
  let other = ref "" in
  let t =
    Thread.create
      (fun () ->
        let c = claim_name (SE.claim_drain "s1") in
        let o = SE.is_owner "s1" in
        let b = SE.begin_drain "s1" in
        other := Printf.sprintf "claim=%s owner=%b begin=%b" c o b)
      ()
  in
  Thread.join t;
  p "se other %s" !other;
  let woke = ref false in
  let t2 = Thread.create (fun () -> SE.await_idle "s1"; woke := true) () in
  Thread.delay 0.05;
  p "se await blocked woke=%b" !woke;
  SE.finish_drain "s1";
  Thread.join t2;
  p "se await woke=%b" !woke;
  ignore (SE.begin_drain "zz");
  ignore (SE.begin_drain "aa");
  ignore (SE.begin_drain "mm");
  p "se active sorted=%s"
    (String.concat "," (List.sort String.compare (SE.active ())));
  SE.finish_drain "zz"; SE.finish_drain "aa"; SE.finish_drain "mm";
  let hooks = ref [] in
  SE.on_deleted (fun id -> hooks := !hooks @ [ "d1:" ^ id ]);
  SE.on_deleted (fun _ -> failwith "hook-boom");
  SE.on_deleted (fun id -> hooks := !hooks @ [ "d2:" ^ id ]);
  SE.notify_deleted "sx";
  p "se deleted hooks=%s" (String.concat "," !hooks);
  hooks := [];
  SE.on_settle_asks (fun id -> hooks := !hooks @ [ "s1:" ^ id ]);
  SE.on_settle_asks (fun _ -> failwith "settle-boom");
  SE.on_settle_asks (fun id -> hooks := !hooks @ [ "s2:" ^ id ]);
  SE.settle_asks "sy";
  p "se settle hooks=%s" (String.concat "," !hooks);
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
  let dir = "/tmp/xhj_rattle13_fix" in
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
      p "po classify %s=%s isexec=%b" name
        (kind (PO.classify (dir ^ "/" ^ name)))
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
  p "po resolve empty=%s" (show_opt (PO.resolve_entry dir []));
  p "po resolve missing=%s" (show_opt (PO.resolve_entry dir [ "nope"; "index" ]));
  p "po resolve order=%s" (show_opt (PO.resolve_entry dir [ "tui"; "server" ]));
  p "po resolve emptydir=%s" (show_opt (PO.resolve_entry "" [ "server" ]));
  p "po resolve slashdir=%s"
    (show_opt (PO.resolve_entry (dir ^ "/") [ "server" ]));
  p "po resolve plugin-fallback=%s"
    (show_opt (PO.resolve_entry dir [ "nope"; "linkexec" ]))

module SC = Shared_cache

let show_exit = function
  | SC.Success v -> "ok:" ^ v
  | SC.Failure e -> "fail:" ^ e
  | SC.Die m -> "die:" ^ m
  | SC.Interrupt -> "interrupt"

let wait_poll h =
  let rec loop n =
    match SC.poll h with
    | Some e -> e
    | None ->
        if n > 500 then failwith "poll timeout";
        Thread.delay 0.002;
        loop (n + 1)
  in
  loop 0

let () =
  List.iter
    (fun (name, f) -> p "sc transient %s=%b" name (SC.transient f))
    [ ("transport", SC.Transport); ("timeout", SC.Timeout);
      ("408", SC.Status 408); ("429", SC.Status 429); ("500", SC.Status 500);
      ("502", SC.Status 502); ("503", SC.Status 503); ("504", SC.Status 504);
      ("404", SC.Status 404); ("200", SC.Status 200);
      ("invalid", SC.Invalid_url); ("msg", SC.Message "x");
      ("num500", SC.Number 500) ];
  p "sc interval=%d unread=%d fp=%s" SC.interval_ms SC.unread_ms
    (SC.fingerprint "secret");
  let vc = SC.Virtual_clock.make () in
  let cache = SC.make (SC.Virtual_clock.clock vc) in
  let loads = ref 0 in
  let load () = incr loads; SC.Success (Printf.sprintf "v%d" !loads) in
  let e = wait_poll (SC.get_async cache ~key:"k" ~load ()) in
  p "sc first=%s loads=%d" (show_exit e) !loads;
  let e = wait_poll (SC.get_async cache ~key:"k" ~load ()) in
  p "sc fresh=%s loads=%d" (show_exit e) !loads;
  SC.Virtual_clock.advance vc (SC.interval_ms - 1);
  let e = wait_poll (SC.get_async cache ~key:"k" ~load ()) in
  p "sc fresh-edge=%s loads=%d" (show_exit e) !loads;
  SC.Virtual_clock.advance vc 1;
  let e = wait_poll (SC.get_async cache ~key:"k" ~load ()) in
  p "sc stale=%s loads=%d" (show_exit e) !loads;
  let e = wait_poll (SC.get_async cache ~key:"k" ~force:true ~load ()) in
  p "sc force=%s loads=%d" (show_exit e) !loads;
  SC.Virtual_clock.advance vc 100;
  let e = wait_poll (SC.get_async cache ~key:"k" ~interval_ms:50 ~load ()) in
  p "sc custom-interval=%s loads=%d" (show_exit e) !loads;
  let fl = ref 0 in
  let fload () = incr fl; SC.Failure "nope" in
  let e = wait_poll (SC.get_async cache ~key:"f" ~load:fload ()) in
  p "sc failure=%s loads=%d" (show_exit e) !fl;
  let e = wait_poll (SC.get_async cache ~key:"f" ~load:fload ()) in
  p "sc failure-fresh=%s loads=%d" (show_exit e) !fl;
  let mode = ref `Ok in
  let kload () =
    match !mode with `Ok -> SC.Success "good" | `Bad -> SC.Failure "bad"
  in
  let e = wait_poll (SC.get_async cache ~key:"keep" ~load:kload ()) in
  p "sc keep-first=%s" (show_exit e);
  mode := `Bad;
  SC.Virtual_clock.advance vc SC.interval_ms;
  let e = wait_poll (SC.get_async cache ~key:"keep" ~load:kload ()) in
  p "sc keep-kept=%s" (show_exit e);
  let e =
    wait_poll
      (SC.get_async cache ~key:"keep" ~force:true ~keep:(fun _ -> false)
         ~load:kload ())
  in
  p "sc keep-false=%s" (show_exit e);
  let dl = ref 0 in
  let dload () =
    incr dl; if !dl = 1 then SC.Die "boom" else SC.Success "alive"
  in
  let e = wait_poll (SC.get_async cache ~key:"die" ~load:dload ()) in
  p "sc die=%s loads=%d" (show_exit e) !dl;
  let e = wait_poll (SC.get_async cache ~key:"die" ~load:dload ()) in
  p "sc die-reload=%s loads=%d" (show_exit e) !dl;
  let il = ref 0 in
  let iload () =
    incr il; if !il = 1 then SC.Interrupt else SC.Success "resumed"
  in
  let e = wait_poll (SC.get_async cache ~key:"int" ~load:iload ()) in
  p "sc interrupt=%s loads=%d" (show_exit e) !il;
  let e = wait_poll (SC.get_async cache ~key:"int" ~load:iload ()) in
  p "sc interrupt-reload=%s loads=%d" (show_exit e) !il;
  let mode2 = ref `Ok in
  let dload2 () =
    match !mode2 with `Ok -> SC.Success "good2" | `Die -> SC.Die "x"
  in
  let e = wait_poll (SC.get_async cache ~key:"die2" ~load:dload2 ()) in
  p "sc die2-first=%s" (show_exit e);
  mode2 := `Die;
  let e =
    wait_poll (SC.get_async cache ~key:"die2" ~force:true ~load:dload2 ())
  in
  p "sc die2-die=%s" (show_exit e);
  let e = wait_poll (SC.get_async cache ~key:"die2" ~load:dload2 ()) in
  p "sc die2-fresh-old=%s" (show_exit e);
  let vc2 = SC.Virtual_clock.make () in
  let cache2 = SC.make (SC.Virtual_clock.clock vc2) in
  let rl = ref 0 in
  let rload () =
    incr rl; if !rl <= 3 then SC.Failure "t" else SC.Success "recovered"
  in
  let hr =
    SC.get_async cache2 ~key:"r" ~transient:(fun _ -> true) ~load:rload ()
  in
  Thread.delay 0.05;
  p "sc retry t0 loads=%d poll=%b" !rl (SC.poll hr <> None);
  SC.Virtual_clock.advance vc2 999;
  Thread.delay 0.05;
  p "sc retry t999 loads=%d" !rl;
  SC.Virtual_clock.advance vc2 1;
  Thread.delay 0.05;
  p "sc retry t1000 loads=%d" !rl;
  SC.Virtual_clock.advance vc2 2000;
  Thread.delay 0.05;
  p "sc retry t3000 loads=%d" !rl;
  SC.Virtual_clock.advance vc2 4000;
  let e = wait_poll hr in
  p "sc retry done=%s loads=%d" (show_exit e) !rl;
  let el = ref 0 in
  let eload () = incr el; SC.Failure "always" in
  let he =
    SC.get_async cache2 ~key:"e" ~transient:(fun _ -> true) ~load:eload ()
  in
  Thread.delay 0.05;
  SC.Virtual_clock.advance vc2 1000;
  Thread.delay 0.05;
  SC.Virtual_clock.advance vc2 2000;
  Thread.delay 0.05;
  SC.Virtual_clock.advance vc2 4000;
  let e = wait_poll he in
  p "sc retry-exhausted=%s loads=%d" (show_exit e) !el;
  let nl = ref 0 in
  let nload () = incr nl; SC.Failure "perm" in
  let e =
    wait_poll
      (SC.get_async cache2 ~key:"n" ~transient:(fun _ -> false) ~load:nload ())
  in
  p "sc nontransient=%s loads=%d" (show_exit e) !nl;
  let vc3 = SC.Virtual_clock.make () in
  let cache3 = SC.make (SC.Virtual_clock.clock vc3) in
  let jl = ref 0 in
  let jload () =
    incr jl; if !jl = 1 then SC.Failure "t" else SC.Success "joined"
  in
  let hj1 =
    SC.get_async cache3 ~key:"j" ~transient:(fun _ -> true) ~load:jload ()
  in
  Thread.delay 0.05;
  let hj2 = SC.get_async cache3 ~key:"j" ~load:jload () in
  p "sc join same-handle=%b loads=%d" (hj1 == hj2) !jl;
  SC.Virtual_clock.advance vc3 1000;
  let e = wait_poll hj2 in
  p "sc join result=%s loads=%d" (show_exit e) !jl;
  let vc4 = SC.Virtual_clock.make () in
  let cache4 = SC.make (SC.Virtual_clock.clock vc4) in
  let vl = ref 0 in
  let vload () = incr vl; SC.Success (Printf.sprintf "v%d" !vl) in
  ignore (wait_poll (SC.get_async cache4 ~key:"v" ~load:vload ()));
  SC.Virtual_clock.advance vc4 SC.unread_ms;
  ignore (wait_poll (SC.get_async cache4 ~key:"other" ~load:vload ()));
  let e =
    wait_poll
      (SC.get_async cache4 ~key:"v" ~interval_ms:(SC.unread_ms * 2)
         ~load:vload ())
  in
  p "sc evict-edge=%s loads=%d" (show_exit e) !vl;
  SC.Virtual_clock.advance vc4 (SC.unread_ms + 1);
  ignore (wait_poll (SC.get_async cache4 ~key:"other2" ~load:vload ()));
  let e =
    wait_poll
      (SC.get_async cache4 ~key:"v" ~interval_ms:(SC.unread_ms * 2)
         ~load:vload ())
  in
  p "sc evict-extended=%s loads=%d" (show_exit e) !vl;
  let vc5 = SC.Virtual_clock.make () in
  let cache5 = SC.make (SC.Virtual_clock.clock vc5) in
  let wl = ref 0 in
  let wload () = incr wl; SC.Success (Printf.sprintf "w%d" !wl) in
  ignore (wait_poll (SC.get_async cache5 ~key:"w" ~load:wload ()));
  SC.Virtual_clock.advance vc5 (SC.unread_ms + 1);
  ignore (wait_poll (SC.get_async cache5 ~key:"x" ~load:wload ()));
  let e =
    wait_poll
      (SC.get_async cache5 ~key:"w" ~interval_ms:(SC.unread_ms * 2)
         ~load:wload ())
  in
  p "sc evicted=%s loads=%d" (show_exit e) !wl;
  p "sc get=%s" (show_exit (SC.get cache5 ~key:"w" ~load:wload ()))
