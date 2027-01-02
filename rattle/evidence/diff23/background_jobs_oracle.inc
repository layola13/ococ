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
