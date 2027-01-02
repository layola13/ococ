(* Probe 2: group edge cases. *)
module S = Plugin_transform.State

let log = ref []
let say s = log := s :: !log
let flush label =
  Printf.printf "%s [%s]\n" label (String.concat ";" (List.rev !log));
  log := []

let mk name =
  S.create ~name ~initial:(fun () -> ref 0) ~editor:(fun r -> r)
    ~notify:(fun r -> say (Printf.sprintf "notify:%s=%d" name !r))
    ()

let getv st = !(S.get st)
let rev st = S.revision st
let show label st =
  let v = getv st in
  Printf.printf "%s val=%d rev=%d\n" label v (rev st);
  flush (label ^ " log")

let () =
  (* A. anonymous + no listener: registration does not run
        transform; get triggers failure, state=anonymous *)
  let anon = S.create ~initial:(fun () -> ref 0) ~editor:(fun r -> r) () in
  let ga =
    S.group (fun f t ->
        say ("reportA:" ^ f.S.state ^ ":" ^ Printexc.to_string f.S.cause);
        t ())
  in
  ignore
    (S.with_group ga (fun () ->
         S.transform anon (fun _ -> failwith "anon-boom")));
  Printf.printf "A1 rev=%d failed=%b\n" (rev anon) (S.group_failed ga);
  flush "A1 log";
  show "A2" anon;
  Printf.printf "A2 failed=%b\n" (S.group_failed ga);

  (* B. disposed grouped reg: manual disable still thunk-notifies
        owner (stale registration), no detach invalidate *)
  let b = mk "B" in
  let gb = S.group (fun f t -> say ("reportB:" ^ f.S.state); t ()) in
  let db =
    S.with_group gb (fun () -> S.transform b (fun r -> r := !r + 1))
  in
  db ();
  show "B1 disposed" b;
  S.disable gb { S.state = "manualB"; cause = Failure "cb" };
  show "B2 after disable" b;

  (* C. report catches thunk listener error, returns Ok *)
  let raise_c = ref false in
  let c =
    S.create ~name:"C" ~initial:(fun () -> ref 0) ~editor:(fun r -> r)
      ~notify:(fun r ->
        say (Printf.sprintf "notify:C=%d" !r);
        if !raise_c then failwith "listener-c")
      ()
  in
  let fail_c = ref false in
  let gc =
    S.group (fun f t ->
        say ("reportC:" ^ f.S.state);
        (try t () with Failure m -> say ("report-caught:" ^ m));
        say "reportC-done")
  in
  ignore
    (S.with_group gc (fun () ->
         S.transform c (fun r ->
             r := !r + 1;
             if !fail_c then failwith "c-boom")));
  flush "C setup";
  fail_c := true;
  raise_c := true;
  (try S.reload c with Failure m -> say ("outer-caught:" ^ m));
  raise_c := false;
  show "C1" c;

  (* D. report calls thunk then raises *)
  let d = mk "D" in
  let fail_d = ref false in
  let gd =
    S.group (fun f t ->
        say ("reportD:" ^ f.S.state);
        t ();
        failwith "report-after-thunk")
  in
  ignore
    (S.with_group gd (fun () ->
         S.transform d (fun r ->
             r := !r + 1;
             if !fail_d then failwith "d-boom")));
  flush "D setup";
  fail_d := true;
  (try S.reload d with Failure m -> say ("outer-caughtD:" ^ m));
  show "D1" d;

  (* E. three owners regs A B C A, manual disable notify order *)
  let ea = mk "EA" and eb = mk "EB" and ec = mk "EC" in
  let ge = S.group (fun f t -> say ("reportE:" ^ f.S.state); t ()) in
  S.with_group ge (fun () ->
      ignore (S.transform ea (fun r -> r := !r + 1));
      ignore (S.transform eb (fun r -> r := !r + 10));
      ignore (S.transform ec (fun r -> r := !r + 100));
      ignore (S.transform ea (fun r -> r := !r + 2)));
  flush "E setup";
  S.disable ge { S.state = "manualE"; cause = Failure "ce" };
  Printf.printf "E revEA=%d revEB=%d revEC=%d\n" (rev ea) (rev eb) (rev ec);
  flush "E log";

  (* F. two groups same state; fail one, other survives *)
  let f = mk "F" in
  let fail_f = ref false in
  let gf1 = S.group (fun f_ t -> say ("reportF1:" ^ f_.S.state); t ()) in
  let gf2 = S.group (fun f_ t -> say ("reportF2:" ^ f_.S.state); t ()) in
  ignore
    (S.with_group gf1 (fun () ->
         S.transform f (fun r ->
             r := !r + 1;
             if !fail_f then failwith "f1-boom")));
  ignore
    (S.with_group gf2 (fun () -> S.transform f (fun r -> r := !r + 10)));
  flush "F setup";
  fail_f := true;
  S.reload f;
  show "F1" f;
  Printf.printf "F failed1=%b failed2=%b\n" (S.group_failed gf1)
    (S.group_failed gf2);
  S.disable gf2 { S.state = "manualF2"; cause = Failure "cf2" };
  show "F2" f;

  (* G. nested with_group raise caught inside outer: outer restored *)
  let g = mk "G" in
  let gg_out = S.group (fun f t -> say ("reportGout:" ^ f.S.state); t ()) in
  let gg_in = S.group (fun f t -> say ("reportGin:" ^ f.S.state); t ()) in
  S.with_group gg_out (fun () ->
      (try
         S.with_group gg_in (fun () -> failwith "inner-body")
       with Failure m -> say ("caughtG:" ^ m));
      ignore (S.transform g (fun r -> r := !r + 5)));
  show "G1" g;
  S.disable gg_in { S.state = "manualGin"; cause = Failure "cgin" };
  show "G2 disable inner" g;
  S.disable gg_out { S.state = "manualGout"; cause = Failure "cgout" };
  show "G3 disable outer" g;

  (* H. dispose ungrouped triggers rebuild where grouped fails *)
  let h = mk "H" in
  let fail_h = ref false in
  let gh = S.group (fun f t -> say ("reportH:" ^ f.S.state); t ()) in
  let dh = S.transform h (fun r -> r := !r + 100) in
  ignore
    (S.with_group gh (fun () ->
         S.transform h (fun r ->
             r := !r + 1;
             if !fail_h then failwith "h-boom")));
  flush "H setup";
  fail_h := true;
  dh ();
  show "H1 after dispose" h;

  (* I. manual disable from inside transform during apply,
        transform returns normally *)
  let i = mk "I" in
  let gi = S.group (fun f t -> say ("reportI:" ^ f.S.state); t ()) in
  let once_i = ref false in
  ignore
    (S.with_group gi (fun () ->
         S.transform i (fun r ->
             r := !r + 1;
             if not !once_i then begin
               once_i := true;
               S.disable gi { S.state = "insideI"; cause = Failure "ci" }
             end)));
  show "I1" i;
  Printf.printf "I failed=%b\n" (S.group_failed gi);

  (* J. Invalid_argument cause *)
  let j = mk "J" in
  let gj =
    S.group (fun f t ->
        say ("reportJ:" ^ Printexc.to_string f.S.cause);
        t ())
  in
  ignore
    (S.with_group gj (fun () ->
         S.transform j (fun _ -> raise (Invalid_argument "bad-arg"))));
  flush "J log";

  (* K. no-listener state, report thunk: changed invalidates
        but no get; outer get rebuilds *)
  let k = S.create ~name:"K" ~initial:(fun () -> ref 0) ~editor:(fun r -> r) () in
  let gk =
    S.group (fun f t ->
        say ("reportK:" ^ f.S.state);
        t ();
        say "reportK-after")
  in
  ignore (S.transform k (fun r -> r := !r + 3));
  ignore
    (S.with_group gk (fun () ->
         S.transform k (fun _ -> failwith "k-boom")));
  Printf.printf "K1 rev=%d failed=%b\n" (rev k) (S.group_failed gk);
  flush "K1 log";
  show "K2" k;

  (* L. batch manual disable: thunk changed queues, flush once *)
  let l = mk "L" in
  let gl = S.group (fun f t -> say ("reportL:" ^ f.S.state); t ()) in
  S.with_group gl (fun () ->
      ignore (S.transform l (fun r -> r := !r + 1));
      ignore (S.transform l (fun r -> r := !r + 2)));
  flush "L setup";
  S.batch (fun () ->
      S.disable gl { S.state = "manualL"; cause = Failure "cl" };
      say (Printf.sprintf "in-batch rev=%d" (rev l)));
  show "L1" l;

  (* M. report does not call thunk, ungrouped after grouped:
        outer listener once with rebuilt value *)
  let m = mk "M" in
  let fail_m = ref false in
  let gm = S.group (fun f _t -> say ("reportM:" ^ f.S.state)) in
  ignore
    (S.with_group gm (fun () ->
         S.transform m (fun r ->
             r := !r + 10;
             if !fail_m then failwith "m-boom")));
  ignore (S.transform m (fun r -> r := !r + 100));
  flush "M setup";
  fail_m := true;
  S.reload m;
  show "M1" m
