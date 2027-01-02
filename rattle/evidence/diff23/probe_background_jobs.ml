(* Probe: pin Background_jobs oracle semantics for the Rattle
   port (slice 23). Global state: clear () between groups,
   unique session ids, hooks reset; watch threads are always
   driven to exit (settled/quiet/claimed) before the next
   group so no thread leaks into later counts. *)
module BJ = Background_jobs

let p l s = Printf.printf "%s %s\n%!" l s
let pi l i = Printf.printf "%s %d\n%!" l i
let pb l b = Printf.printf "%s %b\n%!" l b
let ids jobs = String.concat "," (List.map (fun j -> j.BJ.id) jobs)
let outcome = function
  | BJ.Cancelled_now -> "cancelled_now"
  | BJ.Already_finished -> "already_finished"
  | BJ.Missing -> "missing"
let reset () =
  BJ.clear ();
  BJ.updated_hook := None;
  BJ.notify_hook := None
let wait_until f =
  let rec go n = if f () then true else if n <= 0 then false
    else (Thread.delay 0.05; go (n - 1)) in
  go 60

let () =
  (* kind/status strings *)
  p "kind.shell" (BJ.kind_to_string BJ.Shell);
  p "kind.image" (BJ.kind_to_string BJ.Image);
  p "kind.video" (BJ.kind_to_string BJ.Video);
  p "status.running" (BJ.status_to_string BJ.Running);
  p "status.completed" (BJ.status_to_string BJ.Completed);
  p "status.error" (BJ.status_to_string BJ.Error_status);
  p "status.cancelled" (BJ.status_to_string BJ.Cancelled);

  (* register: auto ids, shared counter across kinds,
     explicit id does not bump counter *)
  reset ();
  let a = BJ.register ~session_id:"s1" ~kind:BJ.Shell () in
  let b = BJ.register ~session_id:"s1" ~kind:BJ.Image () in
  let c = BJ.register ~session_id:"s2" ~kind:BJ.Video ~id:"mine" () in
  let d = BJ.register ~session_id:"s2" ~kind:BJ.Shell () in
  p "reg.auto1" a.BJ.id; p "reg.auto2" b.BJ.id;
  p "reg.explicit" c.BJ.id; p "reg.auto3" d.BJ.id;
  pi "reg.counter" !BJ.counter;
  p "reg.status" (BJ.status_to_string a.BJ.status);
  p "reg.body" (Printf.sprintf "[%s]" a.BJ.body);
  pb "reg.quiet" a.BJ.quiet_cancelled;
  pb "reg.claimed" a.BJ.claimed;
  pb "reg.completed-none" (a.BJ.completed_at = None);
  pb "reg.started-pos" (a.BJ.started_at > 0.0);
  pb "reg.command-none" (a.BJ.command = None);
  pb "reg.metadata-empty" (!(a.BJ.notice_metadata) = []);
  p "reg.list-s1" (ids (BJ.list "s1"));
  p "reg.list-s2" (ids (BJ.list "s2"));
  p "reg.list-empty" (Printf.sprintf "[%s]" (ids (BJ.list "nope")));
  pb "reg.find-none" (BJ.find "s1" "nope" = None);
  pb "reg.find-wrong-session" (BJ.find "s2" a.BJ.id = None);

  (* explicit fields + shared notice_metadata ref *)
  reset ();
  let meta = ref [("truncated", Json.Bool true)] in
  let e = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~command:"ls -la"
      ~path:"/tmp/x" ~model:"m1" ~id:"e1" ~notice_metadata:meta () in
  let f = BJ.register ~session_id:"s1" ~kind:BJ.Image ~id:"f1"
      ~notice_metadata:meta () in
  p "fields.command" (Option.value e.BJ.command ~default:"-");
  p "fields.path" (Option.value e.BJ.path ~default:"-");
  p "fields.model" (Option.value e.BJ.model ~default:"-");
  pb "fields.meta-shared" (e.BJ.notice_metadata == f.BJ.notice_metadata);
  meta := ("exit", Json.Number "3") :: !meta;
  pi "fields.meta-len-e" (List.length !(e.BJ.notice_metadata));
  let g = BJ.register ~session_id:"s1" ~kind:BJ.Video ~id:"g1" () in
  pb "fields.meta-fresh" (not (g.BJ.notice_metadata == meta));

  (* duplicate explicit id replaces (even across sessions),
     replacement is newest; old handle still operable *)
  reset ();
  let upd = ref [] in
  BJ.updated_hook := Some (fun j -> upd := j.BJ.id :: !upd);
  let _x1 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"dup" () in
  let _y = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"other" () in
  let x2 = BJ.register ~session_id:"s2" ~kind:BJ.Image ~id:"dup" () in
  p "dup.list-s1" (ids (BJ.list "s1"));
  p "dup.list-s2" (ids (BJ.list "s2"));
  p "dup.all" (ids (BJ.all_jobs ()));
  pb "dup.find-is-new" (match BJ.find "s2" "dup" with
    | Some j -> j == x2 | None -> false);
  (* auto id colliding with explicit replaces it *)
  reset ();
  BJ.updated_hook := Some (fun j -> upd := j.BJ.id :: !upd);
  let next = !BJ.counter + 1 in
  let coll = Printf.sprintf "job_shell_%d" next in
  let _pre = BJ.register ~session_id:"s1" ~kind:BJ.Video ~id:coll () in
  let auto = BJ.register ~session_id:"s1" ~kind:BJ.Shell () in
  p "dup.collide-id" auto.BJ.id;
  p "dup.collide-list" (ids (BJ.list "s1"));
  pb "dup.collide-kind" (auto.BJ.kind = BJ.Shell);

  (* refresh: poll settles, poll exception, poll Running,
     settled job not re-polled, refresh order newest first *)
  reset ();
  let polls = ref 0 in
  let r1 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"r1"
      ~poll:(fun () -> incr polls;
             if !polls < 3 then None else Some (BJ.Completed, "done")) () in
  BJ.refresh r1; p "refresh.1-status" (BJ.status_to_string r1.BJ.status);
  BJ.refresh r1; pi "refresh.polls2" !polls;
  BJ.refresh r1;
  p "refresh.3-status" (BJ.status_to_string r1.BJ.status);
  p "refresh.3-body" r1.BJ.body;
  pb "refresh.completed-some" (r1.BJ.completed_at <> None);
  pb "refresh.completed-ge-started"
    (match r1.BJ.completed_at with Some t -> t >= r1.BJ.started_at | None -> false);
  BJ.refresh r1; pi "refresh.no-repoll" !polls;
  let boom = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"boom"
      ~poll:(fun () -> failwith "poll-boom") () in
  BJ.refresh boom;
  p "refresh.exc-status" (BJ.status_to_string boom.BJ.status);
  pb "refresh.exc-completed-none" (boom.BJ.completed_at = None);
  let run_polls = ref 0 in
  let rp = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"rp"
      ~poll:(fun () -> incr run_polls;
             Some (BJ.Running, Printf.sprintf "partial%d" !run_polls)) () in
  upd := []; BJ.updated_hook := Some (fun j -> upd := j.BJ.id :: !upd);
  BJ.refresh rp;
  p "refresh.running-status" (BJ.status_to_string rp.BJ.status);
  p "refresh.running-body" rp.BJ.body;
  pb "refresh.running-completed-some" (rp.BJ.completed_at <> None);
  p "refresh.running-notified" (String.concat "," (List.rev !upd));
  BJ.refresh rp; p "refresh.running-body2" rp.BJ.body;
  pi "refresh.running-polls" !run_polls;
  (* list refresh order: newest first, result oldest first *)
  reset ();
  let order = ref [] in
  let mk id = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id
      ~poll:(fun () -> order := id :: !order; None) () in
  let _ = mk "o1" in let _ = mk "o2" in let _ = mk "o3" in
  let listed = BJ.list "s1" in
  p "refresh.list-order" (ids listed);
  p "refresh.poll-order" (String.concat "," (List.rev !order));
  (* find refreshes whole session *)
  order := [];
  let _ = BJ.find "s1" "o1" in
  p "refresh.find-poll-order" (String.concat "," (List.rev !order));
  order := [];
  let _ = BJ.find "s1" "missing" in
  pi "refresh.find-missing-polls" (List.length !order);

  (* settle state machine *)
  reset ();
  upd := []; BJ.updated_hook := Some (fun j -> upd := j.BJ.id :: !upd);
  let s1 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"s1" () in
  BJ.settle s1 BJ.Error_status "bad";
  p "settle.status" (BJ.status_to_string s1.BJ.status);
  p "settle.body" s1.BJ.body;
  BJ.settle s1 BJ.Completed "later";
  p "settle.again-status" (BJ.status_to_string s1.BJ.status);
  p "settle.again-body" s1.BJ.body;
  p "settle.notified" (String.concat "," (List.rev !upd));
  let s2 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"s2" () in
  BJ.settle s2 BJ.Running "wip";
  p "settle.running-status" (BJ.status_to_string s2.BJ.status);
  p "settle.running-body" s2.BJ.body;
  pb "settle.running-completed" (s2.BJ.completed_at <> None);
  BJ.settle s2 BJ.Completed "fin";
  p "settle.running-then-done" (BJ.status_to_string s2.BJ.status);
  let s3 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"s3" () in
  BJ.settle s3 BJ.Cancelled "cx";
  pb "settle.cancelled-not-quiet" (not s3.BJ.quiet_cancelled);
  p "settle.claimable" (ids (BJ.claimable "s1"));

  (* cancel three outcomes + callback/quiet/body/notify *)
  reset ();
  upd := []; BJ.updated_hook := Some (fun j -> upd := j.BJ.id :: !upd);
  let cancels = ref 0 in
  let c1 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"c1"
      ~cancel:(fun () -> incr cancels) () in
  BJ.settle c1 BJ.Running "keepme";
  upd := [];
  p "cancel.outcome" (outcome (BJ.cancel "s1" "c1"));
  pi "cancel.callbacks" !cancels;
  p "cancel.status" (BJ.status_to_string c1.BJ.status);
  pb "cancel.quiet" c1.BJ.quiet_cancelled;
  p "cancel.body-kept" c1.BJ.body;
  pb "cancel.completed" (c1.BJ.completed_at <> None);
  p "cancel.notified" (String.concat "," (List.rev !upd));
  p "cancel.again" (outcome (BJ.cancel "s1" "c1"));
  pi "cancel.callbacks-again" !cancels;
  p "cancel.unknown" (outcome (BJ.cancel "s1" "nope"));
  let c2 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"c2"
      ~cancel:(fun () -> incr cancels) () in
  BJ.settle c2 BJ.Completed "done";
  p "cancel.finished" (outcome (BJ.cancel "s1" "c2"));
  pb "cancel.finished-not-quiet" (not c2.BJ.quiet_cancelled);
  pi "cancel.finished-callbacks" !cancels;
  let c3 = BJ.register ~session_id:"s2" ~kind:BJ.Shell ~id:"c3"
      ~cancel:(fun () -> incr cancels) () in
  p "cancel.wrong-session" (outcome (BJ.cancel "s1" "c3"));
  p "cancel.wrong-session-status" (BJ.status_to_string c3.BJ.status);
  (* cancel callback raising is swallowed *)
  let c4 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"c4"
      ~cancel:(fun () -> failwith "cancel-boom") () in
  p "cancel.raising" (outcome (BJ.cancel "s1" "c4"));
  p "cancel.raising-status" (BJ.status_to_string c4.BJ.status);
  pb "cancel.raising-quiet" c4.BJ.quiet_cancelled;
  (* cancel refreshes first: poll settling during find makes
     cancel report Missing and callback never runs *)
  let c5cancels = ref 0 in
  let c5 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"c5"
      ~cancel:(fun () -> incr c5cancels)
      ~poll:(fun () -> Some (BJ.Completed, "polled")) () in
  p "cancel.poll-settles-first" (outcome (BJ.cancel "s1" "c5"));
  pi "cancel.poll-settles-callbacks" !c5cancels;
  p "cancel.poll-settles-status" (BJ.status_to_string c5.BJ.status);
  pb "cancel.poll-settles-not-quiet" (not c5.BJ.quiet_cancelled);
  (* cancel callback settling the job: overwritten Cancelled+quiet *)
  reset ();
  upd := []; BJ.updated_hook := Some (fun j -> upd := j.BJ.id :: !upd);
  let c6ref = ref None in
  let c6 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"c6"
      ~cancel:(fun () -> match !c6ref with
        | Some j -> BJ.settle j BJ.Completed "inner" | None -> ()) () in
  c6ref := Some c6; upd := [];
  p "cancel.reenter-outcome" (outcome (BJ.cancel "s1" "c6"));
  p "cancel.reenter-status" (BJ.status_to_string c6.BJ.status);
  pb "cancel.reenter-quiet" c6.BJ.quiet_cancelled;
  p "cancel.reenter-body" c6.BJ.body;
  p "cancel.reenter-notified" (String.concat "," (List.rev !upd));

  (* claimable / claim *)
  reset ();
  let k1 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"k1" () in
  let k2 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"k2" () in
  let k3 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"k3" () in
  let _k4 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"k4" () in
  BJ.settle k1 BJ.Completed "1";
  ignore (BJ.cancel "s1" "k2");
  BJ.settle k3 BJ.Error_status "3";
  p "claimable.list" (ids (BJ.claimable "s1"));
  BJ.claim k1;
  p "claimable.after-claim" (ids (BJ.claimable "s1"));
  BJ.claim k1;
  pb "claim.idempotent" k1.BJ.claimed;
  (* claim while running blocks later claimable + watch *)
  let k5 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"k5" () in
  BJ.claim k5;
  BJ.settle k5 BJ.Completed "5";
  p "claimable.claimed-running" (ids (BJ.claimable "s1"));

  (* updated hook raising swallowed everywhere *)
  reset ();
  BJ.updated_hook := Some (fun _ -> failwith "hook-boom");
  let h1 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"h1" () in
  p "hook.register-survives" h1.BJ.id;
  BJ.settle h1 BJ.Completed "x";
  p "hook.settle-survives" (BJ.status_to_string h1.BJ.status);
  let h2 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"h2"
      ~poll:(fun () -> Some (BJ.Completed, "p")) () in
  BJ.refresh h2;
  p "hook.refresh-survives" (BJ.status_to_string h2.BJ.status);
  let _h3 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"h3" () in
  p "hook.cancel-survives" (outcome (BJ.cancel "s1" "h3"));
  let _h4 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"h4" () in
  BJ.settle_by_id "h4" BJ.Completed "y";
  p "hook.settle-by-id-survives"
    (match BJ.find "s1" "h4" with Some j -> BJ.status_to_string j.BJ.status
     | None -> "gone");
  (* hook unset stops notifications *)
  reset ();
  upd := [];
  BJ.updated_hook := Some (fun j -> upd := j.BJ.id :: !upd);
  let _u1 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"u1" () in
  BJ.updated_hook := None;
  let _u2 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"u2" () in
  p "hook.unset" (String.concat "," (List.rev !upd));
  (* hook re-entering register *)
  reset ();
  let depth = ref 0 in
  BJ.updated_hook := Some (fun j ->
    if j.BJ.id = "outer" && !depth = 0 then begin
      incr depth;
      ignore (BJ.register ~session_id:"s1" ~kind:BJ.Image ~id:"inner" ())
    end);
  let _outer = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"outer" () in
  p "hook.reenter-list" (ids (BJ.list "s1"));

  (* poll re-entering: settle self / register replacement /
     clear during list *)
  reset ();
  upd := []; BJ.updated_hook := Some (fun j -> upd := j.BJ.id :: !upd);
  let p1ref = ref None in
  let p1 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"p1"
      ~poll:(fun () -> (match !p1ref with
        | Some j -> BJ.settle j BJ.Completed "self" | None -> ());
        Some (BJ.Error_status, "poll-result")) () in
  p1ref := Some p1; upd := [];
  BJ.refresh p1;
  p "poll.reenter-status" (BJ.status_to_string p1.BJ.status);
  p "poll.reenter-body" p1.BJ.body;
  p "poll.reenter-notified" (String.concat "," (List.rev !upd));
  reset ();
  let p2 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"p2"
      ~poll:(fun () ->
        ignore (BJ.register ~session_id:"s1" ~kind:BJ.Image ~id:"p2" ());
        Some (BJ.Completed, "old")) () in
  BJ.refresh p2;
  p "poll.replace-old-status" (BJ.status_to_string p2.BJ.status);
  p "poll.replace-list" (ids (BJ.list "s1"));
  pb "poll.replace-listed-running"
    (match BJ.find "s1" "p2" with
     | Some j -> j.BJ.status = BJ.Running && j != p2 | None -> false);
  reset ();
  let cleared = ref false in
  let mkc id = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id
      ~poll:(fun () -> if not !cleared then (cleared := true; BJ.clear ());
             Some (BJ.Completed, id)) () in
  let _ = mkc "q1" in let _ = mkc "q2" in
  let qlisted = BJ.list "s1" in
  p "poll.clear-list-result" (ids qlisted);
  p "poll.clear-list-statuses"
    (String.concat "," (List.map (fun j -> BJ.status_to_string j.BJ.status) qlisted));
  p "poll.clear-registry" (Printf.sprintf "[%s]" (ids (BJ.list "s1")));

  (* clear: counter / blocking / hooks survive, old handles live *)
  reset ();
  let flag0 = BJ.register_blocking ~session_id:"s1" ~id:"blk0"
      ~type_:"shell" ~title:"t0" in
  upd := []; BJ.updated_hook := Some (fun j -> upd := j.BJ.id :: !upd);
  let before = !BJ.counter in
  let _pre = BJ.register ~session_id:"s1" ~kind:BJ.Shell () in
  let old = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"old" () in
  BJ.clear ();
  p "clear.list" (Printf.sprintf "[%s]" (ids (BJ.list "s1")));
  pi "clear.counter-kept" (!BJ.counter - before);
  let post = BJ.register ~session_id:"s1" ~kind:BJ.Shell () in
  p "clear.auto-continues" post.BJ.id;
  BJ.settle old BJ.Completed "ghost";
  p "clear.old-settles" (BJ.status_to_string old.BJ.status);
  p "clear.hook-still-fires" (String.concat "," (List.rev !upd));
  p "clear.blocking-survives"
    (String.concat "," (List.map (fun (t, ti) -> t ^ ":" ^ ti)
                          (BJ.background_all "s1")));
  pb "clear.blocking-flag" !flag0;
  BJ.unregister_blocking "blk0";

  (* settle_by_id *)
  reset ();
  upd := []; BJ.updated_hook := Some (fun j -> upd := j.BJ.id :: !upd);
  let d1 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"d1" () in
  let d2 = BJ.register ~session_id:"s2" ~kind:BJ.Shell ~id:"d2" () in
  BJ.settle_by_id "d2" BJ.Error_status "e2";
  p "byid.cross-session" (BJ.status_to_string d2.BJ.status);
  BJ.settle_by_id "d2" BJ.Completed "again";
  p "byid.settled-noop" d2.BJ.body;
  BJ.settle_by_id "nope" BJ.Completed "x";
  p "byid.unknown-noop" (BJ.status_to_string d1.BJ.status);
  p "byid.notified" (String.concat "," (List.rev !upd));
  (* settle_by_id does not poll *)
  let dpolls = ref 0 in
  let _d3 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"d3"
      ~poll:(fun () -> incr dpolls; Some (BJ.Completed, "p")) () in
  BJ.settle_by_id "d3" BJ.Cancelled "cx";
  pi "byid.no-poll" !dpolls;

  (* all_running / all_jobs order + refresh oldest first *)
  reset ();
  let aorder = ref [] in
  let mka sess id res = BJ.register ~session_id:sess ~kind:BJ.Shell ~id
      ~poll:(fun () -> aorder := id :: !aorder; res) () in
  let _ = mka "s1" "a1" None in
  let _ = mka "s2" "a2" (Some (BJ.Completed, "done")) in
  let _ = mka "s1" "a3" None in
  let _ = mka "s2" "a4" (Some (BJ.Running, "wip")) in
  p "all.running" (ids (BJ.all_running ()));
  p "all.poll-order" (String.concat "," (List.rev !aorder));
  aorder := [];
  p "all.jobs" (ids (BJ.all_jobs ()));
  p "all.jobs-poll-order" (String.concat "," (List.rev !aorder));

  (* cancel_session *)
  reset ();
  let ccancels = ref [] in
  let mkcs sess id = BJ.register ~session_id:sess ~kind:BJ.Shell ~id
      ~cancel:(fun () -> ccancels := id :: !ccancels) () in
  let v1 = mkcs "s1" "v1" in
  let v2 = mkcs "s1" "v2" in
  let v3 = mkcs "s2" "v3" in
  BJ.settle v2 BJ.Completed "done";
  BJ.cancel_session "s1";
  p "csession.cancel-order" (String.concat "," (List.rev !ccancels));
  pb "csession.v1-quiet" v1.BJ.quiet_cancelled;
  pb "csession.v2-not-quiet" (not v2.BJ.quiet_cancelled);
  p "csession.v3-untouched" (BJ.status_to_string v3.BJ.status);
  BJ.cancel_session "nope";
  p "csession.unknown-noop" (BJ.status_to_string v3.BJ.status);
  (* job registered by a cancel callback is not in snapshot *)
  reset ();
  let w1 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"w1"
      ~cancel:(fun () ->
        ignore (BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"w2" ())) () in
  BJ.cancel_session "s1";
  pb "csession.w1-quiet" w1.BJ.quiet_cancelled;
  p "csession.new-job-running"
    (match BJ.find "s1" "w2" with
     | Some j -> BJ.status_to_string j.BJ.status | None -> "gone");

  (* cancel_any: refreshes all, then cancel re-refreshes *)
  reset ();
  let n1polls = ref 0 in
  let n1 = BJ.register ~session_id:"s2" ~kind:BJ.Shell ~id:"n1"
      ~poll:(fun () -> incr n1polls; None) () in
  p "cany.outcome" (outcome (BJ.cancel_any "n1"));
  pi "cany.polls" !n1polls;
  pb "cany.quiet" n1.BJ.quiet_cancelled;
  p "cany.unknown" (outcome (BJ.cancel_any "nope"));
  p "cany.finished" (outcome (BJ.cancel_any "n1"));
  (* poll settling on second refresh: all_jobs sees running,
     cancel's find settles -> Missing *)
  let n2polls = ref 0 in
  let n2 = BJ.register ~session_id:"s2" ~kind:BJ.Shell ~id:"n2"
      ~poll:(fun () -> incr n2polls;
             if !n2polls < 2 then None else Some (BJ.Completed, "late")) () in
  p "cany.second-poll-outcome" (outcome (BJ.cancel_any "n2"));
  pi "cany.second-poll-count" !n2polls;
  p "cany.second-poll-status" (BJ.status_to_string n2.BJ.status);
  pb "cany.second-poll-not-quiet" (not n2.BJ.quiet_cancelled);

  (* watch: settles via poll on 3rd refresh, claims + notifies once *)
  reset ();
  let notified = ref [] in
  BJ.notify_hook := Some (fun j -> notified := j.BJ.id :: !notified);
  let wpolls = ref 0 in
  let wjob = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"wj"
      ~poll:(fun () -> incr wpolls;
             if !wpolls < 3 then None else Some (BJ.Completed, "done")) () in
  BJ.watch wjob;
  pb "watch.notified" (wait_until (fun () -> !notified <> []));
  p "watch.notified-ids" (String.concat "," (List.rev !notified));
  pb "watch.claimed" wjob.BJ.claimed;
  pi "watch.polls" !wpolls;
  p "watch.claimable-after" (Printf.sprintf "[%s]" (ids (BJ.claimable "s1")));
  Thread.delay 0.45;
  pi "watch.no-extra-polls" !wpolls;
  pi "watch.notify-once" (List.length !notified);
  (* watch already-settled job *)
  reset ();
  notified := [];
  BJ.notify_hook := Some (fun j -> notified := j.BJ.id :: !notified);
  let w2 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"w2" () in
  BJ.settle w2 BJ.Error_status "e";
  BJ.watch w2;
  pb "watch.settled-notified" (wait_until (fun () -> !notified <> []));
  pb "watch.settled-claimed" w2.BJ.claimed;
  (* watch quiet-cancelled: no claim, no notify, thread exits *)
  reset ();
  notified := [];
  BJ.notify_hook := Some (fun j -> notified := j.BJ.id :: !notified);
  let w3 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"w3" () in
  BJ.watch w3;
  ignore (BJ.cancel "s1" "w3");
  Thread.delay 0.5;
  pi "watch.quiet-notify-count" (List.length !notified);
  pb "watch.quiet-not-claimed" (not w3.BJ.claimed);
  (* watch already claimed *)
  reset ();
  notified := [];
  BJ.notify_hook := Some (fun j -> notified := j.BJ.id :: !notified);
  let w4 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"w4" () in
  BJ.settle w4 BJ.Completed "x";
  BJ.claim w4;
  BJ.watch w4;
  Thread.delay 0.3;
  pi "watch.claimed-notify-count" (List.length !notified);
  (* watch with no notify hook still claims *)
  reset ();
  let w5 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"w5" () in
  BJ.watch w5;
  BJ.settle_by_id "w5" BJ.Completed "x";
  pb "watch.no-hook-claims" (wait_until (fun () -> w5.BJ.claimed));
  (* notify hook raising swallowed, claim stands *)
  reset ();
  BJ.notify_hook := Some (fun _ -> failwith "notify-boom");
  let w6 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"w6" () in
  BJ.watch w6;
  BJ.settle w6 BJ.Completed "x";
  pb "watch.raising-hook-claims" (wait_until (fun () -> w6.BJ.claimed));
  Thread.delay 0.3;
  pb "watch.raising-hook-still-claimed" w6.BJ.claimed;
  (* two watches, one claim *)
  reset ();
  notified := [];
  BJ.notify_hook := Some (fun j -> notified := j.BJ.id :: !notified);
  let w7 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"w7" () in
  BJ.watch w7; BJ.watch w7;
  BJ.settle w7 BJ.Completed "x";
  pb "watch.two-notified" (wait_until (fun () -> !notified <> []));
  Thread.delay 0.45;
  pi "watch.two-notify-count" (List.length !notified);
  (* watch survives clear (handle-based) *)
  reset ();
  notified := [];
  BJ.notify_hook := Some (fun j -> notified := j.BJ.id :: !notified);
  let w8 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"w8" () in
  BJ.watch w8;
  BJ.clear ();
  BJ.settle w8 BJ.Completed "x";
  pb "watch.after-clear-notified" (wait_until (fun () -> !notified <> []));
  (* watch poll raising: treated as None, keeps looping *)
  reset ();
  notified := [];
  BJ.notify_hook := Some (fun j -> notified := j.BJ.id :: !notified);
  let w9polls = ref 0 in
  let w9 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"w9"
      ~poll:(fun () -> incr w9polls;
             if !w9polls < 2 then failwith "wp" else Some (BJ.Completed, "ok")) () in
  BJ.watch w9;
  pb "watch.poll-raise-notified" (wait_until (fun () -> !notified <> []));
  pi "watch.poll-raise-polls" !w9polls;

  (* blocking register/background/unregister *)
  reset ();
  let bflag1 = BJ.register_blocking ~session_id:"s1" ~id:"b1"
      ~type_:"shell" ~title:"build" in
  let bflag2 = BJ.register_blocking ~session_id:"s1" ~id:"b2"
      ~type_:"codemode" ~title:"" in
  let bflag3 = BJ.register_blocking ~session_id:"s2" ~id:"b3"
      ~type_:"shell" ~title:"other" in
  pb "blocking.flags-false" (not !bflag1 && not !bflag2 && not !bflag3);
  p "blocking.background-all"
    (String.concat "," (List.map (fun (t, ti) -> t ^ ":" ^ ti)
                          (BJ.background_all "s1")));
  pb "blocking.flags-set" (!bflag1 && !bflag2 && not !bflag3);
  p "blocking.background-again"
    (Printf.sprintf "[%s]" (String.concat ","
       (List.map (fun (t, ti) -> t ^ ":" ^ ti) (BJ.background_all "s1"))));
  p "blocking.background-unknown"
    (Printf.sprintf "[%s]" (String.concat ","
       (List.map (fun (t, ti) -> t ^ ":" ^ ti) (BJ.background_all "nope"))));
  p "blocking.raw-order"
    (String.concat "," (List.map (fun b -> b.BJ.b_id) !BJ.blocking_entries));
  BJ.unregister_blocking "b3";
  p "blocking.after-unregister"
    (Printf.sprintf "[%s]" (String.concat ","
       (List.map (fun (t, ti) -> t ^ ":" ^ ti) (BJ.background_all "s2"))));
  pb "blocking.unregistered-flag" (not !bflag3);
  BJ.unregister_blocking "b1"; BJ.unregister_blocking "b2";
  (* re-register same id replaces, old flag orphaned, newest position *)
  let oflag = BJ.register_blocking ~session_id:"s1" ~id:"bx"
      ~type_:"shell" ~title:"old" in
  let _bflag4 = BJ.register_blocking ~session_id:"s1" ~id:"b4"
      ~type_:"shell" ~title:"four" in
  let nflag = BJ.register_blocking ~session_id:"s1" ~id:"bx"
      ~type_:"image" ~title:"new" in
  p "blocking.reregister-order"
    (String.concat "," (List.map (fun (t, ti) -> t ^ ":" ^ ti)
                          (BJ.background_all "s1")));
  pb "blocking.old-flag-orphan" (not !oflag);
  pb "blocking.new-flag-set" !nflag;
  BJ.unregister_blocking "bx"; BJ.unregister_blocking "b4";
  (* cross-session same blocking id replaces *)
  let xflag1 = BJ.register_blocking ~session_id:"s1" ~id:"shared"
      ~type_:"shell" ~title:"one" in
  let _xflag2 = BJ.register_blocking ~session_id:"s2" ~id:"shared"
      ~type_:"shell" ~title:"two" in
  p "blocking.cross-session-s1"
    (Printf.sprintf "[%s]" (String.concat ","
       (List.map (fun (t, ti) -> t ^ ":" ^ ti) (BJ.background_all "s1"))));
  p "blocking.cross-session-s2"
    (String.concat "," (List.map (fun (t, ti) -> t ^ ":" ^ ti)
                          (BJ.background_all "s2")));
  pb "blocking.cross-old-orphan" (not !xflag1);
  BJ.unregister_blocking "shared";

  (* synthetic text exact *)
  p "synthetic.empty" (BJ.background_synthetic_text []);
  p "synthetic.two" (BJ.background_synthetic_text
                       [("shell", "build"); ("codemode", "b2")]);

  (* blocking_hint: young none; backdated boundary >= 3.0;
     newest eligible first; flagged/other-session skipped *)
  reset ();
  let _hflag1 = BJ.register_blocking ~session_id:"s1" ~id:"hb1"
      ~type_:"shell" ~title:"t" in
  pb "hint.young-none" (BJ.blocking_hint "s1" = None);
  let backdate id secs =
    BJ.blocking_entries := List.map (fun b ->
      if b.BJ.b_id = id
      then { b with BJ.b_started = Unix.gettimeofday () -. secs } else b)
      !BJ.blocking_entries in
  backdate "hb1" 2.99;
  pb "hint.under-3-none" (BJ.blocking_hint "s1" = None);
  backdate "hb1" 3.0;
  p "hint.at-3" (Option.value (BJ.blocking_hint "s1") ~default:"-");
  let _hflag2 = BJ.register_blocking ~session_id:"s1" ~id:"hb2"
      ~type_:"shell" ~title:"t" in
  backdate "hb2" 10.0;
  p "hint.newest-first" (Option.value (BJ.blocking_hint "s1") ~default:"-");
  let _hflag3 = BJ.register_blocking ~session_id:"s1" ~id:"hb3"
      ~type_:"shell" ~title:"t" in
  p "hint.young-newest-skipped"
    (Option.value (BJ.blocking_hint "s1") ~default:"-");
  ignore (BJ.background_all "s1");
  pb "hint.flagged-none" (BJ.blocking_hint "s1" = None);
  pb "hint.other-session-none" (BJ.blocking_hint "s2" = None);
  BJ.unregister_blocking "hb1"; BJ.unregister_blocking "hb2";
  BJ.unregister_blocking "hb3";

  (* background_all reshuffle: mine moved to tail *)
  reset ();
  let _rf1 = BJ.register_blocking ~session_id:"s1" ~id:"rf1"
      ~type_:"shell" ~title:"1" in
  let _rf2 = BJ.register_blocking ~session_id:"s2" ~id:"rf2"
      ~type_:"shell" ~title:"2" in
  let _rf3 = BJ.register_blocking ~session_id:"s1" ~id:"rf3"
      ~type_:"shell" ~title:"3" in
  p "blocking.reshuffle-before"
    (String.concat "," (List.map (fun b -> b.BJ.b_id) !BJ.blocking_entries));
  p "blocking.reshuffle-return"
    (String.concat "," (List.map (fun (t, ti) -> t ^ ":" ^ ti)
                          (BJ.background_all "s1")));
  p "blocking.reshuffle-after"
    (String.concat "," (List.map (fun b -> b.BJ.b_id) !BJ.blocking_entries));
  BJ.unregister_blocking "rf1"; BJ.unregister_blocking "rf2";
  BJ.unregister_blocking "rf3";

  (* hook observes post-transition state / registration *)
  reset ();
  let seen = ref [] in
  BJ.updated_hook := Some (fun j ->
    seen := (j.BJ.id ^ "=" ^ BJ.status_to_string j.BJ.status
             ^ (if j.BJ.quiet_cancelled then "/quiet" else "")
             ^ (if List.exists (fun x -> x == j) (BJ.list j.BJ.session_id)
                then "/listed" else "/unlisted")) :: !seen);
  let hv = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"hv" () in
  BJ.settle hv BJ.Completed "x";
  let hv2 = BJ.register ~session_id:"s1" ~kind:BJ.Shell ~id:"hv2" () in
  ignore (BJ.cancel "s1" "hv2");
  ignore hv2;
  p "hook.observes" (String.concat "," (List.rev !seen));

  reset ();
  p "done" "ok"
