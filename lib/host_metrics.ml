(* Host performance sampling (user 2026-12-29): read-only,
   request/tick driven, at most one real sample per second,
   no resident thread, never on the first-frame path. Linux
   and WSL read /proc; other platforms go through the same
   interface and report [None] fields (rendered as an em
   dash) instead of invented numbers. The shape mirrors cxu
   SystemMetrics (packages/shared) so plugin web top-bar
   badges (via the generic host-metrics query) and the TUI
   sidebar host section read one contract. *)

type t = {
  timestamp_ms : float;
  cpu_percent : float option; (* whole host, 0..100 *)
  cores : int option;
  cpu_model : string option;
  load_avg : (float * float * float) option;
  mem_total : float option; (* bytes *)
  mem_free : float option; (* MemAvailable caliber *)
  mem_used : float option;
  mem_percent : float option;
  swap_total : float option;
  swap_used : float option;
  disk_total : float option;
  disk_free : float option;
  disk_used : float option;
  disk_percent : float option;
  disk_mount : string;
  hostname : string option;
  platform : string;
  arch : string;
  uptime_sec : float option;
  app_cpu_percent : float option; (* this process, share of all cores *)
  app_rss : float option; (* bytes *)
}

let read_file path =
  try
    let ic = open_in_bin path in
    let buf = Buffer.create 4096 in
    (try
       while true do
         Buffer.add_channel buf ic 4096
       done
     with End_of_file -> ());
    close_in ic;
    Some (Buffer.contents buf)
  with _ -> None

let split_ws line =
  String.split_on_char ' ' line
  |> List.filter (fun s -> s <> "" && s <> "\t")

(* /proc/stat aggregate cpu line: (idle+iowait, total) jiffies *)
let parse_stat_cpu text =
  let lines = String.split_on_char '\n' text in
  match
    List.find_opt
      (fun line ->
        String.length line > 4 && String.sub line 0 4 = "cpu ")
      lines
  with
  | None -> None
  | Some line -> (
      match split_ws line with
      | _ :: fields -> (
          let nums =
            List.filter_map float_of_string_opt fields
          in
          match nums with
          | _user :: _nice :: _sys :: idle :: iowait :: _ ->
              let total = List.fold_left ( +. ) 0. nums in
              Some (idle +. iowait, total)
          | _ -> None)
      | [] -> None)

let count_cores text =
  String.split_on_char '\n' text
  |> List.filter (fun line ->
         String.length line > 3
         && String.sub line 0 3 = "cpu"
         && line.[3] >= '0' && line.[3] <= '9')
  |> List.length

let parse_meminfo text =
  let get key =
    String.split_on_char '\n' text
    |> List.find_map (fun line ->
           let prefix = key ^ ":" in
           if
             String.length line > String.length prefix
             && String.sub line 0 (String.length prefix) = prefix
           then
             match split_ws line with
             | _ :: value :: _ ->
                 Option.map (fun kb -> kb *. 1024.)
                   (float_of_string_opt value)
             | _ -> None
           else None)
  in
  ( get "MemTotal",
    (match get "MemAvailable" with
     | Some _ as v -> v
     | None -> get "MemFree"),
    get "SwapTotal",
    get "SwapFree" )

let parse_loadavg text =
  match split_ws text with
  | a :: b :: c :: _ -> (
      match
        ( float_of_string_opt a,
          float_of_string_opt b,
          float_of_string_opt c )
      with
      | Some a, Some b, Some c -> Some (a, b, c)
      | _ -> None)
  | _ -> None

let parse_uptime text =
  match split_ws text with
  | first :: _ -> float_of_string_opt first
  | [] -> None

let parse_cpu_model text =
  String.split_on_char '\n' text
  |> List.find_map (fun line ->
         let prefix = "model name" in
         if
           String.length line > String.length prefix
           && String.sub line 0 (String.length prefix) = prefix
         then
           match String.index_opt line ':' with
           | Some i ->
               let value =
                 String.sub line (i + 1)
                   (String.length line - i - 1)
                 |> String.trim
               in
               if value = "" then None else Some value
           | None -> None
         else None)

(* /proc/self/stat: utime+stime jiffies (fields 14/15). The
   comm field may contain spaces/parens, so split after the
   last ')'. *)
let parse_self_cpu_jiffies text =
  match String.rindex_opt text ')' with
  | None -> None
  | Some i ->
      let rest =
        String.sub text (i + 1) (String.length text - i - 1)
      in
      (match split_ws rest with
       | fields when List.length fields >= 13 ->
           (* fields[0] is state (field 3); utime is field 14 *)
           let utime = List.nth fields 11 in
           let stime = List.nth fields 12 in
           (match
              (float_of_string_opt utime, float_of_string_opt stime)
            with
            | Some u, Some s -> Some (u +. s)
            | _ -> None)
       | _ -> None)

let parse_self_rss text =
  String.split_on_char '\n' text
  |> List.find_map (fun line ->
         let prefix = "VmRSS:" in
         if
           String.length line > String.length prefix
           && String.sub line 0 (String.length prefix) = prefix
         then
           match split_ws line with
           | _ :: value :: _ ->
               Option.map (fun kb -> kb *. 1024.)
                 (float_of_string_opt value)
           | _ -> None
         else None)

let percent used total =
  if total > 0. then
    Some (max 0. (min 100. (used /. total *. 100.)))
  else None

external statvfs : string -> float * float
  = "ocaml_opencode_statvfs"

let disk_of mount =
  let total, free = statvfs mount in
  if total > 0. then
    ( Some total,
      Some free,
      Some (max 0. (total -. free)),
      percent (max 0. (total -. free)) total )
  else (None, None, None, None)

let empty ~now =
  {
    timestamp_ms = now *. 1000.;
    cpu_percent = None;
    cores = None;
    cpu_model = None;
    load_avg = None;
    mem_total = None;
    mem_free = None;
    mem_used = None;
    mem_percent = None;
    swap_total = None;
    swap_used = None;
    disk_total = None;
    disk_free = None;
    disk_used = None;
    disk_percent = None;
    disk_mount = "/";
    hostname =
      (try Some (Unix.gethostname ()) with _ -> None);
    platform = Platform.node_platform;
    arch = Platform.arch;
    uptime_sec = None;
    app_cpu_percent = None;
    app_rss = None;
  }

(* USER_HZ is 100 on Linux/WSL in practice; app cpu share is
   jiffies delta / (elapsed * hz * cores). *)
let user_hz = 100.

type prev = {
  at : float;
  cpu : (float * float) option;
  self_jiffies : float option;
}

let mutex = Mutex.create ()
let cache : (float * t) option ref = ref None
let previous : prev option ref = ref None

let sample_fresh ~now =
  let disk_total, disk_free, disk_used, disk_percent =
    disk_of "/"
  in
  let base =
    {
      (empty ~now) with
      disk_total;
      disk_free;
      disk_used;
      disk_percent;
    }
  in
  if not Platform.is_linux then base
  else
    let stat = read_file "/proc/stat" in
    let cpu_now = Option.bind stat parse_stat_cpu in
    let cores =
      match stat with
      | Some text ->
          let n = count_cores text in
          if n > 0 then Some n else None
      | None -> None
    in
    let mem_total, mem_free, swap_total, swap_free =
      match read_file "/proc/meminfo" with
      | Some text -> parse_meminfo text
      | None -> (None, None, None, None)
    in
    let mem_used =
      match (mem_total, mem_free) with
      | Some total, Some free -> Some (max 0. (total -. free))
      | _ -> None
    in
    let swap_used =
      match (swap_total, swap_free) with
      | Some total, Some free -> Some (max 0. (total -. free))
      | _ -> None
    in
    let self_jiffies =
      Option.bind (read_file "/proc/self/stat")
        parse_self_cpu_jiffies
    in
    let cpu_percent, app_cpu_percent =
      match !previous with
      | Some prev when now -. prev.at >= 0.2 ->
          let cpu_percent =
            match (prev.cpu, cpu_now) with
            | Some (idle0, total0), Some (idle1, total1)
              when total1 > total0 ->
                let busy =
                  1. -. ((idle1 -. idle0) /. (total1 -. total0))
                in
                Some (max 0. (min 100. (busy *. 100.)))
            | _ -> None
          in
          let app_cpu_percent =
            match (prev.self_jiffies, self_jiffies) with
            | Some before, Some after when after >= before ->
                let cores_f =
                  float_of_int (Option.value cores ~default:1)
                in
                let share =
                  (after -. before)
                  /. ((now -. prev.at) *. user_hz *. cores_f)
                  *. 100.
                in
                Some (max 0. share)
            | _ -> None
          in
          (cpu_percent, app_cpu_percent)
      | _ -> (None, None)
    in
    previous := Some { at = now; cpu = cpu_now; self_jiffies };
    {
      base with
      cpu_percent;
      cores;
      cpu_model =
        Option.bind (read_file "/proc/cpuinfo") parse_cpu_model;
      load_avg =
        Option.bind (read_file "/proc/loadavg") parse_loadavg;
      mem_total;
      mem_free;
      mem_used;
      mem_percent =
        (match (mem_used, mem_total) with
         | Some used, Some total -> percent used total
         | _ -> None);
      swap_total;
      swap_used;
      uptime_sec =
        Option.bind (read_file "/proc/uptime") parse_uptime;
      app_cpu_percent;
      app_rss =
        Option.bind (read_file "/proc/self/status") parse_self_rss;
    }

(* At most one real /proc sample per second across all
   callers (TUI tick, web endpoint); everyone else gets the
   cached reading. First call after start has no cpu delta
   yet and reports [None] for cpu/app cpu. *)
let sample ?now () =
  let now = Option.value now ~default:(Unix.gettimeofday ()) in
  Mutex.lock mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock mutex)
    (fun () ->
      match !cache with
      | Some (at, metrics) when now -. at < 1.0 -> metrics
      | _ ->
          let metrics = sample_fresh ~now in
          cache := Some (now, metrics);
          metrics)

let reset_for_test () =
  Mutex.lock mutex;
  cache := None;
  previous := None;
  Mutex.unlock mutex
