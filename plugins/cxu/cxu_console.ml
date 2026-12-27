(* cxu system monitor: /cxu-replay.

   Semantics copied from codex-react-ui (freehand)
   SystemMetricsTopBarBadge + server getSystemMetrics /
   sshSystemMetrics:
   - top-bar badge: online dot, CPU %, GPU render mode,
     APP cpu% / memory / FPS, version, RAM %, Disk %
   - hover panel: hostname, platform (arch), uptime;
     application process usage (cpu%, memory, process
     count, CLI included or not), render FPS + render
     mode; CPU (cores, model, load avg); RAM (used/total,
     available, swap when present); Disk (mount, used/
     total, free)
   - progress colours: <65 success, >=65 warning,
     >=85 error; FPS >=50 success, >=30 warning, else
     error
   - CPU% is a delta between two /proc/stat snapshots
     (idle = idle+iowait); application CPU% is process
     tree cpu-time delta / elapsed / cores, 1 decimal
   - memory free = MemAvailable (fallback MemFree +
     Buffers + Cached), used = total - free
   - metrics are cached 15s (the badge poll interval);
     pass [refresh] to force a new sample

   TUI adaptations (honest): there is no Electron RAF in
   a terminal, so FPS is shown only when the host injects
   it (CXU_CONSOLE_FPS env or fps=N argument); render
   mode is terminal/CPU rendering, GPU presence is probed
   from /dev/dri + /sys/class/drm (unknown -> "GPU?",
   like the badge before gpuFeatureStatus resolves).
   The application tree is rooted at the host opencode
   process (parent of this plugin) when detectable,
   else this process; CXU_CONSOLE_ROOT_PID overrides.
   "CLI included" tracks sqrequest in the tree. *)

type metrics = {
  timestamp : float;
  cpu_percent : int;
  cpu_cores : int;
  cpu_model : string;
  load_avg : float * float * float;
  mem_total : int64;
  mem_free : int64;
  mem_used : int64;
  mem_percent : int;
  swap_total : int64;
  swap_used : int64;
  swap_percent : int;
  disk_total : int64;
  disk_free : int64;
  disk_used : int64;
  disk_percent : int;
  disk_mount : string;
  hostname : string;
  platform : string;
  arch : string;
  uptime_sec : int;
  app_cpu_percent : float;
  app_memory : int64;
  app_processes : int;
  app_includes_cli : bool;
  gpu : string option; (* vendor/device label when probed *)
  fps : int option;
}

(* ---- formatting (copied from the badge) ---- *)

let format_bytes bytes =
  if bytes <= 0L then "0 B"
  else
    let units = [| "B"; "KB"; "MB"; "GB"; "TB" |] in
    let value = Int64.to_float bytes in
    let i =
      min 4 (int_of_float (log value /. log 1024.))
    in
    Printf.sprintf "%.1f %s"
      (value /. (1024. ** float_of_int i))
      units.(i)

let format_uptime seconds =
  if seconds <= 0 then "0s"
  else
    let days = seconds / 86400 in
    let hours = seconds mod 86400 / 3600 in
    let mins = seconds mod 3600 / 60 in
    if days > 0 then Printf.sprintf "%d天 %d小时" days hours
    else if hours > 0 then
      Printf.sprintf "%d小时 %d分" hours mins
    else Printf.sprintf "%d分钟" mins

let tier percent =
  if percent >= 85 then "error"
  else if percent >= 65 then "warning"
  else "success"

let tier_dot percent =
  match tier percent with
  | "error" -> "🔴"
  | "warning" -> "🟠"
  | _ -> "🟢"

let fps_tier fps =
  if fps >= 50 then "success"
  else if fps >= 30 then "warning"
  else "error"

let bar percent =
  let width = 20 in
  let filled =
    max 0 (min width (percent * width / 100))
  in
  String.concat ""
    (List.init width (fun i ->
         if i < filled then "█" else "░"))

let clamp_percent value =
  max 0 (min 100 (int_of_float (Float.round value)))

let percent_of used total =
  if total > 0L then
    clamp_percent
      (Int64.to_float used /. Int64.to_float total *. 100.)
  else 0

(* ---- small helpers ---- *)

let read_file_opt path =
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
  with Sys_error _ -> None

let lines_of text = String.split_on_char '\n' text

let trim = String.trim

let starts_with prefix text =
  String.length text >= String.length prefix
  && String.sub text 0 (String.length prefix) = prefix

(* ---- platform spellings (Win/mac) ----

   Null device: opening "/dev/null" on native Windows fails
   (same caliber as lib/platform.ml devnull_path and
   swarm_common); only Win32 maps to NUL, Cygwin keeps
   POSIX paths.  Shell: native Windows has no /bin/sh, so
   a shell command line goes through the core platform
   order (lib/platform.ml Shell.win: pwsh, then powershell,
   then COMSPEC/cmd.exe; git-bash probing is core-only).
   The df/uname probes below do not use a shell at all any
   more (argv direct), and on Win32 they degrade instead
   of assuming POSIX tools exist. *)
let devnull_path_for os_type =
  if os_type = "Win32" then "NUL" else "/dev/null"

let devnull_path = devnull_path_for Sys.os_type

let is_windows = Sys.os_type = "Win32"

let find_in_path prog =
  match Sys.getenv_opt "PATH" with
  | None -> None
  | Some path_env ->
      let delimiter = if is_windows then ';' else ':' in
      let suffixes = if is_windows then [ ".exe"; "" ] else [ "" ] in
      String.split_on_char delimiter path_env
      |> List.find_map (fun dir ->
             let dir = if dir = "" then "." else dir in
             List.find_map
               (fun suffix ->
                 let candidate =
                   Filename.concat dir (prog ^ suffix)
                 in
                 if Sys.file_exists candidate then Some candidate
                 else None)
               suffixes)

(* Pure shell choice for tests: [find] resolves a program
   name in PATH, [comspec] is the COMSPEC value if any. *)
let shell_argv_for ~os_type ~comspec ~find command =
  if os_type = "Win32" then
    match find "pwsh" with
    | Some pwsh -> [| pwsh; "-NoProfile"; "-Command"; command |]
    | None -> (
        match find "powershell" with
        | Some powershell ->
            [| powershell; "-NoProfile"; "-Command"; command |]
        | None ->
            let cmd =
              match comspec with
              | Some value when value <> "" -> value
              | _ -> "cmd.exe"
            in
            [| cmd; "/C"; command |])
  else [| "/bin/sh"; "-c"; command |]

let shell_argv command =
  shell_argv_for ~os_type:Sys.os_type
    ~comspec:(Sys.getenv_opt "COMSPEC") ~find:find_in_path
    command

(* Bounded capture: df on a hung mount (or any wedged helper)
   must not freeze the console panel forever.  argv direct,
   no shell: stdin and stderr go to the null device (the
   old shell form spelled that 2>/dev/null, which is not a
   path native Windows or cmd/PowerShell understand). *)
let run_capture_argv prog args =
  try
    let read_fd, write_fd = Unix.pipe () in
    let devnull = Unix.openfile devnull_path [ Unix.O_RDONLY ] 0 in
    let devnull_err =
      Unix.openfile devnull_path [ Unix.O_WRONLY ] 0
    in
    let pid =
      try
        Unix.create_process prog
          (Array.of_list (prog :: args))
          devnull write_fd devnull_err
      with error ->
        Unix.close read_fd;
        Unix.close write_fd;
        Unix.close devnull;
        Unix.close devnull_err;
        raise error
    in
    Unix.close write_fd;
    Unix.close devnull;
    Unix.close devnull_err;
    let buf = Buffer.create 1024 in
    let chunk = Bytes.create 4096 in
    let deadline = Unix.gettimeofday () +. 5.0 in
    let rec loop () =
      let remaining = deadline -. Unix.gettimeofday () in
      if remaining <= 0.0 then begin
        (try Unix.kill pid Sys.sigkill
         with Unix.Unix_error _ -> ());
        (try ignore (Unix.waitpid [] pid)
         with Unix.Unix_error _ -> ())
      end
      else
        match
          try Unix.select [ read_fd ] [] [] remaining
          with Unix.Unix_error (Unix.EINTR, _, _) -> ([], [], [])
        with
        | [], _, _ -> loop ()
        | _ -> (
            match Unix.read read_fd chunk 0 4096 with
            | 0 ->
                (try ignore (Unix.waitpid [] pid)
                 with Unix.Unix_error _ -> ())
            | count ->
                Buffer.add_subbytes buf chunk 0 count;
                loop ())
    in
    loop ();
    Unix.close read_fd;
    trim (Buffer.contents buf)
  with Unix.Unix_error _ -> ""

(* Shell command-line capture, kept for callers that really
   have a command line: the shell itself is chosen per
   platform (see shell_argv_for), never a hard-coded
   /bin/sh on Win32. *)
let run_capture command =
  let argv = shell_argv command in
  run_capture_argv argv.(0)
    (Array.to_list argv |> List.tl)

(* ---- CPU ---- *)

let cpu_snapshot () =
  match read_file_opt "/proc/stat" with
  | None -> None
  | Some text -> (
      match lines_of text with
      | [] -> None
      | first :: _ ->
          let parts =
            String.split_on_char ' ' first
            |> List.filter (fun part -> part <> "")
          in
          (match parts with
           | "cpu" :: numbers ->
               let values =
                 List.map
                   (fun n ->
                     Option.value (Int64.of_string_opt n)
                       ~default:0L)
                   numbers
               in
               let nth i =
                 Option.value (List.nth_opt values i)
                   ~default:0L
               in
               (* idle = idle + iowait (fields 4,5 1-based
                  after the cpu label: indices 3,4) *)
               let idle = Int64.add (nth 3) (nth 4) in
               let total =
                 List.fold_left Int64.add 0L values
               in
               Some (idle, total)
           | _ -> None))

let cpu_model_and_cores () =
  match read_file_opt "/proc/cpuinfo" with
  | None ->
      (* no /proc/cpuinfo on macOS / native Windows: core
         count from NUMBER_OF_PROCESSORS when present *)
      let cores =
        match Sys.getenv_opt "NUMBER_OF_PROCESSORS" with
        | Some value ->
            Option.value (int_of_string_opt (trim value))
              ~default:1
        | None -> 1
      in
      ("CPU", max 1 cores)
  | Some text ->
      let model = ref None in
      let cores = ref 0 in
      List.iter
        (fun line ->
          if starts_with "processor" line then incr cores
          else if
            (!model = None)
            && (starts_with "model name" line
               || starts_with "Hardware" line)
          then
            match String.index_opt line ':' with
            | Some i ->
                model :=
                  Some
                    (trim
                       (String.sub line (i + 1)
                          (String.length line - i - 1)))
            | None -> ())
        (lines_of text);
      ( Option.value !model ~default:"CPU",
        max 1 !cores )

let load_avg () =
  match read_file_opt "/proc/loadavg" with
  | Some text -> (
      match
        String.split_on_char ' ' (trim text)
        |> List.filter (fun part -> part <> "")
      with
      | a :: b :: c :: _ ->
          ( Option.value (float_of_string_opt a) ~default:0.,
            Option.value (float_of_string_opt b) ~default:0.,
            Option.value (float_of_string_opt c) ~default:0. )
      | _ -> (0., 0., 0.))
  | None -> (0., 0., 0.)

(* ---- memory ---- *)

let meminfo () =
  let table = Hashtbl.create 16 in
  (match read_file_opt "/proc/meminfo" with
   | Some text ->
       List.iter
         (fun line ->
           match String.index_opt line ':' with
           | Some i ->
               let key = String.sub line 0 i in
               let rest =
                 trim
                   (String.sub line (i + 1)
                      (String.length line - i - 1))
               in
               let kib =
                 match String.split_on_char ' ' rest with
                 | n :: _ ->
                     Option.value (Int64.of_string_opt n)
                       ~default:0L
                 | [] -> 0L
               in
               Hashtbl.replace table key
                 (Int64.mul kib 1024L)
           | None -> ())
         (lines_of text)
   | None -> ());
  table

let mem_get table key =
  Option.value (Hashtbl.find_opt table key) ~default:0L

(* ---- disk (df -Pk <path>, like the ssh probe) ----

   df is a POSIX tool: on native Windows there is no df to
   run, so the disk row degrades to zeros (mount = the
   probed path) instead of failing the panel.  macOS df
   supports -Pk, so only Win32 degrades. *)
let disk_of path =
  let output =
    if is_windows then ""
    else run_capture_argv "df" [ "-Pk"; path ]
  in
  match lines_of output with
  | _header :: row :: _ -> (
      let fields =
        String.split_on_char ' ' row
        |> List.filter (fun part -> part <> "")
      in
      match fields with
      | _fs :: total :: used :: free :: percent :: mount :: _
        ->
          let kib n =
            Int64.mul
              (Option.value (Int64.of_string_opt n)
                 ~default:0L)
              1024L
          in
          let percent =
            let p =
              if
                String.length percent > 0
                && percent.[String.length percent - 1] = '%'
              then
                String.sub percent 0
                  (String.length percent - 1)
              else percent
            in
            clamp_percent
              (Option.value (float_of_string_opt p)
                 ~default:0.)
          in
          (kib total, kib free, kib used, percent, mount)
      | _ -> (0L, 0L, 0L, 0, path))
  | _ -> (0L, 0L, 0L, 0, path)

(* ---- host ---- *)

let hostname () =
  try Unix.gethostname ()
  with Unix.Unix_error _ -> "unknown"

let platform () =
  match Sys.os_type with
  | "Win32" -> "win32"
  | "Cygwin" -> "win32"
  | _ ->
      if Sys.file_exists "/proc/stat" then "linux"
      else String.lowercase_ascii Sys.os_type

(* PROCESSOR_ARCHITECTURE spelling -> node arch spelling
   (lib/platform.ml arch_of_machine caliber).  Pure. *)
let arch_of_processor_architecture value =
  match String.uppercase_ascii (trim value) with
  | "AMD64" -> "x64"
  | "ARM64" -> "arm64"
  | "X86" -> "ia32"
  | "IA64" -> "ia64"
  | other -> String.lowercase_ascii other

let arch () =
  match Sys.getenv_opt "CXU_CONSOLE_ARCH" with
  | Some value when value <> "" -> value
  | _ ->
      if is_windows then
        (* no uname on native Windows; WOW64 reports the
           real architecture in PROCESSOR_ARCHITEW6432 *)
        match
          ( Sys.getenv_opt "PROCESSOR_ARCHITEW6432",
            Sys.getenv_opt "PROCESSOR_ARCHITECTURE" )
        with
        | Some value, _ when value <> "" ->
            arch_of_processor_architecture value
        | _, Some value when value <> "" ->
            arch_of_processor_architecture value
        | _ -> "unknown"
      else
        let value = run_capture_argv "uname" [ "-m" ] in
        if value = "" then "unknown" else value

let uptime_sec () =
  (* /proc/uptime is Linux-only; macOS and native Windows
     degrade to 0 rather than probing a path that cannot
     exist there *)
  if is_windows then 0
  else
    match read_file_opt "/proc/uptime" with
  | Some text -> (
      match String.split_on_char ' ' (trim text) with
      | first :: _ ->
          int_of_float
            (Option.value (float_of_string_opt first)
               ~default:0.)
      | [] -> 0)
  | None -> 0

(* ---- application process tree ---- *)

type proc_info = {
  pid : int;
  ppid : int;
  comm : string;
  cpu_jiffies : int64; (* utime + stime *)
  rss : int64;
}

let proc_info_of pid =
  let base = Printf.sprintf "/proc/%d" pid in
  match read_file_opt (base ^ "/stat") with
  | None -> None
  | Some stat -> (
      (* comm is parenthesised and may contain spaces *)
      match
        ( String.index_opt stat '(',
          String.rindex_opt stat ')' )
      with
      | Some open_i, Some close_i when close_i > open_i ->
          let comm =
            String.sub stat (open_i + 1)
              (close_i - open_i - 1)
          in
          let rest =
            String.sub stat (close_i + 1)
              (String.length stat - close_i - 1)
            |> trim |> String.split_on_char ' '
            |> List.filter (fun part -> part <> "")
          in
          (* rest: state ppid ... utime(11) stime(12) *)
          let nth i =
            Option.value (List.nth_opt rest i) ~default:"0"
          in
          let rss =
            match read_file_opt (base ^ "/status") with
            | Some status ->
                List.fold_left
                  (fun acc line ->
                    if starts_with "VmRSS:" line then
                      match
                        String.split_on_char ' ' line
                        |> List.filter (fun p -> p <> "")
                      with
                      | _ :: kib :: _ ->
                          Int64.mul
                            (Option.value
                               (Int64.of_string_opt kib)
                               ~default:0L)
                            1024L
                      | _ -> acc
                    else acc)
                  0L (lines_of status)
            | None -> 0L
          in
          Some
            {
              pid;
              ppid =
                Option.value (int_of_string_opt (nth 1))
                  ~default:0;
              comm;
              cpu_jiffies =
                Int64.add
                  (Option.value
                     (Int64.of_string_opt (nth 11))
                     ~default:0L)
                  (Option.value
                     (Int64.of_string_opt (nth 12))
                     ~default:0L);
              rss;
            }
      | _ -> None)

let all_procs () =
  match Sys.readdir "/proc" with
  | exception Sys_error _ -> []
  | entries ->
      Array.to_list entries
      |> List.filter_map (fun entry ->
             match int_of_string_opt entry with
             | Some pid -> proc_info_of pid
             | None -> None)

let tree_of root procs =
  let children = Hashtbl.create 64 in
  List.iter
    (fun proc ->
      let existing =
        Option.value (Hashtbl.find_opt children proc.ppid)
          ~default:[]
      in
      Hashtbl.replace children proc.ppid (proc :: existing))
    procs;
  let by_pid = Hashtbl.create 64 in
  List.iter
    (fun proc -> Hashtbl.replace by_pid proc.pid proc)
    procs;
  let rec go seen pid acc =
    if List.mem pid seen then acc
    else
      let acc =
        match Hashtbl.find_opt by_pid pid with
        | Some proc -> proc :: acc
        | None -> acc
      in
      List.fold_left
        (fun acc child -> go (pid :: seen) child.pid acc)
        acc
        (Option.value (Hashtbl.find_opt children pid)
           ~default:[])
  in
  go [] root []

let root_pid procs =
  match Sys.getenv_opt "CXU_CONSOLE_ROOT_PID" with
  | Some value -> (
      match int_of_string_opt value with
      | Some pid when pid > 0 -> pid
      | _ -> Unix.getpid ())
  | None ->
      let parent = Unix.getppid () in
      let parent_comm =
        match
          List.find_opt (fun proc -> proc.pid = parent) procs
        with
        | Some proc -> String.lowercase_ascii proc.comm
        | None -> ""
      in
      (* plugin parts are spawned by the host; standalone
         CLI parent is the shell, so root at ourselves *)
      if
        parent_comm = "opencode" || parent_comm = "main.exe"
        || parent_comm = "opencode-fast"
        || starts_with "opencode" parent_comm
      then parent
      else Unix.getpid ()

let app_snapshot () =
  let procs = all_procs () in
  let tree = tree_of (root_pid procs) procs in
  let jiffies =
    List.fold_left
      (fun acc proc -> Int64.add acc proc.cpu_jiffies)
      0L tree
  in
  let memory =
    List.fold_left
      (fun acc proc -> Int64.add acc proc.rss)
      0L tree
  in
  let includes_cli =
    List.exists
      (fun proc ->
        starts_with "sqrequest"
          (String.lowercase_ascii proc.comm))
      tree
  in
  (jiffies, memory, List.length tree, includes_cli)

(* ---- GPU probe ---- *)

let gpu_label () =
  let vendor_name = function
    | "0x10de" -> "NVIDIA"
    | "0x1002" -> "AMD"
    | "0x8086" -> "Intel"
    | other -> "GPU " ^ other
  in
  let from_drm () =
    match Sys.readdir "/sys/class/drm" with
    | exception Sys_error _ -> None
    | entries ->
        Array.to_list entries
        |> List.filter (fun entry ->
               starts_with "card" entry
               && not (String.contains entry '-'))
        |> List.find_map (fun entry ->
               match
                 read_file_opt
                   ("/sys/class/drm/" ^ entry
                  ^ "/device/vendor")
               with
               | Some vendor -> Some (vendor_name (trim vendor))
               | None -> None)
  in
  match from_drm () with
  | Some _ as found -> found
  | None ->
      if Sys.file_exists "/proc/driver/nvidia/version" then
        Some "NVIDIA"
      else if Sys.file_exists "/dev/dri" then Some "GPU"
      else None

let fps_of args =
  let from_arg =
    List.find_map
      (fun arg ->
        if starts_with "fps=" arg then
          int_of_string_opt
            (String.sub arg 4 (String.length arg - 4))
        else None)
      args
  in
  match from_arg with
  | Some _ as found -> found
  | None -> (
      match Sys.getenv_opt "CXU_CONSOLE_FPS" with
      | Some value -> int_of_string_opt value
      | None -> None)

(* ---- sampling with the 15s badge cache ---- *)

let cache : (float * string * metrics) option ref = ref None

let sample ~path ~fps =
  let cpu_before = cpu_snapshot () in
  let app_before, _, _, _ = app_snapshot () in
  let started = Unix.gettimeofday () in
  (* delta window: cxu deltas across 15s polls; a one-shot
     command samples a short window instead of showing 0 *)
  Unix.sleepf 0.25;
  let elapsed = Unix.gettimeofday () -. started in
  let cpu_after = cpu_snapshot () in
  let cpu_percent =
    match (cpu_before, cpu_after) with
    | Some (idle0, total0), Some (idle1, total1) ->
        let total_delta = Int64.sub total1 total0 in
        if total_delta > 0L then
          clamp_percent
            ((1.
             -. Int64.to_float (Int64.sub idle1 idle0)
                /. Int64.to_float total_delta)
            *. 100.)
        else 0
    | _ -> 0
  in
  let model, cores = cpu_model_and_cores () in
  let app_after, app_memory, app_processes, includes_cli =
    app_snapshot ()
  in
  let clock_ticks = 100. in
  (* USER_HZ on Linux *)
  let app_cpu_percent =
    if elapsed > 0. then
      let delta_sec =
        Int64.to_float (Int64.sub app_after app_before)
        /. clock_ticks
      in
      Float.round
        (max 0.
           (delta_sec /. elapsed
           /. float_of_int (max 1 cores)
           *. 100.)
        *. 10.)
      /. 10.
    else 0.
  in
  let mem = meminfo () in
  let mem_total = mem_get mem "MemTotal" in
  let mem_free =
    let available = mem_get mem "MemAvailable" in
    if available > 0L then available
    else
      Int64.add (mem_get mem "MemFree")
        (Int64.add (mem_get mem "Buffers")
           (mem_get mem "Cached"))
  in
  let mem_used =
    max 0L (Int64.sub mem_total mem_free)
  in
  let swap_total = mem_get mem "SwapTotal" in
  let swap_used =
    max 0L
      (Int64.sub swap_total (mem_get mem "SwapFree"))
  in
  let disk_total, disk_free, disk_used, disk_percent,
      disk_mount =
    disk_of path
  in
  {
    timestamp = Unix.gettimeofday () *. 1000.;
    cpu_percent;
    cpu_cores = cores;
    cpu_model = model;
    load_avg = load_avg ();
    mem_total;
    mem_free;
    mem_used;
    mem_percent = percent_of mem_used mem_total;
    swap_total;
    swap_used;
    swap_percent = percent_of swap_used swap_total;
    disk_total;
    disk_free;
    disk_used;
    disk_percent;
    disk_mount;
    hostname = hostname ();
    platform = platform ();
    arch = arch ();
    uptime_sec = uptime_sec ();
    app_cpu_percent;
    app_memory;
    app_processes;
    app_includes_cli = includes_cli;
    gpu = gpu_label ();
    fps;
  }

let metrics ~path ~fps ~refresh =
  let now = Unix.gettimeofday () in
  match !cache with
  | Some (at, cached_path, cached)
    when (not refresh) && cached_path = path
         && now -. at < 15. ->
      { cached with fps }
  | _ ->
      let fresh = sample ~path ~fps in
      cache := Some (now, path, fresh);
      fresh

(* ---- rendering ---- *)

let version_chip () =
  match Sys.getenv_opt "CXU_VERSION" with
  | Some version when version <> "" ->
      Some ("cxu v" ^ version)
  | _ -> (
      match Sys.getenv_opt "OPENCODE_VERSION" with
      | Some version when version <> "" ->
          Some ("ococ v" ^ version)
      | _ -> None)

let render_mode m =
  match m.gpu with
  | Some vendor -> ("GPU", vendor)
  | None -> ("GPU?", "待读取")

let badge_line m =
  let gpu_chip, _ = render_mode m in
  let fps_text =
    match m.fps with
    | Some fps -> Printf.sprintf " · %d FPS" fps
    | None -> ""
  in
  String.concat "  "
    ([
       "●";
       Printf.sprintf "CPU %d%%" m.cpu_percent;
       gpu_chip;
       Printf.sprintf "APP %.1f%% · %s%s"
         m.app_cpu_percent
         (format_bytes m.app_memory)
         fps_text;
     ]
    @ (match version_chip () with
       | Some chip -> [ chip ]
       | None -> [])
    @ [
        Printf.sprintf "RAM %d%%" m.mem_percent;
        Printf.sprintf "Disk %d%%" m.disk_percent;
      ])

let section title percent =
  Printf.sprintf "%s %s  %d%%  [%s]" (tier_dot percent)
    title percent (tier percent)

let panel_lines m =
  let load1, load5, load15 = m.load_avg in
  let gpu_chip, gpu_detail = render_mode m in
  let fps_line =
    match m.fps with
    | Some fps ->
        Printf.sprintf "  TUI 渲染帧率  %d FPS [%s]" fps
          (fps_tier fps)
    | None ->
        "  TUI 渲染帧率  — (终端无 RAF, 宿主注入 \
         CXU_CONSOLE_FPS)"
  in
  let model_short =
    if String.length m.cpu_model > 24 then
      String.sub m.cpu_model 0 24
    else m.cpu_model
  in
  [
    badge_line m;
    Printf.sprintf "%s  %s (%s)  ⏱ %s" m.hostname
      m.platform m.arch (format_uptime m.uptime_sec);
    section "opencode 程序占用"
      (clamp_percent m.app_cpu_percent)
    ^ Printf.sprintf "  (%.1f%% CPU)" m.app_cpu_percent;
    "  " ^ bar (clamp_percent m.app_cpu_percent);
    Printf.sprintf "  内存 %s · %d 个进程    sqrequest %s"
      (format_bytes m.app_memory)
      m.app_processes
      (if m.app_includes_cli then "已计入" else "未运行");
    fps_line;
    Printf.sprintf "  渲染模式  %s (%s / 终端 CPU 渲染)"
      gpu_chip gpu_detail;
    section "CPU 处理器" m.cpu_percent;
    "  " ^ bar m.cpu_percent;
    Printf.sprintf "  %d 核心 · %s    Load: %.2f / %.2f / %.2f"
      m.cpu_cores model_short load1 load5 load15;
    section "RAM 内存占用" m.mem_percent;
    "  " ^ bar m.mem_percent;
    Printf.sprintf "  已用 %s / 共 %s    可用 %s"
      (format_bytes m.mem_used)
      (format_bytes m.mem_total)
      (format_bytes m.mem_free);
  ]
  @ (if m.swap_total > 0L then
       [
         Printf.sprintf "  Swap 交换空间  %s / %s (%d%%)"
           (format_bytes m.swap_used)
           (format_bytes m.swap_total)
           m.swap_percent;
       ]
     else [])
  @ [
      section
        (Printf.sprintf "Disk 磁盘使用 (%s)" m.disk_mount)
        m.disk_percent;
      "  " ^ bar m.disk_percent;
      Printf.sprintf "  已用 %s / 总 %s    剩余 %s"
        (format_bytes m.disk_used)
        (format_bytes m.disk_total)
        (format_bytes m.disk_free);
    ]

(* SystemMetrics JSON shape (shared type in cxu) plus
   gpu/fps extras the badge derives client-side. *)
let json_lines m =
  let load1, load5, load15 = m.load_avg in
  let num64 value = Json.Number (Int64.to_string value) in
  let json =
    Json.Object
      [
        ("timestamp", Json.Number (Printf.sprintf "%.0f" m.timestamp));
        ( "cpu",
          Json.Object
            [
              ("usagePercent", Json.Number (string_of_int m.cpu_percent));
              ("cores", Json.Number (string_of_int m.cpu_cores));
              ("model", Json.String m.cpu_model);
              ( "loadAvg",
                Json.Array
                  [
                    Json.Number (Printf.sprintf "%.2f" load1);
                    Json.Number (Printf.sprintf "%.2f" load5);
                    Json.Number (Printf.sprintf "%.2f" load15);
                  ] );
            ] );
        ( "memory",
          Json.Object
            [
              ("totalBytes", num64 m.mem_total);
              ("freeBytes", num64 m.mem_free);
              ("usedBytes", num64 m.mem_used);
              ("usagePercent", Json.Number (string_of_int m.mem_percent));
              ("swapTotalBytes", num64 m.swap_total);
              ("swapUsedBytes", num64 m.swap_used);
              ("swapUsagePercent", Json.Number (string_of_int m.swap_percent));
            ] );
        ( "disk",
          Json.Object
            [
              ("totalBytes", num64 m.disk_total);
              ("freeBytes", num64 m.disk_free);
              ("usedBytes", num64 m.disk_used);
              ("usagePercent", Json.Number (string_of_int m.disk_percent));
              ("mountPoint", Json.String m.disk_mount);
            ] );
        ( "host",
          Json.Object
            [
              ("hostname", Json.String m.hostname);
              ("platform", Json.String m.platform);
              ("arch", Json.String m.arch);
              ("uptimeSec", Json.Number (string_of_int m.uptime_sec));
            ] );
        ( "application",
          Json.Object
            [
              ( "cpuUsagePercent",
                Json.Number
                  (Printf.sprintf "%.1f" m.app_cpu_percent) );
              ("memoryBytes", num64 m.app_memory);
              ("processCount", Json.Number (string_of_int m.app_processes));
              ("includesCodexCli", Json.Bool m.app_includes_cli);
            ] );
        ( "gpu",
          match m.gpu with
          | Some vendor -> Json.String vendor
          | None -> Json.Null );
        ( "fps",
          match m.fps with
          | Some fps -> Json.Number (string_of_int fps)
          | None -> Json.Null );
      ]
  in
  [ Json.to_string json ]

let exec args =
  let json = List.mem "json" args in
  let refresh =
    List.mem "refresh" args || List.mem "force" args
  in
  let path =
    match
      List.find_opt
        (fun arg ->
          arg <> "json" && arg <> "refresh"
          && arg <> "force" && not (starts_with "fps=" arg))
        args
    with
    | Some path -> path
    | None -> "/"
  in
  let m = metrics ~path ~fps:(fps_of args) ~refresh in
  Ok (if json then json_lines m else panel_lines m)

(* CLI watch: badge line every [interval] seconds
   (cxu polls every 15s while visible/focused). *)
let watch ~interval ~count ~path =
  let rec loop remaining =
    if count > 0 && remaining <= 0 then ()
    else begin
      let m =
        metrics ~path ~fps:(fps_of []) ~refresh:true
      in
      print_endline (badge_line m);
      flush stdout;
      if count = 0 || remaining > 1 then
        Unix.sleepf interval;
      loop (remaining - 1)
    end
  in
  loop count
