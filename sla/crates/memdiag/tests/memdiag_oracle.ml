(* Differential oracle for the memdiag crate. Runs the
   original lib/memdiag.ml (extracted verbatim from git
   e5af7620 by the runner) and mirrors the SLA harness rows.

   Direct original runs: words_mb, on_dumper, dump_memprof
   (real file write; header t=/heap_MB= normalized to the
   harness's injected clock/heap), start with no env (no-op)
   and with an invalid memprof rate (raises), Gc.Memprof
   registration validity, float_of_string rate parsing, and
   every Printf format row.

   Expression mirrors (disclosed): site_of_callstack over an
   injected frame list (a raw_backtrace cannot be fabricated
   with chosen filenames), the track/untrack callback bodies
   over the real Memdiag.live / next_id / dumping_thread with
   the site injected, the start env/rate/full decision, and
   the background-thread tick arithmetic. Real memprof
   sampling is nondeterministic and is not run. *)

let fix = Sys.getenv "FIXDIR"
let line label value = Printf.printf "%s=%s\n" label value
let b v = if v then "1" else "0"
let at rel = fix ^ "/" ^ rel

let read_lines path =
  let ic = open_in path in
  let rec go acc =
    match input_line ic with
    | l -> go (l :: acc)
    | exception End_of_file ->
        close_in ic;
        List.rev acc
  in
  go []

(* dump file text with header t/heap normalized *)
let dump_text path =
  match read_lines path with
  | [] -> ""
  | header :: rest ->
      let est =
        Scanf.sscanf header "# t=%f est_live_MB=%f heap_MB=%f"
          (fun _ est _ -> est)
      in
      String.concat "|"
        (Printf.sprintf "# t=1700000000.0 est_live_MB=%.1f heap_MB=8.0"
           est
         :: rest)

(* site_of_callstack mirror over (filename, line) options *)
let site_mirror frames =
  let kept = ref [] in
  List.iter
    (fun slot ->
      if List.length !kept < 4 then
        match slot with
        | Some (filename, line_number)
          when String.contains filename '/' ->
            kept := Printf.sprintf "%s:%d" filename line_number :: !kept
        | _ -> ())
    frames;
  match List.rev !kept with [] -> "?" | fs -> String.concat " < " fs

(* track/untrack callback mirrors over the real tables *)
let track_mirror words site =
  if Memdiag.on_dumper () then None
  else begin
    incr Memdiag.next_id;
    let id = !(Memdiag.next_id) in
    Hashtbl.replace Memdiag.live id (words, site);
    Some id
  end

let untrack_mirror id =
  if not (Memdiag.on_dumper ()) then Hashtbl.remove Memdiag.live id

let opt_int = function Some n -> string_of_int n | None -> "none"

let parse_bits s =
  try Printf.sprintf "%016Lx" (Int64.bits_of_float (float_of_string s))
  with _ -> "none"

(* start decision mirror *)
let plan ~memstat ~memprof ~rate ~full =
  if memstat = None && memprof = None then "0/0/0/0000000000000000"
  else begin
    let rate_v =
      match rate with
      | Some r -> (try float_of_string r with _ -> 1e-4)
      | None -> 1e-4
    in
    let prof_error =
      memprof <> None
      && (rate_v <> rate_v || rate_v < 0.0 || rate_v > 1.0)
    in
    let full_v = full = Some "1" in
    Printf.sprintf "%s/%s/%s/%016Lx" (b (not prof_error))
      (b (memprof <> None && not prof_error)) (b full_v)
      (Int64.bits_of_float rate_v)
  end

let () =
  (* PRE rows (ae11_s14pre oracle row set, verbatim cases) *)
  line "memdiag.words_mb"
    (Printf.sprintf "%.4f/%.4f" (Memdiag.words_mb 0)
       (Memdiag.words_mb 131072));
  line "memdiag.on_dumper" (b (Memdiag.on_dumper ()));

  (* words_mb, incl. 63-bit overflow wrap *)
  let w label v = line label (Printf.sprintf "%.4f" (Memdiag.words_mb v)) in
  w "w_1" 1;
  w "w_131071" 131071;
  w "w_neg1" (-1);
  w "w_neg131072" (-131072);
  w "w_1000000" 1000000;
  w "w_big" 1099511627776;
  w "w_over_2_59" 576460752303423488;
  w "w_over_max" max_int;
  w "w_over_min" min_int;
  w "w_over_2_60m1" 1152921504606846975;

  (* Printf %f formatting *)
  line "fmt_1f"
    (String.concat "/"
       (List.map (Printf.sprintf "%.1f")
          [ 0.05; 0.15; 2.25; 2.35; -0.04; -0.0 ]));
  line "fmt_0f"
    (String.concat "/"
       (List.map (Printf.sprintf "%.0f") [ 2.5; 3.5; -2.5; 0.5; 1.5 ]));
  line "fmt_2f"
    (String.concat "/"
       (List.map (Printf.sprintf "%.2f")
          [ 0.125; 0.375; 2.675; 1.005 ]));
  line "fmt_8_2f"
    (String.concat "|"
       (List.map (Printf.sprintf "%8.2f")
          [ 1.5; -1.5; 123456.789; infinity; neg_infinity; nan ]));
  line "fmt_big" (Printf.sprintf "%.1f" 123456789.25);
  line "fmt_small" (Printf.sprintf "%.4f" 0.00005);

  (* int_of_float runtime semantics *)
  line "iof"
    (String.concat ","
       (List.map
          (fun v -> string_of_int (int_of_float v))
          [ infinity; nan; neg_infinity; 1e30; 2.9; -2.9;
            4611686018427387904.0; -4611686018427387904.0 ]));

  (* float_of_string (the rate parser) *)
  line "parse_a"
    (String.concat ","
       (List.map parse_bits
          [ "0.001"; "1e-4"; " 0.5"; ".5"; "5."; "+.5e2"; "2"; "0";
            "-0"; "1e-999" ]));
  line "parse_b"
    (String.concat ","
       (List.map parse_bits [ "abc"; ""; "0.5 "; "1e"; "."; "0b1" ]));
  line "parse_c"
    (String.concat ","
       (List.map parse_bits
          [ "0x1p-4"; "0x10"; "0x1.8p1"; "1_0"; "1__0"; "_1"; "inf";
            "-infinity"; "nan"; "-nan"; "1e999" ]));

  (* site_of_callstack mirror *)
  line "site_empty" (site_mirror []);
  line "site_runtime"
    (site_mirror [ Some ("list.ml", 1); Some ("buffer.ml", 2) ]);
  line "site_mixed"
    (site_mirror
       [ Some ("lib/a.ml", 10); Some ("list.ml", 1); None;
         Some ("lib/b.ml", 20) ]);
  line "site_cap"
    (site_mirror
       (List.map
          (fun i -> Some (Printf.sprintf "lib/f%d.ml" i, i))
          [ 1; 2; 3; 4; 5; 6 ]));
  line "site_root"
    (site_mirror [ Some ("/a.ml", 3); Some ("a/b", 0);
                   Some ("lib/x.ml", -5) ]);

  (* live table / track / untrack mirrors on the real tables *)
  Hashtbl.clear Memdiag.live;
  Memdiag.next_id := 0;
  line "track_1" (opt_int (track_mirror 100 "lib/a.ml:1"));
  line "track_2" (opt_int (track_mirror 300 "lib/b.ml:2"));
  line "live_count" (string_of_int (Hashtbl.length Memdiag.live));
  line "promote" (opt_int (Some 7));
  Atomic.set Memdiag.dumping_thread (Thread.id (Thread.self ()));
  line "on_dumper_self" (b (Memdiag.on_dumper ()));
  line "track_on_dumper" (opt_int (track_mirror 50 "lib/c.ml:3"));
  line "next_id_after_drop" (string_of_int !(Memdiag.next_id));
  untrack_mirror 1;
  line "live_after_dumper_untrack"
    (string_of_int (Hashtbl.length Memdiag.live));
  Atomic.set Memdiag.dumping_thread (Thread.id (Thread.self ()) + 1000);
  line "on_dumper_other" (b (Memdiag.on_dumper ()));
  Atomic.set Memdiag.dumping_thread (-1);
  untrack_mirror 1;
  line "live_after_untrack"
    (string_of_int (Hashtbl.length Memdiag.live));
  untrack_mirror 999;
  line "live_after_untrack_missing"
    (string_of_int (Hashtbl.length Memdiag.live));

  (* dump_memprof: real runs *)
  Hashtbl.clear Memdiag.live;
  Hashtbl.replace Memdiag.live 1 (100, "lib/a.ml:1");
  Hashtbl.replace Memdiag.live 2 (300, "lib/b.ml:2");
  Hashtbl.replace Memdiag.live 3 (250, "lib/a.ml:1");
  Hashtbl.replace Memdiag.live 4 (50, "lib/c.ml:3");
  Memdiag.dump_memprof (at "dump_a.txt") 0.001;
  line "dump_a" (dump_text (at "dump_a.txt"));
  line "dump_a_tmp_gone" (b (not (Sys.file_exists (at "dump_a.txt.tmp"))));
  line "dumping_after_dump"
    (b (Atomic.get Memdiag.dumping_thread = -1));
  Hashtbl.clear Memdiag.live;
  Memdiag.dump_memprof (at "dump_empty.txt") 0.001;
  line "dump_empty" (dump_text (at "dump_empty.txt"));
  for i = 1 to 65 do
    Hashtbl.replace Memdiag.live i
      (i * 100000, Printf.sprintf "lib/s%02d.ml:1" i)
  done;
  Memdiag.dump_memprof (at "dump_top.txt") 0.01;
  let top_lines = read_lines (at "dump_top.txt") in
  line "dump_top_count" (string_of_int (List.length top_lines - 1));
  line "dump_top_first" (List.nth top_lines 1);
  line "dump_top_last" (List.nth top_lines 60);
  Hashtbl.clear Memdiag.live;
  Hashtbl.replace Memdiag.live 1 (100, "lib/a.ml:1");
  Memdiag.dump_memprof (at "dump_rate0.txt") 0.0;
  line "dump_rate0" (dump_text (at "dump_rate0.txt"));
  line "dump_open_fail"
    (b
       (try
          Memdiag.dump_memprof (at "no-such-dir/dump.txt") 0.001;
          false
        with _ -> true));
  Unix.mkdir (at "dump_dir") 0o755;
  line "dump_rename_fail"
    (b
       (try
          Memdiag.dump_memprof (at "dump_dir") 0.001;
          false
        with _ -> true));

  (* start decision mirror *)
  line "plan_none"
    (plan ~memstat:None ~memprof:None ~rate:(Some "0.5")
       ~full:(Some "1"));
  line "plan_stat_only"
    (plan ~memstat:(Some "s.txt") ~memprof:None ~rate:None ~full:None);
  line "plan_prof_only"
    (plan ~memstat:None ~memprof:(Some "p.txt") ~rate:None ~full:None);
  line "plan_both"
    (plan ~memstat:(Some "s.txt") ~memprof:(Some "p.txt")
       ~rate:(Some "0.001") ~full:(Some "1"));
  line "plan_bad_rate"
    (plan ~memstat:None ~memprof:(Some "p.txt") ~rate:(Some "abc")
       ~full:None);
  line "plan_rate2_prof"
    (plan ~memstat:None ~memprof:(Some "p.txt") ~rate:(Some "2")
       ~full:None);
  line "plan_rate2_stat"
    (plan ~memstat:(Some "s.txt") ~memprof:None ~rate:(Some "2")
       ~full:None);
  line "plan_rate_neg"
    (plan ~memstat:None ~memprof:(Some "p.txt") ~rate:(Some "-0.5")
       ~full:None);
  line "plan_rate_nan"
    (plan ~memstat:None ~memprof:(Some "p.txt") ~rate:(Some "nan")
       ~full:None);
  line "plan_rate0"
    (plan ~memstat:None ~memprof:(Some "p.txt") ~rate:(Some "0")
       ~full:None);
  line "plan_rate1"
    (plan ~memstat:None ~memprof:(Some "p.txt") ~rate:(Some "1")
       ~full:None);
  line "plan_full_variants"
    (String.concat ","
       (List.map
          (fun full ->
            plan ~memstat:(Some "s.txt") ~memprof:None ~rate:None ~full)
          [ Some "0"; Some "true"; Some ""; None ]));

  (* start: direct runs *)
  line "start_noenv"
    (b
       (try
          Memdiag.start ();
          true
        with _ -> false));
  Unix.putenv "OPENCODE_MEMPROF" (at "prof.txt");
  Unix.putenv "OPENCODE_MEMPROF_RATE" "2";
  line "start_prof_rate2_raises"
    (b
       (try
          Memdiag.start ();
          false
        with Invalid_argument _ -> true));
  Unix.putenv "OPENCODE_MEMPROF" "";
  (* empty string is still Some: rate error path already
     covered; remove by restarting env in runner is not
     possible, so no further start calls *)

  (* Gc.Memprof registration validity: direct *)
  let reg rate =
    try
      Gc.Memprof.start ~sampling_rate:rate ~callstack_size:24
        { Gc.Memprof.alloc_minor = (fun _ -> None);
          alloc_major = (fun _ -> None);
          promote = (fun id -> Some id);
          dealloc_minor = (fun _ -> ());
          dealloc_major = (fun _ -> ()) };
      Gc.Memprof.stop ();
      true
    with _ -> false
  in
  line "memprof_reg" (b (reg 0.5) ^ "/" ^ b (reg 2.0));

  (* memstat line: Printf mirror with fixed Gc reading *)
  line "tick_line"
    (Printf.sprintf
       "t=%.1f heap_mb=%.1f top_mb=%.1f live_mb=%.1f free_mb=%.1f \
        minor_mw=%.0f major_mw=%.0f minors=%d majors=%d \
        compactions=%d chunks=%d"
       12.34 (Memdiag.words_mb 131072) (Memdiag.words_mb 262144)
       (Memdiag.words_mb 65536) (Memdiag.words_mb 32768)
       (2.5e6 /. 1e6) (3.5e6 /. 1e6) 10 3 1 4);
  (* tick sequence mirror: memstat every tick, dump n mod 5 *)
  let seq ~memstat ~memprof ~fail_stat ~fail_dump ns =
    String.concat ","
      (List.map
         (fun n ->
           let s =
             if memstat then if fail_stat then "m" else "M" else "-"
           in
           let d =
             if memprof && n mod 5 = 0 then
               if fail_dump then "d" else "D"
             else "-"
           in
           s ^ d)
         ns)
  in
  line "tick_seq"
    (seq ~memstat:true ~memprof:true ~fail_stat:false
       ~fail_dump:false [ 1; 2; 3; 4; 5; 6; 10 ]);
  line "tick_fail_stat"
    (seq ~memstat:true ~memprof:true ~fail_stat:true
       ~fail_dump:false [ 5 ]);
  line "tick_fail_dump"
    (seq ~memstat:true ~memprof:true ~fail_stat:false
       ~fail_dump:true [ 5 ]);
  line "tick_prof_only"
    (seq ~memstat:false ~memprof:true ~fail_stat:false
       ~fail_dump:false [ 4; 5 ]);
  line "tick_stat_only"
    (seq ~memstat:true ~memprof:false ~fail_stat:false
       ~fail_dump:false [ 5 ])
