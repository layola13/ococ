(* Probe: Plugin_transform.State group machinery semantics.
   Oracle: cat-sla lib/plugin_transform.ml State (573-806),
   full file, only Json dependency. *)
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

let () =
  (* 1. grouped transform fails on registration notify-get:
        report after detach, thunk notifies, value rebuilt
        without group, dispose returned? *)
  let a = mk "A" in
  let gref = ref None in
  let g =
    S.group (fun f thunk ->
        say
          (Printf.sprintf "report:%s:%s:failed=%b:revA=%d" f.S.state
             (Printexc.to_string f.S.cause)
             (match !gref with Some g -> S.group_failed g | None -> false)
             (rev a));
        thunk ();
        say "report-after-thunk")
  in
  gref := Some g;
  ignore (S.transform a (fun r -> r := !r + 1));
  flush "1a ungrouped";
  let dispose =
    S.with_group g (fun () ->
        S.transform a (fun r ->
            r := !r + 10;
            failwith "boom"))
  in
  Printf.printf "1b val=%d rev=%d failed=%b\n" (getv a) (rev a)
    (S.group_failed g);
  flush "1b log";
  dispose ();
  Printf.printf "1c after dispose val=%d rev=%d\n" (getv a) (rev a);
  flush "1c log";
  (* failed group: later transform no-op, no changed *)
  let d2 =
    S.with_group g (fun () -> S.transform a (fun r -> r := !r + 100))
  in
  Printf.printf "1d failed-reg val=%d rev=%d\n" (getv a) (rev a);
  flush "1d log";
  d2 ();
  Printf.printf "1e failed-dispose rev=%d\n" (rev a);
  S.reload a;
  Printf.printf "1f reload val=%d rev=%d\n" (getv a) (rev a);
  flush "1f log";
  (* ungrouped after failure works *)
  ignore (S.transform a (fun r -> r := !r + 2));
  Printf.printf "1g val=%d rev=%d\n" (getv a) (rev a);
  flush "1g log";

  (* 2. report does NOT call thunk: no notify, dirty rebuild on get *)
  let b = mk "B" in
  let saved = ref (fun () -> ()) in
  let g2 =
    S.group (fun f thunk ->
        say ("report2:" ^ f.S.state);
        saved := thunk)
  in
  S.with_group g2 (fun () ->
      ignore (S.transform b (fun r -> r := !r + 5));
      ignore
        (S.transform b (fun _ -> failwith "b-boom")));
  Printf.printf "2a val=%d rev=%d\n" (getv b) (rev b);
  flush "2a log";
  !saved ();
  Printf.printf "2b after saved thunk val=%d rev=%d\n" (getv b) (rev b);
  flush "2b log";
  !saved ();
  Printf.printf "2c thunk twice rev=%d\n" (rev b);
  flush "2c log";

  (* 3. cross-state owner dedupe + notify order: regs A B A,
        then A B B A variant; failure triggered by reload get *)
  let mk3 tag =
    let x = mk (tag ^ "X") and y = mk (tag ^ "Y") in
    let fail = ref false in
    let g =
      S.group (fun f thunk ->
          say ("report3:" ^ f.S.state);
          thunk ())
    in
    S.with_group g (fun () ->
        ignore (S.transform x (fun r -> r := !r + 1));
        ignore (S.transform y (fun r -> r := !r + 10));
        ignore (S.transform x (fun r -> r := !r + 2));
        ignore
          (S.transform y (fun r ->
               r := !r + 20;
               if !fail then failwith "y-boom")));
    flush (tag ^ " setup");
    fail := true;
    (* reload Y: notify get fails grouped, disable detaches all *)
    S.reload y;
    Printf.printf "%s valX=%d revX=%d valY=%d revY=%d failed=%b\n" tag
      (getv x) (rev x) (getv y) (rev y) (S.group_failed g);
    flush (tag ^ " log")
  in
  mk3 "3";

  (* 4. dispose grouped before disable: owner not detached/notified
        for that reg; dispose after disable no-op *)
  let c = mk "C" and d = mk "D" in
  let g4 =
    S.group (fun f thunk ->
        say ("report4:" ^ f.S.state);
        thunk ())
  in
  let dc =
    S.with_group g4 (fun () -> S.transform c (fun r -> r := !r + 1))
  in
  let dd =
    S.with_group g4 (fun () ->
        S.transform d (fun _ -> failwith "d-boom-never"))
  in
  (* d transform above already failed at registration! *)
  Printf.printf "4a revC=%d revD=%d failed=%b\n" (rev c) (rev d)
    (S.group_failed g4);
  flush "4a log";
  dc ();
  dd ();
  Printf.printf "4b revC=%d revD=%d valC=%d\n" (rev c) (rev d) (getv c);
  flush "4b log";

  (* 4b. dispose-then-disable with deferred failure *)
  let c2 = mk "C2" and d2s = mk "D2" in
  let fail4 = ref false in
  let g4b =
    S.group (fun f thunk ->
        say ("report4b:" ^ f.S.state);
        thunk ())
  in
  let dc2 =
    S.with_group g4b (fun () -> S.transform c2 (fun r -> r := !r + 1))
  in
  ignore
    (S.with_group g4b (fun () ->
         S.transform d2s (fun r ->
             r := !r + 10;
             if !fail4 then failwith "d2-boom")));
  flush "4c setup";
  dc2 ();
  Printf.printf "4d disposed revC2=%d valC2=%d\n" (rev c2) (getv c2);
  flush "4d log";
  fail4 := true;
  S.reload d2s;
  Printf.printf "4e revC2=%d revD2=%d valC2=%d valD2=%d\n" (rev c2)
    (rev d2s) (getv c2) (getv d2s);
  flush "4e log";

  (* 5. nested with_group restore, incl raising body *)
  let e = mk "E" in
  let g5a = S.group (fun f t -> say ("report5a:" ^ f.S.state); t ()) in
  let g5b = S.group (fun f t -> say ("report5b:" ^ f.S.state); t ()) in
  S.with_group g5a (fun () ->
      ignore (S.transform e (fun r -> r := !r + 1));
      S.with_group g5b (fun () ->
          ignore (S.transform e (fun r -> r := !r + 10)));
      ignore (S.transform e (fun r -> r := !r + 100)));
  Printf.printf "5a val=%d\n" (getv e);
  flush "5a log";
  S.disable g5b { S.state = "manual"; cause = Failure "m5b" };
  Printf.printf "5b after disable g5b val=%d rev=%d failedB=%b failedA=%b\n"
    (getv e) (rev e) (S.group_failed g5b) (S.group_failed g5a);
  flush "5b log";
  S.disable g5a { S.state = "manual"; cause = Failure "m5a" };
  Printf.printf "5c after disable g5a val=%d rev=%d\n" (getv e) (rev e);
  flush "5c log";
  (* raising with_group body restores previous (none) *)
  let g5c = S.group (fun f t -> say ("report5c:" ^ f.S.state); t ()) in
  (try
     S.with_group g5c (fun () -> failwith "body-boom")
   with Failure m -> say ("caught:" ^ m));
  ignore (S.transform e (fun r -> r := !r + 7));
  S.disable g5c { S.state = "manual"; cause = Failure "m5c" };
  Printf.printf "5d val=%d (7 kept => ungrouped after raise)\n" (getv e);
  flush "5d log";
  (* with_group returns value *)
  Printf.printf "5e with_group value=%d\n"
    (S.with_group g5c (fun () -> 42));

  (* 6. report raises: propagates out of get/registration,
        detach already done, no notify, dirty? *)
  let f6 = mk "F" in
  let fail6 = ref false in
  let g6 =
    S.group (fun _f _t ->
        say "report6";
        failwith "report-boom")
  in
  ignore (S.transform f6 (fun r -> r := !r + 1));
  ignore
    (S.with_group g6 (fun () ->
         S.transform f6 (fun r ->
             r := !r + 10;
             if !fail6 then failwith "f-boom")));
  flush "6a setup";
  fail6 := true;
  (try S.reload f6 with Failure m -> say ("caught6:" ^ m));
  Printf.printf "6b rev=%d failed=%b\n" (rev f6) (S.group_failed g6);
  flush "6b log";
  Printf.printf "6c get val=%d rev=%d\n" (getv f6) (rev f6);
  flush "6c log";

  (* 7. notify listener raises during thunk: remaining owners
        skipped, propagates; order check *)
  let g7x =
    S.create ~name:"GX" ~initial:(fun () -> ref 0) ~editor:(fun r -> r)
      ~notify:(fun r ->
        say (Printf.sprintf "notify:GX=%d" !r);
        failwith "listener-boom")
      ()
  in
  let g7y = mk "GY" in
  let fail7 = ref false in
  let g7 =
    S.group (fun f thunk ->
        say ("report7:" ^ f.S.state);
        thunk ())
  in
  (* regs: GY then GX(failing); registrations cons: GX,GY;
     notifications first-seen GX then GY prepended -> [GY;GX],
     thunk rev -> GX first, raises, GY skipped *)
  ignore
    (S.with_group g7 (fun () ->
         S.transform g7y (fun r -> r := !r + 10)));
  (* GX registration notify would raise listener immediately;
     register inside batch to defer, then clear? batch flush
     notifies GX and raises. Instead register GX transform
     while closed? Use batch + shutdown? Simpler: listener
     raises only when flag set. *)
  flush "7a setup";
  ignore g7x;
  ignore fail7;

  (* 7b redo with flag listener *)
  let raise7 = ref false in
  let hx =
    S.create ~name:"HX" ~initial:(fun () -> ref 0) ~editor:(fun r -> r)
      ~notify:(fun r ->
        say (Printf.sprintf "notify:HX=%d" !r);
        if !raise7 then failwith "listener-boom")
      ()
  in
  let hy = mk "HY" in
  let fail7b = ref false in
  let g7b =
    S.group (fun f thunk ->
        say ("report7b:" ^ f.S.state);
        thunk ())
  in
  S.with_group g7b (fun () ->
      ignore (S.transform hy (fun r -> r := !r + 10));
      ignore
        (S.transform hx (fun r ->
             r := !r + 1;
             if !fail7b then failwith "hx-boom")));
  flush "7b setup";
  fail7b := true;
  raise7 := true;
  (try S.reload hx with Failure m -> say ("caught7b:" ^ m));
  Printf.printf "7c revHX=%d revHY=%d failed=%b\n" (rev hx) (rev hy)
    (S.group_failed g7b);
  flush "7c log";
  raise7 := false;
  Printf.printf "7d valHX=%d valHY=%d\n" (getv hx) (getv hy);
  flush "7d log";

  (* 8. ungrouped transform after grouped failing one:
        does apply continue / commit partial? (version changed
        by detach => restart, ungrouped runs in rebuild) *)
  let h = mk "H" in
  let runs = ref 0 in
  let g8 = S.group (fun f t -> say ("report8:" ^ f.S.state); t ()) in
  ignore
    (S.transform h (fun r ->
         incr runs;
         r := !r + 1));
  ignore
    (S.with_group g8 (fun () ->
         S.transform h (fun r ->
             r := !r + 10;
             failwith "h-boom")));
  Printf.printf "8a val=%d rev=%d runs=%d\n" (getv h) (rev h) !runs;
  flush "8a log";
  (* ungrouped registered after failure *)
  ignore
    (S.transform h (fun r ->
         incr runs;
         r := !r + 100));
  Printf.printf "8b val=%d runs=%d\n" (getv h) !runs;
  flush "8b log";

  (* 8b. grouped failing transform NOT last: ungrouped after it
        registered before failure triggers *)
  let h2 = mk "H2" in
  let fail8 = ref false in
  let runs8 = ref [] in
  let g8b = S.group (fun f t -> say ("report8b:" ^ f.S.state); t ()) in
  ignore
    (S.with_group g8b (fun () ->
         S.transform h2 (fun r ->
             runs8 := "grouped" :: !runs8;
             r := !r + 10;
             if !fail8 then failwith "h2-boom")));
  ignore
    (S.transform h2 (fun r ->
         runs8 := "after" :: !runs8;
         r := !r + 100));
  flush "8c setup";
  runs8 := [];
  fail8 := true;
  S.reload h2;
  Printf.printf "8d val=%d runs=[%s]\n" (getv h2)
    (String.concat ";" (List.rev !runs8));
  flush "8d log";

  (* 9. manual disable twice; second report not called;
        disable empty group; transform into it no-op *)
  let reports9 = ref 0 in
  let g9 =
    S.group (fun _f t ->
        incr reports9;
        t ())
  in
  S.disable g9 { S.state = "s9"; cause = Failure "c9" };
  S.disable g9 { S.state = "s9b"; cause = Failure "c9b" };
  Printf.printf "9a reports=%d failed=%b\n" !reports9 (S.group_failed g9);
  let i9 = mk "I9" in
  ignore
    (S.with_group g9 (fun () -> S.transform i9 (fun r -> r := !r + 5)));
  Printf.printf "9b val=%d rev=%d\n" (getv i9) (rev i9);
  flush "9b log";

  (* 10. report registers into same group (failed => no-op)
         and gets owner before thunk *)
  let j2 = mk "J2" in
  let gj2ref = ref None in
  let gj2 =
    S.group (fun f thunk ->
        say ("report10b:" ^ f.S.state);
        (match !gj2ref with
        | Some g ->
            ignore
              (S.with_group g (fun () ->
                   S.transform j2 (fun r -> r := !r + 50)))
        | None -> ());
        say (Printf.sprintf "report-get J2=%d rev=%d" (getv j2) (rev j2));
        thunk ())
  in
  gj2ref := Some gj2;
  ignore
    (S.with_group gj2 (fun () ->
         S.transform j2 (fun _ -> failwith "j2-boom")));
  Printf.printf "10b val=%d rev=%d\n" (getv j2) (rev j2);
  flush "10b log";

  (* 11. batch: grouped failure inside batch, thunk changed
         queues batch notification deduped *)
  let k = mk "K" in
  let fail11 = ref false in
  let g11 = S.group (fun f t -> say ("report11:" ^ f.S.state); t ()) in
  ignore
    (S.with_group g11 (fun () ->
         S.transform k (fun r ->
             r := !r + 3;
             if !fail11 then failwith "k-boom")));
  flush "11a setup";
  fail11 := true;
  S.batch (fun () ->
      S.reload k;
      say (Printf.sprintf "in-batch val=%d rev=%d" (getv k) (rev k)));
  Printf.printf "11b val=%d rev=%d\n" (getv k) (rev k);
  flush "11b log";

  (* 12. closed (shutdown) state with grouped transform:
         disable removes, thunk changed no-op *)
  let l = mk "L" in
  let g12 = S.group (fun f t -> say ("report12:" ^ f.S.state); t ()) in
  ignore
    (S.with_group g12 (fun () -> S.transform l (fun r -> r := !r + 4)));
  flush "12a setup";
  S.shutdown (fun () -> S.reload l);
  Printf.printf "12b val=%d rev=%d\n" (getv l) (rev l);
  flush "12b log";
  S.disable g12 { S.state = "manual12"; cause = Failure "c12" };
  Printf.printf "12c val=%d rev=%d failed=%b\n" (getv l) (rev l)
    (S.group_failed g12);
  flush "12c log";
  ignore
    (S.with_group g12 (fun () -> S.transform l (fun r -> r := !r + 9)));
  Printf.printf "12d val=%d rev=%d\n" (getv l) (rev l);
  flush "12d log";

  (* 13. cause quoting: weird bytes *)
  let m = mk "M" in
  let g13 =
    S.group (fun f t ->
        say
          (Printf.sprintf "report13:%s:%s" f.S.state
             (Printexc.to_string f.S.cause));
        t ())
  in
  ignore
    (S.with_group g13 (fun () ->
         S.transform m (fun _ -> failwith "a\"b\\c\nd\te\x01\xff\x80")));
  flush "13 log";

  (* 14. transform self-disposes then raises grouped:
         disable remove self=false, others detached *)
  let n = mk "N" and o = mk "O" in
  let fail14 = ref false in
  let dispose_self = ref (fun () -> ()) in
  let g14 = S.group (fun f t -> say ("report14:" ^ f.S.state); t ()) in
  ignore
    (S.with_group g14 (fun () -> S.transform o (fun r -> r := !r + 10)));
  dispose_self :=
    S.with_group g14 (fun () ->
        S.transform n (fun r ->
            r := !r + 1;
            if !fail14 then begin
              !dispose_self ();
              failwith "n-boom"
            end));
  flush "14a setup";
  fail14 := true;
  S.reload n;
  Printf.printf "14b valN=%d revN=%d valO=%d revO=%d failed=%b\n" (getv n)
    (rev n) (getv o) (rev o) (S.group_failed g14);
  flush "14b log";

  (* 15. anonymous default name in failure.state *)
  let anon =
    S.create ~initial:(fun () -> ref 0) ~editor:(fun r -> r) ()
  in
  let g15 =
    S.group (fun f t -> say ("report15:" ^ f.S.state); t ())
  in
  ignore
    (S.with_group g15 (fun () ->
         S.transform anon (fun _ -> failwith "anon-boom")));
  flush "15 log";

  (* 16. grouped transform registers another transform during
         apply (current_group still set?) *)
  let p16 = mk "P16" in
  let once = ref false in
  let g16 = S.group (fun f t -> say ("report16:" ^ f.S.state); t ()) in
  S.with_group g16 (fun () ->
      ignore
        (S.transform p16 (fun r ->
             r := !r + 1;
             if not !once then begin
               once := true;
               ignore (S.transform p16 (fun r2 -> r2 := !r2 + 100))
             end)));
  Printf.printf "16a val=%d rev=%d\n" (getv p16) (rev p16);
  flush "16a log";
  S.disable g16 { S.state = "manual16"; cause = Failure "c16" };
  Printf.printf "16b val=%d rev=%d\n" (getv p16) (rev p16);
  flush "16b log"
