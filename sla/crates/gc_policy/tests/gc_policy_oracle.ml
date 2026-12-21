(* Differential oracle for the gc_policy crate. Runs the
   original lib/gc_policy.ml (extracted verbatim from git
   e5af7620 by the runner) linked against inert malloc C
   stubs in the shape of
   sla/assembly/ae11_s14pre_oracle/stubs/gc_policy_stubs.c
   (returning false/0), extended to append each call to
   $GCP_STUB_LOG so tune/trim calls are observable.
   The runner invokes this binary once per scenario with
   real argv / OPENCODE_MEM / OPENCODE_LOW_MEM /
   OPENCODE_DEBUG_TIMING; GCP_DEEP selects the deep
   sequence (main/full/t32/t16/t128). The SLA harness
   mirrors each scenario on the injected host (argv via
   GCP_ARGV, real /proc/meminfo content via GCP_MEMINFO).
   Trace lines are shape-normalized (digit runs -> D with
   fraction-digit count) because clock/heap are real. *)

module G = Gc_policy

let line label value = Printf.printf "%s=%s\n" label value
let b v = if v then "1" else "0"
let opt_int = function None -> "-" | Some n -> string_of_int n

let bits f = Printf.sprintf "%Lx" (Int64.bits_of_float f)

let read_lines path =
  try
    let ic = open_in path in
    let rec go acc =
      match input_line ic with
      | l -> go (l :: acc)
      | exception End_of_file ->
          close_in ic;
          List.rev acc
    in
    go []
  with _ -> []

let stub_lines () =
  match Sys.getenv_opt "GCP_STUB_LOG" with
  | Some path -> read_lines path
  | None -> []

let trace_lines () =
  match Sys.getenv_opt "OPENCODE_DEBUG_TIMING" with
  | Some path -> read_lines path
  | None -> []

let shape s =
  let buf = Buffer.create (String.length s) in
  let n = String.length s in
  let i = ref 0 in
  while !i < n do
    let c = s.[!i] in
    if c >= '0' && c <= '9' then begin
      while !i < n && s.[!i] >= '0' && s.[!i] <= '9' do
        incr i
      done;
      if !i < n && s.[!i] = '.' then begin
        incr i;
        let frac = ref 0 in
        while !i < n && s.[!i] >= '0' && s.[!i] <= '9' do
          incr i;
          incr frac
        done;
        Printf.bprintf buf "D.%d" !frac
      end
      else Buffer.add_char buf 'D'
    end
    else begin
      Buffer.add_char buf c;
      incr i
    end
  done;
  Buffer.contents buf

let counts label =
  line label
    (Printf.sprintf "stub=%d trace=%d" (List.length (stub_lines ()))
       (List.length (trace_lines ())))

let gc_fields label =
  let g = Gc.get () in
  line label
    (Printf.sprintf "minor=%d overhead=%d max=%d" g.Gc.minor_heap_size
       g.Gc.space_overhead g.Gc.max_overhead)

let final_logs () =
  line "stub_log" (String.concat ";" (stub_lines ()));
  line "trace_shapes"
    (String.concat ";" (List.map shape (trace_lines ())));
  let compactions =
    List.length
      (List.filter
         (fun l ->
           let rec find i =
             i + 9 <= String.length l
             && (String.sub l i 9 = " compact " || find (i + 1))
           in
           find 0)
         (trace_lines ()))
  in
  line "compactions" (string_of_int compactions)

let scenario_rows () =
  line "budget" (opt_int (G.budget_mb ()));
  line "tier"
    (G.tier_name () ^ "/" ^ b (G.low_mem ()) ^ b (G.tight ())
    ^ b (G.minimal_ui ()));
  line "by_tier"
    (string_of_int (G.by_tier ~full:1 ~t128:2 ~t64:3 ~t32:4 ~t16:5 ())
    ^ "/"
    ^ string_of_int (G.by_tier ~full:1 ~t128:2 ~t64:3 ~t32:4 ()));
  line "derived_bits"
    (bits (G.idle_after ()) ^ "/" ^ bits (G.compact_every ()) ^ "/"
    ^ string_of_int (G.growth_div ()) ^ "/"
    ^ string_of_int (G.slack_mb ()));
  line "argv_mem" (opt_int (G.argv_mem ()));
  line "mem_total" (opt_int (G.mem_total_kb ()));
  line "word_threshold"
    (string_of_int G.word_bytes ^ "/"
    ^ string_of_int G.low_mem_threshold_kb)

let deep_main () =
  (* PRE rows, verbatim cases *)
  line "gc_policy.parse_mb"
    (String.concat ","
       (List.map
          (fun s -> opt_int (G.parse_mb s))
          [ "64"; "128M"; " 32m "; "0"; "-5"; "abc"; "" ]));
  line "gc_policy.budget_tier"
    (opt_int (G.budget_mb ()) ^ "/" ^ G.tier_name () ^ "/"
    ^ b (G.low_mem ()) ^ b (G.tight ()) ^ b (G.minimal_ui ()));
  line "gc_policy.by_tier"
    (string_of_int (G.by_tier ~full:1 ~t128:2 ~t64:3 ~t32:4 ~t16:5 ()));
  line "gc_policy.derived"
    (Printf.sprintf "%.1f/%.1f/%d/%d" (G.idle_after ())
       (G.compact_every ()) (G.growth_div ()) (G.slack_mb ()));
  (* parse_mb grid *)
  List.iter
    (fun s ->
      line
        ("parse_mb:" ^ String.escaped s)
        (opt_int (G.parse_mb s)))
    [ "64M"; "64m"; " 32m "; "0"; "-5"; "abc"; ""; "m"; "mm"; "5mm";
      "+64"; "0x40"; "0o100"; "0b1000000"; "1_000"; " 64 "; "\t128\n";
      "4611686018427387903"; "4611686018427387904"; "0m"; "6 4";
      "64mb"; "-0x10"; "0x4000000000000000" ];
  scenario_rows ();
  line "idle_initial"
    (b (G.has_idle_loop ()) ^ "/"
    ^ Printf.sprintf "%.0f" (G.idle_for_now ()));
  G.configure ();
  gc_fields "gc_after_configure";
  counts "counts_configure";
  G.compact_if_bloated ();
  counts "counts_bloated_initial";
  (* burst observe: settings inside, restored after,
     requested set by the finally *)
  let inside =
    G.with_burst_gc (fun () ->
        let g = Gc.get () in
        (g.Gc.minor_heap_size, g.Gc.space_overhead))
  in
  line "burst_inside"
    (Printf.sprintf "minor=%d overhead=%d" (fst inside) (snd inside));
  gc_fields "gc_after_burst";
  (* nested burst *)
  let nested =
    G.with_burst_gc (fun () ->
        let inner =
          G.with_burst_gc (fun () ->
              let g = Gc.get () in
              (g.Gc.minor_heap_size, g.Gc.space_overhead))
        in
        let g = Gc.get () in
        (inner, (g.Gc.minor_heap_size, g.Gc.space_overhead)))
  in
  line "burst_nested"
    (Printf.sprintf "inner=%d/%d outer=%d/%d" (fst (fst nested))
       (snd (fst nested)) (fst (snd nested)) (snd (snd nested)));
  gc_fields "gc_after_nested";
  (* burst raising *)
  let raised =
    try
      G.with_burst_gc (fun () -> raise (Failure "boom"));
      "0"
    with Failure _ -> "1"
  in
  line "burst_raised" raised;
  gc_fields "gc_after_raised";
  (* idle ticks: below idle_after, then requested compact,
     then compact_every gate *)
  G.idle_tick ~idle_for:0.5;
  counts "counts_tick_half";
  line "idle_after_half"
    (b (G.has_idle_loop ()) ^ "/"
    ^ (if G.idle_for_now () > 0.4 && G.idle_for_now () < 0.6 then "0.5"
       else "other"));
  G.idle_tick ~idle_for:2.0;
  counts "counts_tick_requested";
  G.idle_tick ~idle_for:2.0;
  counts "counts_tick_gated";
  (* compact_if_heap_over: request only with idle loop *)
  G.compact_if_heap_over ~mb:1000000;
  counts "counts_heap_over_huge";
  G.compact_if_heap_over ~mb:0;
  counts "counts_heap_over_zero";
  G.idle_tick ~idle_for:2.0;
  counts "counts_tick_gated2";
  G.compact_now ();
  counts "counts_compact_direct";
  (* bloated: allocate a large live array *)
  let big = Array.make 4_000_000 1 in
  G.compact_if_bloated ();
  counts "counts_bloated_big";
  ignore (Sys.opaque_identity big);
  G.trace "checkpoint";
  G.trace "second";
  counts "counts_trace";
  (* reclaim_gently: delta bucket (real GC) *)
  let before = (Gc.quick_stat ()).Gc.major_collections in
  G.reclaim_gently ();
  let delta = (Gc.quick_stat ()).Gc.major_collections - before in
  line "reclaim_delta_bucket"
    (if delta >= 0 && delta <= 2 then "ok" else string_of_int delta);
  (* wait_for_idle *)
  let t0 = Unix.gettimeofday () in
  G.wait_for_idle ~min_idle:1.0 ~max_wait:10.0 ();
  line "wait_satisfied"
    (if Unix.gettimeofday () -. t0 < 0.5 then "0" else "slow");
  let t1 = Unix.gettimeofday () in
  G.wait_for_idle ~min_idle:100.0 ~max_wait:0.5 ();
  let elapsed = Unix.gettimeofday () -. t1 in
  line "wait_delayed"
    (if elapsed >= 0.9 && elapsed < 1.9 then "1" else "other");
  G.idle_tick ~idle_for:3.0;
  line "idle_for_now_3" (Printf.sprintf "%.0f" (G.idle_for_now ()));
  final_logs ()

let deep_full () =
  scenario_rows ();
  G.configure ();
  gc_fields "gc_after_configure";
  counts "counts_configure";
  let inside =
    G.with_burst_gc (fun () ->
        let g = Gc.get () in
        (g.Gc.minor_heap_size, g.Gc.space_overhead))
  in
  line "burst_inside"
    (Printf.sprintf "minor=%d overhead=%d" (fst inside) (snd inside));
  gc_fields "gc_after_burst";
  G.idle_tick ~idle_for:2.0;
  counts "counts_tick_below_idle_after";
  G.idle_tick ~idle_for:3.5;
  counts "counts_tick_requested";
  G.compact_now ();
  counts "counts_compact_direct";
  let t0 = Unix.gettimeofday () in
  G.wait_for_idle ~min_idle:100.0 ~max_wait:0.5 ();
  line "wait_not_low"
    (if Unix.gettimeofday () -. t0 < 0.5 then "0" else "slow");
  G.trace "full-checkpoint";
  counts "counts_trace";
  final_logs ()

let deep_tier () =
  (* t32 (trace unwritable) / t16 (no trace) / t128 *)
  scenario_rows ();
  G.configure ();
  gc_fields "gc_after_configure";
  counts "counts_configure";
  G.compact_now ();
  counts "counts_compact_direct";
  G.trace "tier-checkpoint";
  counts "counts_trace";
  final_logs ()

let () =
  match Sys.getenv_opt "GCP_DEEP" with
  | Some "main" -> deep_main ()
  | Some "full" -> deep_full ()
  | Some ("t32" | "t16" | "t128") -> deep_tier ()
  | _ -> scenario_rows ()
