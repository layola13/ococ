(* Slice 28 semantic probe: generation (337 lines, deps Json
   only). Prints hex so non-UTF8 bytes are exact; floats print
   as Int64 bits. Oracle copies json.ml/generation.ml verbatim
   beside this file. *)
module G = Generation

let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let p l s = Printf.printf "%s %s\n" l (hex s)
let pi l i = Printf.printf "%s %d\n" l i
let pb l b = Printf.printf "%s %b\n" l b
let pf l f = p l (Int64.to_string (Int64.bits_of_float f))
let pfo l = function None -> p l "<none>" | Some f -> pf l f

let opt_s = function None -> "<none>" | Some s -> s
let opt_i = function None -> "<none>" | Some i -> string_of_int i

let err_repr (e : G.error) =
  String.concat "|"
    [ e.tag; e.message; opt_s e.problem; opt_s e.scope;
      opt_i e.timeout_ms; string_of_bool e.retryable ]

let pe l e = p l (err_repr e)

(* ---------- make_error / running / status ---------- *)
let () =
  pe "e01" (G.make_error ~tag:"T" ~message:"m" ());
  pe "e02"
    (G.make_error ~tag:"T" ~message:"m" ~problem:"p" ~scope:"s"
       ~timeout_ms:42 ~retryable:true ());
  pe "e03" (G.make_error ~tag:"" ~message:"" ~retryable:true ());
  pe "e04" (G.make_error ~tag:"T" ~message:"m" ~timeout_ms:(-7) ());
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
let () =
  List.iteri
    (fun i s ->
      pfo (Printf.sprintf "dur%02d" i) (G.duration_of_string s))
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
let () =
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
let ppoll l = function
  | Ok (pol : G.polling) ->
      p l
        (Int64.to_string (Int64.bits_of_float pol.interval_ms)
        ^ "/" ^ Int64.to_string (Int64.bits_of_float pol.timeout_ms))
  | Error e -> p l ("ERR:" ^ err_repr e)

let () =
  ppoll "poll01" (G.polling ());
  ppoll "poll02" (G.polling ~interval:"2 seconds" ());
  ppoll "poll03" (G.polling ~timeout:"2 minutes" ());
  ppoll "poll04" (G.polling ~interval:"100" ~timeout:"200" ());
  ppoll "poll05" (G.polling ~interval:"bogus" ());
  ppoll "poll06" (G.polling ~timeout:"bogus" ());
  ppoll "poll07" (G.polling ~interval:"bad1" ~timeout:"bad2" ());
  ppoll "poll08" (G.polling ~interval:" 5 parsecs " ());
  ppoll "poll09" (G.polling ~interval:"" ());
  ppoll "poll10" (G.polling ~interval:"0" ~timeout:"0" ());
  ppoll "poll11" (G.polling ~interval:"-5 seconds" ());
  ppoll "poll12" (G.polling ~interval:"nan" ~timeout:"inf" ());
  ppoll "poll13" (G.polling ~timeout:"-1" ());
  pf "poll-default-i" G.default_polling.interval_ms;
  pf "poll-default-t" G.default_polling.timeout_ms;
  pf "cancel-timeout" G.cancel_timeout_ms;
  List.iteri
    (fun i (id, t) ->
      pe (Printf.sprintf "toe%02d" i) (G.timeout_error id t))
    [ ("gen1", 600000.); ("", 1000.); ("a b", 0.); ("x", -5.);
      ("x", 0.1); ("x", 999.1); ("x", nan); ("x", infinity);
      ("x", 1e20); ("x", 4611686018427387904.); ("x", -0.);
      ("\255id", 1500.); ("x", 0.5); ("x", 86399999.) ]

(* ---------- raw oracle facts the port relies on ---------- *)
let () =
  pf "raw-max-0-nan" (max 0. nan);
  pf "raw-max-nan-0" (max nan 0.);
  pf "raw-min-nan-5" (min nan 5.);
  pf "raw-min-5-nan" (min 5. nan);
  pi "raw-iof-nan" (int_of_float nan);
  pi "raw-iof-inf" (int_of_float infinity);
  pi "raw-iof-2p62" (int_of_float 4611686018427387904.);
  pi "raw-iof-neg2p62" (int_of_float (-4611686018427387904.));
  pi "raw-iof-1e20" (int_of_float 1e20);
  pi "raw-iof-neg1e20" (int_of_float (-1e20));
  p "raw-g-nan" (Printf.sprintf "%g" nan);
  p "raw-g-negnan" (Printf.sprintf "%g" (-.nan));
  p "raw-g-00" (Printf.sprintf "%g" (0. /. 0.));
  pb "raw-isint-inf" (Float.is_integer infinity);
  pb "raw-isint-nan" (Float.is_integer nan);
  p "raw-trim" (String.trim "\011\012 x \011\012");
  pfo "raw-fos-tab" (float_of_string_opt "5\tseconds")

(* ---------- drive / wait / result_events ---------- *)
type sitem =
  | SRun of float option
  | SRunFull
  | SCompleted
  | SFailed of string
  | SCancelled
  | SExpired
  | SHang
  | SRaise of string

type ritem = ROk of string | RErr of string | RHang | RRaise of string
type citem = CNone | COk | CErr | CHang | CRaise of string
type init = IRun | ICompleted | IFailed | ICancelled | IExpired
type mode = MDrive | MWait | MEvents | MEventsRaise

let sc label ~init ~statuses ~repeat ~result ~cancel ~interval ~timeout
    ~interrupt ~take ~emit_raise ~mode =
  let status_calls = ref 0 in
  let result_calls = ref 0 in
  let cancel_calls = ref 0 in
  let emit_calls = ref 0 in
  let expand_calls = ref 0 in
  let emits = ref [] in
  let script = ref statuses in
  let last = ref SHang in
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
            | [] -> if repeat then !last else SHang
          in
          match item with
          | SRun prog ->
              G.Ready (G.Running (G.running ?progress:prog ()))
          | SRunFull ->
              G.Ready
                (G.Running
                   (G.running ~progress:0.25 ~queue_position:3. ~step:7.
                      ~phase:"ph" ~preview_urls:[ "pv" ] ()))
          | SCompleted -> G.Ready G.Completed
          | SFailed tag ->
              G.Ready
                (G.Failed (G.make_error ~tag ~message:"status-fail" ()))
          | SCancelled -> G.Ready G.Cancelled
          | SExpired -> G.Ready G.Expired
          | SHang -> G.Hang
          | SRaise msg -> failwith msg);
      result =
        (fun () ->
          incr result_calls;
          match result with
          | ROk v -> G.Ready (Ok v)
          | RErr tag ->
              G.Ready
                (Error (G.make_error ~tag ~message:"result-fail" ()))
          | RHang -> G.Hang
          | RRaise msg -> failwith msg);
      cancel =
        (match cancel with
         | CNone -> None
         | c ->
             Some
               (fun () ->
                 incr cancel_calls;
                 match c with
                 | COk -> G.Ready (Ok ())
                 | CErr ->
                     G.Ready
                       (Error
                          (G.make_error ~tag:"CancelErr" ~message:"no" ()))
                 | CHang -> G.Hang
                 | CRaise msg -> failwith msg
                 | CNone -> G.Ready (Ok ()))) }
  in
  let initial =
    match init with
    | IRun -> G.Running (G.running ~progress:0.1 ())
    | ICompleted -> G.Completed
    | IFailed -> G.Failed (G.make_error ~tag:"InitFail" ~message:"i" ())
    | ICancelled -> G.Cancelled
    | IExpired -> G.Expired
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
    | G.Failed_with e -> "Failed:" ^ err_repr e
    | G.Interrupted -> "Interrupted"
  in
  let body =
    try
      match mode with
      | MDrive ->
          outcome_repr
            (G.drive ~poll ?interrupt_at_ms:interrupt ?take ~emit started)
      | MWait ->
          outcome_repr (G.wait ~poll ?interrupt_at_ms:interrupt started)
      | MEvents | MEventsRaise ->
          let expand v =
            incr expand_calls;
            if mode = MEventsRaise then failwith "expand-boom"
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

let base label ?(init = IRun) ?(statuses = []) ?(repeat = false)
    ?(result = ROk "v") ?(cancel = COk) ?(interval = 100.)
    ?(timeout = 1000.) ?(interrupt = None) ?(take = None)
    ?(emit_raise = None) ?(mode = MDrive) () =
  sc label ~init ~statuses ~repeat ~result ~cancel ~interval ~timeout
    ~interrupt ~take ~emit_raise ~mode

let () =
  base "d01" ~init:ICompleted ();
  base "d02" ~init:IFailed ();
  base "d03" ~init:ICancelled ~result:(RErr "R1") ();
  base "d04" ~init:IExpired ~result:RHang ();
  base "d05" ~init:ICompleted ~result:RHang ~interrupt:(Some 500.) ();
  base "d06" ~init:ICompleted ~result:RHang ~interrupt:(Some 1000.) ();
  base "d07" ~init:ICompleted ~result:RHang ~interrupt:(Some 1001.) ();
  base "d08" ~init:ICompleted ~result:RHang ~interrupt:(Some 0.) ();
  base "d09" ~init:ICompleted ~result:RHang ~interrupt:(Some (-5.)) ();
  base "d10" ~statuses:[ SCompleted ] ();
  base "d11" ~statuses:[ SRun (Some 0.2); SRun None; SCompleted ] ();
  base "d12" ~statuses:[ SRun None ] ~repeat:true ~timeout:250. ();
  base "d13" ~statuses:[ SRun None ] ~repeat:true ~timeout:200. ();
  base "d14" ~statuses:[ SRun None ] ~repeat:true ~timeout:0. ();
  base "d15" ~statuses:[ SRun None ] ~repeat:true ~timeout:(-100.) ();
  base "d16" ~statuses:[ SRun None ] ~repeat:true ~timeout:nan
    ~take:(Some 2) ();
  base "d17" ~statuses:[ SRun None ] ~repeat:true ~interval:nan ();
  base "d18" ~statuses:[ SRun None ] ~repeat:true ~interval:infinity ();
  base "d19" ~statuses:[ SRun None ] ~repeat:true ~interval:5000. ();
  base "d20" ~statuses:[ SRun None ] ~repeat:true ~timeout:10000.
    ~interrupt:(Some 250.) ();
  base "d21" ~statuses:[ SRun None ] ~repeat:true ~timeout:10000.
    ~interrupt:(Some 200.) ();
  base "d22" ~statuses:[ SRun None ] ~repeat:true ~timeout:250.
    ~interrupt:(Some 0.) ();
  base "d23" ~statuses:[ SRun None ] ~repeat:true ~timeout:10000.
    ~interrupt:(Some 100.) ();
  base "d24" ~statuses:[ SHang ] ~interrupt:(Some 500.) ();
  base "d25" ~statuses:[ SHang ] ();
  base "d26" ~statuses:[ SHang ] ~interrupt:(Some 1500.) ();
  base "d27" ~statuses:[ SHang ] ~interrupt:(Some 1000.) ();
  base "d28" ~statuses:[ SRun None; SHang ] ~interrupt:(Some 150.) ();
  base "d29" ~statuses:[ SCompleted ] ~result:RHang
    ~interrupt:(Some 50.) ();
  base "d30" ~statuses:[ SRun None; SCompleted ] ~result:RHang
    ~interrupt:(Some 50.) ();
  base "d31" ~statuses:[ SRun None ] ~repeat:true ~take:(Some 1) ();
  base "d32" ~statuses:[ SRun None ] ~repeat:true ~take:(Some 2) ();
  base "d33" ~statuses:[ SRun None ] ~repeat:true ~take:(Some 0) ();
  base "d34" ~statuses:[ SRun None ] ~repeat:true ~take:(Some (-3)) ();
  base "d35" ~statuses:[ SRun None; SCompleted ] ~take:(Some 5) ();
  base "d36" ~init:ICompleted ~take:(Some 1) ();
  base "d37" ~statuses:[ SRun None ] ~repeat:true ~take:(Some 2)
    ~interrupt:(Some 150.) ();
  base "d38" ~statuses:[ SRun None ] ~repeat:true ~take:(Some 1)
    ~cancel:CHang ();
  base "d39" ~statuses:[ SRun None ] ~repeat:true
    ~interrupt:(Some 150.) ~cancel:CErr ();
  base "d40" ~statuses:[ SRun None ] ~repeat:true ~take:(Some 1)
    ~cancel:(CRaise "cancel-boom") ();
  base "d41" ~statuses:[ SRun None ] ~repeat:true
    ~interrupt:(Some 150.) ~cancel:CNone ();
  base "d42" ~statuses:[ SHang ] ~interrupt:(Some 500.)
    ~cancel:(CRaise "cancel-boom") ();
  base "d43" ~statuses:[ SRaise "status-boom" ] ();
  base "d44" ~statuses:[ SRun None; SRaise "status-boom" ] ();
  base "d45" ~init:ICompleted ~result:(RRaise "result-boom") ();
  base "d46" ~statuses:[ SRun None; SCompleted ]
    ~result:(RRaise "result-boom") ();
  base "d47" ~statuses:[ SRun None; SCompleted ] ~emit_raise:(Some 1) ();
  base "d48" ~statuses:[ SRun None; SRun None; SCompleted ]
    ~emit_raise:(Some 2) ();
  base "d49" ~statuses:[ SRun (Some 0.5); SCompleted ] ~mode:MEvents ();
  base "d50" ~statuses:[ SRun None; SCompleted ] ~result:(RErr "R2")
    ~mode:MEvents ();
  base "d51" ~statuses:[ SRun None ] ~repeat:true ~take:(Some 1)
    ~mode:MEvents ();
  base "d52" ~statuses:[ SCompleted ] ~mode:MEventsRaise ();
  base "d53" ~init:ICompleted ~mode:MEvents ();
  base "d54" ~statuses:[ SRun None; SRun None; SCompleted ] ~mode:MWait ();
  base "d55" ~statuses:[ SFailed "SF" ] ();
  base "d56" ~statuses:[ SFailed "SF" ] ~result:(RErr "R3") ();
  base "d57" ~statuses:[ SCancelled ] ~result:(RErr "R4") ();
  base "d58" ~statuses:[ SExpired ] ~result:RHang ();
  base "d59" ~statuses:[ SRun None ] ~repeat:true ~timeout:infinity
    ~interrupt:(Some 300.) ();
  base "d60" ~statuses:[ SRun None ] ~repeat:true ~interval:5000.
    ~timeout:1. ();
  base "d61" ~statuses:[ SRun None ] ~repeat:true ~interval:0.25
    ~timeout:0.5 ();
  base "d62" ~statuses:[ SRun None ] ~repeat:true ~interval:0.25
    ~timeout:10. ~interrupt:(Some 0.3) ();
  base "d63" ~statuses:[ SRunFull; SCompleted ] ();
  base "d64" ~statuses:[ SRun None ] ~repeat:true ~timeout:250.
    ~mode:MWait ();
  base "d65" ~statuses:[ SRun None ] ~repeat:true
    ~interrupt:(Some 50.) ();
  base "d66" ~statuses:[ SRun None ] ~repeat:true ~take:(Some 1)
    ~cancel:CNone ();
  base "d67" ~statuses:[ SRun None ] ~repeat:true ~interval:5000.
    ~timeout:600000. ();
  base "d68" ~statuses:[ SRun None ] ~repeat:true ~timeout:100. ();
  base "d69" ~statuses:[ SRun None ] ~repeat:true ~timeout:200.
    ~interrupt:(Some 200.) ();
  base "d70" ~statuses:[ SRun None; SHang ] ~interrupt:(Some 100.) ();
  base "d71" ~statuses:[ SRun None; SCompleted ] ~take:(Some 2) ();
  base "d72" ~statuses:[ SFailed "SF" ] ~mode:MEvents
    ~result:(RErr "R5") ();
  base "d73" ~init:IRun ~statuses:[ SCompleted ] ~take:(Some 0) ();
  base "d74" ~statuses:[ SHang ] ~take:(Some 1) ();
  base "d75" ~init:ICompleted ~result:RHang ~timeout:0. ();
  base "d76" ~init:ICompleted ~result:RHang ~timeout:0.
    ~interrupt:(Some 0.) ();
  base "d77" ~statuses:[ SRun None ] ~repeat:true ~timeout:1000.
    ~interrupt:(Some nan) ();
  base "d78" ~statuses:[ SRun None; SRun None; SRun None; SCompleted ]
    ~mode:MEvents ()
