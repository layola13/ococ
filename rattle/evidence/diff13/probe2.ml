(* Slice 13 oracle probe 2: shared_cache semantics. *)
let p fmt = Printf.printf (fmt ^^ "\n%!")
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
  let h1 = SC.get_async cache ~key:"k" ~load () in
  let e = wait_poll h1 in
  p "sc first=%s loads=%d" (show_exit e) !loads;
  (* fresh hit: no reload *)
  let h2 = SC.get_async cache ~key:"k" ~load () in
  let e = wait_poll h2 in
  p "sc fresh=%s loads=%d" (show_exit e) !loads;
  SC.Virtual_clock.advance vc (SC.interval_ms - 1);
  let h3 = SC.get_async cache ~key:"k" ~load () in
  let e = wait_poll h3 in
  p "sc fresh-edge=%s loads=%d" (show_exit e) !loads;
  SC.Virtual_clock.advance vc 1;
  let h4 = SC.get_async cache ~key:"k" ~load () in
  let e = wait_poll h4 in
  p "sc stale=%s loads=%d" (show_exit e) !loads;
  (* force reloads even when fresh *)
  let h5 = SC.get_async cache ~key:"k" ~force:true ~load () in
  let e = wait_poll h5 in
  p "sc force=%s loads=%d" (show_exit e) !loads;
  (* custom interval *)
  SC.Virtual_clock.advance vc 100;
  let h6 = SC.get_async cache ~key:"k" ~interval_ms:50 ~load () in
  let e = wait_poll h6 in
  p "sc custom-interval=%s loads=%d" (show_exit e) !loads;
  (* failure stored and fresh *)
  let fl = ref 0 in
  let fload () = incr fl; SC.Failure "nope" in
  let hf = SC.get_async cache ~key:"f" ~load:fload () in
  let e = wait_poll hf in
  p "sc failure=%s loads=%d" (show_exit e) !fl;
  let hf2 = SC.get_async cache ~key:"f" ~load:fload () in
  let e = wait_poll hf2 in
  p "sc failure-fresh=%s loads=%d" (show_exit e) !fl;
  (* keep: failure after success keeps last good *)
  let mode = ref `Ok in
  let kload () =
    match !mode with `Ok -> SC.Success "good" | `Bad -> SC.Failure "bad"
  in
  let hk = SC.get_async cache ~key:"keep" ~load:kload () in
  p "sc keep-first=%s" (show_exit (wait_poll hk));
  mode := `Bad;
  SC.Virtual_clock.advance vc SC.interval_ms;
  let hk2 = SC.get_async cache ~key:"keep" ~load:kload () in
  p "sc keep-kept=%s" (show_exit (wait_poll hk2));
  (* keep=false: failure replaces *)
  let hk3 =
    SC.get_async cache ~key:"keep" ~force:true ~keep:(fun _ -> false)
      ~load:kload ()
  in
  p "sc keep-false=%s" (show_exit (wait_poll hk3));
  (* die/interrupt not kept: next get reloads immediately *)
  let dl = ref 0 in
  let dload () = incr dl; if !dl = 1 then SC.Die "boom" else SC.Success "alive" in
  let hd = SC.get_async cache ~key:"die" ~load:dload () in
  let e = wait_poll hd in
  p "sc die=%s loads=%d" (show_exit e) !dl;
  let hd2 = SC.get_async cache ~key:"die" ~load:dload () in
  let e = wait_poll hd2 in
  p "sc die-reload=%s loads=%d" (show_exit e) !dl;
  let il = ref 0 in
  let iload () =
    incr il; if !il = 1 then SC.Interrupt else SC.Success "resumed"
  in
  let hi = SC.get_async cache ~key:"int" ~load:iload () in
  let e = wait_poll hi in
  p "sc interrupt=%s loads=%d" (show_exit e) !il;
  let hi2 = SC.get_async cache ~key:"int" ~load:iload () in
  let e = wait_poll hi2 in
  p "sc interrupt-reload=%s loads=%d" (show_exit e) !il;
  (* die after success: last good remains, freshness from old time *)
  let mode2 = ref `Ok in
  let dload2 () =
    match !mode2 with `Ok -> SC.Success "good2" | `Die -> SC.Die "x"
  in
  let hd3 = SC.get_async cache ~key:"die2" ~load:dload2 () in
  p "sc die2-first=%s" (show_exit (wait_poll hd3));
  mode2 := `Die;
  let hd4 = SC.get_async cache ~key:"die2" ~force:true ~load:dload2 () in
  p "sc die2-die=%s" (show_exit (wait_poll hd4));
  let hd5 = SC.get_async cache ~key:"die2" ~load:dload2 () in
  p "sc die2-fresh-old=%s" (show_exit (wait_poll hd5));
  (* transient retry with backoff 1000/2000/4000, max 3 retries *)
  let vc2 = SC.Virtual_clock.make () in
  let cache2 = SC.make (SC.Virtual_clock.clock vc2) in
  let rl = ref 0 in
  let rload () =
    incr rl;
    if !rl <= 3 then SC.Failure "t" else SC.Success "recovered"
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
  (* retry exhausted: 4 attempts total, failure delivered *)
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
  (* non-transient failure: no retry even with classifier *)
  let nl = ref 0 in
  let nload () = incr nl; SC.Failure "perm" in
  let hn =
    SC.get_async cache2 ~key:"n" ~transient:(fun _ -> false) ~load:nload ()
  in
  let e = wait_poll hn in
  p "sc nontransient=%s loads=%d" (show_exit e) !nl;
  (* join: second caller while loading shares one load *)
  let vc3 = SC.Virtual_clock.make () in
  let cache3 = SC.make (SC.Virtual_clock.clock vc3) in
  let jl = ref 0 in
  let jload () =
    incr jl;
    if !jl = 1 then SC.Failure "t" else SC.Success "joined"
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
  (* eviction: unread > 24h dropped on next get_async *)
  let vc4 = SC.Virtual_clock.make () in
  let cache4 = SC.make (SC.Virtual_clock.clock vc4) in
  let vl = ref 0 in
  let vload () = incr vl; SC.Success (Printf.sprintf "v%d" !vl) in
  let hv = SC.get_async cache4 ~key:"v" ~load:vload () in
  ignore (wait_poll hv);
  SC.Virtual_clock.advance vc4 SC.unread_ms;
  let hv2 = SC.get_async cache4 ~key:"other" ~load:vload () in
  ignore (wait_poll hv2);
  let hv3 = SC.get_async cache4 ~key:"v" ~interval_ms:(SC.unread_ms * 2)
      ~load:vload () in
  let e = wait_poll hv3 in
  p "sc evict-edge=%s loads=%d" (show_exit e) !vl;
  (* hv3 read refreshed + unread extended to 2*interval *)
  SC.Virtual_clock.advance vc4 (SC.unread_ms + 1);
  let hv4 = SC.get_async cache4 ~key:"other2" ~load:vload () in
  ignore (wait_poll hv4);
  let hv5 = SC.get_async cache4 ~key:"v" ~interval_ms:(SC.unread_ms * 2)
      ~load:vload () in
  let e = wait_poll hv5 in
  p "sc evict-extended=%s loads=%d" (show_exit e) !vl;
  (* plain entry dropped after unread+1 *)
  let vc5 = SC.Virtual_clock.make () in
  let cache5 = SC.make (SC.Virtual_clock.clock vc5) in
  let wl = ref 0 in
  let wload () = incr wl; SC.Success (Printf.sprintf "w%d" !wl) in
  ignore (wait_poll (SC.get_async cache5 ~key:"w" ~load:wload ()));
  SC.Virtual_clock.advance vc5 (SC.unread_ms + 1);
  ignore (wait_poll (SC.get_async cache5 ~key:"x" ~load:wload ()));
  let hw = SC.get_async cache5 ~key:"w" ~interval_ms:(SC.unread_ms * 2)
      ~load:wload () in
  let e = wait_poll hw in
  p "sc evicted=%s loads=%d" (show_exit e) !wl;
  (* get = join get_async *)
  p "sc get=%s" (show_exit (SC.get cache5 ~key:"w" ~load:wload ()))
