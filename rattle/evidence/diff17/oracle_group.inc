(* Differential fragment, slice 17: Plugin_transform.State
   group machinery. Assumes helpers hex : string -> string
   and p : string -> string -> unit (prints label + hex)
   from the oracle driver, and module Plugin_transform
   (full cat-sla lib/plugin_transform.ml, Json dependency
   only). All names grp_-prefixed. Mirror: rattle_group.inc
   run_group(). *)
module GrpS = Plugin_transform.State

let grp_mk name =
  GrpS.create ~name ~initial:(fun () -> ref 0) ~editor:(fun r -> r)
    ~notify:(fun r -> Printf.printf "grp-notify %s %d\n" (hex name) !r)
    ()

let grp_mk_raise name raise_flag =
  GrpS.create ~name ~initial:(fun () -> ref 0) ~editor:(fun r -> r)
    ~notify:(fun r ->
      Printf.printf "grp-notify %s %d\n" (hex name) !r;
      if !raise_flag then failwith "listener-boom")
    ()

let grp_show label st =
  match GrpS.get st with
  | value ->
      Printf.printf "%s val=%d rev=%d\n" label !value (GrpS.revision st)
  | exception Failure message ->
      Printf.printf "%s err=%s rev=%d\n" label (hex message)
        (GrpS.revision st)

let grp_try label run =
  match run () with
  | () -> Printf.printf "%s ok\n" label
  | exception Failure message ->
      Printf.printf "%s err=%s\n" label (hex message)

let grp_report tag failure thunk =
  Printf.printf "grp-report %s state=%s cause=%s\n" tag
    (hex failure.GrpS.state)
    (hex (Printexc.to_string failure.GrpS.cause));
  thunk ()

let grp_add st delta = GrpS.transform st (fun r -> r := !r + delta)

let grp_add_fail st delta flag message =
  GrpS.transform st (fun r ->
      r := !r + delta;
      if !flag then failwith message)

let grp_run () =
  (* 1. grouped failure at registration; failed-group
        registration/dispose no-op; reload; ungrouped after *)
  let a = grp_mk "A" in
  let gref = ref None in
  let g1 =
    GrpS.group (fun failure thunk ->
        Printf.printf "grp-report 1 state=%s cause=%s failed=%b rev=%d\n"
          (hex failure.GrpS.state)
          (hex (Printexc.to_string failure.GrpS.cause))
          (match !gref with
          | Some g -> GrpS.group_failed g
          | None -> false)
          (GrpS.revision a);
        thunk ();
        Printf.printf "grp-report 1 after-thunk\n")
  in
  gref := Some g1;
  ignore (grp_add a 1);
  let dispose1 =
    GrpS.with_group g1 (fun () ->
        GrpS.transform a (fun r ->
            r := !r + 10;
            failwith "boom"))
  in
  grp_show "grp1a" a;
  Printf.printf "grp1a failed=%b\n" (GrpS.group_failed g1);
  dispose1 ();
  grp_show "grp1b dispose" a;
  let dispose1b =
    GrpS.with_group g1 (fun () -> grp_add a 100)
  in
  grp_show "grp1c failed-reg" a;
  dispose1b ();
  grp_show "grp1d failed-dispose" a;
  GrpS.reload a;
  grp_show "grp1e reload" a;
  ignore (grp_add a 2);
  grp_show "grp1f ungrouped-after" a;
  (* new group after failure works *)
  let g1b = GrpS.group (grp_report "1g") in
  ignore (GrpS.with_group g1b (fun () -> grp_add a 4));
  grp_show "grp1g new-group" a;

  (* 2. report saves thunk without calling; thunk later, twice *)
  let b = grp_mk "B" in
  let saved = ref (fun () -> ()) in
  let g2 =
    GrpS.group (fun failure thunk ->
        Printf.printf "grp-report 2 state=%s cause=%s\n"
          (hex failure.GrpS.state)
          (hex (Printexc.to_string failure.GrpS.cause));
        saved := thunk)
  in
  GrpS.with_group g2 (fun () ->
      ignore (grp_add b 5);
      ignore
        (GrpS.transform b (fun _ -> failwith "b-boom")));
  grp_show "grp2a" b;
  !saved ();
  grp_show "grp2b saved-thunk" b;
  !saved ();
  grp_show "grp2c thunk-twice" b;

  (* 3. cross-state regs X Y X Y(fail): owner dedupe order,
        detach invalidates each registration *)
  let x = grp_mk "X" and y = grp_mk "Y" in
  let fail3 = ref false in
  let g3 = GrpS.group (grp_report "3") in
  GrpS.with_group g3 (fun () ->
      ignore (grp_add x 1);
      ignore (grp_add y 10);
      ignore (grp_add x 2);
      ignore (grp_add_fail y 20 fail3 "y-boom"));
  fail3 := true;
  GrpS.reload y;
  grp_show "grp3 x" x;
  grp_show "grp3 y" y;
  Printf.printf "grp3 failed=%b\n" (GrpS.group_failed g3);

  (* 4. dispose grouped before disable: stale registration
        still thunk-notifies owner; live cross-state detach *)
  let c = grp_mk "C" and d = grp_mk "D" in
  let fail4 = ref false in
  let g4 = GrpS.group (grp_report "4") in
  let dispose_c = GrpS.with_group g4 (fun () -> grp_add c 1) in
  ignore
    (GrpS.with_group g4 (fun () -> grp_add_fail d 10 fail4 "d-boom"));
  dispose_c ();
  grp_show "grp4a disposed" c;
  fail4 := true;
  GrpS.reload d;
  grp_show "grp4b c" c;
  grp_show "grp4b d" d;
  (* manual disable after only-disposed registration *)
  let c2 = grp_mk "C2" in
  let g4b = GrpS.group (grp_report "4c") in
  let dispose_c2 = GrpS.with_group g4b (fun () -> grp_add c2 1) in
  dispose_c2 ();
  grp_show "grp4c disposed" c2;
  GrpS.disable g4b { GrpS.state = "manual4c"; cause = Failure "c4c" };
  grp_show "grp4d disable-stale" c2;

  (* 5. nested with_group restore; raising body; manual
        disables; with_group value *)
  let e = grp_mk "E" in
  let g5a = GrpS.group (grp_report "5a") in
  let g5b = GrpS.group (grp_report "5b") in
  GrpS.with_group g5a (fun () ->
      ignore (grp_add e 1);
      GrpS.with_group g5b (fun () -> ignore (grp_add e 10));
      ignore (grp_add e 100));
  grp_show "grp5a" e;
  GrpS.disable g5b { GrpS.state = "manual5b"; cause = Failure "m5b" };
  grp_show "grp5b disable-inner" e;
  Printf.printf "grp5b failed-a=%b failed-b=%b\n" (GrpS.group_failed g5a)
    (GrpS.group_failed g5b);
  GrpS.disable g5a { GrpS.state = "manual5a"; cause = Failure "m5a" };
  grp_show "grp5c disable-outer" e;
  let g5c = GrpS.group (grp_report "5d") in
  grp_try "grp5d body-raise" (fun () ->
      GrpS.with_group g5c (fun () -> failwith "body-boom"));
  ignore (grp_add e 7);
  GrpS.disable g5c { GrpS.state = "manual5d"; cause = Failure "m5d" };
  grp_show "grp5e ungrouped-after-raise" e;
  Printf.printf "grp5f with-group-value=%d\n"
    (GrpS.with_group g5c (fun () -> 42));
  (* nested raise caught inside outer restores outer *)
  let e2 = grp_mk "E2" in
  let g5d = GrpS.group (grp_report "5g-out") in
  let g5e = GrpS.group (grp_report "5g-in") in
  GrpS.with_group g5d (fun () ->
      grp_try "grp5g inner-raise" (fun () ->
          GrpS.with_group g5e (fun () -> failwith "inner-body"));
      ignore (grp_add e2 5));
  grp_show "grp5g" e2;
  GrpS.disable g5e { GrpS.state = "manual5g-in"; cause = Failure "m5gin" };
  grp_show "grp5h disable-inner" e2;
  GrpS.disable g5d { GrpS.state = "manual5g-out"; cause = Failure "m5gout" };
  grp_show "grp5i disable-outer" e2;

  (* 6. report raises: detach done, no notify, dirty rebuild *)
  let f = grp_mk "F" in
  let fail6 = ref false in
  let g6 =
    GrpS.group (fun failure _thunk ->
        Printf.printf "grp-report 6 state=%s cause=%s\n"
          (hex failure.GrpS.state)
          (hex (Printexc.to_string failure.GrpS.cause));
        failwith "report-boom")
  in
  ignore (grp_add f 1);
  ignore (GrpS.with_group g6 (fun () -> grp_add_fail f 10 fail6 "f-boom"));
  fail6 := true;
  grp_try "grp6 reload" (fun () -> GrpS.reload f);
  grp_show "grp6 get" f;
  Printf.printf "grp6 failed=%b\n" (GrpS.group_failed g6);

  (* 7. listener raises in thunk: remaining owners skipped;
        report catching thunk error still loses to outer *)
  let raise7 = ref false in
  let hx = grp_mk_raise "HX" raise7 and hy = grp_mk "HY" in
  let fail7 = ref false in
  let g7 = GrpS.group (grp_report "7") in
  GrpS.with_group g7 (fun () ->
      ignore (grp_add hy 10);
      ignore (grp_add_fail hx 1 fail7 "hx-boom"));
  fail7 := true;
  raise7 := true;
  grp_try "grp7 reload" (fun () -> GrpS.reload hx);
  raise7 := false;
  grp_show "grp7 hx" hx;
  grp_show "grp7 hy" hy;
  let raise7b = ref false in
  let cx = grp_mk_raise "CX" raise7b in
  let fail7b = ref false in
  let g7b =
    GrpS.group (fun failure thunk ->
        Printf.printf "grp-report 7b state=%s cause=%s\n"
          (hex failure.GrpS.state)
          (hex (Printexc.to_string failure.GrpS.cause));
        grp_try "grp7b thunk" thunk;
        Printf.printf "grp-report 7b done\n")
  in
  ignore
    (GrpS.with_group g7b (fun () -> grp_add_fail cx 1 fail7b "cx-boom"));
  fail7b := true;
  raise7b := true;
  grp_try "grp7b reload" (fun () -> GrpS.reload cx);
  raise7b := false;
  grp_show "grp7b get" cx;
  (* report calls thunk then raises *)
  let d7 = grp_mk "D7" in
  let fail7c = ref false in
  let g7c =
    GrpS.group (fun failure thunk ->
        Printf.printf "grp-report 7c state=%s cause=%s\n"
          (hex failure.GrpS.state)
          (hex (Printexc.to_string failure.GrpS.cause));
        thunk ();
        failwith "report-after-thunk")
  in
  ignore
    (GrpS.with_group g7c (fun () -> grp_add_fail d7 1 fail7c "d7-boom"));
  fail7c := true;
  grp_try "grp7c reload" (fun () -> GrpS.reload d7);
  grp_show "grp7c get" d7;

  (* 8. ungrouped before/after grouped failure; restart runs *)
  let h = grp_mk "H" in
  let runs = ref 0 in
  let g8 = GrpS.group (grp_report "8") in
  ignore
    (GrpS.transform h (fun r ->
         incr runs;
         r := !r + 1));
  ignore
    (GrpS.with_group g8 (fun () ->
         GrpS.transform h (fun r ->
             r := !r + 10;
             failwith "h-boom")));
  grp_show "grp8a" h;
  Printf.printf "grp8a runs=%d\n" !runs;
  let h2 = grp_mk "H2" in
  let fail8 = ref false in
  let runs8 = ref [] in
  let g8b = GrpS.group (grp_report "8b") in
  ignore
    (GrpS.with_group g8b (fun () ->
         GrpS.transform h2 (fun r ->
             runs8 := "grouped" :: !runs8;
             r := !r + 10;
             if !fail8 then failwith "h2-boom")));
  ignore
    (GrpS.transform h2 (fun r ->
         runs8 := "after" :: !runs8;
         r := !r + 100));
  runs8 := [];
  fail8 := true;
  GrpS.reload h2;
  grp_show "grp8b" h2;
  Printf.printf "grp8b runs=%s\n" (String.concat ";" (List.rev !runs8));
  (* report without thunk, ungrouped after *)
  let m8 = grp_mk "M8" in
  let fail8c = ref false in
  let g8c =
    GrpS.group (fun failure _thunk ->
        Printf.printf "grp-report 8c state=%s cause=%s\n"
          (hex failure.GrpS.state)
          (hex (Printexc.to_string failure.GrpS.cause)))
  in
  ignore
    (GrpS.with_group g8c (fun () -> grp_add_fail m8 10 fail8c "m8-boom"));
  ignore (grp_add m8 100);
  fail8c := true;
  GrpS.reload m8;
  grp_show "grp8c" m8;

  (* 9. manual disable twice / empty group *)
  let reports9 = ref 0 in
  let g9 =
    GrpS.group (fun failure thunk ->
        incr reports9;
        grp_report "9" failure thunk)
  in
  GrpS.disable g9 { GrpS.state = "s9"; cause = Failure "c9" };
  GrpS.disable g9 { GrpS.state = "s9b"; cause = Failure "c9b" };
  Printf.printf "grp9 reports=%d failed=%b\n" !reports9
    (GrpS.group_failed g9);
  let i9 = grp_mk "I9" in
  ignore (GrpS.with_group g9 (fun () -> grp_add i9 5));
  grp_show "grp9 failed-reg" i9;

  (* 10. report registers into same group + gets before thunk *)
  let j = grp_mk "J" in
  let gjref = ref None in
  let gj =
    GrpS.group (fun failure thunk ->
        Printf.printf "grp-report 10 state=%s cause=%s\n"
          (hex failure.GrpS.state)
          (hex (Printexc.to_string failure.GrpS.cause));
        (match !gjref with
        | Some g -> ignore (GrpS.with_group g (fun () -> grp_add j 50))
        | None -> ());
        grp_show "grp10 report-get" j;
        thunk ())
  in
  gjref := Some gj;
  ignore
    (GrpS.with_group gj (fun () ->
         GrpS.transform j (fun _ -> failwith "j-boom")));
  grp_show "grp10" j;

  (* 11. batch: failure inside, thunk queues deduped;
        manual disable inside batch *)
  let k = grp_mk "K" in
  let fail11 = ref false in
  let g11 = GrpS.group (grp_report "11") in
  ignore
    (GrpS.with_group g11 (fun () -> grp_add_fail k 3 fail11 "k-boom"));
  fail11 := true;
  GrpS.batch (fun () ->
      GrpS.reload k;
      grp_show "grp11 in-batch" k);
  grp_show "grp11" k;
  let l11 = grp_mk "L11" in
  let g11b = GrpS.group (grp_report "11b") in
  GrpS.with_group g11b (fun () ->
      ignore (grp_add l11 1);
      ignore (grp_add l11 2));
  GrpS.batch (fun () ->
      GrpS.disable g11b
        { GrpS.state = "manual11b"; cause = Failure "c11b" };
      Printf.printf "grp11b in-batch rev=%d\n" (GrpS.revision l11));
  grp_show "grp11b" l11;

  (* 12. shutdown-closed state: disable detaches, thunk
        changed no-op, failed registration no-op *)
  let l = grp_mk "L" in
  let g12 = GrpS.group (grp_report "12") in
  ignore (GrpS.with_group g12 (fun () -> grp_add l 4));
  GrpS.shutdown (fun () -> GrpS.reload l);
  grp_show "grp12 closed" l;
  GrpS.disable g12 { GrpS.state = "manual12"; cause = Failure "c12" };
  grp_show "grp12 disable" l;
  ignore (GrpS.with_group g12 (fun () -> grp_add l 9));
  grp_show "grp12 failed-reg" l;

  (* 13. cause quoting *)
  let m = grp_mk "M" in
  let g13 = GrpS.group (grp_report "13") in
  ignore
    (GrpS.with_group g13 (fun () ->
         GrpS.transform m (fun _ ->
             failwith "a\"b\\c\nd\te\x01\xff\x80")));
  grp_show "grp13" m;
  p "grp13 p-helper" "quoted";

  (* 14. self-dispose then raise grouped *)
  let n = grp_mk "N" and o = grp_mk "O" in
  let fail14 = ref false in
  let dispose_self = ref (fun () -> ()) in
  let g14 = GrpS.group (grp_report "14") in
  ignore (GrpS.with_group g14 (fun () -> grp_add o 10));
  dispose_self :=
    GrpS.with_group g14 (fun () ->
        GrpS.transform n (fun r ->
            r := !r + 1;
            if !fail14 then begin
              !dispose_self ();
              failwith "n-boom"
            end));
  fail14 := true;
  GrpS.reload n;
  grp_show "grp14 n" n;
  grp_show "grp14 o" o;

  (* 15. anonymous / no listener: registration does not run
        transform, get triggers, thunk changed invalidates *)
  let anon =
    GrpS.create ~initial:(fun () -> ref 0) ~editor:(fun r -> r) ()
  in
  let g15 = GrpS.group (grp_report "15") in
  ignore
    (GrpS.with_group g15 (fun () ->
         GrpS.transform anon (fun _ -> failwith "anon-boom")));
  Printf.printf "grp15 rev=%d failed=%b\n" (GrpS.revision anon)
    (GrpS.group_failed g15);
  grp_show "grp15 get" anon;
  let k15 =
    GrpS.create ~name:"K15" ~initial:(fun () -> ref 0)
      ~editor:(fun r -> r) ()
  in
  let g15b = GrpS.group (grp_report "15b") in
  ignore (grp_add k15 3);
  ignore
    (GrpS.with_group g15b (fun () ->
         GrpS.transform k15 (fun _ -> failwith "k15-boom")));
  Printf.printf "grp15b rev=%d failed=%b\n" (GrpS.revision k15)
    (GrpS.group_failed g15b);
  grp_show "grp15b get" k15;

  (* 16. registration during apply inherits current group *)
  let p16 = grp_mk "P16" in
  let once = ref false in
  let g16 = GrpS.group (grp_report "16") in
  GrpS.with_group g16 (fun () ->
      ignore
        (GrpS.transform p16 (fun r ->
             r := !r + 1;
             if not !once then begin
               once := true;
               ignore (grp_add p16 100)
             end)));
  grp_show "grp16" p16;
  GrpS.disable g16 { GrpS.state = "manual16"; cause = Failure "c16" };
  grp_show "grp16 disable" p16;

  (* 17. three owners regs A B C A: notify order *)
  let ea = grp_mk "EA" and eb = grp_mk "EB" and ec = grp_mk "EC" in
  let g17 = GrpS.group (grp_report "17") in
  GrpS.with_group g17 (fun () ->
      ignore (grp_add ea 1);
      ignore (grp_add eb 10);
      ignore (grp_add ec 100);
      ignore (grp_add ea 2));
  GrpS.disable g17 { GrpS.state = "manual17"; cause = Failure "c17" };
  grp_show "grp17 ea" ea;
  grp_show "grp17 eb" eb;
  grp_show "grp17 ec" ec;

  (* 18. two groups, same state *)
  let f18 = grp_mk "F18" in
  let fail18 = ref false in
  let g18a = GrpS.group (grp_report "18a") in
  let g18b = GrpS.group (grp_report "18b") in
  ignore
    (GrpS.with_group g18a (fun () ->
         grp_add_fail f18 1 fail18 "f18-boom"));
  ignore (GrpS.with_group g18b (fun () -> grp_add f18 10));
  fail18 := true;
  GrpS.reload f18;
  grp_show "grp18" f18;
  Printf.printf "grp18 failed-a=%b failed-b=%b\n"
    (GrpS.group_failed g18a) (GrpS.group_failed g18b);
  GrpS.disable g18b { GrpS.state = "manual18b"; cause = Failure "c18b" };
  grp_show "grp18 disable-b" f18;

  (* 19. dispose ungrouped triggers grouped failure *)
  let h19 = grp_mk "H19" in
  let fail19 = ref false in
  let g19 = GrpS.group (grp_report "19") in
  let dispose19 = grp_add h19 100 in
  ignore
    (GrpS.with_group g19 (fun () ->
         grp_add_fail h19 1 fail19 "h19-boom"));
  fail19 := true;
  dispose19 ();
  grp_show "grp19" h19;

  (* 20. manual disable inside transform during apply *)
  let i20 = grp_mk "I20" in
  let g20 = GrpS.group (grp_report "20") in
  let once20 = ref false in
  ignore
    (GrpS.with_group g20 (fun () ->
         GrpS.transform i20 (fun r ->
             r := !r + 1;
             if not !once20 then begin
               once20 := true;
               GrpS.disable g20
                 { GrpS.state = "inside20"; cause = Failure "c20" }
             end)));
  grp_show "grp20" i20;
  Printf.printf "grp20 failed=%b\n" (GrpS.group_failed g20)
