(* GC and memory policy for low-spec machines (128-512 MB RAM).

   Two problems pull against each other on OCaml 4.14:
   - automatic compaction (max_overhead) is stop-the-world on
     whatever thread trips it; at 200 it ran on almost every major
     cycle once the live set shrank (35-60 ms every ~5 s idle, ~60
     per stream: stutter R1);
   - without compaction the major heap never shrinks: a startup
     catalog decode, a resize re-render or a large tool result
     leaves RSS at its high-water mark for the rest of the session.

   So automatic compaction is kept only as an emergency brake
   (heap more than 10x live), and the TUI compacts when the user is
   not looking: after [idle_after] seconds with no input, no draw
   and no turn running, when the heap has grown since the last
   compaction. A compaction pause the user cannot see is free.

   Low-memory mode (OPENCODE_LOW_MEM=1, or auto when MemTotal is
   under 1 GiB; OPENCODE_LOW_MEM=0 forces it off) compacts sooner,
   uses one malloc arena, defers the catalog refresh to idle, and
   lets other
   subsystems pick smaller caches and slower background polls
   through [low_mem ()]. *)

external malloc_tune : int -> int -> bool = "ocaml_opencode_malloc_tune"
external malloc_trim : unit -> bool = "ocaml_opencode_malloc_trim"
external trim_file_text : unit -> int = "ocaml_opencode_trim_file_text"
external trim_file_data : unit -> int = "ocaml_opencode_trim_file_data"

(* Rebuild the runtime frame-descriptor hash table at load ~0.61
   instead of the runtime's 0.30 (4 MiB -> 2 MiB anon on the lite
   build); guarded no-op off OCaml 4.14.1 / Linux / macOS, see
   mem_stubs.c. Returns bytes saved. *)
external shrink_frame_descriptors : unit -> int
  = "ocaml_opencode_shrink_frame_descriptors"

let frame_table_saved = ref 0
let frame_table_saved_bytes () = !frame_table_saved

let mem_total_kb = Platform.mem_total_kb

let low_mem_threshold_kb = 1024 * 1024

(* Memory tier: the budget (MB) the whole session -- TUI plus every
   child process -- should fit in. Chosen, first match wins, by
   - `occ --mem <MB>` (bin/main.ml turns it into OPENCODE_MEM, so
     children and the pty daemon see the same tier);
   - OPENCODE_MEM=<MB>;
   - OPENCODE_LOW_MEM (alias kept from the first low-memory round):
     1/true/yes/on = 128, 2 = 64, 0/false/no/off = no budget;
   - MemTotal: < 128 MiB -> 32, < 256 MiB -> 64, < 1 GiB -> 128.
   No budget (None) is the normal full-size behaviour. *)
type tier = Full | T128 | T64 | T32 | T16 | T10

let parse_mb s =
  let s = String.trim (String.lowercase_ascii s) in
  let s =
    if String.length s > 1 && (s.[String.length s - 1] = 'm') then
      String.sub s 0 (String.length s - 1)
    else s
  in
  match int_of_string_opt s with Some mb when mb > 0 -> Some mb | _ -> None

(* --mem from argv directly: module initialisers (cache sizes in
   Tui_message, ...) can force the tier before bin/main.ml has
   stripped the flag and exported it *)
let argv_mem () =
  let n = Array.length Sys.argv in
  let rec go i =
    if i >= n then None
    else
      let a = Sys.argv.(i) in
      if a = "--" then None
      else if a = "--mem" && i + 1 < n then parse_mb Sys.argv.(i + 1)
      else if String.length a > 6 && String.sub a 0 6 = "--mem=" then
        parse_mb (String.sub a 6 (String.length a - 6))
      else go (i + 1)
  in
  go 1

let budget =
  lazy
    (match
       match argv_mem () with
       | Some _ as m -> m
       | None -> Option.bind (Sys.getenv_opt "OPENCODE_MEM") parse_mb
     with
     | Some mb -> Some mb
     | None -> (
         match Sys.getenv_opt "OPENCODE_LOW_MEM" with
         | Some ("1" | "true" | "yes" | "on") -> Some 128
         | Some "2" -> Some 64
         | Some ("0" | "false" | "no" | "off") -> None
         | _ -> (
             match mem_total_kb () with
             | Some kb when kb < 128 * 1024 -> Some 32
             | Some kb when kb < 256 * 1024 -> Some 64
             | Some kb when kb < low_mem_threshold_kb -> Some 128
             | _ -> None)))

let budget_mb () = Lazy.force budget

let tier () =
  match budget_mb () with
  | None -> Full
  | Some mb when mb >= 1024 -> Full
  | Some mb when mb >= 96 -> T128
  | Some mb when mb >= 48 -> T64
  | Some mb when mb >= 24 -> T32
  | Some mb when mb >= 13 -> T16
  | Some _ -> T10

let tier_name () =
  match tier () with
  | Full -> "full" | T128 -> "128" | T64 -> "64" | T32 -> "32" | T16 -> "16"
  | T10 -> "10"

(* pick a size by tier; 16 uses the 32 value unless given, 10 the
   16 value unless given.  T10 is the runtime side of the lite10m
   build (release/build.sh --mem 10): the tier alone does not cut
   modules out of a full build, it only tightens GC/cache sizes. *)
let by_tier ~full ~t128 ~t64 ~t32 ?(t16 = t32) ?t10 () =
  let t10 = Option.value t10 ~default:t16 in
  match tier () with
  | Full -> full | T128 -> t128 | T64 -> t64 | T32 -> t32 | T16 -> t16
  | T10 -> t10

let low_mem () = tier () <> Full

(* 64 MB and below: background work that is only nice to have
   (models.dev refresh, discovery polls) is off unless asked for *)
let tight () = match tier () with T64 | T32 | T16 | T10 -> true | _ -> false

(* 32 MB and below: minimal UI (no sidebar, no animations) *)
let minimal_ui () = match tier () with T32 | T16 | T10 -> true | _ -> false

let word_bytes = Sys.word_size / 8

(* compaction bookkeeping, main (TUI) thread only *)
let baseline_heap_words = ref 0
let last_compact_at = ref 0.
let last_trim_at = ref 0.
let compactions = ref 0
let requested = Atomic.make false

let configure () =

  Gc.set
    {
      (Gc.get ()) with
      (* 15: idle-RSS target 16 MiB; heap free space is resident
         memory, collect sooner (120 default, was 40) *)
      Gc.space_overhead = by_tier ~full:15 ~t128:15 ~t64:12 ~t32:8 ();
      (* emergency brake only; idle compaction does the real work *)
      Gc.max_overhead = 1000;
      (* minor heap: 256k words (2 MB) by default; lite stage3
         measured 32k words (256 KB) at full/128, lite10-static
         16k words (128 KB): fully resident at idle, and with
         idle alloc ~zero the extra minor-GC frequency only
         lands on streaming/tool bursts (burst GC raises it
         for catalog work). 64 tier keeps 1 MB (its
         catalog-burst tuning), 32 and below 256 KB.
         OPENCODE_MINOR_HEAP_WORDS overrides (A/B). *)
      Gc.minor_heap_size =
        (match Sys.getenv_opt "OPENCODE_MINOR_HEAP_WORDS" with
         | Some text -> (
             match int_of_string_opt text with
             | Some words when words >= 4096 -> words
             | _ -> 16 * 1024)
         | None ->
             by_tier ~full:(16 * 1024) ~t128:(16 * 1024)
               ~t64:(128 * 1024) ~t32:(32 * 1024) ());
    };
  (* own mmap per heap chunk (so a compaction really unmaps it);
     1 arena in every tier: a second arena held freed
     chunks malloc_trim cannot return *)
  ignore (malloc_tune (64 * 1024) 1);
  (* After malloc_tune, never before: freeing the old 4 MiB table
     must not raise glibc's dynamic mmap threshold (see
     mem_stubs.c). OPENCODE_NO_FRAME_SHRINK=1 opts out (A/B
     measurement, runtime-internals paranoia). *)
  if Sys.getenv_opt "OPENCODE_NO_FRAME_SHRINK" <> Some "1" then
    frame_table_saved := shrink_frame_descriptors ();
  (* module initialisation faulted in ~18 MB of the binary's text
     (fault-around/readahead over 277 modules' init code); at 64
     and below hand the clean pages back right away. The trim
     stubs are Linux-only (also Android/bionic) and drop only
     clean file-backed pages, so running them once at startup
     in every tier costs a minor-fault round-trip on next touch
     and buys back the init-only text pages that are never
     part of the working set. Measured on Termux/aarch64:
     --version peak drops by ~15-20 MiB RSS. *)
  ignore (trim_file_text ());
  ignore (trim_file_data ());
  (* MADV_RANDOM on file mappings was measured here
     (lite10-static) and changed nothing: text/data resident
     identical with and without, fault-around is not what
     holds the idle working set. Not kept. *)
  baseline_heap_words := (Gc.quick_stat ()).Gc.heap_words

(* Ask the next idle window for a compaction (a background thread
   that just dropped a large structure, e.g. a replaced catalog,
   cannot compact itself without stalling the UI). *)
let request_compact () = Atomic.set requested true

(* Ask the next idle tick for a trim-only pass regardless of
   the trim period (a startup/refresh landing just faulted
   one-off pages back in; waiting out the period left a
   ~0.6 MiB bump for up to 5 s). *)
let trim_requested = Atomic.make false

let request_trim () = Atomic.set trim_requested true

(* Idle hooks: subsystems with an idle-exit story (the sqlite3
   child) register here; run on the TUI thread in the idle
   trim/compaction window, never on a keypress or mid-turn.
   Hooks must be cheap and non-blocking (try-lock, age-gated). *)
let idle_hooks : (unit -> unit) list ref = ref []

let add_idle_hook hook = idle_hooks := hook :: !idle_hooks

let run_idle_hooks () =
  List.iter (fun hook -> try hook () with _ -> ()) !idle_hooks

(* OPENCODE_DEBUG_TIMING: one line per idle compaction (when, how
   long, heap after) *)
let trace_compact t0 =
  match Sys.getenv_opt "OPENCODE_DEBUG_TIMING" with
  | None -> ()
  | Some path -> (
      try
        let oc =
          open_out_gen [ Open_append; Open_creat; Open_text ] 0o644 path
        in
        Printf.fprintf oc "%.3f compact %.1fms heap_mb=%.1f\n" t0
          ((Unix.gettimeofday () -. t0) *. 1000.)
          (float_of_int ((Gc.quick_stat ()).Gc.heap_words * (Sys.word_size / 8))
           /. 1048576.);
        close_out oc
      with _ -> ())

let compact_now () =
  let t0 = Unix.gettimeofday () in
  Gc.compact ();
  ignore (malloc_trim ());
  (* Also let go of the clean file pages (binary text, PIE
     relocation table) that were touched once and are not part
     of the working set; see mem_stubs.c. The stubs drop only
     clean file-backed pages (re-faulted on next touch), so
     this is safe in every tier and keeps idle RSS down after
     a burst that faulted in init-only text. *)
  ignore (trim_file_text ());
  ignore (trim_file_data ());
  run_idle_hooks ();
  baseline_heap_words := (Gc.quick_stat ()).Gc.heap_words;
  last_compact_at := Unix.gettimeofday ();
  last_trim_at := !last_compact_at;
  incr compactions;
  Atomic.set requested false;
  trace_compact t0

let idle_after () = by_tier ~full:3.0 ~t128:1.5 ~t64:1.0 ~t32:1.0 ()

(* minimum seconds between two idle compactions *)
let compact_every () = by_tier ~full:10. ~t128:10. ~t64:5. ~t32:8. ()

(* idle-compaction growth trigger: heap over baseline by
   1/[growth_div] + [slack_mb] *)
let growth_div () = by_tier ~full:8 ~t128:8 ~t64:16 ~t32:16 ()

(* 32 tier: 2 MB slack and 8 s between idle compactions (was 1 MB /
   4 s): right after a compaction the heap fits the live set, so one
   major-heap increment (15 %, >= 1 MB) alone crossed a 1 MB slack.
   The 32-tier idle CPU / first-key latency itself was the transcript
   re-rendering every frame (Tui_message.height_cache), not this. *)
let slack_mb () = by_tier ~full:1 ~t128:1 ~t64:1 ~t32:1 ()

(* Called from the TUI loop on a quiet tick. [idle_for] is the
   time since the last input event or frame. Compacts when the
   heap grew by a quarter (low-mem: an eighth) plus 4 MB over the
   post-compaction baseline, or when a compaction was requested;
   at most once every 10 s. *)
let idle_loop = Atomic.make false
let has_idle_loop () = Atomic.get idle_loop

(* when the current idle stretch began and when the TUI loop last
   reported it (quiet ticks come every ~0.5 s; activity stops them) *)
let idle_since = Atomic.make 0.
let idle_reported_at = Atomic.make 0.

let idle_trim_sec =
  lazy
    (match Sys.getenv_opt "OPENCODE_IDLE_TRIM_SEC" with
     | Some text -> (
         match float_of_string_opt text with
         | Some seconds when seconds > 0. -> seconds
         | _ -> 5.)
     | None -> 5.)

let idle_tick ~idle_for =
  Atomic.set idle_loop true;
  let reported = Unix.gettimeofday () in
  Atomic.set idle_since (reported -. idle_for);
  Atomic.set idle_reported_at reported;
  if idle_for >= idle_after () then begin
    let now = Unix.gettimeofday () in
    let heap = (Gc.quick_stat ()).Gc.heap_words in
    let base = !baseline_heap_words in
    let slack = (slack_mb () * 1024 * 1024) / word_bytes in
    let grown = heap > base + (base / growth_div ()) + slack in
    (* A requested compaction (startup settle, catalog burst)
       need not wait out the full compact_every interval: it
       only runs in this idle window anyway, and waiting left
       RSS ~6 MiB higher until ~14 s after startup. 2 s floor
       keeps back-to-back requests from compacting twice. *)
    if
      (grown || Atomic.get requested)
      && now -. !last_compact_at
         >= (if Atomic.get requested then 2. else compact_every ())
    then compact_now ()
    else if
      Atomic.get trim_requested
      || now -. !last_trim_at >= Lazy.force idle_trim_sec
    then begin
      Atomic.set trim_requested false;
      (* Trim-only between compactions: background startup work
         (full build_data, update fetch, discovery polls) faults
         clean text/data pages back in after the idle compaction;
         hand the clean ones back every 5 s of idle without a
         (OPENCODE_IDLE_TRIM_SEC overrides)
         stop-the-world compaction. Text included (lite stage3):
         the tick working set refaults within a second, but the
         one-off startup pages (skills/git/workspace scans) do
         not, and they otherwise stay resident until the next
         growth-triggered compaction. Runs on the TUI thread
         with the runtime lock held, same as compact_now. *)
      last_trim_at := now;
      run_idle_hooks ();
      ignore (malloc_trim ());
      ignore (trim_file_text ());
      ignore (trim_file_data ())
    end
  end

(* For processes without a TUI loop (run/serve): compact right away
   if the heap is well past its baseline. *)
let compact_if_bloated () =
  let heap = (Gc.quick_stat ()).Gc.heap_words in
  let base = !baseline_heap_words in
  if heap > (2 * base) + ((8 * 1024 * 1024) / word_bytes) then compact_now ()

(* Run an allocation burst that is mostly short-lived (a catalog
   refresh: parse the models.dev body provider by provider, decode,
   prepare/merge copies) with a larger minor heap, so the parse
   trees die young instead of being promoted, and a lower
   space_overhead, so the major GC keeps pace instead of growing
   the heap; restore after and leave the heap to the idle
   compaction. Process-wide settings: other threads run under them
   for the duration too (more minor GCs' worth of CPU, not more
   memory). Nested or concurrent calls keep the first caller's
   saved settings. *)
let burst_depth = Atomic.make 0

let with_burst_gc f =
  if Atomic.fetch_and_add burst_depth 1 > 0 then
    Fun.protect ~finally:(fun () -> Atomic.decr burst_depth) f
  else begin
    let saved = Gc.get () in
    Gc.set
      {
        saved with
        Gc.minor_heap_size =
          max saved.Gc.minor_heap_size
            (by_tier ~full:(1 lsl 20) ~t128:(1 lsl 20) ~t64:(1 lsl 18)
               ~t32:(1 lsl 16) ());
        space_overhead = min saved.Gc.space_overhead 40;
      };
    Fun.protect
      ~finally:(fun () ->
        let now = Gc.get () in
        Gc.set
          {
            now with
            Gc.minor_heap_size = saved.Gc.minor_heap_size;
            space_overhead = saved.Gc.space_overhead;
          };
        Atomic.decr burst_depth;
        request_compact ())
      f
  end


(* OPENCODE_DEBUG_TIMING=<file>: one line per traced step with the
   major heap size, for attributing a background burst (catalog
   refresh) to its steps. Off (one getenv) otherwise. *)
let trace_path = lazy (Sys.getenv_opt "OPENCODE_DEBUG_TIMING")

let trace label =
  match Lazy.force trace_path with
  | None -> ()
  | Some path -> (
      try
        let s = Gc.quick_stat () in
        let oc =
          open_out_gen [ Open_append; Open_creat; Open_text ] 0o644 path
        in
        Printf.fprintf oc "%.3f gc %s heap_mb=%.1f top_mb=%.1f\n"
          (Unix.gettimeofday ()) label
          (float_of_int (s.Gc.heap_words * word_bytes) /. 1048576.)
          (float_of_int (s.Gc.top_heap_words * word_bytes) /. 1048576.);
        close_out oc
      with _ -> ())

(* Finish the current major cycle and one more (blocks allocated
   while marking survive the cycle they were born in) in small
   slices, yielding between them so other threads (the TUI) keep
   the runtime lock most of the time. For a background burst that
   just turned a large transient (the fetched response chunks)
   into garbage: the next phase (catalog decode) then reuses those
   pages instead of growing the heap past them. *)
let reclaim_gently () =
  let start = (Gc.quick_stat ()).Gc.major_collections in
  let rec loop n =
    if n > 0 && (Gc.quick_stat ()).Gc.major_collections < start + 2 then begin
      ignore (Gc.major_slice 0);
      Thread.yield ();
      loop (n - 1)
    end
  in
  loop 400

(* Seconds the TUI has been idle (no input, no frames, no turn), 0
   while it is busy or when no TUI loop reports. *)
let idle_for_now () =
  let now = Unix.gettimeofday () in
  if now -. Atomic.get idle_reported_at > 2.0 then 0.
  else now -. Atomic.get idle_since

(* Low-memory mode: hold a background burst (catalog refresh) until
   the TUI has been idle [min_idle] seconds, so its transient peak
   does not stack on a turn's (large tool result, long render) and
   its CPU does not land on typing. Gives up waiting after
   [max_wait] seconds. No-op outside low-memory mode or without a
   TUI loop. *)
let wait_for_idle ?(min_idle = 5.0) ?(max_wait = 600.0) () =
  if low_mem () && has_idle_loop () then begin
    let deadline = Unix.gettimeofday () +. max_wait in
    while idle_for_now () < min_idle && Unix.gettimeofday () < deadline do
      Thread.delay 1.0
    done
  end

(* Upstream 7e2dc3b compacts once the heap is past a threshold
   after the catalog load and 10 s into the session. With a TUI
   loop running, that stop-the-world pause would land wherever the
   background thread happens to be (typing, first frame), so it is
   handed to the idle window instead; without a TUI (run/serve,
   tests) it compacts right away as upstream does. *)
let compact_if_heap_over ~mb =
  let s = Gc.quick_stat () in
  if s.Gc.heap_words * word_bytes > mb * 1024 * 1024 then
    if has_idle_loop () then request_compact () else compact_now ()
