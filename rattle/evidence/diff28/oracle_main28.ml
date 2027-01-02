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

(* Slice 28 differential driver (oracle side); probe scenarios plus x01-x20 counterexamples: tool_schema_projection full module.
   Oracle verbatim json.ml + tool_schema_projection.ml alongside.
   Prints hex so non-UTF8 / escapes are exact. *)
module T = Tool_schema_projection

let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let p l s = Printf.printf "%s %s\n" l (hex s)
let pi l i = Printf.printf "%s %d\n" l i
let pb l b = Printf.printf "%s %b\n" l b
let pj l j = p l (Json.to_string j)
let poj l = function None -> p l "<none>" | Some j -> pj l j

let parse s =
  match Json.parse s with
  | Ok j -> j
  | Error e -> failwith (Json.error_to_string e)

let obj fs = Json.Object fs
let str s = Json.String s
let num s = Json.Number s
let arr xs = Json.Array xs

let san_name = function
  | None -> "<none>"
  | Some T.Gemini -> "Gemini"
  | Some T.Moonshot -> "Moonshot"
  | Some T.No_sanitizer -> "No_sanitizer"

let rec show_entries entries =
  String.concat ";"
    (List.map
       (function
         | T.Tool t -> "tool:" ^ t.name ^ "=" ^ Json.to_string t.input_schema
         | T.Namespace ns ->
             "ns:" ^ ns.name ^ "=[" ^ show_entries ns.tools ^ "]")
       entries)

let mc label ?sanitizer ?protocol_sanitizer model schema =
  pj label
    (T.model_compatibility ?sanitizer ?protocol_sanitizer ~model_id:model
       (parse schema))

let rec deep_props n =
  if n = 0 then parse {|{"type":"string","exclusiveMinimum":true,"minimum":5}|}
  else
    obj
      [ ("type", str "object");
        ("properties", obj [ ("a", deep_props (n - 1)) ]);
        ("required", arr [ str "a"; str "missing" ]) ]

let rec deep_arr n =
  if n = 0 then parse {|{"$ref":"#"}|} else arr [ deep_arr (n - 1) ]

let slice28_tsp_run () =
  (* constants / basics *)
  p "c01" (String.concat "," T.schema_maps);
  p "c02" (String.concat "," T.values);
  p "c03" (String.concat "," T.annotation_keywords);
  pb "c04" (T.is_record (parse "{}"));
  pb "c05" (T.is_record (parse "[]"));
  pb "c06" (T.is_record Json.Null);
  pi "c07" (List.length (T.fields (parse {|{"a":1,"a":2}|})));
  pi "c08" (List.length (T.fields (parse "[1]")));
  pj "c09"
    (T.map_values (parse {|{"a":1,"b":2}|}) (fun v k -> arr [ str k; v ]));
  pj "c10" (T.map_values (parse "[1]") (fun v _ -> v));
  pj "c11"
    (T.map_values
       (obj [ ("a", num "1"); ("a", num "2") ])
       (fun v k -> arr [ str k; v ]));

  (* gemini_node *)
  pj "g01" (T.gemini_node (parse {|{"type":"object","properties":{"a":{"type":"string"}}}|}));
  pj "g02" (T.gemini_node (parse {|[{"items":[{"type":"string"}]},5,"x",null,true]|}));
  pj "g03" (T.gemini_node (parse {|{"const":{"items":[{"type":"string"}]},"default":{"exclusiveMinimum":true,"minimum":1},"enum":[{"items":[]}],"examples":[{"items":[]}],"dependentRequired":{"a":["b"]}}|}));
  pj "g04" (T.gemini_node (parse {|{"properties":{"a":{"items":[{"type":"string"}]}},"patternProperties":{"^x":{"items":[]}},"$defs":{"d":{"items":[]}},"definitions":{"e":{"items":[]}},"dependentSchemas":{"f":{"items":[]}},"dependencies":{"h":{"items":[]}}}|}));
  pj "g05" (T.gemini_node (parse {|{"properties":"nope","$defs":[ {"items":[]} ],"dependencies":5}|}));
  pj "g06" (T.gemini_node (parse {|{"properties":{"a":{},"b":{}},"required":["a","c",5,null,"b","a"]}|}));
  pj "g07" (T.gemini_node (parse {|{"required":["a"]}|}));
  pj "g08" (T.gemini_node (parse {|{"properties":[1],"required":["a"]}|}));
  pj "g09" (T.gemini_node (parse {|{"properties":{"a":{}},"required":"a"}|}));
  pj "g10" (T.gemini_node (parse {|{"exclusiveMinimum":true,"minimum":5}|}));
  pj "g11" (T.gemini_node (parse {|{"minimum":5,"exclusiveMinimum":true}|}));
  pj "g12" (T.gemini_node (parse {|{"exclusiveMinimum":true}|}));
  pj "g13" (T.gemini_node (parse {|{"exclusiveMinimum":true,"minimum":"5"}|}));
  pj "g14" (T.gemini_node (parse {|{"exclusiveMinimum":false,"minimum":5}|}));
  pj "g15" (T.gemini_node (parse {|{"exclusiveMinimum":5,"minimum":1}|}));
  pj "g16" (T.gemini_node (parse {|{"exclusiveMaximum":true,"maximum":9.50}|}));
  pj "g17" (T.gemini_node (parse {|{"maximum":9,"exclusiveMaximum":false}|}));
  pj "g18" (T.gemini_node (parse {|{"exclusiveMaximum":"x","maximum":9}|}));
  pj "g19" (T.gemini_node (parse {|{"items":[{"type":"string"},{"type":"number"}]}|}));
  pj "g20" (T.gemini_node (parse {|{"items":{"type":"string"}}|}));
  pj "g21" (T.gemini_node (parse {|{"items":[]}|}));
  pj "g22" (T.gemini_node (parse {|{"items":[{"type":"string"}],"additionalItems":{"type":"boolean"}}|}));
  pj "g23" (T.gemini_node (parse {|{"additionalItems":{"items":[]}}|}));
  pj "g24" (T.gemini_node (parse {|{"items":{"type":"string"},"additionalItems":{"type":"boolean"}}|}));
  pj "g25" (T.gemini_node (parse {|{"type":["string","null"],"anyOf":[{"items":[]},{"exclusiveMinimum":true,"minimum":2}],"allOf":[{"items":[]}],"not":{"items":[]}}|}));
  pj "g26" (T.gemini_node (parse {|{"$ref":"#/$defs/x","description":"keep","items":[]}|}));
  pj "g27"
    (T.gemini_node
       (obj
          [ ("minimum", num "1"); ("minimum", num "2");
            ("exclusiveMinimum", Json.Bool true) ]));
  pj "g28"
    (T.gemini_node
       (obj
          [ ("exclusiveMinimum", Json.Bool false);
            ("exclusiveMinimum", Json.Bool true); ("minimum", num "3") ]));
  pj "g29"
    (T.gemini_node
       (obj
          [ ("properties", obj [ ("a", obj []) ]);
            ("properties", obj [ ("b", obj []) ]);
            ("required", arr [ str "a"; str "b" ]) ]));
  pj "g30" (T.gemini_node (parse {|{"properties":{"a":{"properties":{"b":{}},"required":["b","c"]}},"required":["a"]}|}));
  pj "g31" (T.gemini_node (str "plain"));
  pj "g32" (T.gemini_node (num "1.50e2"));
  pj "g33" (T.gemini_node Json.Null);
  pj "g34" (T.gemini_node (parse {|{"items":[[{"items":[]}]]}|}));
  pj "g35" (T.gemini_node (parse {|{"additionalItems":false,"items":[true]}|}));
  pj "g36" (T.gemini_node (parse {|{"exclusiveMinimum":true,"minimum":5,"exclusiveMaximum":true,"maximum":9,"type":"number"}|}));

  (* cut_loops direct *)
  pj "k01" (T.cut_loops (parse {|{"$ref":"#"}|}) "#" false);
  pj "k02" (T.cut_loops (parse {|{"$ref":"#"}|}) "#" true);
  pj "k03" (T.cut_loops (parse {|{"$ref":"#/other","x":1}|}) "#" false);
  pj "k04" (T.cut_loops (parse {|{"$ref":5}|}) "#" false);
  pj "k05" (T.cut_loops (parse {|{"type":"object","properties":{"a":{"$ref":"#"}},"required":["a"]}|}) "#" false);
  pj "k06" (T.cut_loops (parse {|{"type":"object","properties":{"a":{"$ref":"#"}},"required":[]}|}) "#" false);
  pj "k07" (T.cut_loops (parse {|{"type":"object","properties":{"a":{"$ref":"#"}}}|}) "#" false);
  pj "k08" (T.cut_loops (parse {|{"properties":{"a":{"$ref":"#"}},"required":"a"}|}) "#" false);
  pj "k09" (T.cut_loops (parse {|{"properties":{"a":{"$ref":"#"}},"required":[5,null]}|}) "#" false);
  pj "k10" (T.cut_loops (parse {|{"type":"array","items":{"$ref":"#"}}|}) "#" false);
  pj "k11" (T.cut_loops (parse {|{"type":"array","items":{"$ref":"#"},"minItems":1}|}) "#" false);
  pj "k12" (T.cut_loops (parse {|{"items":{"$ref":"#"},"minItems":0}|}) "#" false);
  pj "k13" (T.cut_loops (parse {|{"items":{"$ref":"#"},"minItems":-2}|}) "#" false);
  pj "k14" (T.cut_loops (parse {|{"items":{"$ref":"#"},"minItems":"1"}|}) "#" false);
  pj "k15" (T.cut_loops (parse {|{"items":{"$ref":"#"},"minItems":0.5}|}) "#" false);
  pj "k16" (T.cut_loops (parse {|{"items":{"$ref":"#"},"minItems":1e-9}|}) "#" false);
  pj "k17" (T.cut_loops (parse {|{"allOf":[{"$ref":"#"}]}|}) "#" false);
  pj "k18" (T.cut_loops (parse {|{"anyOf":[{"$ref":"#"}]}|}) "#" true);
  pj "k19" (T.cut_loops (parse {|{"const":{"$ref":"#"},"default":{"$ref":"#"},"enum":[{"$ref":"#"}]}|}) "#" false);
  pj "k20" (T.cut_loops (parse {|{"$defs":{"a":{"$ref":"#"}},"properties":{"b":{"$ref":"#"}},"required":["b"]}|}) "#" false);
  pj "k21" (T.cut_loops (parse {|{"properties":"nope","items":{"$ref":"#"},"minItems":2}|}) "#" false);
  pj "k22" (T.cut_loops (arr [ parse {|{"$ref":"#"}|}; str "x" ]) "#" false);
  pj "k23" (T.cut_loops (parse {|{"properties":{"a":{"properties":{"b":{"$ref":"#"}},"required":["b"]}},"required":[]}|}) "#" false);
  pj "k24" (T.cut_loops (parse {|{"properties":{"a":{"items":{"$ref":"#"},"minItems":3}},"required":[]}|}) "#" false);
  pj "k25" (T.cut_loops (parse {|{"items":{"properties":{"a":{"$ref":"#"}},"required":["a"]},"minItems":0}|}) "#" false);
  pj "k26"
    (T.cut_loops
       (obj
          [ ("$ref", str "#"); ("$ref", str "#/other") ])
       "#" false);
  pj "k27"
    (T.cut_loops
       (obj
          [ ("required", arr [ str "a" ]); ("required", arr []);
            ("properties", obj [ ("a", obj [ ("$ref", str "#") ]) ]) ])
       "#" false);
  pj "k28" (T.cut_loops (parse {|{"dependentSchemas":{"a":{"$ref":"#"}},"patternProperties":{"^x":{"$ref":"#"}},"dependencies":{"b":{"$ref":"#"}}}|}) "#" false);
  pj "k29" (T.cut_loops (parse {|{"items":{"$ref":"#"},"minItems":null}|}) "#" false);
  pj "k30" (T.cut_loops (str "#") "#" false);

  (* gemini *)
  pj "gm01" (T.gemini (parse {|{"type":"object","properties":{"a":{"$ref":"#"}},"required":["a"]}|}));
  pj "gm02" (T.gemini (parse {|{"type":"object","properties":{"a":{"$ref":"#"}}}|}));
  pj "gm03" (T.gemini (parse {|{"$defs":{"node":{"type":"object","properties":{"next":{"$ref":"#/$defs/node"}},"required":["next"]}},"type":"object","properties":{"root":{"$ref":"#/$defs/node"}},"required":["root"]}|}));
  pj "gm04" (T.gemini (parse {|{"$defs":{"node":{"type":"object","properties":{"next":{"$ref":"#/$defs/node"}}}}}|}));
  pj "gm05" (T.gemini (parse {|{"definitions":{"node":{"allOf":[{"$ref":"#/definitions/node"}]}}}|}));
  pj "gm06" (T.gemini (parse {|{"$defs":{"a":{"$ref":"#/$defs/b"},"b":{"$ref":"#/$defs/a"}}}|}));
  pj "gm07" (T.gemini (parse {|{"$defs":{"a/b~c":{"properties":{"x":{"$ref":"#/$defs/a/b~c"}},"required":["x"]}}}|}));
  pj "gm08" (T.gemini (parse {|[{"items":[]}]|}));
  pj "gm09" (T.gemini (str "x"));
  pj "gm10" (T.gemini Json.Null);
  pj "gm11" (T.gemini (num "5"));
  pj "gm12" (T.gemini (Json.Bool true));
  pj "gm13" (T.gemini (parse {|{"$defs":"nope","properties":{"a":{"$ref":"#"}}}|}));
  pj "gm14" (T.gemini (parse {|{"$defs":{"a":{"items":[{"$ref":"#/$defs/a"}],"minItems":1}}}|}));
  pj "gm15" (T.gemini (parse {|{"$defs":{"a":{"items":{"$ref":"#/$defs/a"}}}}|}));
  pj "gm16" (T.gemini (parse {|{"$defs":{"a":{"const":{"$ref":"#/$defs/a"}}},"const":{"$ref":"#"}}|}));
  pj "gm17"
    (T.gemini
       (obj
          [ ("$defs", obj [ ("a", obj [ ("$ref", str "#/$defs/a") ]) ]);
            ("$defs", obj [ ("b", obj [ ("$ref", str "#/$defs/b") ]) ]) ]));
  pj "gm18" (T.gemini (parse {|{"type":"array","items":{"$ref":"#"},"minItems":2}|}));
  pj "gm19" (T.gemini (parse {|{"type":"array","items":{"$ref":"#"}}|}));
  pj "gm20" (T.gemini (parse {|{}|}));

  (* tuple_items / enum_type *)
  pj "t01" (T.tuple_items []);
  pj "t02" (T.tuple_items [ parse {|{"type":"string"}|} ]);
  pj "t03" (T.tuple_items [ parse {|{"type":"string"}|}; parse {|{"type":"number"}|} ]);
  pj "t04" (T.tuple_items [ parse {|{"$ref":"#/x","type":"string"}|}; parse {|{"enum":[1,null]}|} ]);
  poj "e01" (T.enum_type []);
  poj "e02" (T.enum_type [ num "1"; num "2.0" ]);
  poj "e03" (T.enum_type [ Json.Null; str "a" ]);
  poj "e04" (T.enum_type [ str "a"; Json.Null; str "b" ]);
  poj "e05" (T.enum_type [ Json.Null; str "a"; num "1" ]);
  poj "e06" (T.enum_type [ str "a"; num "1" ]);
  poj "e07" (T.enum_type [ Json.Null ]);
  poj "e08" (T.enum_type [ Json.Null; Json.Null ]);
  poj "e09"
    (T.enum_type
       [ Json.Bool true; arr []; obj []; num "1"; str "s"; Json.Null ]);
  poj "e10" (T.enum_type [ arr []; arr [ num "1" ] ]);

  (* moonshot_node / moonshot *)
  pj "m01" (T.moonshot_node (parse {|{"$ref":"#/x","type":"string","description":"drop"}|}));
  pj "m02" (T.moonshot_node (parse {|{"$ref":5,"type":"string"}|}));
  pj "m03" (T.moonshot_node (parse {|{"enum":["a","b"]}|}));
  pj "m04" (T.moonshot_node (parse {|{"enum":["a",null]}|}));
  pj "m05" (T.moonshot_node (parse {|{"type":"string","enum":["a",null]}|}));
  pj "m06" (T.moonshot_node (parse {|{"enum":"a"}|}));
  pj "m07" (T.moonshot_node (parse {|{"enum":[]}|}));
  pj "m08" (T.moonshot_node (parse {|{"description":"d","enum":[1,2]}|}));
  pj "m09" (T.moonshot_node (parse {|{"const":{"$ref":"#/x"},"default":{"enum":[1,null]},"examples":[{"$ref":"#/y"}],"dependentRequired":{"a":["b"]}}|}));
  pj "m10" (T.moonshot_node (parse {|{"properties":{"a":{"enum":[1,null]}},"$defs":{"d":{"$ref":"#/z","x":1}},"dependencies":{"h":{"unevaluatedItems":false}}}|}));
  pj "m11" (T.moonshot_node (parse {|{"properties":"nope","$defs":[{"enum":[1]}]}|}));
  pj "m12" (T.moonshot_node (parse {|{"items":[{"type":"string"},{"type":"number"}]}|}));
  pj "m13" (T.moonshot_node (parse {|{"items":[{"type":"string"}]}|}));
  pj "m14" (T.moonshot_node (parse {|{"items":[]}|}));
  pj "m15" (T.moonshot_node (parse {|{"items":{"type":"string"}}|}));
  pj "m16" (T.moonshot_node (parse {|{"prefixItems":[{"type":"string"}]}|}));
  pj "m17" (T.moonshot_node (parse {|{"prefixItems":[{"type":"string"}],"items":{"type":"number"}}|}));
  pj "m18" (T.moonshot_node (parse {|{"items":{"type":"number"},"prefixItems":[{"type":"string"}]}|}));
  pj "m19" (T.moonshot_node (parse {|{"prefixItems":[{"type":"string"}],"items":[{"type":"number"},{"type":"boolean"}]}|}));
  pj "m20" (T.moonshot_node (parse {|{"prefixItems":[],"items":{"type":"number"}}|}));
  pj "m21" (T.moonshot_node (parse {|{"prefixItems":"x"}|}));
  pj "m22" (T.moonshot_node (parse {|{"prefixItems":"x","items":{"type":"number"}}|}));
  pj "m23" (T.moonshot_node (parse {|{"items":{"type":"number"},"prefixItems":"x"}|}));
  pj "m24" (T.moonshot_node (parse {|{"prefixItems":[{"type":"string"}],"items":"scalar"}|}));
  pj "m25" (T.moonshot_node (parse {|{"unevaluatedItems":false,"type":"array","items":{"unevaluatedItems":true,"type":"string"}}|}));
  pj "m26" (T.moonshot_node (parse {|{"type":["string","null"],"anyOf":[{"enum":[1,null]},{"$ref":"#/a","x":1}]}|}));
  pj "m27" (T.moonshot_node (arr [ parse {|{"enum":[1,null]}|}; num "5" ]));
  pj "m28"
    (T.moonshot_node
       (obj
          [ ("type", str "string"); ("type", str "number");
            ("enum", arr [ num "1"; Json.Null ]) ]));
  pj "m29"
    (T.moonshot_node
       (obj
          [ ("enum", arr [ str "a" ]); ("enum", arr [ num "1"; Json.Null ]) ]));
  pj "m30"
    (T.moonshot_node
       (obj
          [ ("$ref", str "#/first"); ("$ref", str "#/second");
            ("type", str "string") ]));
  pj "m31" (T.moonshot (parse {|[{"enum":[1]}]|}));
  pj "m32" (T.moonshot (str "x"));
  pj "m33" (T.moonshot Json.Null);
  pj "m34" (T.moonshot (parse {|{}|}));
  pj "m35" (T.moonshot_node (parse {|{"items":[{"prefixItems":[{"type":"string"}],"items":{"type":"number"}}]}|}));

  (* object_root *)
  pj "o01" (T.object_root (parse {|{}|}));
  pj "o02" (T.object_root (parse {|{"type":"object","properties":{}}|}));
  pj "o03" (T.object_root (parse {|{"type":"string"}|}));
  pj "o04" (T.object_root (parse {|{"type":["object","null"]}|}));
  pj "o05" (T.object_root (parse {|{"type":null}|}));
  pj "o06" (T.object_root (parse {|{"not":{"type":"null"},"title":"T"}|}));
  pj "o07" (T.object_root (parse {|{"type":"object","not":{"type":"null"},"title":"T"}|}));
  pj "o08" (T.object_root (parse {|{"type":"string","not":{"type":"null"}}|}));
  pj "o09" (T.object_root (parse {|{"not":{"type":"null","x":1}}|}));
  pj "o10" (T.object_root (parse {|{"not":{"type":"string"}}|}));
  pj "o11" (T.object_root (parse {|{"not":"null"}|}));
  pj "o12" (T.object_root (parse {|{"anyOf":[{"type":"object"}],"title":"T"}|}));
  pj "o13" (T.object_root (parse {|{"anyOf":[{"type":"string"},{"type":"object","x":1}]}|}));
  pj "o14" (T.object_root (parse {|{"anyOf":"nope"}|}));
  pj "o15" (T.object_root (parse {|{"type":"object","anyOf":[{"type":"object"}]}|}));
  pj "o16" (T.object_root (arr [ num "1" ]));
  pj "o17" (T.object_root (str "x"));
  pj "o18" (T.object_root Json.Null);
  pj "o19" (T.object_root (num "5"));
  pj "o20"
    (T.object_root
       (obj
          [ ("type", str "object"); ("type", str "string");
            ("not", obj [ ("type", str "null") ]); ("title", str "T") ]));
  pj "o21"
    (T.object_root
       (obj
          [ ("not", obj [ ("type", str "null") ]);
            ("not", obj [ ("type", str "string") ]); ("title", str "T") ]));
  pj "o22"
    (T.object_root
       (obj
          [ ("anyOf", arr [ obj [ ("type", str "object") ] ]);
            ("anyOf", arr [ obj [ ("type", str "string") ] ]);
            ("title", str "T") ]));
  pj "o23" (T.object_root (parse {|{"properties":{"a":{}},"required":["a"]}|}));
  pj "o24"
    (T.object_root
       (obj
          [ ("not", obj [ ("type", str "null"); ("type", str "null") ]) ]));

  (* sanitizer / contains_ci *)
  List.iteri
    (fun i s -> p (Printf.sprintf "s%02d" (i + 1)) (san_name (T.sanitizer_of_name s)))
    [ "gemini"; "moonshot"; "none"; "Gemini"; "GEMINI"; ""; " gemini";
      "gemini "; "kimi"; "no_sanitizer" ];
  pb "ci01" (T.contains_ci "Google-GEMINI-2.5" "gemini");
  pb "ci02" (T.contains_ci "Kimi-K2" "kimi");
  pb "ci03" (T.contains_ci "abc" "");
  pb "ci04" (T.contains_ci "" "");
  pb "ci05" (T.contains_ci "" "a");
  pb "ci06" (T.contains_ci "ab" "abc");
  pb "ci07" (T.contains_ci "aBcDe" "Cd");
  pb "ci08" (T.contains_ci "\xc3\x84BC" "\xc3\xa4bc");
  pb "ci09" (T.contains_ci "gemini" "GEMINI");
  pb "ci10" (T.contains_ci "aaa" "aa");

  (* model_compatibility *)
  mc "mc01" "gpt-5" {|{"properties":{"a":{"items":[]}}}|};
  mc "mc02" "gemini-2.5-pro" {|{"properties":{"a":{"items":[]}}}|};
  mc "mc03" "GEMINI-x" {|{"items":[]}|};
  mc "mc04" "kimi-k2" {|{"enum":[1,null]}|};
  mc "mc05" "KIMI" {|{"enum":[1,null]}|};
  mc "mc06" "gemini-kimi" {|{"items":[],"enum":[1,null]}|};
  mc "mc07" "kimi-gemini" {|{"items":[],"enum":[1,null]}|};
  mc "mc08" ~sanitizer:"moonshot" "gemini-x" {|{"enum":[1,null],"items":[]}|};
  mc "mc09" ~sanitizer:"none" "gemini-x" {|{"items":[]}|};
  mc "mc10" ~sanitizer:"bogus" "gemini-x" {|{"items":[]}|};
  mc "mc11" ~sanitizer:"Gemini" "plain" {|{"items":[]}|};
  mc "mc12" ~protocol_sanitizer:"gemini" "kimi-x" {|{"items":[],"enum":[1,null]}|};
  mc "mc13" ~protocol_sanitizer:"none" "gemini-x" {|{"items":[]}|};
  mc "mc14" ~protocol_sanitizer:"bogus" "gemini-x" {|{"items":[]}|};
  mc "mc15" ~sanitizer:"none" ~protocol_sanitizer:"gemini" "gemini-x" {|{"items":[]}|};
  mc "mc16" "" {|{"items":[]}|};
  mc "mc17" "gemini" {|[{"items":[]}]|};
  mc "mc18" "kimi" {|"plain"|};
  mc "mc19" "plain" {|{"not":{"type":"null"},"title":"T"}|};
  mc "mc20" "gemini" {|{"not":{"type":"null"},"properties":{"a":{"items":[]}},"required":["a","b"]}|};
  mc "mc21" "xgeminix" {|{"items":[]}|};
  mc "mc22" "xkimix" {|{"enum":[1,null]}|};

  (* tools *)
  p "tl01"
    (show_entries
       (T.tools ~model_id:"gemini-x"
          [ T.Tool { name = "a"; input_schema = parse {|{"items":[]}|} };
            T.Namespace
              { name = "ns";
                tools =
                  [ T.Tool
                      { name = "b"; input_schema = parse {|{"enum":[1,null]}|} };
                    T.Namespace { name = "empty"; tools = [] } ] };
            T.Tool { name = "c"; input_schema = parse {|{"type":"string"}|} } ]));
  p "tl02"
    (show_entries
       (T.tools ~sanitizer:"moonshot" ~model_id:"plain"
          [ T.Tool { name = "a"; input_schema = parse {|{"enum":[1,null]}|} } ]));
  p "tl03" (show_entries (T.tools ~model_id:"plain" []));
  p "tl04"
    (show_entries
       (T.tools ~protocol_sanitizer:"none" ~model_id:"kimi"
          [ T.Namespace
              { name = "n";
                tools =
                  [ T.Tool
                      { name = "x"; input_schema = parse {|{"items":[]}|} } ] } ]));

  (* empty_input_json_schema *)
  poj "ei01" (T.empty_input_json_schema (parse {|{"not":{"type":"null"}}|}));
  poj "ei02" (T.empty_input_json_schema (parse {|{"title":"T","description":"D","default":{},"examples":[1],"readOnly":true,"writeOnly":false,"not":{"type":"null"}}|}));
  poj "ei03" (T.empty_input_json_schema (parse {|{"not":{"type":"null"},"minProperties":1}|}));
  poj "ei04" (T.empty_input_json_schema (parse {|{"title":"T"}|}));
  poj "ei05" (T.empty_input_json_schema (parse {|{"not":{"type":"string"}}|}));
  poj "ei06" (T.empty_input_json_schema (parse {|{"not":{"type":"null","x":1}}|}));
  poj "ei07" (T.empty_input_json_schema (parse {|{}|}));
  poj "ei08" (T.empty_input_json_schema (arr []));
  poj "ei09" (T.empty_input_json_schema (str "x"));
  poj "ei10"
    (T.empty_input_json_schema
       (obj
          [ ("title", str "first"); ("title", str "second");
            ("not", obj [ ("type", str "null") ]) ]));
  poj "ei11"
    (T.empty_input_json_schema
       (obj
          [ ("not", obj [ ("type", str "null") ]);
            ("not", obj [ ("type", str "string") ]); ("title", str "T") ]));
  poj "ei12" (T.empty_input_json_schema (parse {|{"not":{"type":"null"},"type":"object"}|}));
  poj "ei13" (T.empty_input_json_schema (parse {|{"description":"d","not":{"type":"null"},"title":"t"}|}));

  (* issue / validate / messages *)
  p "is01" (T.issue_to_string { T.message = "bad"; path = [] });
  p "is02" (T.issue_to_string { T.message = "bad"; path = [ "a"; "b" ] });
  p "is03" (T.issue_to_string { T.message = "bad\nline"; path = [ "" ] });
  p "is04"
    (T.issue_to_string
       { T.message = "m"; path = [ "a\"b"; "c\\d"; "e\nf"; "g\th"; "\xc3\xa9"; "\x01\x7f" ] });
  p "is05" (T.issues_to_string []);
  p "is06"
    (T.issues_to_string
       [ { T.message = "one"; path = [] };
         { T.message = "two"; path = [ "x" ] };
         { T.message = "three"; path = [ "y"; "z" ] } ]);
  (match T.validate_standard ~validate:(fun v -> Ok (v + 1)) 41 with
   | Ok v -> pi "v01" v
   | Error e -> p "v01" ("ERR:" ^ e));
  (match
     T.validate_standard
       ~validate:(fun _ ->
         Error [ { T.message = "nope"; path = [ "a" ] } ])
       "x"
   with
   | Ok _ -> p "v02" "<ok>"
   | Error e -> p "v02" e);
  (match T.validate_standard ~validate:(fun _ -> Error []) "x" with
   | Ok _ -> p "v03" "<ok>"
   | Error e -> p "v03" ("[" ^ e ^ "]"));
  (try
     ignore
       (T.validate_standard
          ~validate:(fun _ -> failwith "boom %s \"q\"")
          "x");
     p "v04" "<no-raise>"
   with Failure m -> p "v04" ("Failure:" ^ m));
  (try
     ignore
       (T.validate_standard
          ~validate:(fun _ -> invalid_arg "bad arg")
          "x");
     p "v05" "<no-raise>"
   with Invalid_argument m -> p "v05" ("Invalid_argument:" ^ m));
  p "msg01" (T.invalid_tool_input "expected string");
  p "msg02" (T.invalid_tool_input "");
  p "msg03" (T.output_schema_mismatch ~name:"search" "expected object");
  p "msg04" (T.output_schema_mismatch ~name:"a%b\nc" "");
  p "msg05"
    (T.standard_json_schema_error ~name:"search" ~vendor:"valibot"
       ~direction:"input");
  p "msg06"
    (T.standard_json_schema_error ~name:"x" ~vendor:"effect"
       ~direction:"output");
  p "msg07"
    (T.standard_convert_error ~name:"search" ~vendor:"valibot"
       ~direction:"input" "no converter");
  p "msg08"
    (T.standard_convert_error ~name:"" ~vendor:"" ~direction:"" "");

  (* strip_schema_key *)
  pj "sk01" (T.strip_schema_key (parse {|{"$schema":"http://x","type":"object","properties":{"a":{"$schema":"nested"}}}|}));
  pj "sk02" (T.strip_schema_key (parse {|{"type":"object"}|}));
  pj "sk03"
    (T.strip_schema_key
       (obj [ ("$schema", str "1"); ("$schema", str "2"); ("a", num "1") ]));
  pj "sk04" (T.strip_schema_key (arr [ parse {|{"$schema":"x"}|} ]));
  pj "sk05" (T.strip_schema_key (str "$schema"));
  pj "sk06" (T.strip_schema_key Json.Null);

  (* deep nesting *)
  pi "d01" (String.length (Json.to_string (T.gemini (deep_props 120))));
  pj "d02" (T.gemini (deep_props 8));
  pi "d03" (String.length (Json.to_string (T.moonshot (deep_props 120))));
  pj "d04" (T.moonshot (deep_props 8));
  pi "d05" (String.length (Json.to_string (T.gemini_node (deep_arr 200))));
  pi "d06" (String.length (Json.to_string (T.cut_loops (deep_arr 200) "#" false)));
  pj "d07" (T.object_root (deep_props 5));
  pi "d08"
    (String.length
       (Json.to_string
          (T.model_compatibility ~model_id:"gemini" (deep_props 60))));
  (* cyclic-by-value: self $ref at every level, required *)
  pj "d09"
    (T.gemini
       (parse
          {|{"$defs":{"n":{"type":"object","properties":{"next":{"$ref":"#/$defs/n"},"kids":{"type":"array","items":{"$ref":"#/$defs/n"},"minItems":1}},"required":["next","kids"]}},"$ref":"#/$defs/n"}|}));
  pj "d10"
    (T.moonshot
       (parse
          {|{"$defs":{"n":{"type":"object","properties":{"next":{"$ref":"#/$defs/n","description":"drop"}}}},"$ref":"#/$defs/n","title":"drop"}|}));

  (* counterexamples beyond the probe *)
  pj "x01"
    (T.cut_loops
       (obj [ ("items", obj [ ("$ref", str "#") ]); ("minItems", num "nan") ])
       "#" false);
  pj "x02"
    (T.cut_loops
       (obj [ ("items", obj [ ("$ref", str "#") ]); ("minItems", num "inf") ])
       "#" false);
  pj "x03"
    (T.cut_loops
       (obj [ ("items", obj [ ("$ref", str "#") ]); ("minItems", num "-inf") ])
       "#" false);
  pj "x04"
    (T.gemini_node
       (obj
          [ ("exclusiveMinimum", Json.Bool true); ("minimum", num "1");
            ("minimum", num "2") ]));
  pj "x05" (T.moonshot_node (parse {|{"items":[{"type":"number"}],"prefixItems":[{"type":"string"}]}|}));
  pj "x06" (T.moonshot_node (parse {|{"enum":[1,null],"prefixItems":[{"type":"string"}],"items":{"type":"number"}}|}));
  pj "x07"
    (T.object_root
       (obj
          [ ( "anyOf",
              arr [ obj [ ("type", str "object"); ("type", str "object") ] ] )
          ]));
  pb "x08" (T.contains_ci "A\xc3\x84Z" "a\xc3\xa4z");
  mc "x09" ~sanitizer:"" "gemini" {|{"items":[]}|};
  poj "x10" (T.empty_input_json_schema (parse {|{"default":1,"default":2,"not":{"type":"null"}}|}));
  p "x11"
    (T.issue_to_string
       { T.message = ""; path = [ "\b"; "\x0c"; "\x0b"; "\x00" ] });
  pj "x12" (T.gemini (parse {|{"$defs":{"":{"properties":{"x":{"$ref":"#/$defs/"}},"required":["x"]}}}|}));
  pj "x13"
    (T.cut_loops
       (obj
          [ ("required", arr [ str "a"; str "a" ]);
            ("properties", obj [ ("a", obj [ ("$ref", str "#") ]) ]);
            ("properties", obj [ ("a", obj [ ("$ref", str "#") ]) ]) ])
       "#" false);
  pj "x14" (T.moonshot_node (parse {|{"items":[{"prefixItems":[{"type":"string"}]}]}|}));
  (match
     T.validate_standard ~validate:(fun v -> Ok v) "keep"
   with
   | Ok v -> p "x15" v
   | Error e -> p "x15" ("ERR:" ^ e));
  (match
     T.validate_standard
       ~validate:(fun _ -> Error [ { T.message = ""; path = [] } ])
       "x"
   with
   | Ok _ -> p "x16" "<ok>"
   | Error e -> p "x16" ("[" ^ e ^ "]"));
  p "x17"
    (show_entries
       (T.tools ~model_id:"kimi"
          [ T.Namespace
              { name = "l1";
                tools =
                  [ T.Namespace
                      { name = "l2";
                        tools =
                          [ T.Tool
                              { name = "deep";
                                input_schema =
                                  parse {|{"properties":{"a":{"enum":[1,null]}}}|}
                              } ] } ] } ]));
  pj "x18" (T.gemini_node (parse {|{"properties":{"a":{}},"required":["a","a","b"]}|}));
  pj "x19" (T.moonshot (parse {|{"$ref":"#/root","$defs":{"root":{"type":"object"}}}|}));
  pj "x20" (T.gemini (parse {|{"$ref":"#","type":"object","properties":{"a":{"$ref":"#"}},"required":["a"]}|}));

  ()

(* Slice 28 differential: tui_util remainder.
   Generated by diff28/tui/gen_drivers.py; mirror of
   slice28_tui_rattle.inc. Hex output. *)
let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let p l s = Printf.printf "%s %s\n" l (hex s)
let pi l i = Printf.printf "%s %d\n" l i
let pb l b = Printf.printf "%s %b\n" l b
let po l = function None -> p l "<none>" | Some s -> p l s
let pl l xs = p l (String.concat "|" xs)

let attempt l f =
  match (try Ok (f ()) with e -> Error (Printexc.to_string e)) with
  | Ok s -> p l s
  | Error e -> p l ("EXC:" ^ e)

let slice28_tui_run () =
  let open Tui_util in
  p "tm00" (Printf.sprintf "%s %.1fms\n" "past" ((1001.2345 -. 1000.0) *. 1000.));
  p "tm01" (Printf.sprintf "%s %.1fms\n" "future" ((1000.0 -. 1002.5) *. 1000.));
  p "tm02" (Printf.sprintf "%s %.1fms\n" "pct%s\x0anl\xff" ((5.0 -. 5.0) *. 1000.));
  p "tm03" (Printf.sprintf "%s %.1fms\n" "tie1" ((0.00025 -. 0.0) *. 1000.));
  p "tm04" (Printf.sprintf "%s %.1fms\n" "tie2" ((0.00075 -. 0.0) *. 1000.));
  p "tm05" (Printf.sprintf "%s %.1fms\n" "negzero" ((0.99996 -. 1.0) *. 1000.));
  p "tm06" (Printf.sprintf "%s %.1fms\n" "big" ((1e+17 -. 0.0) *. 1000.));
  p "tm07" (Printf.sprintf "%s %.1fms\n" "inf" ((0.0 -. neg_infinity) *. 1000.));
  p "tm08" (Printf.sprintf "%s %.1fms\n" "nan" ((0.0 -. nan) *. 1000.));
  p "tm09" (Printf.sprintf "%s %.1fms\n" "" ((0.0015 -. 0.0) *. 1000.));
  p "tm10" (Printf.sprintf "%s %.1fms\n" "negnan" ((infinity -. infinity) *. 1000.));
  Unix.putenv "OPENCODE_DEBUG_TIMING" "";
  timing_log "empty-path" 0.0;
  Unix.putenv "OPENCODE_DEBUG_TIMING" "/nonexistent-dir-xyz/timing.log";
  timing_log "bad-dir" 0.0;
  Unix.putenv "OPENCODE_DEBUG_TIMING" "/tmp";
  timing_log "is-dir" 0.0;
  p "tm_off" "survived";
  let path = "slice28_timing.log" in
  (try Sys.remove path with _ -> ());
  let oc = open_out_bin path in
  output_string oc "pre\n";
  close_out oc;
  Unix.putenv "OPENCODE_DEBUG_TIMING" path;
  timing_log "lbl" (Unix.gettimeofday ());
  let ic = open_in_bin path in
  let content = really_input_string ic (in_channel_length ic) in
  close_in ic;
  pb "tm_append_prefix" (starts_with "pre\nlbl " content);
  pb "tm_append_suffix" (ends_with "ms\n" content);
  Sys.remove path;
  (let a, b = clamp_terminal_size 80 24 in Printf.printf "cl00 %d %d\n" a b);
  (let a, b = clamp_terminal_size 0 0 in Printf.printf "cl01 %d %d\n" a b);
  (let a, b = clamp_terminal_size (-5) (-1) in Printf.printf "cl02 %d %d\n" a b);
  (let a, b = clamp_terminal_size 2000 1000 in Printf.printf "cl03 %d %d\n" a b);
  (let a, b = clamp_terminal_size 2001 1001 in Printf.printf "cl04 %d %d\n" a b);
  (let a, b = clamp_terminal_size 4611686018427387903 4611686018427387903 in Printf.printf "cl05 %d %d\n" a b);
  (let a, b = clamp_terminal_size (-4611686018427387904) (-4611686018427387904) in Printf.printf "cl06 %d %d\n" a b);
  (let a, b = clamp_terminal_size 1 1 in Printf.printf "cl07 %d %d\n" a b);
  (let a, b = clamp_terminal_size 20 5 in Printf.printf "cl08 %d %d\n" a b);
  (let a, b = clamp_terminal_size 500 200 in Printf.printf "cl09 %d %d\n" a b);
  pl "mt01" (map_tail (fun x -> x ^ "!") [ "a"; "b"; "c" ]);
  pl "mt02" (map_tail (fun x -> x) []);
  (let order = ref [] in
   ignore (map_tail (fun x -> order := x :: !order; x) [ 1; 2; 3 ]);
   pl "mt03" (List.map string_of_int (List.rev !order)));
  pl "tt00" (take_tail 2 [ "a"; "b"; "c" ]);
  pl "tt01" (take_tail 0 [ "a" ]);
  pl "tt02" (take_tail (-3) [ "a" ]);
  pl "tt03" (take_tail 4611686018427387903 [ "a"; "b" ]);
  pl "tt04" (take_tail 5 []);
  pl "tt05" (take_tail 1 [ "x"; "y" ]);
  p "us00" (utf8_sanitize "");
  pi "ul00" (utf8_length "");
  p "up00_-1" (utf8_prefix "" (-1));
  p "up00_0" (utf8_prefix "" 0);
  p "up00_1" (utf8_prefix "" 1);
  p "up00_2" (utf8_prefix "" 2);
  p "up00_3" (utf8_prefix "" 3);
  p "up00_100" (utf8_prefix "" 100);
  p "ub00_-1" (utf8_byte_prefix "" (-1));
  p "ub00_0" (utf8_byte_prefix "" 0);
  p "ub00_1" (utf8_byte_prefix "" 1);
  p "ub00_2" (utf8_byte_prefix "" 2);
  p "ub00_3" (utf8_byte_prefix "" 3);
  p "ub00_4" (utf8_byte_prefix "" 4);
  p "ub00_100" (utf8_byte_prefix "" 100);
  p "us01" (utf8_sanitize "abc");
  pi "ul01" (utf8_length "abc");
  p "up01_-1" (utf8_prefix "abc" (-1));
  p "up01_0" (utf8_prefix "abc" 0);
  p "up01_1" (utf8_prefix "abc" 1);
  p "up01_2" (utf8_prefix "abc" 2);
  p "up01_3" (utf8_prefix "abc" 3);
  p "up01_100" (utf8_prefix "abc" 100);
  p "ub01_-1" (utf8_byte_prefix "abc" (-1));
  p "ub01_0" (utf8_byte_prefix "abc" 0);
  p "ub01_1" (utf8_byte_prefix "abc" 1);
  p "ub01_2" (utf8_byte_prefix "abc" 2);
  p "ub01_3" (utf8_byte_prefix "abc" 3);
  p "ub01_4" (utf8_byte_prefix "abc" 4);
  p "ub01_100" (utf8_byte_prefix "abc" 100);
  p "us02" (utf8_sanitize "\xff\xfe");
  pi "ul02" (utf8_length "\xff\xfe");
  p "up02_-1" (utf8_prefix "\xff\xfe" (-1));
  p "up02_0" (utf8_prefix "\xff\xfe" 0);
  p "up02_1" (utf8_prefix "\xff\xfe" 1);
  p "up02_2" (utf8_prefix "\xff\xfe" 2);
  p "up02_3" (utf8_prefix "\xff\xfe" 3);
  p "up02_100" (utf8_prefix "\xff\xfe" 100);
  p "ub02_-1" (utf8_byte_prefix "\xff\xfe" (-1));
  p "ub02_0" (utf8_byte_prefix "\xff\xfe" 0);
  p "ub02_1" (utf8_byte_prefix "\xff\xfe" 1);
  p "ub02_2" (utf8_byte_prefix "\xff\xfe" 2);
  p "ub02_3" (utf8_byte_prefix "\xff\xfe" 3);
  p "ub02_4" (utf8_byte_prefix "\xff\xfe" 4);
  p "ub02_100" (utf8_byte_prefix "\xff\xfe" 100);
  p "us03" (utf8_sanitize "\xc0\xaf");
  pi "ul03" (utf8_length "\xc0\xaf");
  p "up03_-1" (utf8_prefix "\xc0\xaf" (-1));
  p "up03_0" (utf8_prefix "\xc0\xaf" 0);
  p "up03_1" (utf8_prefix "\xc0\xaf" 1);
  p "up03_2" (utf8_prefix "\xc0\xaf" 2);
  p "up03_3" (utf8_prefix "\xc0\xaf" 3);
  p "up03_100" (utf8_prefix "\xc0\xaf" 100);
  p "ub03_-1" (utf8_byte_prefix "\xc0\xaf" (-1));
  p "ub03_0" (utf8_byte_prefix "\xc0\xaf" 0);
  p "ub03_1" (utf8_byte_prefix "\xc0\xaf" 1);
  p "ub03_2" (utf8_byte_prefix "\xc0\xaf" 2);
  p "ub03_3" (utf8_byte_prefix "\xc0\xaf" 3);
  p "ub03_4" (utf8_byte_prefix "\xc0\xaf" 4);
  p "ub03_100" (utf8_byte_prefix "\xc0\xaf" 100);
  p "us04" (utf8_sanitize "\xed\xa0\x80");
  pi "ul04" (utf8_length "\xed\xa0\x80");
  p "up04_-1" (utf8_prefix "\xed\xa0\x80" (-1));
  p "up04_0" (utf8_prefix "\xed\xa0\x80" 0);
  p "up04_1" (utf8_prefix "\xed\xa0\x80" 1);
  p "up04_2" (utf8_prefix "\xed\xa0\x80" 2);
  p "up04_3" (utf8_prefix "\xed\xa0\x80" 3);
  p "up04_100" (utf8_prefix "\xed\xa0\x80" 100);
  p "ub04_-1" (utf8_byte_prefix "\xed\xa0\x80" (-1));
  p "ub04_0" (utf8_byte_prefix "\xed\xa0\x80" 0);
  p "ub04_1" (utf8_byte_prefix "\xed\xa0\x80" 1);
  p "ub04_2" (utf8_byte_prefix "\xed\xa0\x80" 2);
  p "ub04_3" (utf8_byte_prefix "\xed\xa0\x80" 3);
  p "ub04_4" (utf8_byte_prefix "\xed\xa0\x80" 4);
  p "ub04_100" (utf8_byte_prefix "\xed\xa0\x80" 100);
  p "us05" (utf8_sanitize "\xf4\x90\x80\x80");
  pi "ul05" (utf8_length "\xf4\x90\x80\x80");
  p "up05_-1" (utf8_prefix "\xf4\x90\x80\x80" (-1));
  p "up05_0" (utf8_prefix "\xf4\x90\x80\x80" 0);
  p "up05_1" (utf8_prefix "\xf4\x90\x80\x80" 1);
  p "up05_2" (utf8_prefix "\xf4\x90\x80\x80" 2);
  p "up05_3" (utf8_prefix "\xf4\x90\x80\x80" 3);
  p "up05_100" (utf8_prefix "\xf4\x90\x80\x80" 100);
  p "ub05_-1" (utf8_byte_prefix "\xf4\x90\x80\x80" (-1));
  p "ub05_0" (utf8_byte_prefix "\xf4\x90\x80\x80" 0);
  p "ub05_1" (utf8_byte_prefix "\xf4\x90\x80\x80" 1);
  p "ub05_2" (utf8_byte_prefix "\xf4\x90\x80\x80" 2);
  p "ub05_3" (utf8_byte_prefix "\xf4\x90\x80\x80" 3);
  p "ub05_4" (utf8_byte_prefix "\xf4\x90\x80\x80" 4);
  p "ub05_100" (utf8_byte_prefix "\xf4\x90\x80\x80" 100);
  p "us06" (utf8_sanitize "\xe2\x82");
  pi "ul06" (utf8_length "\xe2\x82");
  p "up06_-1" (utf8_prefix "\xe2\x82" (-1));
  p "up06_0" (utf8_prefix "\xe2\x82" 0);
  p "up06_1" (utf8_prefix "\xe2\x82" 1);
  p "up06_2" (utf8_prefix "\xe2\x82" 2);
  p "up06_3" (utf8_prefix "\xe2\x82" 3);
  p "up06_100" (utf8_prefix "\xe2\x82" 100);
  p "ub06_-1" (utf8_byte_prefix "\xe2\x82" (-1));
  p "ub06_0" (utf8_byte_prefix "\xe2\x82" 0);
  p "ub06_1" (utf8_byte_prefix "\xe2\x82" 1);
  p "ub06_2" (utf8_byte_prefix "\xe2\x82" 2);
  p "ub06_3" (utf8_byte_prefix "\xe2\x82" 3);
  p "ub06_4" (utf8_byte_prefix "\xe2\x82" 4);
  p "ub06_100" (utf8_byte_prefix "\xe2\x82" 100);
  p "us07" (utf8_sanitize "a\xe2\x82");
  pi "ul07" (utf8_length "a\xe2\x82");
  p "up07_-1" (utf8_prefix "a\xe2\x82" (-1));
  p "up07_0" (utf8_prefix "a\xe2\x82" 0);
  p "up07_1" (utf8_prefix "a\xe2\x82" 1);
  p "up07_2" (utf8_prefix "a\xe2\x82" 2);
  p "up07_3" (utf8_prefix "a\xe2\x82" 3);
  p "up07_100" (utf8_prefix "a\xe2\x82" 100);
  p "ub07_-1" (utf8_byte_prefix "a\xe2\x82" (-1));
  p "ub07_0" (utf8_byte_prefix "a\xe2\x82" 0);
  p "ub07_1" (utf8_byte_prefix "a\xe2\x82" 1);
  p "ub07_2" (utf8_byte_prefix "a\xe2\x82" 2);
  p "ub07_3" (utf8_byte_prefix "a\xe2\x82" 3);
  p "ub07_4" (utf8_byte_prefix "a\xe2\x82" 4);
  p "ub07_100" (utf8_byte_prefix "a\xe2\x82" 100);
  p "us08" (utf8_sanitize "\xe2(\xa1");
  pi "ul08" (utf8_length "\xe2(\xa1");
  p "up08_-1" (utf8_prefix "\xe2(\xa1" (-1));
  p "up08_0" (utf8_prefix "\xe2(\xa1" 0);
  p "up08_1" (utf8_prefix "\xe2(\xa1" 1);
  p "up08_2" (utf8_prefix "\xe2(\xa1" 2);
  p "up08_3" (utf8_prefix "\xe2(\xa1" 3);
  p "up08_100" (utf8_prefix "\xe2(\xa1" 100);
  p "ub08_-1" (utf8_byte_prefix "\xe2(\xa1" (-1));
  p "ub08_0" (utf8_byte_prefix "\xe2(\xa1" 0);
  p "ub08_1" (utf8_byte_prefix "\xe2(\xa1" 1);
  p "ub08_2" (utf8_byte_prefix "\xe2(\xa1" 2);
  p "ub08_3" (utf8_byte_prefix "\xe2(\xa1" 3);
  p "ub08_4" (utf8_byte_prefix "\xe2(\xa1" 4);
  p "ub08_100" (utf8_byte_prefix "\xe2(\xa1" 100);
  p "us09" (utf8_sanitize "\xf0\x9f\x87");
  pi "ul09" (utf8_length "\xf0\x9f\x87");
  p "up09_-1" (utf8_prefix "\xf0\x9f\x87" (-1));
  p "up09_0" (utf8_prefix "\xf0\x9f\x87" 0);
  p "up09_1" (utf8_prefix "\xf0\x9f\x87" 1);
  p "up09_2" (utf8_prefix "\xf0\x9f\x87" 2);
  p "up09_3" (utf8_prefix "\xf0\x9f\x87" 3);
  p "up09_100" (utf8_prefix "\xf0\x9f\x87" 100);
  p "ub09_-1" (utf8_byte_prefix "\xf0\x9f\x87" (-1));
  p "ub09_0" (utf8_byte_prefix "\xf0\x9f\x87" 0);
  p "ub09_1" (utf8_byte_prefix "\xf0\x9f\x87" 1);
  p "ub09_2" (utf8_byte_prefix "\xf0\x9f\x87" 2);
  p "ub09_3" (utf8_byte_prefix "\xf0\x9f\x87" 3);
  p "ub09_4" (utf8_byte_prefix "\xf0\x9f\x87" 4);
  p "ub09_100" (utf8_byte_prefix "\xf0\x9f\x87" 100);
  p "us10" (utf8_sanitize "\xf0(\x8c(");
  pi "ul10" (utf8_length "\xf0(\x8c(");
  p "up10_-1" (utf8_prefix "\xf0(\x8c(" (-1));
  p "up10_0" (utf8_prefix "\xf0(\x8c(" 0);
  p "up10_1" (utf8_prefix "\xf0(\x8c(" 1);
  p "up10_2" (utf8_prefix "\xf0(\x8c(" 2);
  p "up10_3" (utf8_prefix "\xf0(\x8c(" 3);
  p "up10_100" (utf8_prefix "\xf0(\x8c(" 100);
  p "ub10_-1" (utf8_byte_prefix "\xf0(\x8c(" (-1));
  p "ub10_0" (utf8_byte_prefix "\xf0(\x8c(" 0);
  p "ub10_1" (utf8_byte_prefix "\xf0(\x8c(" 1);
  p "ub10_2" (utf8_byte_prefix "\xf0(\x8c(" 2);
  p "ub10_3" (utf8_byte_prefix "\xf0(\x8c(" 3);
  p "ub10_4" (utf8_byte_prefix "\xf0(\x8c(" 4);
  p "ub10_100" (utf8_byte_prefix "\xf0(\x8c(" 100);
  p "us11" (utf8_sanitize "\xef\xbf\xbd");
  pi "ul11" (utf8_length "\xef\xbf\xbd");
  p "up11_-1" (utf8_prefix "\xef\xbf\xbd" (-1));
  p "up11_0" (utf8_prefix "\xef\xbf\xbd" 0);
  p "up11_1" (utf8_prefix "\xef\xbf\xbd" 1);
  p "up11_2" (utf8_prefix "\xef\xbf\xbd" 2);
  p "up11_3" (utf8_prefix "\xef\xbf\xbd" 3);
  p "up11_100" (utf8_prefix "\xef\xbf\xbd" 100);
  p "ub11_-1" (utf8_byte_prefix "\xef\xbf\xbd" (-1));
  p "ub11_0" (utf8_byte_prefix "\xef\xbf\xbd" 0);
  p "ub11_1" (utf8_byte_prefix "\xef\xbf\xbd" 1);
  p "ub11_2" (utf8_byte_prefix "\xef\xbf\xbd" 2);
  p "ub11_3" (utf8_byte_prefix "\xef\xbf\xbd" 3);
  p "ub11_4" (utf8_byte_prefix "\xef\xbf\xbd" 4);
  p "ub11_100" (utf8_byte_prefix "\xef\xbf\xbd" 100);
  p "us12" (utf8_sanitize "a\xffb");
  pi "ul12" (utf8_length "a\xffb");
  p "up12_-1" (utf8_prefix "a\xffb" (-1));
  p "up12_0" (utf8_prefix "a\xffb" 0);
  p "up12_1" (utf8_prefix "a\xffb" 1);
  p "up12_2" (utf8_prefix "a\xffb" 2);
  p "up12_3" (utf8_prefix "a\xffb" 3);
  p "up12_100" (utf8_prefix "a\xffb" 100);
  p "ub12_-1" (utf8_byte_prefix "a\xffb" (-1));
  p "ub12_0" (utf8_byte_prefix "a\xffb" 0);
  p "ub12_1" (utf8_byte_prefix "a\xffb" 1);
  p "ub12_2" (utf8_byte_prefix "a\xffb" 2);
  p "ub12_3" (utf8_byte_prefix "a\xffb" 3);
  p "ub12_4" (utf8_byte_prefix "a\xffb" 4);
  p "ub12_100" (utf8_byte_prefix "a\xffb" 100);
  p "us13" (utf8_sanitize "\xc2\x80");
  pi "ul13" (utf8_length "\xc2\x80");
  p "up13_-1" (utf8_prefix "\xc2\x80" (-1));
  p "up13_0" (utf8_prefix "\xc2\x80" 0);
  p "up13_1" (utf8_prefix "\xc2\x80" 1);
  p "up13_2" (utf8_prefix "\xc2\x80" 2);
  p "up13_3" (utf8_prefix "\xc2\x80" 3);
  p "up13_100" (utf8_prefix "\xc2\x80" 100);
  p "ub13_-1" (utf8_byte_prefix "\xc2\x80" (-1));
  p "ub13_0" (utf8_byte_prefix "\xc2\x80" 0);
  p "ub13_1" (utf8_byte_prefix "\xc2\x80" 1);
  p "ub13_2" (utf8_byte_prefix "\xc2\x80" 2);
  p "ub13_3" (utf8_byte_prefix "\xc2\x80" 3);
  p "ub13_4" (utf8_byte_prefix "\xc2\x80" 4);
  p "ub13_100" (utf8_byte_prefix "\xc2\x80" 100);
  p "us14" (utf8_sanitize "\xc2");
  pi "ul14" (utf8_length "\xc2");
  p "up14_-1" (utf8_prefix "\xc2" (-1));
  p "up14_0" (utf8_prefix "\xc2" 0);
  p "up14_1" (utf8_prefix "\xc2" 1);
  p "up14_2" (utf8_prefix "\xc2" 2);
  p "up14_3" (utf8_prefix "\xc2" 3);
  p "up14_100" (utf8_prefix "\xc2" 100);
  p "ub14_-1" (utf8_byte_prefix "\xc2" (-1));
  p "ub14_0" (utf8_byte_prefix "\xc2" 0);
  p "ub14_1" (utf8_byte_prefix "\xc2" 1);
  p "ub14_2" (utf8_byte_prefix "\xc2" 2);
  p "ub14_3" (utf8_byte_prefix "\xc2" 3);
  p "ub14_4" (utf8_byte_prefix "\xc2" 4);
  p "ub14_100" (utf8_byte_prefix "\xc2" 100);
  p "us15" (utf8_sanitize "\xe0\x80\x80");
  pi "ul15" (utf8_length "\xe0\x80\x80");
  p "up15_-1" (utf8_prefix "\xe0\x80\x80" (-1));
  p "up15_0" (utf8_prefix "\xe0\x80\x80" 0);
  p "up15_1" (utf8_prefix "\xe0\x80\x80" 1);
  p "up15_2" (utf8_prefix "\xe0\x80\x80" 2);
  p "up15_3" (utf8_prefix "\xe0\x80\x80" 3);
  p "up15_100" (utf8_prefix "\xe0\x80\x80" 100);
  p "ub15_-1" (utf8_byte_prefix "\xe0\x80\x80" (-1));
  p "ub15_0" (utf8_byte_prefix "\xe0\x80\x80" 0);
  p "ub15_1" (utf8_byte_prefix "\xe0\x80\x80" 1);
  p "ub15_2" (utf8_byte_prefix "\xe0\x80\x80" 2);
  p "ub15_3" (utf8_byte_prefix "\xe0\x80\x80" 3);
  p "ub15_4" (utf8_byte_prefix "\xe0\x80\x80" 4);
  p "ub15_100" (utf8_byte_prefix "\xe0\x80\x80" 100);
  p "us16" (utf8_sanitize "\xe0\xa0\x80");
  pi "ul16" (utf8_length "\xe0\xa0\x80");
  p "up16_-1" (utf8_prefix "\xe0\xa0\x80" (-1));
  p "up16_0" (utf8_prefix "\xe0\xa0\x80" 0);
  p "up16_1" (utf8_prefix "\xe0\xa0\x80" 1);
  p "up16_2" (utf8_prefix "\xe0\xa0\x80" 2);
  p "up16_3" (utf8_prefix "\xe0\xa0\x80" 3);
  p "up16_100" (utf8_prefix "\xe0\xa0\x80" 100);
  p "ub16_-1" (utf8_byte_prefix "\xe0\xa0\x80" (-1));
  p "ub16_0" (utf8_byte_prefix "\xe0\xa0\x80" 0);
  p "ub16_1" (utf8_byte_prefix "\xe0\xa0\x80" 1);
  p "ub16_2" (utf8_byte_prefix "\xe0\xa0\x80" 2);
  p "ub16_3" (utf8_byte_prefix "\xe0\xa0\x80" 3);
  p "ub16_4" (utf8_byte_prefix "\xe0\xa0\x80" 4);
  p "ub16_100" (utf8_byte_prefix "\xe0\xa0\x80" 100);
  p "us17" (utf8_sanitize "\xf0\x90\x80\x80");
  pi "ul17" (utf8_length "\xf0\x90\x80\x80");
  p "up17_-1" (utf8_prefix "\xf0\x90\x80\x80" (-1));
  p "up17_0" (utf8_prefix "\xf0\x90\x80\x80" 0);
  p "up17_1" (utf8_prefix "\xf0\x90\x80\x80" 1);
  p "up17_2" (utf8_prefix "\xf0\x90\x80\x80" 2);
  p "up17_3" (utf8_prefix "\xf0\x90\x80\x80" 3);
  p "up17_100" (utf8_prefix "\xf0\x90\x80\x80" 100);
  p "ub17_-1" (utf8_byte_prefix "\xf0\x90\x80\x80" (-1));
  p "ub17_0" (utf8_byte_prefix "\xf0\x90\x80\x80" 0);
  p "ub17_1" (utf8_byte_prefix "\xf0\x90\x80\x80" 1);
  p "ub17_2" (utf8_byte_prefix "\xf0\x90\x80\x80" 2);
  p "ub17_3" (utf8_byte_prefix "\xf0\x90\x80\x80" 3);
  p "ub17_4" (utf8_byte_prefix "\xf0\x90\x80\x80" 4);
  p "ub17_100" (utf8_byte_prefix "\xf0\x90\x80\x80" 100);
  p "us18" (utf8_sanitize "\x80\x80");
  pi "ul18" (utf8_length "\x80\x80");
  p "up18_-1" (utf8_prefix "\x80\x80" (-1));
  p "up18_0" (utf8_prefix "\x80\x80" 0);
  p "up18_1" (utf8_prefix "\x80\x80" 1);
  p "up18_2" (utf8_prefix "\x80\x80" 2);
  p "up18_3" (utf8_prefix "\x80\x80" 3);
  p "up18_100" (utf8_prefix "\x80\x80" 100);
  p "ub18_-1" (utf8_byte_prefix "\x80\x80" (-1));
  p "ub18_0" (utf8_byte_prefix "\x80\x80" 0);
  p "ub18_1" (utf8_byte_prefix "\x80\x80" 1);
  p "ub18_2" (utf8_byte_prefix "\x80\x80" 2);
  p "ub18_3" (utf8_byte_prefix "\x80\x80" 3);
  p "ub18_4" (utf8_byte_prefix "\x80\x80" 4);
  p "ub18_100" (utf8_byte_prefix "\x80\x80" 100);
  p "us19" (utf8_sanitize "caf\xc3\xa9");
  pi "ul19" (utf8_length "caf\xc3\xa9");
  p "up19_-1" (utf8_prefix "caf\xc3\xa9" (-1));
  p "up19_0" (utf8_prefix "caf\xc3\xa9" 0);
  p "up19_1" (utf8_prefix "caf\xc3\xa9" 1);
  p "up19_2" (utf8_prefix "caf\xc3\xa9" 2);
  p "up19_3" (utf8_prefix "caf\xc3\xa9" 3);
  p "up19_100" (utf8_prefix "caf\xc3\xa9" 100);
  p "ub19_-1" (utf8_byte_prefix "caf\xc3\xa9" (-1));
  p "ub19_0" (utf8_byte_prefix "caf\xc3\xa9" 0);
  p "ub19_1" (utf8_byte_prefix "caf\xc3\xa9" 1);
  p "ub19_2" (utf8_byte_prefix "caf\xc3\xa9" 2);
  p "ub19_3" (utf8_byte_prefix "caf\xc3\xa9" 3);
  p "ub19_4" (utf8_byte_prefix "caf\xc3\xa9" 4);
  p "ub19_100" (utf8_byte_prefix "caf\xc3\xa9" 100);
  p "us20" (utf8_sanitize "\xf4\x8f\xbf\xbf");
  pi "ul20" (utf8_length "\xf4\x8f\xbf\xbf");
  p "up20_-1" (utf8_prefix "\xf4\x8f\xbf\xbf" (-1));
  p "up20_0" (utf8_prefix "\xf4\x8f\xbf\xbf" 0);
  p "up20_1" (utf8_prefix "\xf4\x8f\xbf\xbf" 1);
  p "up20_2" (utf8_prefix "\xf4\x8f\xbf\xbf" 2);
  p "up20_3" (utf8_prefix "\xf4\x8f\xbf\xbf" 3);
  p "up20_100" (utf8_prefix "\xf4\x8f\xbf\xbf" 100);
  p "ub20_-1" (utf8_byte_prefix "\xf4\x8f\xbf\xbf" (-1));
  p "ub20_0" (utf8_byte_prefix "\xf4\x8f\xbf\xbf" 0);
  p "ub20_1" (utf8_byte_prefix "\xf4\x8f\xbf\xbf" 1);
  p "ub20_2" (utf8_byte_prefix "\xf4\x8f\xbf\xbf" 2);
  p "ub20_3" (utf8_byte_prefix "\xf4\x8f\xbf\xbf" 3);
  p "ub20_4" (utf8_byte_prefix "\xf4\x8f\xbf\xbf" 4);
  p "ub20_100" (utf8_byte_prefix "\xf4\x8f\xbf\xbf" 100);
  p "us21" (utf8_sanitize "\xf5\x80");
  pi "ul21" (utf8_length "\xf5\x80");
  p "up21_-1" (utf8_prefix "\xf5\x80" (-1));
  p "up21_0" (utf8_prefix "\xf5\x80" 0);
  p "up21_1" (utf8_prefix "\xf5\x80" 1);
  p "up21_2" (utf8_prefix "\xf5\x80" 2);
  p "up21_3" (utf8_prefix "\xf5\x80" 3);
  p "up21_100" (utf8_prefix "\xf5\x80" 100);
  p "ub21_-1" (utf8_byte_prefix "\xf5\x80" (-1));
  p "ub21_0" (utf8_byte_prefix "\xf5\x80" 0);
  p "ub21_1" (utf8_byte_prefix "\xf5\x80" 1);
  p "ub21_2" (utf8_byte_prefix "\xf5\x80" 2);
  p "ub21_3" (utf8_byte_prefix "\xf5\x80" 3);
  p "ub21_4" (utf8_byte_prefix "\xf5\x80" 4);
  p "ub21_100" (utf8_byte_prefix "\xf5\x80" 100);
  p "us22" (utf8_sanitize "a\xe2\x82b");
  pi "ul22" (utf8_length "a\xe2\x82b");
  p "up22_-1" (utf8_prefix "a\xe2\x82b" (-1));
  p "up22_0" (utf8_prefix "a\xe2\x82b" 0);
  p "up22_1" (utf8_prefix "a\xe2\x82b" 1);
  p "up22_2" (utf8_prefix "a\xe2\x82b" 2);
  p "up22_3" (utf8_prefix "a\xe2\x82b" 3);
  p "up22_100" (utf8_prefix "a\xe2\x82b" 100);
  p "ub22_-1" (utf8_byte_prefix "a\xe2\x82b" (-1));
  p "ub22_0" (utf8_byte_prefix "a\xe2\x82b" 0);
  p "ub22_1" (utf8_byte_prefix "a\xe2\x82b" 1);
  p "ub22_2" (utf8_byte_prefix "a\xe2\x82b" 2);
  p "ub22_3" (utf8_byte_prefix "a\xe2\x82b" 3);
  p "ub22_4" (utf8_byte_prefix "a\xe2\x82b" 4);
  p "ub22_100" (utf8_byte_prefix "a\xe2\x82b" 100);
  p "up_huge" (utf8_prefix "abc" max_int);
  p "ub_huge" (utf8_byte_prefix "abc" max_int);
  po "ft00" (filetype None);
  po "ft01" (filetype (Some ""));
  po "ft02" (filetype (Some "x.ml"));
  po "ft03" (filetype (Some ".ml"));
  po "ft04" (filetype (Some "Makefile"));
  po "ft05" (filetype (Some "makefile"));
  po "ft06" (filetype (Some "MAKEFILE"));
  po "ft07" (filetype (Some "a/b.ML"));
  po "ft08" (filetype (Some "a/b."));
  po "ft09" (filetype (Some "a/b"));
  po "ft10" (filetype (Some "a.tar.gz"));
  po "ft11" (filetype (Some "x.html.erb"));
  po "ft12" (filetype (Some "dir.with.dots/file"));
  po "ft13" (filetype (Some "a/"));
  po "ft14" (filetype (Some "/"));
  po "ft15" (filetype (Some ".gitignore"));
  po "ft16" (filetype (Some "x.tsx"));
  po "ft17" (filetype (Some "x.jsx"));
  po "ft18" (filetype (Some "x.js"));
  po "ft19" (filetype (Some "x.mts"));
  po "ft20" (filetype (Some "foo.dockerfile"));
  po "ft21" (filetype (Some "Dockerfile"));
  po "ft22" (filetype (Some ".dockerfile"));
  po "ft23" (filetype (Some "a\\b.ml"));
  po "ft24" (filetype (Some "x.c++"));
  po "ft25" (filetype (Some "x.html"));
  po "ft26" (filetype (Some "..ml"));
  po "ft27" (filetype (Some "."));
  po "ft28" (filetype (Some ".."));
  po "ft29" (filetype (Some "a/.hidden.py"));
  po "ft30" (filetype (Some "x.unknownext"));
  po "ft31" (filetype (Some "makefile.py"));
  po "ft32" (filetype (Some "a/Makefile"));
  po "ft33" (filetype (Some "a/.makefile"));
  po "ft34" (filetype (Some "x.TS"));
  po "ft35" (filetype (Some "\xff.ml"));
  List.iteri
    (fun i (ext, lang) ->
      po (Printf.sprintf "fx%03d" i) (filetype (Some ext));
      po (Printf.sprintf "fy%03d" i) (filetype (Some ("dir/file" ^ ext)));
      p (Printf.sprintf "fz%03d" i) lang)
    language_extensions;
  pi "ft_table_len" (List.length language_extensions);
  pl "mq00"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "hello" 10 0));
  p "mq00_text" (marquee_text "hello" 10 0);
  pl "mq01"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "hello" 5 3));
  p "mq01_text" (marquee_text "hello" 5 3);
  pl "mq02"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "hello world" 5 0));
  p "mq02_text" (marquee_text "hello world" 5 0);
  pl "mq03"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "hello world" 5 1));
  p "mq03_text" (marquee_text "hello world" 5 1);
  pl "mq04"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "hello world" 5 2));
  p "mq04_text" (marquee_text "hello world" 5 2);
  pl "mq05"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "hello world" 5 5));
  p "mq05_text" (marquee_text "hello world" 5 5);
  pl "mq06"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "hello world" 5 11));
  p "mq06_text" (marquee_text "hello world" 5 11);
  pl "mq07"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "hello world" 5 13));
  p "mq07_text" (marquee_text "hello world" 5 13);
  pl "mq08"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "hello world" 5 14));
  p "mq08_text" (marquee_text "hello world" 5 14);
  pl "mq09"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "hello world" 5 100));
  p "mq09_text" (marquee_text "hello world" 5 100);
  pl "mq10"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "hello" 0 5));
  p "mq10_text" (marquee_text "hello" 0 5);
  pl "mq11"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "hello" (-3) 5));
  p "mq11_text" (marquee_text "hello" (-3) 5);
  pl "mq12"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "hello world" 5 (-2)));
  p "mq12_text" (marquee_text "hello world" 5 (-2));
  pl "mq13"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "" 5 3));
  p "mq13_text" (marquee_text "" 5 3);
  pl "mq14"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "\xe4\xb8\xad\xe6\x96\x87abc" 4 1));
  p "mq14_text" (marquee_text "\xe4\xb8\xad\xe6\x96\x87abc" 4 1);
  pl "mq15"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "\xe4\xb8\xad\xe6\x96\x87abc" 4 2));
  p "mq15_text" (marquee_text "\xe4\xb8\xad\xe6\x96\x87abc" 4 2);
  pl "mq16"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "\xe4\xb8\xad\xe6\x96\x87abc" 4 3));
  p "mq16_text" (marquee_text "\xe4\xb8\xad\xe6\x96\x87abc" 4 3);
  pl "mq17"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "a\xc2\xb7b cdef" 4 2));
  p "mq17_text" (marquee_text "a\xc2\xb7b cdef" 4 2);
  pl "mq18"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "a\xc2\xb7b cdef" 4 6));
  p "mq18_text" (marquee_text "a\xc2\xb7b cdef" 4 6);
  pl "mq19"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "abcdef" 3 4611686018427387903));
  p "mq19_text" (marquee_text "abcdef" 3 4611686018427387903);
  pl "mq20"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "\xf0\x9f\x87\xba\xf0\x9f\x87\xb8xyz" 3 2));
  p "mq20_text" (marquee_text "\xf0\x9f\x87\xba\xf0\x9f\x87\xb8xyz" 3 2);
  pl "mq21"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "e\xcc\x81xyz w" 3 1));
  p "mq21_text" (marquee_text "e\xcc\x81xyz w" 3 1);
  pl "mq22"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "\x1b[31mabcdef" 3 2));
  p "mq22_text" (marquee_text "\x1b[31mabcdef" 3 2);
  pl "mq23"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "ab" 1 1));
  p "mq23_text" (marquee_text "ab" 1 1);
  pl "mq24"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "ab" 1 2));
  p "mq24_text" (marquee_text "ab" 1 2);
  pl "mq25"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "ab" 1 3));
  p "mq25_text" (marquee_text "ab" 1 3);
  pl "mq26"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "ab" 1 4));
  p "mq26_text" (marquee_text "ab" 1 4);
  pl "mq27"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "ab" 1 5));
  p "mq27_text" (marquee_text "ab" 1 5);
  pl "mq28"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "\xc2\xb7x\xc2\xb7y\xc2\xb7z" 3 2));
  p "mq28_text" (marquee_text "\xc2\xb7x\xc2\xb7y\xc2\xb7z" 3 2);
  pl "mq29"
    (List.map
       (fun part -> part.value ^ (if part.separator then "<S>" else ""))
       (marquee_text_parts "\xff\xfe abc" 3 1));
  p "mq29_text" (marquee_text "\xff\xfe abc" 3 1);
  pi "mq_cycle" (marquee_cycle_width "hello");
  pi "mq_cycle_empty" (marquee_cycle_width "");
  pb "mq_over1" (marquee_overflows "hello" 5);
  pb "mq_over2" (marquee_overflows "hello" 4);
  pb "mq_over3" (marquee_overflows "" (-1));
  p "mq_gap" marquee_gap;
  pb "hc00" (has_connected_provider ~integration_connection_counts:[] ~provider_ids:[] ~models:[]);
  pb "hc01" (has_connected_provider ~integration_connection_counts:[ 0; 0 ] ~provider_ids:[] ~models:[]);
  pb "hc02" (has_connected_provider ~integration_connection_counts:[ 0; 1 ] ~provider_ids:[] ~models:[]);
  pb "hc03" (has_connected_provider ~integration_connection_counts:[ -1 ] ~provider_ids:[] ~models:[]);
  pb "hc04" (has_connected_provider ~integration_connection_counts:[] ~provider_ids:[ "opencode" ] ~models:[ ("opencode", None) ]);
  pb "hc05" (has_connected_provider ~integration_connection_counts:[] ~provider_ids:[ "anthropic" ] ~models:[ ("anthropic", Some "deprecated") ]);
  pb "hc06" (has_connected_provider ~integration_connection_counts:[] ~provider_ids:[ "anthropic" ] ~models:[ ("anthropic", Some "active") ]);
  pb "hc07" (has_connected_provider ~integration_connection_counts:[] ~provider_ids:[ "anthropic" ] ~models:[ ("anthropic", None) ]);
  pb "hc08" (has_connected_provider ~integration_connection_counts:[] ~provider_ids:[ "other" ] ~models:[ ("anthropic", None) ]);
  pb "hc09" (has_connected_provider ~integration_connection_counts:[] ~provider_ids:[ "anthropic"; "anthropic" ] ~models:[ ("anthropic", Some "Deprecated") ]);
  pb "hc10" (has_connected_provider ~integration_connection_counts:[ 0 ] ~provider_ids:[ "opencode"; "x" ] ~models:[ ("opencode", None); ("x", Some "deprecated") ]);
  (let m = parse_model "" in
   p "pm00"
     (m.provider_id ^ "|" ^ m.model_id ^ "|"
      ^ Option.value m.variant ~default:"<none>"));
  (let m = parse_model "/" in
   p "pm01"
     (m.provider_id ^ "|" ^ m.model_id ^ "|"
      ^ Option.value m.variant ~default:"<none>"));
  (let m = parse_model "a" in
   p "pm02"
     (m.provider_id ^ "|" ^ m.model_id ^ "|"
      ^ Option.value m.variant ~default:"<none>"));
  (let m = parse_model "a/b" in
   p "pm03"
     (m.provider_id ^ "|" ^ m.model_id ^ "|"
      ^ Option.value m.variant ~default:"<none>"));
  (let m = parse_model "a/b/c" in
   p "pm04"
     (m.provider_id ^ "|" ^ m.model_id ^ "|"
      ^ Option.value m.variant ~default:"<none>"));
  (let m = parse_model "/b" in
   p "pm05"
     (m.provider_id ^ "|" ^ m.model_id ^ "|"
      ^ Option.value m.variant ~default:"<none>"));
  (let m = parse_model "a/" in
   p "pm06"
     (m.provider_id ^ "|" ^ m.model_id ^ "|"
      ^ Option.value m.variant ~default:"<none>"));
  (let m = parse_model "//" in
   p "pm07"
     (m.provider_id ^ "|" ^ m.model_id ^ "|"
      ^ Option.value m.variant ~default:"<none>"));
  (let m = parse_model "a//b" in
   p "pm08"
     (m.provider_id ^ "|" ^ m.model_id ^ "|"
      ^ Option.value m.variant ~default:"<none>"));
  p "fm00" (format_model_ref { provider_id = "p"; model_id = "m"; variant = None });
  p "fm01" (format_model_ref { provider_id = "p"; model_id = "m"; variant = Some "v" });
  p "fm02" (format_model_ref { provider_id = ""; model_id = ""; variant = Some "" });
  p "fm03" (format_model_ref { provider_id = "p"; model_id = "a/b"; variant = Some "v/x" });
  p "sl00" (switch_label { provider_id = "p"; model_id = "m"; variant = Some "high" });
  p "sl01" (switch_label ~previous:{ provider_id = "p"; model_id = "m"; variant = Some "low" } { provider_id = "p"; model_id = "m"; variant = Some "high" });
  p "sl02" (switch_label ~previous:{ provider_id = "p"; model_id = "m"; variant = Some "high" } { provider_id = "p"; model_id = "m"; variant = None });
  p "sl03" (switch_label ~previous:{ provider_id = "p"; model_id = "other"; variant = Some "high" } { provider_id = "p"; model_id = "m"; variant = Some "high" });
  p "sl04" (switch_label ~models:[ ("p", "m", "Pretty") ] { provider_id = "p"; model_id = "m"; variant = Some "high" });
  p "sl05" (switch_label ~models:[ ("p", "m", "Pretty") ] { provider_id = "p"; model_id = "m"; variant = Some "default" });
  p "sl06" (switch_label ~models:[ ("p", "m", "Pretty") ] { provider_id = "p"; model_id = "m"; variant = None });
  p "sl07" (switch_label ~models:[ ("p", "m", "Pretty") ] { provider_id = "p"; model_id = "m"; variant = Some "" });
  p "sl08" (switch_label ~models:[ ("p", "m", "First"); ("p", "m", "Second") ] { provider_id = "p"; model_id = "m"; variant = Some "high" });
  p "sl09" (switch_label ~models:[] { provider_id = "p"; model_id = "m"; variant = Some "high" });
  p "sl10" (switch_label ~models:[ ("p", "m", "") ] { provider_id = "p"; model_id = "m"; variant = Some "high" });
  p "sl11" (switch_label ~models:[ ("p", "m", "Pretty") ] ~previous:{ provider_id = "q"; model_id = "m"; variant = Some "high" } { provider_id = "p"; model_id = "m"; variant = Some "high" });
  p "sl12" (switch_label ~previous:{ provider_id = "p"; model_id = "m"; variant = None } { provider_id = "p"; model_id = "m"; variant = Some "high" });
  pl "sf00"
    (List.map (fun (s, prefix) -> prefix ^ s.id)
       (session_family [] "x"));
  pl "sf01"
    (List.map (fun (s, prefix) -> prefix ^ s.id)
       (session_family [ { id = "root"; parent_id = None } ] "root"));
  pl "sf02"
    (List.map (fun (s, prefix) -> prefix ^ s.id)
       (session_family [ { id = "root"; parent_id = None }; { id = "a"; parent_id = Some "root" }; { id = "b"; parent_id = Some "root" } ] "a"));
  pl "sf03"
    (List.map (fun (s, prefix) -> prefix ^ s.id)
       (session_family [ { id = "root"; parent_id = None }; { id = "a"; parent_id = Some "root" }; { id = "b"; parent_id = Some "root" }; { id = "a1"; parent_id = Some "a" }; { id = "a2"; parent_id = Some "a" }; { id = "b1"; parent_id = Some "b" }; { id = "a1x"; parent_id = Some "a1" } ] "a1x"));
  pl "sf04"
    (List.map (fun (s, prefix) -> prefix ^ s.id)
       (session_family [ { id = "orphan"; parent_id = Some "ghost" }; { id = "kid"; parent_id = Some "orphan" } ] "kid"));
  pl "sf05"
    (List.map (fun (s, prefix) -> prefix ^ s.id)
       (session_family [ { id = "root"; parent_id = None }; { id = "a"; parent_id = Some "root" } ] "missing"));
  pl "sf06"
    (List.map (fun (s, prefix) -> prefix ^ s.id)
       (session_family [ { id = "root"; parent_id = None }; { id = "a"; parent_id = Some "root" }; { id = "a"; parent_id = Some "root" }; { id = "k"; parent_id = Some "a" } ] "a"));
  pl "sf07"
    (List.map (fun (s, prefix) -> prefix ^ s.id)
       (session_family [ { id = "root"; parent_id = None }; { id = "a"; parent_id = Some "root" }; { id = "root2"; parent_id = Some "a" } ] "a"));
  pl "sf08"
    (List.map (fun (s, prefix) -> prefix ^ s.id)
       (session_family [ { id = "r"; parent_id = None }; { id = "a"; parent_id = Some "r" }; { id = "b"; parent_id = Some "r" }; { id = "c"; parent_id = Some "r" }; { id = "b1"; parent_id = Some "b" }; { id = "b2"; parent_id = Some "b" }; { id = "b1x"; parent_id = Some "b1" } ] "b2"));
  pl "sf09"
    (List.map (fun (s, prefix) -> prefix ^ s.id)
       (session_family [ { id = "r"; parent_id = None }; { id = "a"; parent_id = Some "r" } ] "r"));
  (let parents = [ ("child", Some "mid"); ("mid", Some "root"); ("root", None); ("loop1", Some "loop2"); ("loop2", Some "loop1"); ("self", Some "self") ] in
   let parent_id id =
     match List.assoc_opt id parents with Some p -> p | None -> None
   in
   let jobs = [ { kind = "shell"; job_id = "j1"; session_id = "root"; child_session_id = None; title = None }; { kind = "subagent"; job_id = "j2"; session_id = "root"; child_session_id = Some "child"; title = None }; { kind = "subagent"; job_id = "j3"; session_id = "root"; child_session_id = None; title = None }; { kind = "subagent"; job_id = "j4"; session_id = "elsewhere"; child_session_id = Some "orphan"; title = None }; { kind = "other"; job_id = "j5"; session_id = "mid"; child_session_id = Some "child"; title = None }; { kind = "subagent"; job_id = "j6"; session_id = "root"; child_session_id = Some "loop1"; title = None }; { kind = "shell"; job_id = "j7"; session_id = "loop1"; child_session_id = None; title = None }; { kind = "shell"; job_id = "j8"; session_id = "self"; child_session_id = None; title = None }; { kind = "subagent"; job_id = "j9"; session_id = "root"; child_session_id = Some "root"; title = None } ] in
   pl "oj00" (List.map (fun j -> j.job_id) (owned_jobs jobs "root" parent_id));
   pl "oj01" (List.map (fun j -> j.job_id) (owned_jobs jobs "mid" parent_id));
   pl "oj02" (List.map (fun j -> j.job_id) (owned_jobs jobs "child" parent_id));
   pl "oj03" (List.map (fun j -> j.job_id) (owned_jobs jobs "loop1" parent_id));
   pl "oj04" (List.map (fun j -> j.job_id) (owned_jobs jobs "self" parent_id));
   pl "oj05" (List.map (fun j -> j.job_id) (owned_jobs jobs "orphan" parent_id));
   pl "oj06" (List.map (fun j -> j.job_id) (owned_jobs jobs "elsewhere" parent_id));
   ());
  pl "ojx0" (List.map (fun j -> j.job_id) (owned_jobs [ { kind = "subagent"; job_id = "jx"; session_id = "root"; child_session_id = Some "unknown-child"; title = None } ] "root" (fun _ -> None)));
  pl "ojx1" (List.map (fun j -> j.job_id) (owned_jobs [ { kind = "subagent"; job_id = "jx"; session_id = "root"; child_session_id = Some "unknown-child"; title = None } ] "unknown-child" (fun _ -> None)));
  p "sc00" (script_label [] { kind = "subagent"; job_id = "j"; session_id = "s"; child_session_id = None; title = None });
  p "sc01" (script_label [] { kind = "subagent"; job_id = "j"; session_id = "s"; child_session_id = None; title = Some "My Title" });
  p "sc02" (script_label [] { kind = "subagent"; job_id = "j"; session_id = "s"; child_session_id = None; title = Some "" });
  p "sc03" (script_label [ "echo hi" ] { kind = "subagent"; job_id = "j"; session_id = "s"; child_session_id = None; title = None });
  p "sc04" (script_label [ "first"; "second" ] { kind = "subagent"; job_id = "j"; session_id = "s"; child_session_id = None; title = None });
  p "sc05" (script_label [ "first"; "\x0a  \x0a\x09\x0a" ] { kind = "subagent"; job_id = "j"; session_id = "s"; child_session_id = None; title = Some "T" });
  p "sc06" (script_label [ "\x0a\x0a  ls -la  \x0a echo x" ] { kind = "subagent"; job_id = "j"; session_id = "s"; child_session_id = None; title = None });
  p "sc07" (script_label [ "\x0d\x0a\x0c hi \x0d\x0a" ] { kind = "subagent"; job_id = "j"; session_id = "s"; child_session_id = None; title = None });
  p "sc08" (script_label [ "" ] { kind = "subagent"; job_id = "j"; session_id = "s"; child_session_id = None; title = None });
  p "sc09" (script_label [ "  \x0bvertical\x0b  " ] { kind = "subagent"; job_id = "j"; session_id = "s"; child_session_id = None; title = None });
  p "cu00" (format_context_usage 0 None);
  p "cu01" (format_context_usage 999 (Some 0));
  p "cu02" (format_context_usage 1000 (Some 5));
  p "cu03" (format_context_usage 1234567 (Some 100));
  p "cu04" (format_context_usage (-5) (Some (-1)));
  p "cu05" (format_context_usage 4611686018427387903 (Some 4611686018427387903));
  p "cu06" (format_context_usage (-4611686018427387904) None);
  attempt "sp00" (fun () ->
      match split_added_patch "@@ -0,0 +1,3 @@\x0a+a\x0a+b\x0a+c\x0a" 2 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp01" (fun () ->
      match split_added_patch "@@ -0,0 +1,3 @@\x0a+a\x0a+b\x0a+c" 2 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp02" (fun () ->
      match split_added_patch "diff --git a/x b/x\x0a--- /dev/null\x0a+++ b/x\x0a@@ -0,0 +1,2 @@\x0a+a\x0a+b\x0a" 1 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp03" (fun () ->
      match split_added_patch "no header\x0a+a\x0a" 2 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp04" (fun () ->
      match split_added_patch "@@ -0,0 +1,3 @@\x0a+a\x0a+b\x0a" 2 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp05" (fun () ->
      match split_added_patch "@@ -0,0 +1,2 @@\x0a+a\x0a-b\x0a" 2 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp06" (fun () ->
      match split_added_patch "@@ -0,0 +1,2 @@\x0a+a\x0a+b\x0a\\ No newline at end of file" 1 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp07" (fun () ->
      match split_added_patch "@@ -0,0 +1,2 @@\x0a+a\x0a+b\x0a\\ No newline at end of file\x0a" 1 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp08" (fun () ->
      match split_added_patch "@@ -0,0 +1,0 @@\x0a" 5 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp09" (fun () ->
      match split_added_patch "@@ -0,0 +1,0 @@\x0a" 1 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp10" (fun () ->
      match split_added_patch "@@ -0,0 +1,2 @@\x0a+a\x0a+b\x0a" 0 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp11" (fun () ->
      match split_added_patch "@@ -0,0 +1,2 @@\x0a+a\x0a+b\x0a" (-1) with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp12" (fun () ->
      match split_added_patch "@@ -0,0 +1,2 @@\x0a+a\x0a+b\x0a" 100 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp13" (fun () ->
      match split_added_patch "@@ -0,0 +1,03 @@\x0a+a\x0a+b\x0a+c\x0a" 3 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp14" (fun () ->
      match split_added_patch "@@ -0,0 +1,0x2 @@\x0a+a\x0a+b\x0a" 2 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp15" (fun () ->
      match split_added_patch "@@ -0,0 +1,1_0 @@\x0a+a\x0a+b\x0a+c\x0a+d\x0a+e\x0a+f\x0a+g\x0a+h\x0a+i\x0a+j\x0a" 5 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp16" (fun () ->
      match split_added_patch "@@ -0,0 +1,+2 @@\x0a+a\x0a+b\x0a" 2 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp17" (fun () ->
      match split_added_patch "@@ -0,0 +1,-1 @@\x0a" 2 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp18" (fun () ->
      match split_added_patch "@@ -0,0 +1,2@@\x0a+a\x0a+b\x0a" 2 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp19" (fun () ->
      match split_added_patch "@@ -0,0 +1,2" 2 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp20" (fun () ->
      match split_added_patch "@@ -0,0 +1,x @@\x0a@@ -0,0 +1,1 @@\x0a+a\x0a" 1 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp21" (fun () ->
      match split_added_patch "@@ -0,0 +1,2 @@ extra\x0a+a\x0a+b\x0a" 2 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp22" (fun () ->
      match split_added_patch "@@ -0,0 +1,2 @@\x0a+a\x0a+b\x0a\x0a" 2 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp23" (fun () ->
      match split_added_patch "@@ -0,0 +1,1 @@\x0a+\x0a" 1 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp24" (fun () ->
      match split_added_patch "@@ -0,0 +1,1 @@\x0d\x0a+a\x0d\x0a" 1 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp25" (fun () ->
      match split_added_patch "@@ -0,0 +1,999999999999999999999 @@\x0a+a\x0a" 2 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp26" (fun () ->
      match split_added_patch "" 1 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp27" (fun () ->
      match split_added_patch "@@ -0,0 +1,2 @@\x0a+a\x0a\\ No newline at end of file\x0a" 2 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp28" (fun () ->
      match split_added_patch "@@ -0,0 +1,3 @@\x0a+a\x0a+b\x0a+c\x0a\\ No newline at end of file extra" 2 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp29" (fun () ->
      match split_added_patch "pre\x0a@@ -0,0 +1,1 @@\x0a+x" 4611686018427387903 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp30" (fun () ->
      match split_added_patch "@@ -0,0 +1,10 @@\x0a+a\x0a+b\x0a+c\x0a+d\x0a+e\x0a+f\x0a+g\x0a+h\x0a+i\x0a+j\x0a" (-3) with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp31" (fun () ->
      match split_added_patch "@@ -0,0 +1,1 @@\x0a+a\x0a" (-1) with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp32" (fun () ->
      match split_added_patch "@@ -0,0 +1,2 @@\x0a+a\x0a+b\x0a" (-10) with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp33" (fun () ->
      match split_added_patch "@@ -0,0 +1,0 @@\x0a" 0 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp34" (fun () ->
      match split_added_patch "no header" 0 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp35" (fun () ->
      match split_added_patch "@@ -0,0 +1,0b10 @@\x0a+a\x0a+b\x0a" 2 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp36" (fun () ->
      match split_added_patch "@@ -0,0 +1,0o2 @@\x0a+a\x0a+b\x0a" 2 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp37" (fun () ->
      match split_added_patch "@@ -0,0 +1,2_ @@\x0a+a\x0a+b\x0a" 2 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp38" (fun () ->
      match split_added_patch "@@ -0,0 +1,_2 @@\x0a@@ -0,0 +1,1 @@\x0a+a\x0a" 1 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  attempt "sp39" (fun () ->
      match split_added_patch "@@ -0,0 +1,0x_2 @@\x0a@@ -0,0 +1,1 @@\x0a+a\x0a" 1 with
      | None -> "<none>"
      | Some chunks ->
          String.concat "|"
            (List.map
               (fun c ->
                 Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                   (String.concat "," c.lines) c.patch)
               chunks));
  p "wd00" (wildcard_directory "no-wild");
  p "wd01" (wildcard_directory "*");
  p "wd02" (wildcard_directory "/*");
  p "wd03" (wildcard_directory "//*");
  p "wd04" (wildcard_directory "C:\\*");
  p "wd05" (wildcard_directory "C:/*");
  p "wd06" (wildcard_directory "C:*");
  p "wd07" (wildcard_directory "/a/b/*");
  p "wd08" (wildcard_directory "/a/b*");
  p "wd09" (wildcard_directory "a/**");
  p "wd10" (wildcard_directory "\\*");
  p "wd11" (wildcard_directory "\\\\server\\share\\*");
  p "wd12" (wildcard_directory "C:\\a\\*");
  p "wd13" (wildcard_directory "a/b/c*");
  p "wd14" (wildcard_directory "*a");
  p "wd15" (wildcard_directory ":/ *");
  p "wd16" (wildcard_directory "a/b/");
  p "wd17" (wildcard_directory "");
  p "wd18" (wildcard_directory "/a//b//*");
  p "wd19" (wildcard_directory "ab*cd*");
  p "wd20" (wildcard_directory "C:\\\\*");
  p "wd21" (wildcard_directory "\\\\*");
  p "wd22" (wildcard_directory "x:\\y*");
  p "wd23" (wildcard_directory "1:\\*");
  (let r =
     permission_presentation ~action:"external_directory"
       ~resources:[ "/a/*"; "/b/*" ]
       ~metadata:[]
   in
   pl "pp00" (r.icon :: r.title :: r.lines));
  (let r =
     permission_presentation ~action:"external_directory"
       ~resources:[ "/a/*" ]
       ~metadata:[ ("filepath", "/f/*") ]
   in
   pl "pp01" (r.icon :: r.title :: r.lines));
  (let r =
     permission_presentation ~action:"external_directory"
       ~resources:[ "/a/*" ]
       ~metadata:[ ("parentDir", "/p/*"); ("filepath", "/f/*") ]
   in
   pl "pp02" (r.icon :: r.title :: r.lines));
  (let r =
     permission_presentation ~action:"external_directory"
       ~resources:[]
       ~metadata:[]
   in
   pl "pp03" (r.icon :: r.title :: r.lines));
  (let r =
     permission_presentation ~action:"external_directory"
       ~resources:[]
       ~metadata:[ ("parentDir", ""); ("filepath", "") ]
   in
   pl "pp04" (r.icon :: r.title :: r.lines));
  (let r =
     permission_presentation ~action:"webfetch"
       ~resources:[]
       ~metadata:[ ("url", "https://x") ]
   in
   pl "pp05" (r.icon :: r.title :: r.lines));
  (let r =
     permission_presentation ~action:"webfetch"
       ~resources:[ "ignored" ]
       ~metadata:[]
   in
   pl "pp06" (r.icon :: r.title :: r.lines));
  (let r =
     permission_presentation ~action:"websearch"
       ~resources:[]
       ~metadata:[ ("query", "cats") ]
   in
   pl "pp07" (r.icon :: r.title :: r.lines));
  (let r =
     permission_presentation ~action:"websearch"
       ~resources:[]
       ~metadata:[]
   in
   pl "pp08" (r.icon :: r.title :: r.lines));
  (let r =
     permission_presentation ~action:"artifact_publish"
       ~resources:[]
       ~metadata:[ ("title", "T"); ("destination", "D"); ("visibility", "public") ]
   in
   pl "pp09" (r.icon :: r.title :: r.lines));
  (let r =
     permission_presentation ~action:"artifact_publish"
       ~resources:[]
       ~metadata:[]
   in
   pl "pp10" (r.icon :: r.title :: r.lines));
  (let r =
     permission_presentation ~action:"doom_loop"
       ~resources:[ "x" ]
       ~metadata:[]
   in
   pl "pp11" (r.icon :: r.title :: r.lines));
  (let r =
     permission_presentation ~action:"shell"
       ~resources:[ "ls"; "pwd" ]
       ~metadata:[]
   in
   pl "pp12" (r.icon :: r.title :: r.lines));
  (let r =
     permission_presentation ~action:"shell"
       ~resources:[]
       ~metadata:[]
   in
   pl "pp13" (r.icon :: r.title :: r.lines));
  (let r =
     permission_presentation ~action:"edit"
       ~resources:[ "x" ]
       ~metadata:[]
   in
   pl "pp14" (r.icon :: r.title :: r.lines));
  (let r =
     permission_presentation ~action:""
       ~resources:[]
       ~metadata:[]
   in
   pl "pp15" (r.icon :: r.title :: r.lines));
  (let r =
     permission_presentation ~action:"webfetch"
       ~resources:[]
       ~metadata:[ ("url", "first"); ("url", "second") ]
   in
   pl "pp16" (r.icon :: r.title :: r.lines));
  pl "pa00" (permission_always_lines ~action:"shell" ~save:[ "*" ]);
  pl "pa01" (permission_always_lines ~action:"shell" ~save:[]);
  pl "pa02" (permission_always_lines ~action:"shell" ~save:[ "*"; "x" ]);
  pl "pa03" (permission_always_lines ~action:"edit" ~save:[ "/a/*"; "/b/*" ]);
  p "po00" (permission_option_label "once");
  p "po01" (permission_option_label "always");
  p "po02" (permission_option_label "reject");
  p "po03" (permission_option_label "confirm");
  p "po04" (permission_option_label "cancel");
  p "po05" (permission_option_label "");
  p "po06" (permission_option_label "ONCE");
  p "po07" (permission_option_label " once");
  p "ps00" (permission_semantic_label "shell" None);
  p "ps01" (permission_semantic_label "shell" (Some ""));
  p "ps02" (permission_semantic_label "shell" (Some "Run ls"));
  (let text, prompt = error_details ~title:"T" ~error:"boom" () in
   p "ed00_text" text;
   p "ed00_prompt" prompt);
  (let text, prompt = error_details ~title:"T" ~error:"boom" ~context:"ctx" ~diagnostic_ref:"ref-1" () in
   p "ed01_text" text;
   p "ed01_prompt" prompt);
  (let text, prompt = error_details ~title:"" ~error:"" ~context:"" ~diagnostic_ref:"" () in
   p "ed02_text" text;
   p "ed02_prompt" prompt);
  (let text, prompt = error_details ~title:"T" ~error:"boom" ~diagnostic_ref:"r" () in
   p "ed03_text" text;
   p "ed03_prompt" prompt);
  (match epilogue_rows () with
   | None -> p "er00" "<none>"
   | Some rows -> pl "er00" rows);
  (match epilogue_rows ~updated_version:"v2" () with
   | None -> p "er01" "<none>"
   | Some rows -> pl "er01" rows);
  (match epilogue_rows ~session:("My Title", "ses_1") () with
   | None -> p "er02" "<none>"
   | Some rows -> pl "er02" rows);
  (match epilogue_rows ~session:("T", "s") ~updated_version:"v2" () with
   | None -> p "er03" "<none>"
   | Some rows -> pl "er03" rows);
  (match epilogue_rows ~session:("", "") ~updated_version:"" () with
   | None -> p "er04" "<none>"
   | Some rows -> pl "er04" rows);
  (let text, collapsed =
     collapse_tool_output "a\x0ab" 2 10
   in
   p "co00" (text ^ (if collapsed then "<C>" else "<F>")));
  (let text, collapsed =
     collapse_tool_output "a\x0ab\x0ac" 2 10
   in
   p "co01" (text ^ (if collapsed then "<C>" else "<F>")));
  (let text, collapsed =
     collapse_tool_output "abcdef" 5 3
   in
   p "co02" (text ^ (if collapsed then "<C>" else "<F>")));
  (let text, collapsed =
     collapse_tool_output "a\x0ab\x0ac" 0 10
   in
   p "co03" (text ^ (if collapsed then "<C>" else "<F>")));
  (let text, collapsed =
     collapse_tool_output "a\x0ab\x0ac" (-1) 10
   in
   p "co04" (text ^ (if collapsed then "<C>" else "<F>")));
  (let text, collapsed =
     collapse_tool_output "abc" 5 0
   in
   p "co05" (text ^ (if collapsed then "<C>" else "<F>")));
  (let text, collapsed =
     collapse_tool_output "abc" 5 (-2)
   in
   p "co06" (text ^ (if collapsed then "<C>" else "<F>")));
  (let text, collapsed =
     collapse_tool_output "abc" 5 1
   in
   p "co07" (text ^ (if collapsed then "<C>" else "<F>")));
  (let text, collapsed =
     collapse_tool_output "" 0 0
   in
   p "co08" (text ^ (if collapsed then "<C>" else "<F>")));
  (let text, collapsed =
     collapse_tool_output "" 1 0
   in
   p "co09" (text ^ (if collapsed then "<C>" else "<F>")));
  (let text, collapsed =
     collapse_tool_output "a\x0a" 1 10
   in
   p "co10" (text ^ (if collapsed then "<C>" else "<F>")));
  (let text, collapsed =
     collapse_tool_output "a\x0ab\x0acdefgh" 2 4
   in
   p "co11" (text ^ (if collapsed then "<C>" else "<F>")));
  (let text, collapsed =
     collapse_tool_output "\xff\xfe\xfd" 5 2
   in
   p "co12" (text ^ (if collapsed then "<C>" else "<F>")));
  (let text, collapsed =
     collapse_tool_output "\xff\xfe" 5 10
   in
   p "co13" (text ^ (if collapsed then "<C>" else "<F>")));
  (let text, collapsed =
     collapse_tool_output "\xe4\xb8\xad\xe6\x96\x87\xe5\xad\x97\xe7\xac\xa6" 5 2
   in
   p "co14" (text ^ (if collapsed then "<C>" else "<F>")));
  (let text, collapsed =
     collapse_tool_output "line1\x0aline2\x0aline3" 2 100
   in
   p "co15" (text ^ (if collapsed then "<C>" else "<F>")));
  (let text, collapsed =
     collapse_tool_output "abc" 3 3
   in
   p "co16" (text ^ (if collapsed then "<C>" else "<F>")));
  (let text, collapsed =
     collapse_tool_output "abcd" 3 3
   in
   p "co17" (text ^ (if collapsed then "<C>" else "<F>")));
  (let text, collapsed =
     collapse_tool_output "a\x0ab" 1 1
   in
   p "co18" (text ^ (if collapsed then "<C>" else "<F>")));
  (let text, collapsed =
     collapse_tool_output "a\x0ab" 1 2
   in
   p "co19" (text ^ (if collapsed then "<C>" else "<F>")));
  (let text, collapsed =
     collapse_tool_output "a\x0ab" 1 3
   in
   p "co20" (text ^ (if collapsed then "<C>" else "<F>")));
  (let text, collapsed =
     collapse_tool_output "\x0a\x0a\x0a" 2 10
   in
   p "co21" (text ^ (if collapsed then "<C>" else "<F>")));
  (let text, collapsed =
     collapse_tool_output "a\x0ab\x0ac" 10 2
   in
   p "co22" (text ^ (if collapsed then "<C>" else "<F>")));
  attempt "fl00" (fun () ->
      let r = parse_file_line_range "a.ts" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl01" (fun () ->
      let r = parse_file_line_range "a.ts#5" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl02" (fun () ->
      let r = parse_file_line_range "a.ts#5-10" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl03" (fun () ->
      let r = parse_file_line_range "a.ts#5-" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl04" (fun () ->
      let r = parse_file_line_range "a.ts#10-5" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl05" (fun () ->
      let r = parse_file_line_range "#5" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl06" (fun () ->
      let r = parse_file_line_range "a#" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl07" (fun () ->
      let r = parse_file_line_range "a#-5" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl08" (fun () ->
      let r = parse_file_line_range "a#05" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl09" (fun () ->
      let r = parse_file_line_range "a#0" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl10" (fun () ->
      let r = parse_file_line_range "a#0-0" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl11" (fun () ->
      let r = parse_file_line_range "a##5" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl12" (fun () ->
      let r = parse_file_line_range "a#5#6" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl13" (fun () ->
      let r = parse_file_line_range "a#5-6-7" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl14" (fun () ->
      let r = parse_file_line_range "a# 5" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl15" (fun () ->
      let r = parse_file_line_range "a#5 " in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl16" (fun () ->
      let r = parse_file_line_range "a#999999999999999999999" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl17" (fun () ->
      let r = parse_file_line_range "a#5-999999999999999999999" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl18" (fun () ->
      let r = parse_file_line_range "a#4611686018427387903" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl19" (fun () ->
      let r = parse_file_line_range "a#4611686018427387904" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl20" (fun () ->
      let r = parse_file_line_range "" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl21" (fun () ->
      let r = parse_file_line_range "#" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl22" (fun () ->
      let r = parse_file_line_range "a#b" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl23" (fun () ->
      let r = parse_file_line_range "a#5-b" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl24" (fun () ->
      let r = parse_file_line_range "\xff#3" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl25" (fun () ->
      let r = parse_file_line_range "a#999999999999999999999-b" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "fl26" (fun () ->
      let r = parse_file_line_range "a#b-999999999999999999999" in
      r.base ^ "|"
      ^ (match r.line_range with
         | None -> "<none>"
         | Some (a, None) -> Printf.sprintf "%d-" a
         | Some (a, Some b) -> Printf.sprintf "%d-%d" a b));
  attempt "st00" (fun () -> strip_file_line_range "a#5");
  attempt "st01" (fun () -> strip_file_line_range "a");
  attempt "st02" (fun () -> strip_file_line_range "#5");
  attempt "st03" (fun () -> strip_file_line_range "a#999999999999999999999");
  (match parse_slash_head "" with
   | None -> p "sh00" "<none>"
   | Some (cmd, rest, split) ->
       p "sh00" (Printf.sprintf "%s|%s|%d" cmd rest split));
  (match parse_slash_head "/" with
   | None -> p "sh01" "<none>"
   | Some (cmd, rest, split) ->
       p "sh01" (Printf.sprintf "%s|%s|%d" cmd rest split));
  (match parse_slash_head "/cmd" with
   | None -> p "sh02" "<none>"
   | Some (cmd, rest, split) ->
       p "sh02" (Printf.sprintf "%s|%s|%d" cmd rest split));
  (match parse_slash_head "/cmd arg rest" with
   | None -> p "sh03" "<none>"
   | Some (cmd, rest, split) ->
       p "sh03" (Printf.sprintf "%s|%s|%d" cmd rest split));
  (match parse_slash_head "/ cmd" with
   | None -> p "sh04" "<none>"
   | Some (cmd, rest, split) ->
       p "sh04" (Printf.sprintf "%s|%s|%d" cmd rest split));
  (match parse_slash_head "/cmd\x09arg" with
   | None -> p "sh05" "<none>"
   | Some (cmd, rest, split) ->
       p "sh05" (Printf.sprintf "%s|%s|%d" cmd rest split));
  (match parse_slash_head "/cmd\x0aarg" with
   | None -> p "sh06" "<none>"
   | Some (cmd, rest, split) ->
       p "sh06" (Printf.sprintf "%s|%s|%d" cmd rest split));
  (match parse_slash_head "/cmd\x0darg" with
   | None -> p "sh07" "<none>"
   | Some (cmd, rest, split) ->
       p "sh07" (Printf.sprintf "%s|%s|%d" cmd rest split));
  (match parse_slash_head ~any_whitespace:true "/cmd\x0darg" with
   | None -> p "sh08" "<none>"
   | Some (cmd, rest, split) ->
       p "sh08" (Printf.sprintf "%s|%s|%d" cmd rest split));
  (match parse_slash_head ~any_whitespace:true "/cmd\x0barg" with
   | None -> p "sh09" "<none>"
   | Some (cmd, rest, split) ->
       p "sh09" (Printf.sprintf "%s|%s|%d" cmd rest split));
  (match parse_slash_head "/cmd\x0carg" with
   | None -> p "sh10" "<none>"
   | Some (cmd, rest, split) ->
       p "sh10" (Printf.sprintf "%s|%s|%d" cmd rest split));
  (match parse_slash_head ~any_whitespace:true "/cmd\x0carg" with
   | None -> p "sh11" "<none>"
   | Some (cmd, rest, split) ->
       p "sh11" (Printf.sprintf "%s|%s|%d" cmd rest split));
  (match parse_slash_head "cmd" with
   | None -> p "sh12" "<none>"
   | Some (cmd, rest, split) ->
       p "sh12" (Printf.sprintf "%s|%s|%d" cmd rest split));
  (match parse_slash_head " /cmd" with
   | None -> p "sh13" "<none>"
   | Some (cmd, rest, split) ->
       p "sh13" (Printf.sprintf "%s|%s|%d" cmd rest split));
  (match parse_slash_head "/cmd " with
   | None -> p "sh14" "<none>"
   | Some (cmd, rest, split) ->
       p "sh14" (Printf.sprintf "%s|%s|%d" cmd rest split));
  (match parse_slash_head "//x y" with
   | None -> p "sh15" "<none>"
   | Some (cmd, rest, split) ->
       p "sh15" (Printf.sprintf "%s|%s|%d" cmd rest split));
  (match parse_slash_head "/\xff arg" with
   | None -> p "sh16" "<none>"
   | Some (cmd, rest, split) ->
       p "sh16" (Printf.sprintf "%s|%s|%d" cmd rest split));
  (match parse_slash_head ~any_whitespace:true "/cmd arg" with
   | None -> p "sh17" "<none>"
   | Some (cmd, rest, split) ->
       p "sh17" (Printf.sprintf "%s|%s|%d" cmd rest split));
  (let capture, status =
     prompt_traits ~mode:"normal"
       ~autocomplete_visible:true
   in
   p "pt00"
     ((match capture with
       | None -> "<none>"
       | Some xs -> String.concat "," xs)
      ^ "|" ^ Option.value status ~default:"<none>"));
  (let capture, status =
     prompt_traits ~mode:"normal"
       ~autocomplete_visible:false
   in
   p "pt01"
     ((match capture with
       | None -> "<none>"
       | Some xs -> String.concat "," xs)
      ^ "|" ^ Option.value status ~default:"<none>"));
  (let capture, status =
     prompt_traits ~mode:"shell"
       ~autocomplete_visible:true
   in
   p "pt02"
     ((match capture with
       | None -> "<none>"
       | Some xs -> String.concat "," xs)
      ^ "|" ^ Option.value status ~default:"<none>"));
  (let capture, status =
     prompt_traits ~mode:"shell"
       ~autocomplete_visible:false
   in
   p "pt03"
     ((match capture with
       | None -> "<none>"
       | Some xs -> String.concat "," xs)
      ^ "|" ^ Option.value status ~default:"<none>"));
  (let capture, status =
     prompt_traits ~mode:""
       ~autocomplete_visible:false
   in
   p "pt04"
     ((match capture with
       | None -> "<none>"
       | Some xs -> String.concat "," xs)
      ^ "|" ^ Option.value status ~default:"<none>"));
  (let capture, status =
     prompt_traits ~mode:"NORMAL"
       ~autocomplete_visible:true
   in
   p "pt05"
     ((match capture with
       | None -> "<none>"
       | Some xs -> String.concat "," xs)
      ^ "|" ^ Option.value status ~default:"<none>"));
  ()

let () =
  slice28_generation_run ();
  slice28_tsp_run ();
  slice28_tui_run ()
