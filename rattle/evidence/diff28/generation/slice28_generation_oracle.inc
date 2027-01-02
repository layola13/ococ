(* Slice 28 differential driver (oracle side): generation
   (337 lines, deps Json only). Scenario-for-scenario mirror
   of slice28_generation_rattle.inc; probe scenarios from
   probe_generation.ml plus counterexample supplements
   (x01-x20). Prints hex so non-UTF8 bytes are exact; floats
   print as Int64 bits. Compile beside verbatim copies of
   cat-sla lib/json.ml and lib/generation.ml:
   ocamlc -w -a -thread unix.cma threads.cma json.ml
     generation.ml oracle_main.ml
   where oracle_main.ml is this file plus
   let () = slice28_generation_run (). *)
module G = Generation

let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let p l s = Printf.printf "%s %s\n" l (hex s)
let pi l i = Printf.printf "%s %d\n" l i
let pb l b = Printf.printf "%s %b\n" l b
let s28_pf l f = p l (Int64.to_string (Int64.bits_of_float f))
let s28_pfo l = function None -> p l "<none>" | Some f -> s28_pf l f

let s28_opt_s = function None -> "<none>" | Some s -> s
let s28_opt_i = function None -> "<none>" | Some i -> string_of_int i

let s28_err_repr (e : G.error) =
  String.concat "|"
    [ e.tag; e.message; s28_opt_s e.problem; s28_opt_s e.scope;
      s28_opt_i e.timeout_ms; string_of_bool e.retryable ]

let s28_pe l e = p l (s28_err_repr e)

(* ---------- make_error / running / status ---------- *)
let slice28_generation_section1 () =
  s28_pe "e01" (G.make_error ~tag:"T" ~message:"m" ());
  s28_pe "e02"
    (G.make_error ~tag:"T" ~message:"m" ~problem:"p" ~scope:"s"
       ~timeout_ms:42 ~retryable:true ());
  s28_pe "e03" (G.make_error ~tag:"" ~message:"" ~retryable:true ());
  s28_pe "e04" (G.make_error ~tag:"T" ~message:"m" ~timeout_ms:(-7) ());
  let statuses =
    [ ("running", G.Running (G.running ()));
      ("completed", G.Completed);
      ("failed", G.Failed (G.make_error ~tag:"X" ~message:"y" ()));
      ("cancelled", G.Cancelled); ("expired", G.Expired) ]
  in
  List.iter
    (fun (name, st) ->
      p ("st-" ^ name) (G.status_name st);
      pb ("term-" ^ name) (G.is_terminal st))
    statuses;
  p "obs-empty"
    (Json.to_string (G.observation_json (G.observation "id1" (G.running ()))));
  let full =
    G.running ~progress:0.5 ~window:2. ~total_windows:4.
      ~rendered_seconds:12.5 ~eta_seconds:30. ~queue_position:3.
      ~queue_wait_seconds:9. ~phase:"render" ~step:7. ~total_steps:10.
      ~refine_step:1. ~refine_total:2. ~preview_urls:[ "u1"; "u2" ] ()
  in
  p "obs-full"
    (Json.to_string (G.observation_json (G.observation "id2" full)));
  p "obs-preview-empty"
    (Json.to_string
       (G.observation_json
          (G.observation "" (G.running ~preview_urls:[] ()))));
  p "obs-escapes"
    (Json.to_string
       (G.observation_json
          (G.observation "a\"b\\c\001\255"
             (G.running ~phase:"p\nq" ~preview_urls:[ "\254x" ] ()))));
  (* %g surface via progress *)
  List.iteri
    (fun i v ->
      p
        (Printf.sprintf "g%02d" i)
        (Json.to_string
           (G.observation_json
              (G.observation "i" (G.running ~progress:v ())))))
    [ 0.; -0.; 0.5; 1. /. 3.; 123456.; 1234567.; 100000.; 999999.;
      9999999.; 0.0001; 0.00001; 1e20; 1e-20; infinity; neg_infinity;
      nan; 2.5; 123.456; 0.000123456; 999999.5; -1.5; 1e6; 1e-4;
      9.999999e5; 0.1 ]

(* ---------- duration_of_string ---------- *)
let slice28_generation_section2 () =
  List.iteri
    (fun i s ->
      s28_pfo (Printf.sprintf "dur%02d" i) (G.duration_of_string s))
    [ "0"; "5"; "5."; ".5"; "+5"; "-5"; "-0"; "1e3"; "1e-3"; "0x10";
      "0x1p4"; "1_000"; "inf"; "-inf"; "infinity"; "nan"; " 5 ";
      "\t5\n"; "\0125\012"; "\0115"; "5 seconds"; "5 second"; "5 s";
      "5 ms"; "5 millis"; "5 milli"; "5 us"; "5 micros"; "5 micro";
      "5 ns"; "5 nanos"; "5 nano"; "5 m"; "5 minutes"; "5 minute";
      "5 h"; "5 hours"; "5 hour"; "5 d"; "5 days"; "5 day"; "5 w";
      "5 weeks"; "5 week"; "5  seconds"; " 5 seconds "; "5\tseconds";
      "5 seconds extra"; "seconds"; "5 sec"; "5 S"; "5 Seconds";
      "5.5s"; ""; " "; "abc"; "5 abc"; "-2 minutes"; "1e308 weeks";
      "1e-320 ns"; "0.1 ms"; "2.5 hours"; "5. seconds"; ".5 s";
      "+.5 s"; "0x1p4 s"; "1_0 s"; "inf s"; "nan s"; "-inf s";
      "5\194\160seconds"; "5 seconds\t"; "5 \t seconds"; "5  ";
      "0 seconds"; "-0 seconds"; "1e2 ms"; "5e-3 seconds" ]

(* ---------- format_duration ---------- *)
let slice28_generation_section3 () =
  List.iteri
    (fun i v -> p (Printf.sprintf "fmt%02d" i) (G.format_duration v))
    [ 0.; -0.; -1.; -1000.; nan; infinity; neg_infinity; 0.0001;
      0.0004; 0.001; 0.0015; 0.01; 0.1; 0.5; 0.999; 0.9999; 1.; 1.5;
      1.0004; 1.001; 1.010; 1.100; 9.9999; 999.; 999.5; 999.9999;
      1000.; 1500.; 59999.; 60000.; 90000.; 61000.; 3599999.;
      3600000.; 5400000.; 86399999.; 86400000.; 129600000.;
      604800000.; 1e12; 86400000. *. 4611686018427387904.;
      86400000. *. 1e10; 123456789.; 0.0000001; 5e-7; 0.0025; 2.675;
      1.0005; 60000.5; 3600000. *. 1.0004; 999.9; 86400000. *. 2.5;
      0.0009; 0.0014; 59999.9; 3600000. *. 1.5; 1000. *. 1.0004 ]

(* ---------- polling / timeout_error ---------- *)
let s28_ppoll l = function
  | Ok (pol : G.polling) ->
      p l
        (Int64.to_string (Int64.bits_of_float pol.interval_ms)
        ^ "/" ^ Int64.to_string (Int64.bits_of_float pol.timeout_ms))
  | Error e -> p l ("ERR:" ^ s28_err_repr e)

let slice28_generation_section4 () =
  s28_ppoll "poll01" (G.polling ());
  s28_ppoll "poll02" (G.polling ~interval:"2 seconds" ());
  s28_ppoll "poll03" (G.polling ~timeout:"2 minutes" ());
  s28_ppoll "poll04" (G.polling ~interval:"100" ~timeout:"200" ());
  s28_ppoll "poll05" (G.polling ~interval:"bogus" ());
  s28_ppoll "poll06" (G.polling ~timeout:"bogus" ());
  s28_ppoll "poll07" (G.polling ~interval:"bad1" ~timeout:"bad2" ());
  s28_ppoll "poll08" (G.polling ~interval:" 5 parsecs " ());
  s28_ppoll "poll09" (G.polling ~interval:"" ());
  s28_ppoll "poll10" (G.polling ~interval:"0" ~timeout:"0" ());
  s28_ppoll "poll11" (G.polling ~interval:"-5 seconds" ());
  s28_ppoll "poll12" (G.polling ~interval:"nan" ~timeout:"inf" ());
  s28_ppoll "poll13" (G.polling ~timeout:"-1" ());
  s28_pf "poll-default-i" G.default_polling.interval_ms;
  s28_pf "poll-default-t" G.default_polling.timeout_ms;
  s28_pf "cancel-timeout" G.cancel_timeout_ms;
  List.iteri
    (fun i (id, t) ->
      s28_pe (Printf.sprintf "toe%02d" i) (G.timeout_error id t))
    [ ("gen1", 600000.); ("", 1000.); ("a b", 0.); ("x", -5.);
      ("x", 0.1); ("x", 999.1); ("x", nan); ("x", infinity);
      ("x", 1e20); ("x", 4611686018427387904.); ("x", -0.);
      ("\255id", 1500.); ("x", 0.5); ("x", 86399999.) ]

(* ---------- drive / wait / result_events ---------- *)
type s28_sitem =
  | S28SRun of float option
  | S28SRunFull
  | S28SCompleted
  | S28SFailed of string
  | S28SCancelled
  | S28SExpired
  | S28SHang
  | S28SRaise of string

type s28_ritem = S28ROk of string | S28RErr of string | S28RHang | S28RRaise of string
type s28_citem = S28CNone | S28COk | S28CErr | S28CHang | S28CRaise of string
type s28_init = S28IRun | S28ICompleted | S28IFailed | S28ICancelled | S28IExpired
type s28_mode = S28MDrive | S28MWait | S28MEvents | S28MEventsRaise

let s28_sc label ~s28_init ~statuses ~repeat ~result ~cancel ~interval ~timeout
    ~interrupt ~take ~emit_raise ~s28_mode =
  let status_calls = ref 0 in
  let result_calls = ref 0 in
  let cancel_calls = ref 0 in
  let emit_calls = ref 0 in
  let expand_calls = ref 0 in
  let emits = ref [] in
  let script = ref statuses in
  let last = ref S28SHang in
  let route : string G.route =
    { status =
        (fun () ->
          incr status_calls;
          let item =
            match !script with
            | x :: rest ->
                script := rest;
                last := x;
                x
            | [] -> if repeat then !last else S28SHang
          in
          match item with
          | S28SRun prog ->
              G.Ready (G.Running (G.running ?progress:prog ()))
          | S28SRunFull ->
              G.Ready
                (G.Running
                   (G.running ~progress:0.25 ~queue_position:3. ~step:7.
                      ~phase:"ph" ~preview_urls:[ "pv" ] ()))
          | S28SCompleted -> G.Ready G.Completed
          | S28SFailed tag ->
              G.Ready
                (G.Failed (G.make_error ~tag ~message:"status-fail" ()))
          | S28SCancelled -> G.Ready G.Cancelled
          | S28SExpired -> G.Ready G.Expired
          | S28SHang -> G.Hang
          | S28SRaise msg -> failwith msg);
      result =
        (fun () ->
          incr result_calls;
          match result with
          | S28ROk v -> G.Ready (Ok v)
          | S28RErr tag ->
              G.Ready
                (Error (G.make_error ~tag ~message:"result-fail" ()))
          | S28RHang -> G.Hang
          | S28RRaise msg -> failwith msg);
      cancel =
        (match cancel with
         | S28CNone -> None
         | c ->
             Some
               (fun () ->
                 incr cancel_calls;
                 match c with
                 | S28COk -> G.Ready (Ok ())
                 | S28CErr ->
                     G.Ready
                       (Error
                          (G.make_error ~tag:"CancelErr" ~message:"no" ()))
                 | S28CHang -> G.Hang
                 | S28CRaise msg -> failwith msg
                 | S28CNone -> G.Ready (Ok ()))) }
  in
  let initial =
    match s28_init with
    | S28IRun -> G.Running (G.running ~progress:0.1 ())
    | S28ICompleted -> G.Completed
    | S28IFailed -> G.Failed (G.make_error ~tag:"InitFail" ~message:"i" ())
    | S28ICancelled -> G.Cancelled
    | S28IExpired -> G.Expired
  in
  let started : string G.started = { id = "gen9"; status = initial; route } in
  let poll : G.polling = { interval_ms = interval; timeout_ms = timeout } in
  let emit obs =
    incr emit_calls;
    (match emit_raise with
     | Some n when !emit_calls = n -> failwith "emit-boom"
     | _ -> ());
    emits := Json.to_string (G.observation_json obs) :: !emits
  in
  let outcome_repr = function
    | G.Done v -> "Done:" ^ v
    | G.Failed_with e -> "Failed:" ^ s28_err_repr e
    | G.Interrupted -> "Interrupted"
  in
  let body =
    try
      match s28_mode with
      | S28MDrive ->
          outcome_repr
            (G.drive ~poll ?interrupt_at_ms:interrupt ?take ~emit started)
      | S28MWait ->
          outcome_repr (G.wait ~poll ?interrupt_at_ms:interrupt started)
      | S28MEvents | S28MEventsRaise ->
          let expand v =
            incr expand_calls;
            if s28_mode = S28MEventsRaise then failwith "expand-boom"
            else v ^ "-x"
          in
          let observations, outcome =
            G.result_events ~poll ?interrupt_at_ms:interrupt ?take started
              expand
          in
          "obs["
          ^ String.concat ";"
              (List.map
                 (fun o -> Json.to_string (G.observation_json o))
                 observations)
          ^ "]" ^ outcome_repr outcome
    with
    | Failure msg -> "Raised:" ^ msg
    | exn -> "RaisedOther:" ^ Printexc.to_string exn
  in
  let emits_repr =
    let es = List.rev !emits in
    if List.length es <= 10 then String.concat ";" es
    else
      Printf.sprintf "n=%d first=%s last=%s" (List.length es)
        (List.hd es) (List.nth es (List.length es - 1))
  in
  p label
    (Printf.sprintf
       "%s|status=%d|result=%d|cancel=%d|emit=%d|expand=%d|emits=%s" body
       !status_calls !result_calls !cancel_calls !emit_calls !expand_calls
       emits_repr)

let s28_base label ?(s28_init = S28IRun) ?(statuses = []) ?(repeat = false)
    ?(result = S28ROk "v") ?(cancel = S28COk) ?(interval = 100.)
    ?(timeout = 1000.) ?(interrupt = None) ?(take = None)
    ?(emit_raise = None) ?(s28_mode = S28MDrive) () =
  s28_sc label ~s28_init ~statuses ~repeat ~result ~cancel ~interval ~timeout
    ~interrupt ~take ~emit_raise ~s28_mode

let slice28_generation_section5 () =
  s28_base "d01" ~s28_init:S28ICompleted ();
  s28_base "d02" ~s28_init:S28IFailed ();
  s28_base "d03" ~s28_init:S28ICancelled ~result:(S28RErr "R1") ();
  s28_base "d04" ~s28_init:S28IExpired ~result:S28RHang ();
  s28_base "d05" ~s28_init:S28ICompleted ~result:S28RHang ~interrupt:(Some 500.) ();
  s28_base "d06" ~s28_init:S28ICompleted ~result:S28RHang ~interrupt:(Some 1000.) ();
  s28_base "d07" ~s28_init:S28ICompleted ~result:S28RHang ~interrupt:(Some 1001.) ();
  s28_base "d08" ~s28_init:S28ICompleted ~result:S28RHang ~interrupt:(Some 0.) ();
  s28_base "d09" ~s28_init:S28ICompleted ~result:S28RHang ~interrupt:(Some (-5.)) ();
  s28_base "d10" ~statuses:[ S28SCompleted ] ();
  s28_base "d11" ~statuses:[ S28SRun (Some 0.2); S28SRun None; S28SCompleted ] ();
  s28_base "d12" ~statuses:[ S28SRun None ] ~repeat:true ~timeout:250. ();
  s28_base "d13" ~statuses:[ S28SRun None ] ~repeat:true ~timeout:200. ();
  s28_base "d14" ~statuses:[ S28SRun None ] ~repeat:true ~timeout:0. ();
  s28_base "d15" ~statuses:[ S28SRun None ] ~repeat:true ~timeout:(-100.) ();
  s28_base "d16" ~statuses:[ S28SRun None ] ~repeat:true ~timeout:nan
    ~take:(Some 2) ();
  s28_base "d17" ~statuses:[ S28SRun None ] ~repeat:true ~interval:nan ();
  s28_base "d18" ~statuses:[ S28SRun None ] ~repeat:true ~interval:infinity ();
  s28_base "d19" ~statuses:[ S28SRun None ] ~repeat:true ~interval:5000. ();
  s28_base "d20" ~statuses:[ S28SRun None ] ~repeat:true ~timeout:10000.
    ~interrupt:(Some 250.) ();
  s28_base "d21" ~statuses:[ S28SRun None ] ~repeat:true ~timeout:10000.
    ~interrupt:(Some 200.) ();
  s28_base "d22" ~statuses:[ S28SRun None ] ~repeat:true ~timeout:250.
    ~interrupt:(Some 0.) ();
  s28_base "d23" ~statuses:[ S28SRun None ] ~repeat:true ~timeout:10000.
    ~interrupt:(Some 100.) ();
  s28_base "d24" ~statuses:[ S28SHang ] ~interrupt:(Some 500.) ();
  s28_base "d25" ~statuses:[ S28SHang ] ();
  s28_base "d26" ~statuses:[ S28SHang ] ~interrupt:(Some 1500.) ();
  s28_base "d27" ~statuses:[ S28SHang ] ~interrupt:(Some 1000.) ();
  s28_base "d28" ~statuses:[ S28SRun None; S28SHang ] ~interrupt:(Some 150.) ();
  s28_base "d29" ~statuses:[ S28SCompleted ] ~result:S28RHang
    ~interrupt:(Some 50.) ();
  s28_base "d30" ~statuses:[ S28SRun None; S28SCompleted ] ~result:S28RHang
    ~interrupt:(Some 50.) ();
  s28_base "d31" ~statuses:[ S28SRun None ] ~repeat:true ~take:(Some 1) ();
  s28_base "d32" ~statuses:[ S28SRun None ] ~repeat:true ~take:(Some 2) ();
  s28_base "d33" ~statuses:[ S28SRun None ] ~repeat:true ~take:(Some 0) ();
  s28_base "d34" ~statuses:[ S28SRun None ] ~repeat:true ~take:(Some (-3)) ();
  s28_base "d35" ~statuses:[ S28SRun None; S28SCompleted ] ~take:(Some 5) ();
  s28_base "d36" ~s28_init:S28ICompleted ~take:(Some 1) ();
  s28_base "d37" ~statuses:[ S28SRun None ] ~repeat:true ~take:(Some 2)
    ~interrupt:(Some 150.) ();
  s28_base "d38" ~statuses:[ S28SRun None ] ~repeat:true ~take:(Some 1)
    ~cancel:S28CHang ();
  s28_base "d39" ~statuses:[ S28SRun None ] ~repeat:true
    ~interrupt:(Some 150.) ~cancel:S28CErr ();
  s28_base "d40" ~statuses:[ S28SRun None ] ~repeat:true ~take:(Some 1)
    ~cancel:(S28CRaise "cancel-boom") ();
  s28_base "d41" ~statuses:[ S28SRun None ] ~repeat:true
    ~interrupt:(Some 150.) ~cancel:S28CNone ();
  s28_base "d42" ~statuses:[ S28SHang ] ~interrupt:(Some 500.)
    ~cancel:(S28CRaise "cancel-boom") ();
  s28_base "d43" ~statuses:[ S28SRaise "status-boom" ] ();
  s28_base "d44" ~statuses:[ S28SRun None; S28SRaise "status-boom" ] ();
  s28_base "d45" ~s28_init:S28ICompleted ~result:(S28RRaise "result-boom") ();
  s28_base "d46" ~statuses:[ S28SRun None; S28SCompleted ]
    ~result:(S28RRaise "result-boom") ();
  s28_base "d47" ~statuses:[ S28SRun None; S28SCompleted ] ~emit_raise:(Some 1) ();
  s28_base "d48" ~statuses:[ S28SRun None; S28SRun None; S28SCompleted ]
    ~emit_raise:(Some 2) ();
  s28_base "d49" ~statuses:[ S28SRun (Some 0.5); S28SCompleted ] ~s28_mode:S28MEvents ();
  s28_base "d50" ~statuses:[ S28SRun None; S28SCompleted ] ~result:(S28RErr "R2")
    ~s28_mode:S28MEvents ();
  s28_base "d51" ~statuses:[ S28SRun None ] ~repeat:true ~take:(Some 1)
    ~s28_mode:S28MEvents ();
  s28_base "d52" ~statuses:[ S28SCompleted ] ~s28_mode:S28MEventsRaise ();
  s28_base "d53" ~s28_init:S28ICompleted ~s28_mode:S28MEvents ();
  s28_base "d54" ~statuses:[ S28SRun None; S28SRun None; S28SCompleted ] ~s28_mode:S28MWait ();
  s28_base "d55" ~statuses:[ S28SFailed "SF" ] ();
  s28_base "d56" ~statuses:[ S28SFailed "SF" ] ~result:(S28RErr "R3") ();
  s28_base "d57" ~statuses:[ S28SCancelled ] ~result:(S28RErr "R4") ();
  s28_base "d58" ~statuses:[ S28SExpired ] ~result:S28RHang ();
  s28_base "d59" ~statuses:[ S28SRun None ] ~repeat:true ~timeout:infinity
    ~interrupt:(Some 300.) ();
  s28_base "d60" ~statuses:[ S28SRun None ] ~repeat:true ~interval:5000.
    ~timeout:1. ();
  s28_base "d61" ~statuses:[ S28SRun None ] ~repeat:true ~interval:0.25
    ~timeout:0.5 ();
  s28_base "d62" ~statuses:[ S28SRun None ] ~repeat:true ~interval:0.25
    ~timeout:10. ~interrupt:(Some 0.3) ();
  s28_base "d63" ~statuses:[ S28SRunFull; S28SCompleted ] ();
  s28_base "d64" ~statuses:[ S28SRun None ] ~repeat:true ~timeout:250.
    ~s28_mode:S28MWait ();
  s28_base "d65" ~statuses:[ S28SRun None ] ~repeat:true
    ~interrupt:(Some 50.) ();
  s28_base "d66" ~statuses:[ S28SRun None ] ~repeat:true ~take:(Some 1)
    ~cancel:S28CNone ();
  s28_base "d67" ~statuses:[ S28SRun None ] ~repeat:true ~interval:5000.
    ~timeout:600000. ();
  s28_base "d68" ~statuses:[ S28SRun None ] ~repeat:true ~timeout:100. ();
  s28_base "d69" ~statuses:[ S28SRun None ] ~repeat:true ~timeout:200.
    ~interrupt:(Some 200.) ();
  s28_base "d70" ~statuses:[ S28SRun None; S28SHang ] ~interrupt:(Some 100.) ();
  s28_base "d71" ~statuses:[ S28SRun None; S28SCompleted ] ~take:(Some 2) ();
  s28_base "d72" ~statuses:[ S28SFailed "SF" ] ~s28_mode:S28MEvents
    ~result:(S28RErr "R5") ();
  s28_base "d73" ~s28_init:S28IRun ~statuses:[ S28SCompleted ] ~take:(Some 0) ();
  s28_base "d74" ~statuses:[ S28SHang ] ~take:(Some 1) ();
  s28_base "d75" ~s28_init:S28ICompleted ~result:S28RHang ~timeout:0. ();
  s28_base "d76" ~s28_init:S28ICompleted ~result:S28RHang ~timeout:0.
    ~interrupt:(Some 0.) ();
  s28_base "d77" ~statuses:[ S28SRun None ] ~repeat:true ~timeout:1000.
    ~interrupt:(Some nan) ();
  s28_base "d78" ~statuses:[ S28SRun None; S28SRun None; S28SRun None; S28SCompleted ]
    ~s28_mode:S28MEvents ()

(* ---------- counterexample supplements ---------- *)
let slice28_generation_extras () =
  s28_pfo "x05a" (G.duration_of_string "\0115 seconds");
  s28_pfo "x05b" (G.duration_of_string "5 seconds\011");
  s28_pfo "x05c" (G.duration_of_string "5 \011seconds");
  s28_pfo "x05d" (G.duration_of_string "\0125 seconds\012");
  s28_pfo "x05e" (G.duration_of_string "5\nseconds");
  s28_pfo "x05f" (G.duration_of_string "5 seconds\nseconds");
  s28_pfo "x20" (G.duration_of_string "0x1p4 seconds");
  s28_pfo "x21a" (G.duration_of_string "\011\t5");
  s28_pfo "x21b" (G.duration_of_string "5\011 seconds");
  s28_pfo "x21c" (G.duration_of_string "\011-5 seconds");
  s28_pfo "x21d" (G.duration_of_string "\011inf");
  List.iteri
    (fun i v -> p (Printf.sprintf "x06%c" (Char.chr (97 + i)))
        (G.format_duration v))
    [ 999999.9; 0.00005; 59.9999; 3599999.9; 0.0004999 ];
  List.iteri
    (fun i v ->
      p (Printf.sprintf "x07%c" (Char.chr (97 + i)))
        (Json.to_string
           (G.observation_json
              (G.observation "i" (G.running ~progress:v ())))))
    [ 0. /. 0.; -.nan; 123456789.; 0.0000999999 ];
  p "x18"
    (Json.to_string
       (G.observation_json
          (G.observation "i"
             (G.running ~progress:infinity ~window:nan ~phase:""
                ~preview_urls:[ "" ] ()))));
  s28_ppoll "x08a" (G.polling ~interval:"5 seconds" ~timeout:"bogus " ());
  s28_ppoll "x08b" (G.polling ~timeout:"\t5 parsecs" ());
  s28_pe "x09a" (G.timeout_error "%s%d%n" 1000.);
  s28_pe "x09b" (G.timeout_error "x" 4611686018427387903.);
  s28_base "x01" ~statuses:[ S28SRun None; S28SCompleted ]
    ~result:S28RHang ~interrupt:(Some 150.) ();
  s28_base "x02" ~s28_init:S28ICompleted ~timeout:(-100.) ();
  s28_base "x03" ~statuses:[ S28SRun None ] ~repeat:true
    ~timeout:nan ~take:(Some 1) ();
  s28_base "x04" ~statuses:[ S28SRun None ] ~repeat:true
    ~timeout:nan ~interrupt:(Some 250.) ~take:(Some 3) ();
  s28_base "x10" ~statuses:[ S28SRun None; S28SCompleted ]
    ~take:(Some 1) ~emit_raise:(Some 1) ();
  s28_base "x11" ~statuses:[ S28SRun None ] ~repeat:true
    ~interrupt:(Some 150.) ~s28_mode:S28MEvents ();
  s28_base "x12" ~statuses:[ S28SHang ]
    ~interrupt:(Some 500.) ~cancel:S28CHang ~s28_mode:S28MWait ();
  s28_base "x13a" ~statuses:[ S28SRun None; S28SCompleted ]
    ~interval:(-0.) ();
  s28_base "x13b" ~statuses:[ S28SRun None; S28SCompleted ]
    ~interval:(-50.) ~interrupt:(Some (-25.)) ();
  s28_base "x14" ~statuses:[ S28SHang ] ~timeout:infinity
    ~interrupt:(Some infinity) ();
  s28_base "x15" ~s28_init:S28ICompleted ~result:S28RHang
    ~timeout:infinity ~interrupt:(Some infinity) ();
  s28_base "x16" ~statuses:[ S28SRun None ] ~repeat:true
    ~interval:infinity ~timeout:infinity ~take:(Some 2) ();
  s28_base "x17a" ~statuses:[ S28SRun None ] ~repeat:true
    ~timeout:neg_infinity ();
  s28_base "x17b" ~s28_init:S28ICompleted ~result:S28RHang
    ~timeout:neg_infinity ();
  s28_base "x19" ~statuses:[ S28SRun None; S28SRun None;
                                 S28SCompleted ]
    ~take:(Some 1000000) ()

let slice28_generation_run () =
  slice28_generation_section1 ();
  slice28_generation_section2 ();
  slice28_generation_section3 ();
  slice28_generation_section4 ();
  slice28_generation_section5 ();
  slice28_generation_extras ()
