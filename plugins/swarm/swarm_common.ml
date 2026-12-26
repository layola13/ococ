(* Swarm plugin server segment: pool / board / schedule /
   quota / workflow state and worker execution.
   Design: docs/SWARM-HOOKS.md. One plugin, one tool
   [swarm] (registered by server.ml, codemode=false); the
   /swarm TUI panel is a separate part reading the same
   state file. No swarm semantics in core; this module
   never touches the system prompt or tool descriptions
   of the host session (free-model gateway safe).

   State: ~/.config/opencode/swarm.json (config-dir rules
   match the other cxu-family plugins), overridable with
   OPENCODE_SWARM_STATE (alias SWARM_STATE) for tests.
   Worker logs live beside the state file in swarm-logs/
   (OPENCODE_SWARM_LOG_DIR overrides). State writes are
   atomic (tmp + rename) under an in-process mutex plus a
   cross-process lockf on swarm.json.lock, so the panel
   and the server cannot lose each other's updates. A
   corrupt state file is an explicit error, never silently
   overwritten. Unknown JSON fields (top level, config,
   worker, board, schedule) round-trip untouched so the
   panel part can carry its own fields.

   Workers are real child processes: [opencode run] in a
   dedicated git worktree (isolation), spawned via
   OPENCODE_BIN or PATH [opencode] (tests point
   OPENCODE_BIN at a mock script). pid / state / exit code
   / output tail are recorded in state; kill signals the
   worker process group; parallel is a wave join over
   terminal states. *)

exception Swarm_error of string

let fail fmt = Printf.ksprintf (fun msg -> raise (Swarm_error msg)) fmt

(* ---------- small helpers ---------- *)

let now_ms () = int_of_float (Unix.gettimeofday () *. 1000.0)

let env name =
  match Sys.getenv_opt name with
  | Some value when value <> "" -> Some value
  | _ -> None

let config_dir () =
  match env "OPENCODE_CONFIG_DIR" with
  | Some dir -> dir
  | None -> (
      match env "XDG_CONFIG_HOME" with
      | Some dir -> Filename.concat dir "opencode"
      | None ->
          if Sys.os_type = "Win32" then
            match env "APPDATA" with
            | Some dir -> Filename.concat dir "opencode"
            | None -> (
                match env "USERPROFILE" with
                | Some home ->
                    Filename.concat
                      (Filename.concat
                         (Filename.concat home "AppData")
                         "Roaming")
                      "opencode"
                | None -> (
                    match env "HOME" with
                    | Some home ->
                        Filename.concat
                          (Filename.concat home ".config")
                          "opencode"
                    | None -> ".config/opencode"))
          else
            match env "HOME" with
            | Some home ->
                Filename.concat
                  (Filename.concat home ".config")
                  "opencode"
            | None -> ".config/opencode")

let state_path () =
  match env "OPENCODE_SWARM_STATE" with
  | Some path -> path
  | None -> (
      match env "SWARM_STATE" with
      | Some path -> path
      | None -> Filename.concat (config_dir ()) "swarm.json")

let logs_dir () =
  match env "OPENCODE_SWARM_LOG_DIR" with
  | Some dir -> dir
  | None -> Filename.concat (Filename.dirname (state_path ())) "swarm-logs"

let rec mkdir_p dir =
  if dir <> "" && dir <> "." && not (Sys.file_exists dir) then begin
    mkdir_p (Filename.dirname dir);
    try Unix.mkdir dir 0o755
    with Unix.Unix_error (Unix.EEXIST, _, _) -> ()
  end

let read_file_opt path =
  try
    let ic = open_in_bin path in
    let buf = Buffer.create 4096 in
    let chunk = Bytes.create 8192 in
    let rec go () =
      match input ic chunk 0 8192 with
      | 0 -> ()
      | got ->
          Buffer.add_subbytes buf chunk 0 got;
          go ()
    in
    (try go ()
     with exn ->
       close_in_noerr ic;
       raise exn);
    close_in ic;
    Some (Buffer.contents buf)
  with _ -> None

(* Last [max_bytes] of [path], read by seeking to the tail:
   worker logs are append-only and unbounded during a run, so
   reading the whole file to return 4KB made refresh memory
   proportional to log size (128MiB log -> >500MiB RSS growth
   through Buffer doubling). Memory here is O(max_bytes). *)
let tail_of_file path max_bytes =
  if max_bytes <= 0 then ""
  else
    try
      let fd = Unix.openfile path [ Unix.O_RDONLY ] 0 in
      Fun.protect
        ~finally:(fun () -> try Unix.close fd with _ -> ())
        (fun () ->
          let size = (Unix.fstat fd).Unix.st_size in
          let want = min size max_bytes in
          if want <= 0 then ""
          else begin
            ignore (Unix.lseek fd (size - want) Unix.SEEK_SET);
            let buf = Bytes.create want in
            let rec fill offset =
              if offset >= want then offset
              else
                match Unix.read fd buf offset (want - offset) with
                | 0 -> offset (* truncated under us: return what we have *)
                | got -> fill (offset + got)
            in
            Bytes.sub_string buf 0 (fill 0)
          end)
    with _ -> ""

(* Worker log rotation, checked at spawn before appending:
   a log over the size cap rotates to <log>.1, shifting older
   copies up; copies beyond the keep count are dropped.
   Defaults: cap 4 MiB, keep 3 rotated copies (so at most
   ~16 MiB per worker name on disk). Overrides:
   OPENCODE_SWARM_LOG_MAX_BYTES, OPENCODE_SWARM_LOG_KEEP
   (keep 0 = delete the oversized log instead of rotating).
   A single run may exceed the cap while running; the tail
   read above stays bounded regardless, and the next spawn
   rotates. Renaming under a just-killed worker's still-open
   fd is safe: its late writes land in the rotated file. *)
let log_max_bytes () =
  match env "OPENCODE_SWARM_LOG_MAX_BYTES" with
  | Some text -> (
      match int_of_string_opt text with
      | Some value when value > 0 -> value
      | _ -> 4 * 1024 * 1024)
  | None -> 4 * 1024 * 1024

let log_keep () =
  match env "OPENCODE_SWARM_LOG_KEEP" with
  | Some text -> (
      match int_of_string_opt text with
      | Some value when value >= 0 -> value
      | _ -> 3)
  | None -> 3

let rotate_log_if_needed path =
  try
    let size = (Unix.stat path).Unix.st_size in
    if size > log_max_bytes () then begin
      let keep = log_keep () in
      if keep = 0 then Unix.unlink path
      else begin
        (try Unix.unlink (Printf.sprintf "%s.%d" path keep) with _ -> ());
        for index = keep - 1 downto 1 do
          try
            Unix.rename
              (Printf.sprintf "%s.%d" path index)
              (Printf.sprintf "%s.%d" path (index + 1))
          with _ -> ()
        done;
        Unix.rename path (path ^ ".1")
      end
    end
  with _ -> ()

(* ---------- JSON field access ---------- *)

let jstr name json =
  match Json.find name json with
  | Some (Json.String value) when value <> "" -> Some value
  | _ -> None

let jstr_any names json =
  List.find_map (fun name -> jstr name json) names

let jint name json =
  match Json.find name json with
  | Some value -> Json.as_int value
  | None -> None

(* Float field access: quota used/limit are USD amounts
   (1.25 / 1.00), so they must never go through [jint] --
   Json.as_int rejects non-integers, which read an
   exhausted 1.25 >= 1.00 as "no numbers" (audit P1). *)
let jfloat name json =
  match Json.find name json with
  | Some value -> Json.as_float value
  | None -> None

let jbool name json =
  match Json.find name json with
  | Some (Json.Bool value) -> Some value
  | _ -> None

let jobj name json =
  match Json.find name json with
  | Some (Json.Object _ as value) -> Some value
  | _ -> None

let jarr name json =
  match Json.find name json with
  | Some (Json.Array items) -> Some items
  | _ -> None

let num value = Json.Number (string_of_int value)
let str value = Json.String value
let opt_str = function Some value -> Json.String value | None -> Json.Null
let opt_num = function Some value -> num value | None -> Json.Null

let extras_of known = function
  | Json.Object fields ->
      List.filter (fun (key, _) -> not (List.mem key known)) fields
  | _ -> []

(* ---------- state types ---------- *)

type config = {
  mutable max_workers : int;
  mutable threads : int;
    (* concurrency cap: max simultaneously running workers.
       0 = unlimited (pool cap only). User-named 2026-12-26
       via /swarm-threads; range 0..64 so 32 is usable.
       Setting threads above maxWorkers raises maxWorkers to
       match, so the pool cap never blocks the concurrency
       the user asked for. *)
  mutable coordinator_model : string;
  mutable worker_model : string;
  mutable reviewer_model : string;
  mutable tier_cheap : string;
  mutable tier_standard : string;
  mutable tier_strong : string;
  mutable wakeup_interval_ms : int;
  config_extras : (string * Json.t) list;
}

type worker = {
  name : string;
  mutable role : string;
  mutable model : string;
  mutable model_rule : string;
    (* display string for the rule that fired; scheduling
       decisions must use [model_source], never this text
       (the panel used to write "explicit (panel)" here and
       the scheduler only recognised exact "explicit", so a
       panel-picked model was silently re-allocated away) *)
  mutable model_source : string;
    (* unified allocation source, JSON "modelSource":
       "explicit" (tool/dispatch model) | "panel" (picked in
       the /swarm panel) | "tier" (explicit cost tier) |
       "auto" (auto-tier / role default) | "" (none recorded).
       explicit/panel/tier assignments stick across runs. *)
  mutable tier : string;
  mutable task_kind : string;
  mutable agent : string;
  mutable state : string;
    (* creating | idle | running | done | error | killed | retired *)
  mutable pid : int option;
  mutable session_id : string;
  mutable worktree : string;
  mutable branch : string;
  mutable repo : string;
  mutable task : string;
  mutable output_tail : string;
  mutable exit_code : int option;
  mutable log_path : string;
  created_at : int;
  mutable updated_at : int;
  mutable started_at : int option;
  mutable finished_at : int option;
  mutable kill_requested : bool;
  mutable allocations : Json.t list;
  mutable isolation : string;
    (* worktree | worktree-auto-init | shared | degraded-shared (git unavailable) *)
  mutable land_status : string;
    (* "" | committed | landed | conflict | nothing-to-land *)
  mutable committed_sha : string;
  mutable landed_sha : string;
  mutable queued_order : int;
    (* FIFO order while state = "queued" (0 = not queued) *)
  mutable queued_input : Json.t;
    (* allocation/agent fields of the queued dispatch
       (model/tier/role/kind/taskKind/quota/agent), applied
       at queue time and kept until promotion so the run
       that finally spawns is the run that was asked for;
       Json.Null = not queued (or a pre-fix queued record) *)
  mutable coordinator_session_id : string;
    (* coordinator session this worker belongs to
       (coordinatorSessionID): set at create/dispatch from
       the tool/panel context sessionID, rebound when a new
       coordinator dispatches the worker. "" = legacy/unbound
       (pre-binding records, or no session context): shown
       only in the explicit global view, never as residue in
       a new conversation's panel (user 2026-12-26). *)
  mutable queued_parent_session_id : string;
    (* coordinator session that queued the dispatch;
       promotion must spawn under it, not under whoever
       happens to trigger the promotion *)
  mutable run_id : int;
    (* task run generation (taskRunId): bumped on every
       new dispatch (queued or immediate) so a late
       callback from the previous run -- worker-done
       event, auto-commit, land, spawn record -- can
       tell it is stale and must not touch the new run.
       0 = never dispatched (pre-fix records too). *)
  worker_extras : (string * Json.t) list;
}

type board_entry = {
  seq : int;
  channel : string;
  kind : string;
  text : string;
  from_ : string;
  to_ : string;
  task_id : string;
  claim_ref : string;
  meta : Json.t;
  board_created_at : int;
  board_extras : (string * Json.t) list;
}

type schedule = {
  id : string;
  mutable at_ms : int;
  mutable event : string;
  mutable channel : string;
  mutable fired : bool;
  schedule_created_at : int;
  schedule_extras : (string * Json.t) list;
}

type state = {
  config : config;
  mutable workers : worker list;
  mutable retired_names : string list;
  mutable board : board_entry list;
  mutable schedules : schedule list;
  mutable next_seq : int;
  mutable next_worker : int;
  mutable next_schedule : int;
  mutable last_quota : Json.t option;
  mutable quota_checked_at : int option;
  state_extras : (string * Json.t) list;
}

let default_config () =
  {
    max_workers =
      (match env "OPENCODE_SWARM_MAX_WORKERS" with
       | Some raw -> (
           match int_of_string_opt raw with
           | Some value when value > 0 -> value
           | _ -> 12)
       | None -> 12);
    threads =
      (match env "OPENCODE_SWARM_THREADS" with
       | Some raw -> (
           match int_of_string_opt raw with
           | Some value when value >= 0 && value <= 64 -> value
           | _ -> 0)
       | None -> 0);
    coordinator_model = "";
    worker_model = "";
    reviewer_model = "";
    tier_cheap = "";
    tier_standard = "";
    tier_strong = "";
    wakeup_interval_ms = 0;
    config_extras = [];
  }

let empty_state () =
  {
    config = default_config ();
    workers = [];
    retired_names = [];
    board = [];
    schedules = [];
    next_seq = 1;
    next_worker = 1;
    next_schedule = 1;
    last_quota = None;
    quota_checked_at = None;
    state_extras = [];
  }

let config_known =
  [
    "maxWorkers";
    "threads";
    "models";
    "tiers";
    "wakeupIntervalMs";
    "coordinatorModel";
    "workerModel";
    "reviewerModel";
  ]

let config_of_json json =
  let base = default_config () in
  let models = Option.value (jobj "models" json) ~default:(Json.Object []) in
  let tiers = Option.value (jobj "tiers" json) ~default:(Json.Object []) in
  let pick names sources fallback =
    match
      List.find_map (fun source -> jstr_any names source) sources
    with
    | Some value -> value
    | None -> fallback
  in
  {
    max_workers =
      (match jint "maxWorkers" json with
       | Some value when value > 0 -> value
       | _ -> base.max_workers);
    threads =
      (match jint "threads" json with
       | Some value when value >= 0 && value <= 64 -> value
       | _ -> base.threads);
    coordinator_model =
      pick [ "coordinator" ] [ models ] (pick [ "coordinatorModel" ] [ json ] "");
    worker_model =
      pick [ "worker" ] [ models ] (pick [ "workerModel" ] [ json ] "");
    reviewer_model =
      pick [ "reviewer" ] [ models ] (pick [ "reviewerModel" ] [ json ] "");
    tier_cheap = pick [ "cheap" ] [ tiers ] "";
    tier_standard = pick [ "standard" ] [ tiers ] "";
    tier_strong = pick [ "strong" ] [ tiers ] "";
    wakeup_interval_ms =
      Option.value (jint "wakeupIntervalMs" json) ~default:0;
    config_extras = extras_of config_known json;
  }

let config_to_json (cfg : config) =
  Json.Object
    ([
       ("maxWorkers", num cfg.max_workers);
       ("threads", num cfg.threads);
       ( "models",
         Json.Object
           [
             ("coordinator", str cfg.coordinator_model);
             ("worker", str cfg.worker_model);
             ("reviewer", str cfg.reviewer_model);
           ] );
       ( "tiers",
         Json.Object
           [
             ("cheap", str cfg.tier_cheap);
             ("standard", str cfg.tier_standard);
             ("strong", str cfg.tier_strong);
           ] );
       ("wakeupIntervalMs", num cfg.wakeup_interval_ms);
     ]
    @ cfg.config_extras)

(* Legacy state has no modelSource: derive it once from
   the old display rule so pre-fix assignments keep their
   meaning -- in particular "explicit (panel)" (written by
   the panel) is a fixed manual pick, exactly like
   "explicit". The derived value is written back on the
   next save, so the display string is only read here. *)
let model_source_of_rule = function
  | "" -> ""
  | "explicit" -> "explicit"
  | "explicit (panel)" -> "panel"
  | rule
    when String.length rule > 5 && String.sub rule 0 5 = "tier:" ->
      "tier"
  | _ -> "auto"

let worker_known =
  [
    "name";
    "role";
    "model";
    "modelRule";
    "modelSource";
    "tier";
    "taskKind";
    "agent";
    "state";
    "pid";
    "sessionID";
    "worktree";
    "branch";
    "repo";
    "task";
    "outputTail";
    "exitCode";
    "logPath";
    "createdAt";
    "updatedAt";
    "startedAt";
    "finishedAt";
    "allocations";
    "killRequested";
    "isolation";
    "landStatus";
    "committedSha";
    "landedSha";
    "queuedOrder";
    "queuedInput";
    "coordinatorSessionID";
    "queuedParentSessionID";
    "taskRunId";
  ]

let worker_of_json json =
  match jstr "name" json with
  | None -> None
  | Some name ->
      let text field =
        Option.value (jstr field json) ~default:""
      in
      Some
        {
          name;
          role = (match jstr "role" json with Some r -> r | None -> "worker");
          model = text "model";
          model_rule = text "modelRule";
          model_source =
            (match jstr "modelSource" json with
             | Some source -> source
             | None -> model_source_of_rule (text "modelRule"));
          tier = text "tier";
          task_kind = text "taskKind";
          agent = text "agent";
          state =
            (match jstr "state" json with Some s -> s | None -> "idle");
          pid = jint "pid" json;
          session_id = text "sessionID";
          worktree = text "worktree";
          branch = text "branch";
          repo = text "repo";
          task = text "task";
          output_tail = text "outputTail";
          exit_code = jint "exitCode" json;
          log_path = text "logPath";
          created_at = Option.value (jint "createdAt" json) ~default:0;
          updated_at = Option.value (jint "updatedAt" json) ~default:0;
          started_at = jint "startedAt" json;
          finished_at = jint "finishedAt" json;
          kill_requested =
            Option.value (jbool "killRequested" json) ~default:false;
          allocations = Option.value (jarr "allocations" json) ~default:[];
          isolation = text "isolation";
          land_status = text "landStatus";
          committed_sha = text "committedSha";
          landed_sha = text "landedSha";
          queued_order = Option.value (jint "queuedOrder" json) ~default:0;
          queued_input =
            (match Json.find "queuedInput" json with
             | Some value -> value
             | None -> Json.Null);
          coordinator_session_id =
            (match text "coordinatorSessionID" with
             | "" -> text "queuedParentSessionID"
             | id -> id);
          queued_parent_session_id = text "queuedParentSessionID";
          run_id = Option.value (jint "taskRunId" json) ~default:0;
          worker_extras = extras_of worker_known json;
        }

let worker_to_json (w : worker) =
  Json.Object
    ([
       ("name", str w.name);
       ("role", str w.role);
       ("model", str w.model);
       ("modelRule", str w.model_rule);
       ("modelSource", str w.model_source);
       ("tier", str w.tier);
       ("taskKind", str w.task_kind);
       ("agent", str w.agent);
       ("state", str w.state);
       ("pid", opt_num w.pid);
       ("sessionID", str w.session_id);
       ("worktree", str w.worktree);
       ("branch", str w.branch);
       ("repo", str w.repo);
       ("task", str w.task);
       ("outputTail", str w.output_tail);
       ("exitCode", opt_num w.exit_code);
       ("logPath", str w.log_path);
       ("createdAt", num w.created_at);
       ("updatedAt", num w.updated_at);
       ("startedAt", opt_num w.started_at);
       ("finishedAt", opt_num w.finished_at);
       ("killRequested", Json.Bool w.kill_requested);
       ("allocations", Json.Array w.allocations);
       ("isolation", str w.isolation);
       ("landStatus", str w.land_status);
       ("committedSha", str w.committed_sha);
       ("landedSha", str w.landed_sha);
       ("queuedOrder", num w.queued_order);
       ("queuedInput", w.queued_input);
       ("coordinatorSessionID", str w.coordinator_session_id);
       ("queuedParentSessionID", str w.queued_parent_session_id);
       ("taskRunId", num w.run_id);
     ]
    @ w.worker_extras)

let board_known =
  [
    "seq";
    "channel";
    "kind";
    "text";
    "from";
    "to";
    "taskId";
    "claimRef";
    "meta";
    "createdAt";
  ]

let board_of_json json =
  match jint "seq" json with
  | None -> None
  | Some seq ->
      let text field = Option.value (jstr field json) ~default:"" in
      Some
        {
          seq;
          channel =
            (match jstr "channel" json with
             | Some c -> c
             | None -> "swarm");
          kind = (match jstr "kind" json with Some k -> k | None -> "message");
          text = text "text";
          from_ = text "from";
          to_ = text "to";
          task_id = text "taskId";
          claim_ref = text "claimRef";
          meta =
            (match Json.find "meta" json with
             | Some value -> value
             | None -> Json.Null);
          board_created_at =
            Option.value (jint "createdAt" json) ~default:0;
          board_extras = extras_of board_known json;
        }

let board_to_json (entry : board_entry) =
  Json.Object
    ([
       ("seq", num entry.seq);
       ("channel", str entry.channel);
       ("kind", str entry.kind);
       ("text", str entry.text);
       ("from", str entry.from_);
       ("to", str entry.to_);
       ("taskId", str entry.task_id);
       ("claimRef", str entry.claim_ref);
       ("meta", entry.meta);
       ("createdAt", num entry.board_created_at);
     ]
    @ entry.board_extras)

let schedule_known = [ "id"; "atEpochMs"; "event"; "channel"; "fired"; "createdAt" ]

let schedule_of_json json =
  match (jstr "id" json, jint "atEpochMs" json) with
  | Some id, Some at_ms ->
      Some
        {
          id;
          at_ms;
          event = Option.value (jstr "event" json) ~default:"";
          channel =
            (match jstr "channel" json with
             | Some c -> c
             | None -> "swarm");
          fired = Option.value (jbool "fired" json) ~default:false;
          schedule_created_at =
            Option.value (jint "createdAt" json) ~default:0;
          schedule_extras = extras_of schedule_known json;
        }
  | _ -> None

let schedule_to_json (sched : schedule) =
  Json.Object
    ([
       ("id", str sched.id);
       ("atEpochMs", num sched.at_ms);
       ("event", str sched.event);
       ("channel", str sched.channel);
       ("fired", Json.Bool sched.fired);
       ("createdAt", num sched.schedule_created_at);
     ]
    @ sched.schedule_extras)

let state_known =
  [
    "version";
    "config";
    "workers";
    "retiredNames";
    "board";
    "schedules";
    "nextSeq";
    "nextWorker";
    "nextSchedule";
    "lastQuota";
    "quotaCheckedAt";
  ]

let state_of_json json =
  let workers =
    Option.value (jarr "workers" json) ~default:[]
    |> List.filter_map worker_of_json
  in
  let board =
    Option.value (jarr "board" json) ~default:[]
    |> List.filter_map board_of_json
  in
  let max_seq =
    List.fold_left (fun acc entry -> max acc entry.seq) 0 board
  in
  {
    config =
      config_of_json
        (Option.value (jobj "config" json) ~default:(Json.Object []));
    workers;
    retired_names =
      (Option.value (jarr "retiredNames" json) ~default:[]
      |> List.filter_map Json.as_string);
    board;
    schedules =
      Option.value (jarr "schedules" json) ~default:[]
      |> List.filter_map schedule_of_json;
    next_seq =
      max (max_seq + 1)
        (Option.value (jint "nextSeq" json) ~default:1);
    next_worker =
      max 1 (Option.value (jint "nextWorker" json) ~default:1);
    next_schedule =
      max 1 (Option.value (jint "nextSchedule" json) ~default:1);
    last_quota = Json.find "lastQuota" json;
    quota_checked_at = jint "quotaCheckedAt" json;
    state_extras = extras_of state_known json;
  }

let state_to_json (st : state) =
  Json.Object
    ([
       ("version", num 1);
       ("config", config_to_json st.config);
       ("workers", Json.Array (List.map worker_to_json st.workers));
       ( "retiredNames",
         Json.Array (List.map (fun name -> Json.String name) st.retired_names)
       );
       ("board", Json.Array (List.map board_to_json st.board));
       ("schedules", Json.Array (List.map schedule_to_json st.schedules));
       ("nextSeq", num st.next_seq);
       ("nextWorker", num st.next_worker);
       ("nextSchedule", num st.next_schedule);
       ( "lastQuota",
         match st.last_quota with Some value -> value | None -> Json.Null );
       ("quotaCheckedAt", opt_num st.quota_checked_at);
     ]
    @ st.state_extras)

let load_state () =
  let path = state_path () in
  match read_file_opt path with
  | None ->
      if Sys.file_exists path then
        fail "swarm: cannot read state file %s" path
      else empty_state ()
  | Some text -> (
      if String.trim text = "" then empty_state ()
      else
        match Json.parse text with
        | Ok (Json.Object _ as json) -> state_of_json json
        | Ok _ ->
            fail
              "swarm: state file %s is not a JSON object; refusing to \
               overwrite it"
              path
        | Error error ->
            fail
              "swarm: state file %s is corrupt (%s); refusing to \
               overwrite it"
              path (Json.error_to_string error))

let save_state st =
  let path = state_path () in
  mkdir_p (Filename.dirname path);
  let tmp =
    Printf.sprintf "%s.tmp.%d" path (Unix.getpid ())
  in
  try
    let oc = open_out_bin tmp in
    output_string oc (Json.to_string_pretty (state_to_json st));
    output_string oc "\n";
    close_out oc;
    Unix.rename tmp path
  with exn ->
    (try Sys.remove tmp with _ -> ());
    fail "swarm: cannot save state %s: %s" path (Printexc.to_string exn)

(* Short load-modify-save transaction. Long work (git,
   spawn, waiting) happens outside; only state mutation
   happens inside. [f] returns (result, dirty). *)
let state_mutex = Mutex.create ()

let with_state f =
  Mutex.lock state_mutex;
  (* The cross-process lock is not optional: if the lock
     file cannot be opened/locked, fail before touching
     state instead of degrading to an unlocked
     load-modify-save that can lose the panel's (or
     another server's) updates (audit P1-2). *)
  let lock_result =
    try
      mkdir_p (Filename.dirname (state_path ()));
      let fd =
        Unix.openfile (state_path () ^ ".lock")
          [ Unix.O_CREAT; Unix.O_RDWR ]
          0o644
      in
      (try Unix.lockf fd Unix.F_LOCK 0
       with exn ->
         (try Unix.close fd with _ -> ());
         raise exn);
      Ok fd
    with exn ->
      Error
        (Printf.sprintf
           "swarm: cannot lock state file %s.lock (%s); refusing             to read/write state unlocked"
           (state_path ()) (Printexc.to_string exn))
  in
  match lock_result with
  | Error message ->
      Mutex.unlock state_mutex;
      Error message
  | Ok lock_fd ->
      let release () =
        (* NB: [try .. with _ -> (); next] parses [next] into
           the handler, so close must be sequenced outside
           the try or the lock fd leaks per transaction
           (audit 2026-12-26: +3 FD per pool.list). *)
        (try Unix.lockf lock_fd Unix.F_ULOCK 0 with _ -> ());
        (try Unix.close lock_fd with _ -> ());
        Mutex.unlock state_mutex
      in
      (try
         let st = load_state () in
         let result, dirty = f st in
         if dirty then save_state st;
         release ();
         Ok result
       with
       | Swarm_error message ->
           release ();
           Error message
       | exn ->
           release ();
           Error ("swarm: " ^ Printexc.to_string exn))

let transact f =
  match with_state f with
  | Ok result -> result
  | Error message -> raise (Swarm_error message)

let find_worker st name =
  List.find_opt (fun (w : worker) -> w.name = name) st.workers

let active_count st =
  List.length
    (List.filter (fun (w : worker) -> w.state <> "retired") st.workers)

let touch (w : worker) = w.updated_at <- now_ms ()

let append_board st ~channel ~kind ~text ~from_ ~to_ ~task_id ~claim_ref
    ~meta =
  let entry =
    {
      seq = st.next_seq;
      channel;
      kind;
      text;
      from_;
      to_;
      task_id;
      claim_ref;
      meta;
      board_created_at = now_ms ();
      board_extras = [];
    }
  in
  st.next_seq <- st.next_seq + 1;
  (* Bounded board: the whole state file is rewritten on
     every post, so an unbounded board makes board.post /
     board.list slower forever. Keep the newest 2000
     entries; seq stays monotonic across the trim. *)
  let board = st.board @ [ entry ] in
  let len = List.length board in
  st.board <-
    (if len <= 2000 then board
     else List.filteri (fun index _ -> index >= len - 2000) board);
  entry

(* ---------- model allocation (explicit rules, no black box) ---------- *)

(* Rules, in order (also returned by config/status so the
   panel can show exactly which rule fired):
   1. explicit per-worker/task model        -> "explicit"
   2. explicit cost tier with a configured
      tier model                             -> "tier:<tier>"
      (explicit tier unconfigured falls through
       to the role default, rule says so)
   3. automatic tier suggestion, ONLY when
      the quota of the tier model's own provider
      is known "ok" (per-provider, never a blanket
      aggregate over all providers): test/lint/
      format/rename/simple keywords -> cheap tier,
      complex/architecture/refactor/security
      keywords -> strong tier, when that tier
      model is configured                    -> "auto-tier:<tier>"
      Quota unknown/exhausted for that provider
      never auto-upgrades: the role default is used.
   4. task kind -> role model: plan ->
      coordinator, review -> reviewer,
      code/test -> worker. Kind is explicit
      when given, else keyword-inferred from
      the task text (review > test > plan >
      code), else derived from the role.
      Empty role model = opencode default
      (no --model passed), rule says so. *)
let allocation_rules =
  [
    "1. explicit per-worker/task model wins (rule: explicit, \
     modelSource: explicit; a model picked in the panel records \
     modelSource: panel and sticks the same way)";
    "2. explicit cost tier cheap/standard/strong maps to the configured \
     tier model (rule: tier:<tier>, modelSource: tier); unconfigured \
     tier falls back to the role default";
    "3. automatic tier suggestion only when the quota of the tier \
     model's own provider is known ok: \
     test/lint/format/rename/simple -> cheap, \
     complex/architecture/refactor/security -> strong (rule: \
     auto-tier:<tier>); that provider's quota unknown or exhausted \
     uses the role default, never an auto-upgrade";
    "4. task kind maps to role model: plan->coordinator, \
     review->reviewer, code/test->worker (rule: \
     kind:<kind>->role:<role>); kind is explicit, else \
     keyword-inferred (review > test > plan > code), else from role";
    "empty configured model = opencode default (no --model flag)";
  ]

let allocation_rules_json =
  Json.Array (List.map (fun rule -> Json.String rule) allocation_rules)

let lowercase = String.lowercase_ascii

let contains haystack needle =
  let hay = lowercase haystack in
  let needle = lowercase needle in
  let hay_len = String.length hay in
  let needle_len = String.length needle in
  if needle_len = 0 then true
  else if needle_len > hay_len then false
  else
    let rec go index =
      if index + needle_len > hay_len then false
      else if String.sub hay index needle_len = needle then true
      else go (index + 1)
    in
    go 0

let any_keyword text keywords =
  List.exists (fun keyword -> contains text keyword) keywords

let review_keywords =
  [ "review"; "audit"; "审查"; "评审"; "复查"; "code review" ]

let test_keywords =
  [ "test"; "测试"; "lint"; "format"; "格式化"; "rename"; "重命名" ]

let plan_keywords =
  [
    "plan";
    "design";
    "architect";
    "规划";
    "设计";
    "方案";
    "拆解";
  ]

let cheap_keywords =
  [ "test"; "lint"; "format"; "rename"; "simple"; "测试"; "格式化"; "简单" ]

let strong_keywords =
  [
    "complex";
    "architecture";
    "refactor";
    "security";
    "复杂";
    "架构";
    "重构";
    "安全";
  ]

let normalize_role = function
  | Some ("coordinator" | "worker" | "reviewer" as role) -> Some role
  | Some other ->
      fail
        "swarm: unknown role %S (expected coordinator, worker or reviewer)"
        other
  | None -> None

let normalize_kind = function
  | Some ("plan" | "review" | "code" | "test" as kind) -> Some kind
  | Some other ->
      fail
        "swarm: unknown task kind %S (expected plan, review, code or test)"
        other
  | None -> None

let normalize_tier = function
  | Some ("cheap" | "standard" | "strong" as tier) -> Some tier
  | Some other ->
      fail
        "swarm: unknown cost tier %S (expected cheap, standard or strong)"
        other
  | None -> None

let role_model (cfg : config) = function
  | "coordinator" -> cfg.coordinator_model
  | "reviewer" -> cfg.reviewer_model
  | _ -> cfg.worker_model

let tier_model (cfg : config) = function
  | "cheap" -> cfg.tier_cheap
  | "standard" -> cfg.tier_standard
  | "strong" -> cfg.tier_strong
  | _ -> ""

type allocation = {
  alloc_model : string;
  alloc_rule : string;
  alloc_source : string;
    (* explicit | panel | tier | auto -- see worker.model_source *)
  alloc_role : string;
  alloc_kind : string;
  alloc_tier : string;
  alloc_quota : string;
    (* quota status of the relevant model's provider:
       the auto-tier target when one was considered, else
       the chosen model's provider *)
}

(* [quota_for_model] answers the quota status for one
   model's provider ("ok" | "unknown" | "exhausted"); it
   is consulted per target model, never as one blanket
   aggregate across providers (audit P1). *)
let allocate (cfg : config) ~explicit_model ~tier ~role ~kind ~task_text
    ~quota_for_model =
  let quota_of model =
    match quota_for_model model with
    | "ok" | "unknown" | "exhausted" as value -> value
    | other ->
        fail
          "swarm: unknown quota state %S (expected ok, unknown or \
           exhausted)"
          other
  in
  let inferred_kind =
    if any_keyword task_text review_keywords then Some "review"
    else if any_keyword task_text test_keywords then Some "test"
    else if any_keyword task_text plan_keywords then Some "plan"
    else if String.trim task_text <> "" then Some "code"
    else None
  in
  let kind =
    match kind with
    | Some kind -> kind
    | None -> (
        match inferred_kind with
        | Some kind -> kind
        | None -> (
            match role with
            | Some "coordinator" -> "plan"
            | Some "reviewer" -> "review"
            | _ -> "code"))
  in
  let role =
    match role with
    | Some role -> role
    | None -> (
        match kind with
        | "plan" -> "coordinator"
        | "review" -> "reviewer"
        | _ -> "worker")
  in
  let role_default_rule prefix =
    let base =
      Printf.sprintf "%skind:%s->role:%s" prefix kind role
    in
    if role_model cfg role = "" then base ^ " (opencode default)"
    else base
  in
  let quota_prefix = function
    | "unknown" -> "quota-unknown:role-default:"
    | "exhausted" -> "quota-exhausted:role-default:"
    | _ -> ""
  in
  let model, rule, source, tier_used, quota =
    match explicit_model with
    | Some model ->
        ( model,
          "explicit",
          "explicit",
          Option.value tier ~default:"",
          quota_of model )
    | None -> (
        match tier with
        | Some tier when tier_model cfg tier <> "" ->
            let model = tier_model cfg tier in
            (model, "tier:" ^ tier, "tier", tier, quota_of model)
        | Some tier ->
            let model = role_model cfg role in
            ( model,
              role_default_rule
                (Printf.sprintf "tier:%s-unconfigured:" tier),
              "tier",
              tier,
              quota_of model )
        | None ->
            let auto_tier =
              if any_keyword task_text strong_keywords then Some "strong"
              else if any_keyword task_text cheap_keywords then
                Some "cheap"
              else None
            in
            match auto_tier with
            | Some tier when tier_model cfg tier <> "" ->
                (* Judge the quota of the model we would
                   upgrade TO, by its own provider only. *)
                let target = tier_model cfg tier in
                let quota = quota_of target in
                if quota = "ok" then
                  (target, "auto-tier:" ^ tier, "auto", tier, quota)
                else
                  ( role_model cfg role,
                    role_default_rule (quota_prefix quota),
                    "auto",
                    "",
                    quota )
            | _ ->
                let model = role_model cfg role in
                let quota = quota_of model in
                ( model,
                  role_default_rule (quota_prefix quota),
                  "auto",
                  "",
                  quota ))
  in
  {
    alloc_model = model;
    alloc_rule = rule;
    alloc_source = source;
    alloc_role = role;
    alloc_kind = kind;
    alloc_tier = tier_used;
    alloc_quota = quota;
  }

let allocation_json (alloc : allocation) =
  Json.Object
    [
      ("model", str alloc.alloc_model);
      ("modelRule", str alloc.alloc_rule);
      (* "rule" alias: the panel history reader and older
         panel-written entries use this key *)
      ("rule", str alloc.alloc_rule);
      ("modelSource", str alloc.alloc_source);
      ("role", str alloc.alloc_role);
      ("taskKind", str alloc.alloc_kind);
      ("tier", str alloc.alloc_tier);
      ("quota", str alloc.alloc_quota);
      ("at", num (now_ms ()));
    ]

let apply_allocation (w : worker) (alloc : allocation) =
  w.role <- alloc.alloc_role;
  w.model <- alloc.alloc_model;
  w.model_rule <- alloc.alloc_rule;
  w.model_source <- alloc.alloc_source;
  w.tier <- alloc.alloc_tier;
  w.task_kind <- alloc.alloc_kind;
  w.allocations <- w.allocations @ [ allocation_json alloc ];
  touch w

(* ---------- subprocess / git ---------- *)

(* Run to completion capturing combined output (tail-capped).
   No shell: argv is exact. *)
let run_capture prog args =
  let read_fd, write_fd = Unix.pipe () in
  try
    Unix.set_close_on_exec read_fd;
    let pid =
      try
        Unix.create_process prog (Array.of_list (prog :: args)) Unix.stdin
          write_fd write_fd
      with exn ->
        (try Unix.close write_fd with _ -> ());
        raise exn
    in
    Unix.close write_fd;
    let buf = Buffer.create 4096 in
    let chunk = Bytes.create 8192 in
    let rec drain () =
      match Unix.read read_fd chunk 0 8192 with
      | 0 -> ()
      | got ->
          Buffer.add_subbytes buf chunk 0 got;
          if Buffer.length buf > 262144 then begin
            let text = Buffer.contents buf in
            Buffer.clear buf;
            Buffer.add_string buf
              (String.sub text (String.length text - 65536) 65536)
          end;
          drain ()
      | exception Unix.Unix_error (Unix.EINTR, _, _) -> drain ()
    in
    drain ();
    Unix.close read_fd;
    let _, status = Unix.waitpid [] pid in
    let code =
      match status with
      | Unix.WEXITED code -> code
      | Unix.WSIGNALED signal -> 128 + signal
      | Unix.WSTOPPED signal -> 128 + signal
    in
    (code, String.trim (Buffer.contents buf))
  with Unix.Unix_error (error, _, _) ->
    (try Unix.close read_fd with _ -> ());
    (127, Printf.sprintf "%s: %s" prog (Unix.error_message error))

let git_bin () = Option.value (env "GIT_BIN") ~default:"git"

let git_toplevel dir =
  let code, output =
    run_capture (git_bin ()) [ "-C"; dir; "rev-parse"; "--show-toplevel" ]
  in
  if code = 0 && output <> "" then Ok output
  else
    Error
      (Printf.sprintf
         "swarm: %s is not inside a git repository (git rev-parse \
          failed: %s); worktree isolation needs a git repo, or pass \
          worktree:false to run in the directory directly"
         dir
         (if output = "" then "no output" else output))

(* Auto git init (user 2026-12-26): a non-git directory is
   turned into a git repo so workers get real worktree
   isolation; only a system without git degrades to
   degraded-shared. Semantics, explicit:
   - [git init -b main] in the directory itself (fallback
     plain [git init] on old git);
   - a default .gitignore is created ONLY if absent
     (.env*, node_modules, .DS_Store, __pycache__, .venv),
     so secrets are not swept into the initial commit;
   - an initial commit includes the existing files
     (respecting .gitignore) so worker worktrees actually
     contain the project and nothing is lost; empty dirs
     get an --allow-empty initial commit (worktree add
     needs a HEAD). Identity is pinned swarm@localhost
     for this commit only, hooks bypassed (--no-verify)
     so a fresh repo cannot wedge the wave;
   - an existing repo with no commits yet (unborn HEAD)
     gets the same initial commit;
   - auto-init is refused for the filesystem root and the
     user's HOME itself (committing all of HOME would be
     destructive); those degrade / error explicitly.
   Serialized by a mutex: a 5-worker wave racing to init
   the same directory inits once. *)
let git_available () =
  let bin = git_bin () in
  let executable path =
    try
      Unix.access path [ Unix.X_OK ];
      true
    with _ -> false
  in
  if contains bin "/" || contains bin "\\" then executable bin
  else
    match env "PATH" with
    | None -> false
    | Some path ->
        String.split_on_char
          (if Sys.os_type = "Win32" then ';' else ':')
          path
        |> List.exists (fun dir ->
               executable (Filename.concat dir bin)
               || executable (Filename.concat dir (bin ^ ".exe")))

let git_init_mutex = Mutex.create ()

let default_gitignore =
  "# created by swarm auto git init\n\
   .env\n\
   .env.*\n\
   !.env.example\n\
   *.pem\n\
   *.key\n\
   *.p12\n\
   *.pfx\n\
   id_rsa*\n\
   id_dsa*\n\
   id_ecdsa*\n\
   id_ed25519*\n\
   !*.pub\n\
   credentials*\n\
   .git-credentials\n\
   .netrc\n\
   .ssh/\n\
   .aws/\n\
   .gnupg/\n\
   node_modules/\n\
   .DS_Store\n\
   __pycache__/\n\
   *.pyc\n\
   .venv/\n"

(* Canonical form for the root/HOME auto-init guard:
   realpath when the path exists (resolves symlinks,
   ".", "..", trailing slash), lexical normalization
   otherwise. Comparing the raw spelling let "HOME/",
   "HOME/.", "HOME/sub/.." and a symlink to HOME sail
   past the guard and auto-init all of HOME (audit
   P1-1). *)
let canonical_path path =
  let absolute =
    if Filename.is_relative path then Filename.concat (Sys.getcwd ()) path
    else path
  in
  match (try Some (Unix.realpath absolute) with _ -> None) with
  | Some real -> real
  | None ->
      let path =
        if Sys.os_type = "Win32" then
          String.map (fun c -> if c = '\\' then '/' else c) absolute
        else absolute
      in
      let parts =
        List.fold_left
          (fun acc part ->
            match part with
            | "" | "." -> acc
            | ".." -> (match acc with [] -> [] | _ :: rest -> rest)
            | part -> part :: acc)
          [] (String.split_on_char '/' path)
        |> List.rev
      in
      "/" ^ String.concat "/" parts

let is_root_or_home dir =
  let canonical = canonical_path dir in
  canonical = "/" || canonical = Filename.dir_sep
  ||
  match
    match env "HOME" with
    | Some home -> Some home
    | None -> env "USERPROFILE"
  with
  | Some home -> canonical = canonical_path home
  | None -> false

(* Files an auto-commit must never sweep in, whatever
   .gitignore says (an existing .gitignore that does not
   ignore them was enough to commit .env/id_rsa into the
   auto initial commit, audit P1-1). Public keys and
   .env templates are fine. *)
let sensitive_path rel =
  let parts =
    String.split_on_char '/' rel
    |> List.map lowercase
    |> List.filter (fun part -> part <> "")
  in
  let base = match List.rev parts with [] -> "" | base :: _ -> base in
  let starts prefix =
    String.length base >= String.length prefix
    && String.sub base 0 (String.length prefix) = prefix
  in
  let ends suffix =
    String.length base >= String.length suffix
    && String.sub base
         (String.length base - String.length suffix)
         (String.length suffix)
       = suffix
  in
  List.exists (fun part -> List.mem part [ ".ssh"; ".aws"; ".gnupg" ]) parts
  || base = ".netrc" || base = ".git-credentials"
  || (starts ".env"
      && not
           (List.mem base
              [ ".env.example"; ".env.sample"; ".env.template"; ".env.dist" ]))
  || List.exists ends [ ".pem"; ".key"; ".p12"; ".pfx"; ".ppk"; ".keystore" ]
  || ((starts "id_rsa" || starts "id_dsa" || starts "id_ecdsa"
       || starts "id_ed25519")
      && not (ends ".pub"))
  || starts "credentials"

(* Sensitive files currently staged in [dir]. The full
   staged list is tail-capped by run_capture, so a huge
   index falls back to a pathspec query (small output)
   rather than letting a secret hide past the cap. *)
let staged_sensitive dir =
  let split_z output =
    String.split_on_char '\000' output
    |> List.map String.trim
    |> List.filter (fun name -> name <> "")
  in
  let code, output =
    run_capture (git_bin ())
      [ "-C"; dir; "diff"; "--cached"; "--name-only"; "-z" ]
  in
  if code <> 0 then
    fail "swarm: git diff --cached failed in %s: %s" dir output;
  if String.length output < 60000 then
    List.filter sensitive_path (split_z output)
  else
    let patterns =
      [
        ":(glob)**/.env";
        ":(glob)**/.env.*";
        ":(glob)**/*.pem";
        ":(glob)**/*.key";
        ":(glob)**/*.p12";
        ":(glob)**/*.pfx";
        ":(glob)**/*.ppk";
        ":(glob)**/*.keystore";
        ":(glob)**/id_rsa*";
        ":(glob)**/id_dsa*";
        ":(glob)**/id_ecdsa*";
        ":(glob)**/id_ed25519*";
        ":(glob)**/credentials*";
        ":(glob)**/.netrc";
        ":(glob)**/.git-credentials";
        ":(glob).ssh/**";
        ":(glob)**/.ssh/**";
        ":(glob).aws/**";
        ":(glob)**/.aws/**";
        ":(glob).gnupg/**";
        ":(glob)**/.gnupg/**";
      ]
    in
    let code, output =
      run_capture (git_bin ())
        ([ "-C"; dir; "diff"; "--cached"; "--name-only"; "-z"; "--" ]
        @ patterns)
    in
    if code <> 0 then
      fail "swarm: git diff --cached failed in %s: %s" dir output;
    List.filter sensitive_path (split_z output)

(* Refuse an auto-commit that would include sensitive
   files: unstage them (worktree untouched) and say
   exactly which, so the user can gitignore/remove them
   and retry. Never silently commit, never silently
   drop them from an otherwise-successful commit. *)
let refuse_staged_sensitive dir =
  match staged_sensitive dir with
  | [] -> ()
  | files ->
      ignore
        (run_capture (git_bin ())
           ([ "-C"; dir; "reset"; "-q"; "--" ] @ files));
      fail
        "swarm: refusing to auto-commit sensitive file(s) in %s: %s          (unstaged, left in place; add them to .gitignore or remove          them, then retry)"
        dir (String.concat ", " files)

let swarm_initial_commit dir =
  let gitignore = Filename.concat dir ".gitignore" in
  if not (Sys.file_exists gitignore) then begin
    let oc = open_out_bin gitignore in
    output_string oc default_gitignore;
    close_out oc
  end;
  let code, output = run_capture (git_bin ()) [ "-C"; dir; "add"; "-A" ] in
  if code <> 0 then
    fail "swarm: auto git init: git add failed in %s: %s" dir output;
  refuse_staged_sensitive dir;
  let code, output =
    run_capture (git_bin ())
      [
        "-C";
        dir;
        "-c";
        "user.name=swarm";
        "-c";
        "user.email=swarm@localhost";
        "commit";
        "--no-verify";
        "--allow-empty";
        "-m";
        "swarm: initial commit (auto git init)";
      ]
  in
  if code <> 0 then
    fail "swarm: auto git init: initial commit failed in %s: %s" dir output

let ensure_git_repo dir =
  if not (git_available ()) then
    Error
      (Printf.sprintf
         "swarm: git not found on this system (looked for %S); \
          worktree isolation needs git, or pass worktree:false to run \
          in the directory directly"
         (git_bin ()))
  else begin
    Mutex.lock git_init_mutex;
    Fun.protect
      ~finally:(fun () -> Mutex.unlock git_init_mutex)
      (fun () ->
        try
          mkdir_p dir;
          if not (Sys.is_directory dir) then
            Error (Printf.sprintf "swarm: %s is not a directory" dir)
          else
            (* canonical root/HOME check guards the two
               auto-commit paths below (fresh init and
               unborn-HEAD initial commit): trailing
               slash, ".", ".." and symlinks to HOME/root
               must not bypass it. An existing repo with
               a HEAD needs no auto-init and is fine. *)
            match git_toplevel dir with
            | Ok repo ->
                let code, _ =
                  run_capture (git_bin ())
                    [ "-C"; repo; "rev-parse"; "--verify"; "-q"; "HEAD" ]
                in
                if code = 0 then Ok (repo, false)
                else if is_root_or_home repo then
                  Error
                    (Printf.sprintf
                       "swarm: refusing to auto git init %s (root/HOME); \
                        pass a project directory or worktree:false"
                       (canonical_path repo))
                else begin
                  swarm_initial_commit repo;
                  Ok (repo, true)
                end
            | Error _ ->
                if is_root_or_home dir then
                  Error
                    (Printf.sprintf
                       "swarm: refusing to auto git init %s (root/HOME); \
                        pass a project directory or worktree:false"
                       (canonical_path dir))
                else begin
                  let code, output =
                    run_capture (git_bin ()) [ "init"; "-b"; "main"; dir ]
                  in
                  let code, output =
                    if code <> 0 then
                      run_capture (git_bin ()) [ "init"; dir ]
                    else (code, output)
                  in
                  if code <> 0 then
                    Error
                      (Printf.sprintf
                         "swarm: auto git init failed in %s: %s" dir output)
                  else begin
                    swarm_initial_commit dir;
                    match git_toplevel dir with
                    | Ok repo -> Ok (repo, true)
                    | Error message -> Error message
                  end
                end
        with Swarm_error message -> Error message)
  end

let validate_name name =
  let valid_char c =
    (c >= 'a' && c <= 'z')
    || (c >= 'A' && c <= 'Z')
    || (c >= '0' && c <= '9')
    || c = '-' || c = '_' || c = '.'
  in
  if
    name = "" || name = "." || name = ".."
    || not (String.for_all valid_char name)
  then
    fail
      "swarm: invalid worker name %S (allowed: letters, digits, '-', \
       '_', '.')"
      name

let resolve_dir input context =
  match
    jstr_any [ "repo"; "directory"; "workspace"; "cwd" ] input
  with
  | Some dir -> dir
  | None -> (
      match jstr "directory" context with
      | Some dir -> dir
      | None -> Sys.getcwd ())

let opencode_bin () = Option.value (env "OPENCODE_BIN") ~default:"opencode"

let find_in_path prog =
  match env "PATH" with
  | None -> None
  | Some path ->
      String.split_on_char ':' path
      |> List.find_map (fun dir ->
             let candidate = Filename.concat dir prog in
             try
               Unix.access candidate [ Unix.X_OK ];
               Some candidate
             with _ -> None)

(* Spawn [opencode run] in the worker worktree. A tiny sh
   wrapper does the chdir (create_process has no cwd) and
   execs the real binary, so the recorded pid IS the
   worker. setsid (when available) puts it in its own
   process group so kill reaches its children too.
   OPENCODE_BIN may be a mock script in tests; it receives
   exactly the argv a real opencode would. *)
let spawn_worker ~name ~worktree ~log_path ~model ~agent ~prompt =
  mkdir_p (Filename.dirname log_path);
  rotate_log_if_needed log_path;
  let bin = opencode_bin () in
  let args =
    [ "run" ]
    @ (if model <> "" then [ "--model"; model ] else [])
    @ (if agent <> "" then [ "--agent"; agent ] else [])
    @ [ "--title"; "swarm-" ^ name; prompt ]
  in
  let environment =
    Unix.environment ()
    |> Array.to_list
    |> List.filter (fun entry ->
           not
             (contains entry "OPENCODE_SWARM_WORKER="
             && String.length entry >= 22
             && String.sub entry 0 22 = "OPENCODE_SWARM_WORKER="))
    |> fun entries ->
    Array.of_list
      (entries
      @ [
          "OPENCODE_SWARM_WORKER=" ^ name;
          "OPENCODE_SWARM_STATE=" ^ state_path ();
        ])
  in
  let log_fd =
    Unix.openfile log_path
      [ Unix.O_CREAT; Unix.O_WRONLY; Unix.O_APPEND ]
      0o644
  in
  let null_fd = Unix.openfile "/dev/null" [ Unix.O_RDONLY ] 0 in
  let script = "cd \"$1\" || exit 127; shift; exec \"$@\"" in
  let prog, argv =
    if Sys.file_exists "/bin/sh" then
      match find_in_path "setsid" with
      | Some setsid ->
          ( setsid,
            Array.of_list
              ([ setsid; "/bin/sh"; "-c"; script; "swarm-worker"; worktree; bin ]
              @ args) )
      | None ->
          ( "/bin/sh",
            Array.of_list
              ([ "/bin/sh"; "-c"; script; "swarm-worker"; worktree; bin ]
              @ args) )
    else (bin, Array.of_list (bin :: args))
  in
  let pid =
    try
      Unix.create_process_env prog argv environment null_fd log_fd log_fd
    with exn ->
      (try Unix.close log_fd with _ -> ());
      (try Unix.close null_fd with _ -> ());
      fail "swarm: cannot spawn worker %s (%s %s): %s" name bin
        (String.concat " " args)
        (Printexc.to_string exn)
  in
  Unix.close log_fd;
  Unix.close null_fd;
  pid

(* Refresh one worker from its pid/log. Returns true when
   state changed. Only the parent process can waitpid;
   from any other process a finished-but-unreaped worker
   still answers kill(pid,0) and reads as running until
   the server reaps it (the server scheduler does). *)
let host_session_enabled () =
  env "OPENCODE_SWARM_HOST_SESSION" <> Some "0"

(* call_host reads the plugin stdin: only the main loop (tool
   call) may use it. The scheduler thread refreshes pid
   workers only; host-session workers refresh on the next
   tool call / panel read through handle. *)
let host_calls_allowed = ref false

(* Board subscription: established at plugin load (inside the
   load request, where the host services reverse RPCs) so
   worker-done events arrive event-driven from the start --
   subscribing lazily on the first tool call meant a plugin
   restart with running workers missed completions until the
   coordinator happened to call again. Latched only on host
   success so a transient failure retries on the next tool
   call instead of silently never subscribing. *)
let board_subscribed = ref false

let ensure_board_subscription () =
  if not !board_subscribed then
    match
      (try
         Plugin_sdk.call_host "board.subscribe"
           (Json.Object [ ("channel", Json.String "swarm") ])
       with exn -> Error (Printexc.to_string exn))
    with
    | Ok _ -> board_subscribed := true
    | Error message
      when contains message "requires a plugin host caller" ->
        (* TUI part: no host identity to deliver board events
           to (the server part holds the subscription); do
           not retry the doomed RPC on every panel write. *)
        board_subscribed := true
    | Error _ -> ()

let refresh_worker (w : worker) =
  if w.state <> "running" then false
  else if w.session_id <> "" && !host_calls_allowed then
    (* Host child session: status via generic session.status
       reverse RPC; output tail is the child's last assistant
       text. A host error keeps the worker running (transient)
       rather than inventing a terminal state. *)
    match
      (try
         Plugin_sdk.call_host "session.status"
           (Json.Object [ ("sessionID", str w.session_id) ])
       with exn -> Error (Printexc.to_string exn))
    with
    | Error _ -> false
    | Ok result -> (
        let output = Option.value (jstr "output" result) ~default:"" in
        match jstr "state" result with
        | Some "done" ->
            w.state <- "done";
            w.exit_code <- Some 0;
            w.finished_at <- Some (now_ms ());
            w.output_tail <- output;
            touch w;
            true
        | Some "error" ->
            w.state <- (if w.kill_requested then "killed" else "error");
            w.finished_at <- Some (now_ms ());
            if output <> "" then w.output_tail <- output;
            touch w;
            true
        | Some "idle" ->
            (* Host has no running job for this session and
               the session is not busy: the turn is over
               (completed before a host restart lost the job
               table, or settled without a worker-done
               event). Leaving it "running" here showed a
               finished task as running forever (audit R5).
               exitCode stays unknown, like the reaped-pid
               path; killRequested still wins. *)
            w.state <- (if w.kill_requested then "killed" else "done");
            w.finished_at <- Some (now_ms ());
            if output <> "" then w.output_tail <- output;
            touch w;
            true
        | _ ->
            if output <> "" && output <> w.output_tail then begin
              w.output_tail <- output;
              touch w;
              true
            end
            else false)
  else
    match w.pid with
    | None -> false
    | Some pid ->
        let finish state exit_code =
          w.state <- state;
          w.exit_code <- exit_code;
          w.finished_at <- Some (now_ms ());
          w.output_tail <- tail_of_file w.log_path 4000;
          touch w;
          true
        in
        let signal_code signal =
          (* OCaml signal numbers are negative/portable *)
          128
          + (if signal = Sys.sigterm then 15
             else if signal = Sys.sigkill then 9
             else if signal = Sys.sigint then 2
             else if signal = Sys.sigabrt then 6
             else if signal = Sys.sigsegv then 11
             else abs signal)
        in
        (match Unix.waitpid [ Unix.WNOHANG ] pid with
         | 0, _ ->
             let tail = tail_of_file w.log_path 4000 in
             if tail <> w.output_tail then begin
               w.output_tail <- tail;
               touch w;
               true
             end
             else false
         | _, Unix.WEXITED 0 -> finish "done" (Some 0)
         | _, Unix.WEXITED code ->
             finish (if w.kill_requested then "killed" else "error")
               (Some code)
         | _, Unix.WSIGNALED signal ->
             finish
               (if w.kill_requested then "killed" else "error")
               (Some (signal_code signal))
         | _, Unix.WSTOPPED _ -> false
         | exception Unix.Unix_error (Unix.ECHILD, _, _) -> (
             (* not our child (server restarted / panel
                process): liveness only. A finished worker
                whose parent has not reaped it is a zombie
                and still answers kill(pid,0), so liveness
                alone showed it running forever (audit R5);
                /proc state Z settles it where available. *)
             let zombie =
               match
                 read_file_opt (Printf.sprintf "/proc/%d/stat" pid)
               with
               | Some text -> (
                   match String.rindex_opt text ')' with
                   | Some close ->
                       String.length text > close + 2
                       && text.[close + 2] = 'Z'
                   | None -> false)
               | None -> false
             in
             if zombie then finish "done" None
             else
               match Unix.kill pid 0 with
               | () -> false
               | exception Unix.Unix_error (Unix.ESRCH, _, _) ->
                   finish "done" None
               | exception _ -> false)
         | exception _ -> false)

(* A worker-done board entry for this worker's session is
   terminal evidence already in the state file: settle
   from it without a host round-trip. Covers the event
   arriving before start_run_now recorded the sessionID
   (fast worker, spawn/record race) and events received
   by another process sharing the state file -- both left
   a completed worker showing "running" (audit R5). *)
let settle_from_board st (w : worker) =
  if w.state <> "running" || w.session_id = "" then false
  else
    match
      List.find_opt
        (fun (entry : board_entry) ->
          entry.kind = "worker-done"
          && jstr "sessionID" entry.meta = Some w.session_id
          && (match jint "taskRunId" entry.meta with
              | Some run_id -> run_id = w.run_id
              | None -> true))
        st.board
    with
    | None -> false
    | Some entry ->
        let state =
          match jstr "state" entry.meta with
          | Some "done" -> "done"
          | Some _ -> "error"
          | None -> "done"
        in
        w.state <- (if w.kill_requested then "killed" else state);
        if w.finished_at = None then
          w.finished_at <- Some entry.board_created_at;
        touch w;
        true

let refresh_all st =
  List.fold_left
    (fun dirty w -> settle_from_board st w || refresh_worker w || dirty)
    false st.workers

(* Local-only refresh: pid/log workers only, never a host
   reverse RPC. Read paths (pool.list, tick at the head of
   every tool call) must stay fast and must not hold the
   state lock across a host round-trip per running worker
   -- that, queued behind a synchronous parallel join on
   the single plugin host lock, is what made board.post /
   pool.list / board.list time out in real use. Host-session
   workers still settle via worker-done board events and
   explicit waits. *)
let refresh_all_local st =
  let saved = !host_calls_allowed in
  host_calls_allowed := false;
  let dirty =
    try refresh_all st
    with exn ->
      host_calls_allowed := saved;
      raise exn
  in
  host_calls_allowed := saved;
  dirty

(* Panel snapshot read that NEVER blocks on the state lock:
   a transact elsewhere can hold lockf across a host RPC
   chain (5 running workers), and the panel then waited
   minutes behind it (user report 2026-12-26). save_state
   is tmp+rename atomic, so an unlocked read is a
   consistent snapshot; try the lock briefly first for
   freshness, else read unlocked and refresh locally in
   memory only (no save). *)
let read_snapshot_fast () =
  let try_locked () =
    try
      mkdir_p (Filename.dirname (state_path ()));
      let fd =
        Unix.openfile (state_path () ^ ".lock")
          [ Unix.O_CREAT; Unix.O_RDWR ] 0o644
      in
      (try
         Unix.lockf fd Unix.F_TLOCK 0;
         let st = load_state () in
         ignore (refresh_all_local st);
         (try Unix.lockf fd Unix.F_ULOCK 0 with _ -> ());
         (try Unix.close fd with _ -> ());
         Some st
       with exn ->
         (try Unix.close fd with _ -> ());
         raise exn)
    with _ -> None
  in
  match try_locked () with
  | Some st -> st
  | None ->
      let st = load_state () in
      ignore (refresh_all_local st);
      st

let signal_worker pid signal =
  try Unix.kill (-pid) signal
  with _ -> ( try Unix.kill pid signal with _ -> ())

let sleep_ms ms = Unix.sleepf (float_of_int ms /. 1000.0)

(* ---------- pool create / run / kill ---------- *)

(* ---------- quota judgement (per provider) ---------- *)

(* One host quota entry [{providerID, used, limit, source}]
   -> "ok" | "unknown" | "exhausted". used/limit are
   floats (USD): compare as floats, never via jint or
   string order. Unknown stays unknown: a source:"unknown"
   entry, a usage-only entry with null numbers, or any
   missing/non-finite number is NOT ok (audit P1 -- these
   used to fall through to "ok" and auto-upgrade models).
   The one known-unlimited case mirrors cxu's own
   quota_exceeded semantics: source:"cxu" with an absent
   or negative limit is unlimited, and an absent used
   counts as 0 against a set limit. *)
let quota_status_of_entry item =
  let source = jstr "source" item in
  if source = Some "unknown" then "unknown"
  else
    match (jfloat "used" item, jfloat "limit" item) with
    | Some used, Some limit
      when Float.is_finite used && Float.is_finite limit ->
        if limit < 0.0 then
          if source = Some "cxu" then "ok" else "unknown"
        else if used >= limit then "exhausted"
        else "ok"
    | _, None when source = Some "cxu" -> "ok" (* unlimited *)
    | None, Some limit
      when source = Some "cxu" && Float.is_finite limit && limit >= 0.0 ->
        if 0.0 >= limit then "exhausted" else "ok"
    | _ -> "unknown"

(* Worst-of combine for duplicate entries of one provider:
   exhausted beats unknown beats ok; no entries = unknown. *)
let combine_quota_statuses = function
  | [] -> "unknown"
  | statuses ->
      if List.mem "exhausted" statuses then "exhausted"
      else if List.mem "unknown" statuses then "unknown"
      else "ok"

(* Informational summary over a whole report (panel /
   quota action headline). Allocation never uses this:
   it judges the target model's provider only. An empty
   report is unknown, not ok. *)
let quota_status_of_providers providers =
  combine_quota_statuses (List.map quota_status_of_entry providers)

(* Status for one provider id. Exact providerID match
   wins; otherwise the cxu sync naming is bridged both
   ways (quota ids are the bare cxu provider id, models
   use "cxu-<id>/..." -- the host quota.query filter
   accepts the same bridge). A provider absent from the
   report is unknown, whatever other providers say. *)
let quota_status_for_provider providers provider =
  let entries_matching matches =
    List.filter_map
      (fun item ->
        match jstr "providerID" item with
        | Some id when matches id -> Some (quota_status_of_entry item)
        | _ -> None)
      providers
  in
  match entries_matching (fun id -> id = provider) with
  | [] ->
      combine_quota_statuses
        (entries_matching (fun id ->
             "cxu-" ^ id = provider || id = "cxu-" ^ provider))
  | statuses -> combine_quota_statuses statuses

let provider_of_model model =
  match String.index_opt model '/' with
  | Some slash when slash > 0 && slash < String.length model - 1 ->
      Some (String.sub model 0 slash)
  | _ -> None

let quota_status_for_model providers model =
  match provider_of_model model with
  | Some provider -> quota_status_for_provider providers provider
  | None -> "unknown"

(* Stamp each entry with its judged status so the panel
   and tool callers see the same per-provider verdict
   allocation used. *)
let annotate_quota_entry item =
  match item with
  | Json.Object fields ->
      Json.Object
        (List.filter (fun (key, _) -> key <> "quotaStatus") fields
        @ [ ("quotaStatus", str (quota_status_of_entry item)) ])
  | other -> other

let quota_providers_of_state st =
  match st.last_quota with
  | Some json -> Option.value (jarr "providers" json) ~default:[]
  | None -> []

let allocation_of_input (cfg : config) st input ~task_text =
  (* An explicit quota/quotaState in the dispatch is the
     caller's assertion and applies as given; otherwise
     judge each candidate model by its own provider from
     the last quota report. A stored blanket quotaStatus
     from an old state file is never trusted on its own:
     without per-provider entries the answer is unknown. *)
  let quota_for_model =
    match jstr_any [ "quota"; "quotaState" ] input with
    | Some value -> fun _model -> value
    | None ->
        let providers = quota_providers_of_state st in
        fun model -> quota_status_for_model providers model
  in
  allocate cfg
    ~explicit_model:(jstr "model" input)
    ~tier:(normalize_tier (jstr "tier" input))
    ~role:(normalize_role (jstr "role" input))
    ~kind:
      (normalize_kind (jstr_any [ "kind"; "taskKind" ] input))
    ~task_text ~quota_for_model

(* Create a pool member: reserve the name, make the
   worktree, land idle. A worktree failure removes the
   reservation (name not burned) and is an explicit
   error carrying git's output. Returns the worker name. *)
let create_worker input context =
  let task_text =
    Option.value
      (jstr_any [ "prompt"; "task"; "text" ] input)
      ~default:""
  in
  let name, alloc, agent =
    transact (fun st ->
        let name =
          match jstr "name" input with
          | Some name -> name
          | None ->
              let rec fresh n =
                let candidate = Printf.sprintf "worker-%d" n in
                if
                  find_worker st candidate = None
                  && not (List.mem candidate st.retired_names)
                then candidate
                else fresh (n + 1)
              in
              let candidate = fresh st.next_worker in
              st.next_worker <- st.next_worker + 1;
              candidate
        in
        validate_name name;
        if List.mem name st.retired_names then
          fail
            "swarm: worker name %S is retired and cannot be reused \
             (retired names stay burned so stale board signals cannot \
             address a new worker)"
            name;
        if find_worker st name <> None then
          fail "swarm: worker %S already exists in the pool" name;
        (* Effective pool cap: threads (concurrency) above
           maxWorkers must not be blocked by the pool cap. *)
        let pool_cap = max st.config.max_workers st.config.threads in
        if active_count st >= pool_cap then
          fail
            "swarm: pool is full (%d/%d workers); retire a worker or \
             raise maxWorkers via config"
            (active_count st) pool_cap;
        let alloc = allocation_of_input st.config st input ~task_text in
        let agent = Option.value (jstr "agent" input) ~default:"" in
        let worker =
          {
            name;
            role = alloc.alloc_role;
            model = alloc.alloc_model;
            model_rule = alloc.alloc_rule;
            model_source = alloc.alloc_source;
            tier = alloc.alloc_tier;
            task_kind = alloc.alloc_kind;
            agent;
            state = "creating";
            pid = None;
            session_id = "";
            worktree = "";
            branch = "";
            repo = "";
            task = task_text;
            output_tail = "";
            exit_code = None;
            log_path =
              Filename.concat (logs_dir ()) (name ^ ".log");
            created_at = now_ms ();
            updated_at = now_ms ();
            started_at = None;
            finished_at = None;
            kill_requested = false;
            allocations = [ allocation_json alloc ];
            isolation = "";
            land_status = "";
            committed_sha = "";
            landed_sha = "";
            queued_order = 0;
            queued_input = Json.Null;
            coordinator_session_id =
              Option.value (jstr "sessionID" context) ~default:"";
            queued_parent_session_id = "";
            run_id = 0;
            worker_extras = [];
          }
        in
        st.workers <- st.workers @ [ worker ];
        ((name, alloc, agent), true))
  in
  ignore alloc;
  ignore agent;
  let remove_reservation () =
    ignore
      (with_state (fun st ->
           st.workers <-
             List.filter (fun (w : worker) -> w.name <> name) st.workers;
           ((), true)))
  in
  let dir = resolve_dir input context in
  (* Non-git directory: auto git init (user 2026-12-26)
     so the worker gets real worktree isolation, marked
     worktree-auto-init. Only when git is unavailable on
     the system (or auto-init is refused for root/HOME)
     does the DEFAULT degrade to degraded-shared instead
     of losing the whole wave; an explicit worktree
     demand then fails fast with the reason. *)
  let explicit_worktree =
    jbool "worktree" input = Some true
    || jstr_any [ "worktreePath"; "worktreeDir" ] input <> None
    || (match Json.find "worktree" input with
        | Some (Json.String path) -> path <> ""
        | _ -> false)
    || jstr "isolation" input = Some "worktree"
  in
  let want_worktree =
    match jbool "worktree" input with
    | Some value -> value
    | None -> (
        match jstr "isolation" input with
        | Some "none" -> false
        | _ -> true)
  in
  try
    let repo, worktree, branch, isolation =
      if not want_worktree then (dir, dir, "", "shared")
      else
        match ensure_git_repo dir with
        | Error message when not explicit_worktree ->
            ignore message;
            (dir, dir, "", "degraded-shared")
        | Error message -> raise (Swarm_error message)
        | Ok (repo, auto_init) ->
        let repo = repo in
        let worktree =
          match jstr_any [ "worktreePath"; "worktreeDir" ] input with
          | Some path -> path
          | None -> (
              match Json.find "worktree" input with
              | Some (Json.String path) when path <> "" -> path
              | _ ->
                  Filename.concat
                    (Filename.concat (Filename.dirname repo)
                       (Filename.basename repo ^ "-swarm"))
                    name)
        in
        let branch =
          Option.value (jstr "branch" input) ~default:("swarm/" ^ name)
        in
        let base =
          Option.value
            (jstr_any [ "baseRef"; "base" ] input)
            ~default:"HEAD"
        in
        mkdir_p (Filename.dirname worktree);
        let code, output =
          run_capture (git_bin ())
            [
              "-C";
              repo;
              "worktree";
              "add";
              "-b";
              branch;
              worktree;
              base;
            ]
        in
        (* Re-dispatch after a partial wave: the branch may
           already exist from the first attempt. Reuse it
           instead of failing the补派. *)
        let code, output =
          if code <> 0 && contains output "already exists" then
            run_capture (git_bin ())
              [ "-C"; repo; "worktree"; "add"; worktree; branch ]
          else (code, output)
        in
        if code <> 0 then
          fail
            "swarm: git worktree add failed for worker %S (branch %s, \
             path %s): %s"
            name branch worktree
            (if output = "" then "git produced no output" else output);
        ( repo,
          worktree,
          branch,
          if auto_init then "worktree-auto-init" else "worktree" )
    in
    transact (fun st ->
        match find_worker st name with
        | None -> fail "swarm: worker %S vanished during creation" name
        | Some w ->
            w.repo <- repo;
            w.worktree <- worktree;
            w.branch <- branch;
            w.isolation <- isolation;
            w.state <- "idle";
            touch w;
            ((), true));
    name
  with Swarm_error message ->
    remove_reservation ();
    raise (Swarm_error message)

let worker_snapshot name =
  transact (fun st ->
      let dirty = refresh_all_local st in
      match find_worker st name with
      | None -> fail "swarm: no worker named %S" name
      | Some w -> (worker_to_json w, dirty))

(* Layering with the SA-VM tool (user 2026-12-26): swarm and
   sa_vm_run do not conflict, they nest. Multi-task parallel
   work is dispatched by swarm first; inside a worker,
   single-task reads/writes/commands prefer sa_vm_run when
   that tool is present (with replaceExec on, native shell
   is blocked anyway and the hook says so). The brief says
   this explicitly so worker behaviour does not depend on
   the coordinator remembering to write it, and workers do
   not dispatch nested swarm waves (enforced in [handle]). *)
let worker_brief prompt =
  if contains prompt "[swarm worker]" then prompt
  else
    prompt
    ^ "\n\n[swarm worker] You are one swarm worker in an \
       isolated worktree; the coordinator dispatched this \
       task, do not dispatch nested swarm waves or pool \
       members. For your own reads/writes/commands prefer \
       the sa_vm_run tool when it is available (batch with \
       its parallel array, concurrent by default); native \
       tools are the fallback when sa_vm_run is absent. Use \
       the swarm tool only to report progress \
       (workflow.log / board.post), claim, or review."

(* Apply a dispatch's allocation/agent fields to the
   worker record. Shared by immediate starts and queueing:
   a queued dispatch must record its model/agent at queue
   time, or promotion spawns with the pool's stale
   assignment (audit R4). *)
let apply_run_input st (w : worker) input task_prompt =
  (* Fixed assignments stick: explicit dispatch model,
     panel-picked model, and explicit tier. Judged by the
     structured model_source, never the model_rule display
     string (legacy "explicit (panel)" state is normalised
     to source "panel" at load). Otherwise the run's task
     text re-infers kind/role so a review task in a wave
     gets the reviewer model. *)
  let sticky =
    List.mem w.model_source [ "explicit"; "panel"; "tier" ]
  in
  let reallocates =
    List.exists
      (fun field -> Json.find field input <> None)
      [ "model"; "tier"; "role"; "kind"; "taskKind"; "quota"; "quotaState" ]
    || not sticky
  in
  if reallocates then
    apply_allocation w
      (allocation_of_input st.config st input ~task_text:task_prompt);
  match jstr "agent" input with
  | Some agent -> w.agent <- agent
  | None -> ()

(* A new dispatch on a reused worker starts a new run:
   bump the generation and clear the previous run's
   commit/land state, or land all:true (done + not
   landed) skips the new work forever because the old
   landStatus=landed and SHAs stuck (audit P1-4). *)
let begin_run (w : worker) =
  w.run_id <- w.run_id + 1;
  w.land_status <- "";
  w.committed_sha <- "";
  w.landed_sha <- "";
  w.run_id

let queued_conflict (w : worker) =
  fail
    "swarm: worker %S already has a queued task (queuedOrder %d: %S); \
     refusing to overwrite it -- wait for it to run, pool.kill it, or \
     dispatch under another name"
    w.name w.queued_order
    (let task = w.task in
     if String.length task <= 80 then task
     else String.sub task 0 80 ^ "...")

(* Start a run on an existing pool member. Allocation
   fields in the input (model/tier/role/kind/quota)
   re-allocate and are recorded; without them the pool
   assignment is kept as-is. [from_queue] is promotion of
   a queued dispatch: its allocation/agent were applied
   at queue time (queued_input <> Null) and must not be
   re-inferred from an empty input. *)
let start_run_now ?parent_session_id ?(from_queue = false) name input
    task_prompt =
  let prompt = worker_brief task_prompt in
  let worktree, log_path, model, agent, run_id =
    transact (fun st ->
        let _ = refresh_all_local st in
        match find_worker st name with
        | None -> fail "swarm: no worker named %S" name
        | Some w ->
            if w.state = "retired" then
              fail "swarm: worker %S is retired and cannot run" name;
            if w.state = "running" || w.state = "creating" then
              fail "swarm: worker %S is already %s (pid %s)" name w.state
                (match w.pid with
                 | Some pid -> string_of_int pid
                 | None -> "unknown");
            if w.state = "queued" && not from_queue then
              queued_conflict w;
            if not (from_queue && w.queued_input <> Json.Null) then
              apply_run_input st w input task_prompt;
            (* queued dispatch already began its run at
               queue time; promotion is that same run.
               A legacy queued record (run 0) begins here. *)
            let run_id =
              if from_queue && w.run_id > 0 then w.run_id
              else begin_run w
            in
            (match parent_session_id with
             | Some id when id <> "" ->
                 w.coordinator_session_id <- id
             | _ -> ());
            w.state <- "running";
            w.queued_order <- 0;
            w.queued_input <- Json.Null;
            w.queued_parent_session_id <- "";
            w.pid <- None;
            w.session_id <- "";
            w.task <- task_prompt;
            w.exit_code <- None;
            w.kill_requested <- false;
            w.started_at <- Some (now_ms ());
            w.finished_at <- None;
            touch w;
            ((w.worktree, w.log_path, w.model, w.agent, run_id), true))
  in
  try
    (* Prefer a real host child session (session.spawn reverse
       RPC: permission inheritance, coordinator wakeup on
       settle). Fall back to the opencode run subprocess only
       when the host has no session handler registered (older
       host / offline tests); any other host error is explicit,
       never a silent downgrade. OPENCODE_SWARM_HOST_SESSION=0
       forces the subprocess path. *)
    let host_spawn () =
      if not (host_session_enabled ()) then
        Error "host session disabled by OPENCODE_SWARM_HOST_SESSION=0"
      else
        try
          Plugin_sdk.call_host "session.spawn"
            (Json.Object
               ([
                  ("directory", str worktree);
                  ("prompt", str prompt);
                  ("title", str ("swarm-" ^ name));
                  ("background", Json.Bool true);
                ]
               @ (if model <> "" then [ ("model", str model) ] else [])
               @ (if agent <> "" then [ ("agent", str agent) ] else [])
               @
               match parent_session_id with
               | Some id when id <> "" -> [ ("parentSessionID", str id) ]
               | _ -> []))
        with exn -> Error (Printexc.to_string exn)
    in
    match host_spawn () with
    | Ok result -> (
        match jstr "sessionID" result with
        | Some session_id ->
            transact (fun st ->
                match find_worker st name with
                | Some w when w.run_id = run_id ->
                    w.session_id <- session_id;
                    touch w;
                    (* fast worker: its worker-done event may
                       already be on the board before the
                       sessionID lands here; settle now
                       instead of showing running (audit R5) *)
                    ignore (settle_from_board st w);
                    ((), true)
                | _ -> ((), false));
            0
        | None ->
            fail "swarm: host session.spawn returned no sessionID")
    | Error message
      when contains message "no session handler"
           || contains message "OPENCODE_SWARM_HOST_SESSION=0" ->
        let pid =
          spawn_worker ~name ~worktree ~log_path ~model ~agent ~prompt
        in
        transact (fun st ->
            match find_worker st name with
            | Some w when w.run_id = run_id ->
                w.pid <- Some pid;
                touch w;
                ((), true)
            | _ -> ((), false));
        pid
    | Error message ->
        fail "swarm: host session.spawn failed for worker %S: %s" name
          message
  with Swarm_error message ->
    ignore
      (with_state (fun st ->
           match find_worker st name with
           | Some w when w.run_id = run_id ->
               w.state <- "error";
               w.output_tail <- message;
               w.finished_at <- Some (now_ms ());
               touch w;
               ((), true)
           | _ -> ((), false)));
    raise (Swarm_error message)

(* ---------- concurrency (threads) gate ----------
   threads = max simultaneously running workers (0 =
   unlimited). A start beyond the cap does not fail and is
   not dropped: the worker lands in state "queued" (task
   stored, FIFO queuedOrder) and is promoted when a slot
   frees -- on the worker-done / wakeup host event itself,
   from the scheduler thread (inline for subprocesses,
   detached promotion thread for host sessions), at plugin
   load, at the head of every tool call, inside wait_worker
   (parallel join), and after config.set raises threads.
   The queue never depends on the coordinator's next tool
   call to advance. *)

let running_count st =
  List.length
    (List.filter (fun (w : worker) -> w.state = "running") st.workers)

let queued_count st =
  List.length
    (List.filter (fun (w : worker) -> w.state = "queued") st.workers)

let slot_free st =
  st.config.threads <= 0 || running_count st < st.config.threads

let start_run ?parent_session_id name input prompt =
  let queued =
    transact (fun st ->
        (* refresh dirty must propagate: discarding it left
           settled host workers persisted as "running"
           (audit R5) *)
        let dirty = refresh_all_local st in
        match find_worker st name with
        | None -> fail "swarm: no worker named %S" name
        | Some w ->
            if w.state = "retired" then
              fail "swarm: worker %S is retired and cannot run" name;
            if w.state = "running" || w.state = "creating" then
              fail "swarm: worker %S is already %s" name w.state;
            (* a queued task is a real task: a second
               same-name dispatch must not silently replace
               it (audit R3) *)
            if w.state = "queued" then queued_conflict w;
            if slot_free st then (false, dirty)
            else begin
              (* record the dispatch exactly as asked:
                 allocation/agent applied now (visible in
                 pool.list, validated at dispatch), the
                 fields + parent session persisted for
                 promotion (audit R4) *)
              apply_run_input st w input prompt;
              ignore (begin_run w);
              w.state <- "queued";
              w.session_id <- "";
              w.pid <- None;
              w.task <- prompt;
              w.exit_code <- None;
              w.kill_requested <- false;
              w.finished_at <- None;
              w.queued_order <- st.next_seq;
              st.next_seq <- st.next_seq + 1;
              w.queued_input <-
                (match input with
                 | Json.Object fields ->
                     Json.Object
                       (List.filter
                          (fun (key, _) ->
                            List.mem key
                              [
                                "model";
                                "tier";
                                "role";
                                "kind";
                                "taskKind";
                                "quota";
                                "agent";
                              ])
                          fields)
                 | _ -> Json.Object []);
              w.queued_parent_session_id <-
                Option.value parent_session_id ~default:"";
              (match parent_session_id with
               | Some id when id <> "" ->
                   w.coordinator_session_id <- id
               | _ -> ());
              touch w;
              (true, true)
            end)
  in
  if queued then 0
  else start_run_now ?parent_session_id name input prompt

let rec promote_queued ?parent_session_id () =
  let next =
    transact (fun st ->
        let dirty = refresh_all_local st in
        if not (slot_free st) then (None, dirty)
        else
          let queued =
            List.filter (fun (w : worker) -> w.state = "queued") st.workers
            |> List.sort (fun a b -> compare a.queued_order b.queued_order)
          in
          match queued with
          | [] -> (None, dirty)
          | w :: _ ->
              ( Some
                  ( w.name,
                    w.task,
                    (if w.queued_input = Json.Null then Json.Object []
                     else w.queued_input),
                    w.queued_parent_session_id ),
                dirty ))
  in
  match next with
  | None -> ()
  | Some (name, prompt, queued_input, queued_parent) -> (
      (* spawn under the session that queued the dispatch,
         not under whoever triggered this promotion *)
      let parent_session_id =
        if queued_parent <> "" then Some queued_parent
        else parent_session_id
      in
      match
        (try
           Ok
             (start_run_now ?parent_session_id ~from_queue:true name
                queued_input prompt)
         with Swarm_error message -> Error message)
      with
      | Ok _ -> promote_queued ?parent_session_id ()
      | Error _ ->
          (* raced another promoter or spawn failed (worker
             already marked error by start_run_now); move on
             only if it left the queue, else stop to avoid a
             spin loop *)
          let still =
            transact (fun st ->
                match find_worker st name with
                | Some w -> (w.state = "queued", false)
                | None -> (false, false))
          in
          if not still then promote_queued ?parent_session_id ())


(* Event-driven promotion from the scheduler thread. The host
   services reverse RPCs only while awaiting a reply to a
   request it sent (tool call, emit_event, load), so a
   session.spawn issued from the scheduler thread cannot
   complete until the next host request -- but issuing it on
   a detached thread queues the frame for exactly that next
   request (e.g. the emit_event delivery for another worker)
   without blocking tick/reaping, and without waiting for
   the coordinator's next tool call to *start* promotion.
   One promotion thread at a time: if the host never sends
   another request it simply stays parked in call_host and
   no threads pile up. Raced promoters are already safe
   (start_run_now state check, audit R4 record fields). *)
let promotion_mutex = Mutex.create ()
let promotion_in_flight = ref false

let promote_queued_async () =
  let start =
    Mutex.lock promotion_mutex;
    let start = not !promotion_in_flight in
    if start then promotion_in_flight := true;
    Mutex.unlock promotion_mutex;
    start
  in
  if start then
    ignore
      (Thread.create
         (fun () ->
           (try promote_queued () with _ -> ());
           Mutex.lock promotion_mutex;
           promotion_in_flight := false;
           Mutex.unlock promotion_mutex)
         ())

(* Tell the host to stop a worker's child session. Marking
   the worker killed locally without this leaves the host
   session running behind a UI that shows the task
   terminated (external audit item 2). Best-effort: the
   local kill/state transition proceeds either way. *)
let abort_host_session session_id =
  if session_id <> "" then
    ignore
      (try
         Plugin_sdk.call_host "session.abort"
           (Json.Object [ ("sessionID", str session_id) ])
       with exn -> Error (Printexc.to_string exn))

let wait_worker name ~timeout_ms ~kill_on_timeout =
  let deadline =
    match timeout_ms with
    | Some ms when ms > 0 ->
        Some (Unix.gettimeofday () +. (float_of_int ms /. 1000.0))
    | _ -> None
  in
  let rec loop () =
    (* a queued worker (threads cap) is promoted here as
       slots free, so a parallel join drains the queue *)
    (try promote_queued () with _ -> ());
    let snapshot, state =
      transact (fun st ->
          (* target worker only: a host session.status RPC
             per running worker, every poll, under the state
             lock, starved every other swarm call *)
          match find_worker st name with
          | None -> fail "swarm: no worker named %S" name
          | Some w ->
              let dirty = refresh_worker w in
              ((worker_to_json w, w.state), dirty))
    in
    if
      state <> "running" && state <> "creating" && state <> "queued"
    then (snapshot, false)
    else
      (* Host cancel (tool-call timeout at the host) stops
         the wait the same way the join deadline does; with
         killOnTimeout it also stops the worker itself. *)
      let expired =
        Plugin_sdk.cancelled ()
        ||
        match deadline with
        | Some limit -> Unix.gettimeofday () >= limit
        | None -> false
      in
      if expired then
          if kill_on_timeout then begin
            let pid, session_id =
              transact (fun st ->
                  match find_worker st name with
                  | Some w ->
                      w.kill_requested <- true;
                      ((w.pid, w.session_id), true)
                  | None -> ((None, ""), false))
            in
            (match pid with
             | Some pid -> signal_worker pid Sys.sigkill
             | None -> ());
            abort_host_session session_id;
            sleep_ms 100;
            let snapshot, _ =
              transact (fun st ->
                  let dirty = refresh_all_local st in
                  match find_worker st name with
                  | Some w ->
                      if
                        w.state = "running" || w.state = "queued"
                        || w.state = "creating"
                      then begin
                        w.state <- "killed";
                        w.queued_order <- 0;
                        w.queued_input <- Json.Null;
                        w.queued_parent_session_id <- "";
                        w.finished_at <- Some (now_ms ());
                        touch w
                      end;
                      ((worker_to_json w, w.state), true)
                  | None -> fail "swarm: no worker named %S" name
                  |> fun result -> (fst result, dirty || snd result))
            in
            (snapshot, true)
          end
          else (snapshot, true)
      else begin
        sleep_ms 200;
        loop ()
      end
  in
  loop ()

let kill_or_retire name ~retire ~remove_worktree =
  let pid, state, repo, worktree, session_id =
    transact (fun st ->
        let _dirty = refresh_all_local st in
        match find_worker st name with
        | None -> fail "swarm: no worker named %S" name
        | Some w ->
            if w.state = "running" || w.state = "queued" then
              w.kill_requested <- true;
            ((w.pid, w.state, w.repo, w.worktree, w.session_id), true))
  in
  if state = "running" then abort_host_session session_id;
  if state = "retired" && retire then
    (* idempotent retire: name already burned *)
    (worker_snapshot name, "")
  else begin
    (match (state, pid) with
     | "running", Some pid ->
         signal_worker pid Sys.sigterm;
         let deadline = Unix.gettimeofday () +. 2.0 in
         let rec wait_grace () =
           let current =
             transact (fun st ->
                 let dirty = refresh_all_local st in
                 match find_worker st name with
                 | Some w -> (w.state, dirty)
                 | None -> ("gone", dirty))
           in
           if current = "running" && Unix.gettimeofday () < deadline then
             begin
               sleep_ms 50;
               wait_grace ()
             end
         in
         wait_grace ();
         let current =
           transact (fun st ->
               let dirty = refresh_all_local st in
               match find_worker st name with
               | Some w -> (w.state, dirty)
               | None -> ("gone", dirty))
         in
         if current = "running" then begin
           signal_worker pid Sys.sigkill;
           sleep_ms 200
         end
     | _ -> ());
    let snapshot =
      transact (fun st ->
          let _ = refresh_all_local st in
          match find_worker st name with
          | None -> fail "swarm: no worker named %S" name
          | Some w ->
              if w.state = "running" || not retire then begin
                (* kill (or a kill that raced a natural exit
                   keeps the natural terminal state) *)
                if w.state = "running" || w.state = "queued" then begin
                  w.state <- "killed";
                  w.queued_order <- 0;
                  w.queued_input <- Json.Null;
                  w.queued_parent_session_id <- "";
                  w.finished_at <- Some (now_ms ());
                  w.output_tail <- tail_of_file w.log_path 4000
                end
              end;
              if retire then begin
                w.state <- "retired";
                if w.finished_at = None then
                  w.finished_at <- Some (now_ms ());
                if not (List.mem name st.retired_names) then
                  st.retired_names <- st.retired_names @ [ name ]
              end;
              touch w;
              (worker_to_json w, true))
    in
    let warning =
      if retire && remove_worktree && worktree <> "" && worktree <> repo
      then
        let code, output =
          run_capture (git_bin ())
            [ "-C"; repo; "worktree"; "remove"; "--force"; worktree ]
        in
        if code = 0 then ""
        else
          Printf.sprintf
            "worker retired but git worktree remove failed for %s: %s"
            worktree output
      else ""
    in
    (snapshot, warning)
  end

(* ---------- board / schedule ---------- *)

let board_post input =
  let text =
    match jstr_any [ "text"; "message"; "prompt" ] input with
    | Some text -> text
    | None -> fail "swarm: board post needs text"
  in
  let entry =
    transact (fun st ->
        let entry =
          append_board st
            ~channel:
              (Option.value (jstr "channel" input) ~default:"swarm")
            ~kind:(Option.value (jstr "kind" input) ~default:"message")
            ~text
            ~from_:(Option.value (jstr_any [ "from"; "name" ] input) ~default:"")
            ~to_:(Option.value (jstr "to" input) ~default:"")
            ~task_id:
              (Option.value
                 (jstr_any [ "taskId"; "task_id" ] input)
                 ~default:"")
            ~claim_ref:""
            ~meta:
              (match Json.find "meta" input with
               | Some value -> value
               | None -> Json.Null)
        in
        (entry, true))
  in
  (* Mirror to the host board so subscribers (and the
     coordinator wakeup surface) see it event-driven; the
     local board log stays the plugin truth. Host absence is
     explicit in the result, not silent. *)
  let host =
    if env "OPENCODE_SWARM_BOARD_HOST" = Some "0" then
      Error "host board disabled by OPENCODE_SWARM_BOARD_HOST=0"
    else
      try
        Plugin_sdk.call_host "board.post"
          (Json.Object
             [
               ("channel", str entry.channel);
               ("kind", str entry.kind);
               ("text", str entry.text);
               ( "meta",
                 Json.Object
                   [
                     ("from", str entry.from_);
                     ("to", str entry.to_);
                     ("taskId", str entry.task_id);
                     ("localSeq", num entry.seq);
                   ] );
             ])
      with exn -> Error (Printexc.to_string exn)
  in
  Json.Object
    [
      ("ok", Json.Bool true);
      ("entry", board_to_json entry);
      ("seq", num entry.seq);
      ( "hostBoard",
        match host with
        | Ok result -> result
        | Error message ->
            Json.Object [ ("error", str message) ] );
    ]

let sanitize_ref_component raw =
  let mapped =
    String.map
      (fun c ->
        if
          (c >= 'a' && c <= 'z')
          || (c >= 'A' && c <= 'Z')
          || (c >= '0' && c <= '9')
          || c = '-' || c = '_' || c = '.'
        then c
        else '-')
      raw
  in
  if mapped = "" || mapped = "." || mapped = ".." then
    fail "swarm: invalid task id %S for a claim ref" raw;
  mapped

(* Claim: board record + git claim ref refs/claims/<taskId>
   created with an empty old-value, so git itself rejects
   a second claim (two coordinators cannot double-claim).
   Without a git repo the board check alone decides and
   claimRef is empty, source says which. *)
let board_claim input context =
  let task_id =
    match jstr_any [ "taskId"; "task_id"; "id" ] input with
    | Some value -> value
    | None -> fail "swarm: board claim needs taskId"
  in
  let claimant =
    Option.value (jstr_any [ "from"; "name"; "worker" ] input) ~default:""
  in
  let existing =
    transact (fun st ->
        ( List.find_opt
            (fun (entry : board_entry) ->
              entry.kind = "claim" && entry.task_id = task_id)
            st.board,
          false ))
  in
  (match existing with
   | Some entry ->
       fail
         "swarm: task %S is already claimed by %S (board seq %d%s)"
         task_id entry.from_ entry.seq
         (if entry.claim_ref <> "" then ", ref " ^ entry.claim_ref
          else "")
   | None -> ());
  let dir = resolve_dir input context in
  let explicit_repo =
    jstr_any [ "repo"; "directory"; "workspace" ] input <> None
  in
  let claim_ref, source =
    match git_toplevel dir with
    | Error message ->
        if explicit_repo then raise (Swarm_error message)
        else ("", "board")
    | Ok repo ->
        let ref_name = "refs/claims/" ^ sanitize_ref_component task_id in
        let code, head =
          run_capture (git_bin ()) [ "-C"; repo; "rev-parse"; "HEAD" ]
        in
        if code <> 0 then
          fail "swarm: cannot claim %S: git rev-parse HEAD failed: %s"
            task_id head;
        let code, output =
          run_capture (git_bin ())
            [ "-C"; repo; "update-ref"; ref_name; head; "" ]
        in
        if code <> 0 then
          fail
            "swarm: task %S is already claimed (git ref %s exists; \
             update-ref said: %s)"
            task_id ref_name output;
        (ref_name, "git")
  in
  let entry =
    transact (fun st ->
        (* re-check under the lock: the git ref is the
           cross-coordinator guard, this closes the
           board-only race *)
        (match
           List.find_opt
             (fun (entry : board_entry) ->
               entry.kind = "claim" && entry.task_id = task_id)
             st.board
         with
         | Some entry ->
             fail "swarm: task %S is already claimed by %S (board seq %d)"
               task_id entry.from_ entry.seq
         | None -> ());
        let entry =
          append_board st
            ~channel:
              (Option.value (jstr "channel" input) ~default:"swarm")
            ~kind:"claim"
            ~text:
              (Option.value (jstr_any [ "text"; "message" ] input)
                 ~default:("claimed " ^ task_id))
            ~from_:claimant ~to_:"" ~task_id ~claim_ref
            ~meta:
              (match Json.find "meta" input with
               | Some value -> value
               | None -> Json.Null)
        in
        (entry, true))
  in
  Json.Object
    [
      ("ok", Json.Bool true);
      ("entry", board_to_json entry);
      ("taskId", str task_id);
      ("claimRef", str claim_ref);
      ("source", str source);
    ]

let board_review input =
  let task_id =
    Option.value (jstr_any [ "taskId"; "task_id"; "id" ] input) ~default:""
  in
  let verdict =
    match
      Option.value (jstr "verdict" input) ~default:"comment"
      |> lowercase
    with
    | "approve" | "approved" | "pass" -> "approve"
    | "reject" | "rejected" | "fail" -> "reject"
    | "changes" | "changes-requested" | "request-changes" -> "changes"
    | "comment" -> "comment"
    | other ->
        fail
          "swarm: unknown review verdict %S (expected approve, reject, \
           changes or comment)"
          other
  in
  let entry =
    transact (fun st ->
        let entry =
          append_board st
            ~channel:
              (Option.value (jstr "channel" input) ~default:"swarm")
            ~kind:"review"
            ~text:
              (Option.value (jstr_any [ "text"; "message" ] input)
                 ~default:verdict)
            ~from_:
              (Option.value (jstr_any [ "from"; "name" ] input) ~default:"")
            ~to_:(Option.value (jstr "to" input) ~default:"")
            ~task_id ~claim_ref:""
            ~meta:
              (Json.Object
                 [
                   ("verdict", str verdict);
                   ( "detail",
                     match Json.find "meta" input with
                     | Some value -> value
                     | None -> Json.Null );
                 ])
        in
        (entry, true))
  in
  Json.Object
    [
      ("ok", Json.Bool true);
      ("entry", board_to_json entry);
      ("verdict", str verdict);
    ]

let board_list input =
  let limit = Option.value (jint "limit" input) ~default:50 in
  let channel = jstr "channel" input in
  let entries =
    transact (fun st ->
        let filtered =
          List.filter
            (fun (entry : board_entry) ->
              match channel with
              | Some channel -> entry.channel = channel
              | None -> true)
            st.board
        in
        let total = List.length filtered in
        let tail =
          if total <= limit then filtered
          else
            List.filteri (fun index _ -> index >= total - limit) filtered
        in
        ((tail, total), false))
  in
  Json.Object
    [
      ("ok", Json.Bool true);
      ("entries", Json.Array (List.map board_to_json (fst entries)));
      ("total", num (snd entries));
    ]

(* ---------- land: auto-commit + merge (agy land.sh
   semantics, in-plugin: one landing at a time under a
   merge lock, conflict aborts cleanly and is reported,
   never a half-merged main worktree) ---------- *)

let git dir args = run_capture (git_bin ()) ("-C" :: dir :: args)

let git_identity_args dir =
  let code, email = git dir [ "config"; "user.email" ] in
  if code = 0 && String.trim email <> "" then []
  else [ "-c"; "user.name=swarm"; "-c"; "user.email=swarm@localhost" ]

(* Commit everything in a worker worktree. Returns
   (sha option, note): None sha = clean tree, nothing to
   commit. *)
let commit_worktree ~name ~worktree ~message =
  let code, status = git worktree [ "status"; "--porcelain" ] in
  if code <> 0 then
    fail "swarm: git status failed in %s: %s" worktree status;
  if String.trim status = "" then (None, "clean")
  else begin
    let code, output = git worktree [ "add"; "-A" ] in
    if code <> 0 then fail "swarm: git add failed in %s: %s" worktree output;
    refuse_staged_sensitive worktree;
    (* nothing staged (e.g. only ignored/unstaged noise,
       or a concurrent auto-commit just took it): not an
       error, the branch tip is the commit *)
    let staged_code, _ = git worktree [ "diff"; "--cached"; "--quiet" ] in
    if staged_code = 0 then (None, "clean")
    else begin
      let code, output =
        run_capture (git_bin ())
          (git_identity_args worktree
          @ [ "-C"; worktree; "commit"; "-m"; message ])
      in
      if code <> 0 then begin
        (* scheduler auto-commit may have committed the
           same tree between our status and commit *)
        let _, status = git worktree [ "status"; "--porcelain" ] in
        if String.trim status <> "" then
          fail "swarm: git commit failed for worker %S in %s: %s" name
            worktree output
      end;
      let _, sha = git worktree [ "rev-parse"; "HEAD" ] in
      (Some (String.trim sha), "committed")
    end
  end

let auto_commit_inflight : (string, unit) Hashtbl.t = Hashtbl.create 16
let auto_commit_mutex = Mutex.create ()

(* Worker finished done in its own worktree branch: commit
   its output so land is a plain merge and nothing sits
   uncommitted on the branch (real-use gap). Runs outside
   the state lock; once per worker via committedSha. *)
let auto_commit_worker ?expected_run name =
  let target =
    transact (fun st ->
        match find_worker st name with
        | Some w
          when w.state = "done" && w.branch <> ""
               && w.committed_sha = "" && w.land_status <> "landed"
               && (match expected_run with
                   | Some run_id -> run_id = w.run_id
                   | None -> true) ->
            (Some (w.worktree, w.branch, w.task, w.run_id), false)
        | _ -> (None, false))
  in
  match target with
  | None -> ()
  | Some (worktree, branch, task, run_id) ->
      (* inflight claim is per run: a stale auto-commit
         for run N must not block (or write back into)
         run N+1 of the same worker *)
      let claim_key = Printf.sprintf "%s#%d" name run_id in
      let claimed =
        Mutex.lock auto_commit_mutex;
        let fresh = not (Hashtbl.mem auto_commit_inflight claim_key) in
        if fresh then Hashtbl.replace auto_commit_inflight claim_key ();
        Mutex.unlock auto_commit_mutex;
        fresh
      in
      if claimed then
        Fun.protect
          ~finally:(fun () ->
            Mutex.lock auto_commit_mutex;
            Hashtbl.remove auto_commit_inflight claim_key;
            Mutex.unlock auto_commit_mutex)
          (fun () ->
            try
              let sha, _note =
                commit_worktree ~name ~worktree
                  ~message:
                    (Printf.sprintf "swarm: %s%s" name
                       (if task = "" then ""
                        else
                          ": "
                          ^ String.sub task 0
                              (min 72 (String.length task))))
              in
              transact (fun st ->
                  match find_worker st name with
                  | Some w when w.run_id = run_id && w.state = "done" ->
                      (match sha with
                       | Some sha ->
                           w.committed_sha <- sha;
                           if w.land_status = "" then
                             w.land_status <- "committed"
                       | None ->
                           (* clean branch tip is the commit *)
                           let _, tip =
                             git worktree [ "rev-parse"; "HEAD" ]
                           in
                           w.committed_sha <- String.trim tip;
                           if w.land_status = "" then
                             w.land_status <- "committed");
                      touch w;
                      ignore
                        (append_board st ~channel:"swarm" ~kind:"committed"
                           ~text:
                             (Printf.sprintf
                                "worker %s committed %s on %s" name
                                w.committed_sha branch)
                           ~from_:name ~to_:"coordinator" ~task_id:""
                           ~claim_ref:""
                           ~meta:
                             (Json.Object
                                [
                                  ("worker", str name);
                                  ("taskRunId", num run_id);
                                ]));
                      ((), true)
                  | _ -> ((), false))
            with Swarm_error message ->
              ignore
                (with_state (fun st ->
                     match find_worker st name with
                     | Some w when w.run_id = run_id ->
                         ignore
                           (append_board st ~channel:"swarm"
                              ~kind:"commit-error" ~text:message
                              ~from_:name ~to_:"coordinator" ~task_id:""
                              ~claim_ref:""
                              ~meta:
                                (Json.Object
                                   [
                                     ("worker", str name);
                                     ("taskRunId", num run_id);
                                   ]));
                         ((), true)
                     | _ -> ((), false))))

let land_one input name =
  let force = jbool "force" input = Some true in
  let w_repo, w_worktree, w_branch, w_state, w_isolation, w_run_id =
    transact (fun st ->
        let dirty = refresh_all_local st in
        match find_worker st name with
        | None -> fail "swarm: no worker named %S" name
        | Some w ->
            ( ( w.repo,
                w.worktree,
                w.branch,
                w.state,
                w.isolation,
                w.run_id ),
              dirty ))
  in
  (* Only a finished (done) worker lands by default: a
     queued task has not run yet and landing it merges
     whatever stale branch state exists (audit P1-3).
     force:true is the explicit escape for terminal
     non-done states (error/killed/idle); queued,
     running, creating and retired never land. *)
  let landable state =
    state = "done"
    || (force && List.mem state [ "error"; "killed"; "idle" ])
  in
  if not (landable w_state) then
    fail
      "swarm: worker %S is %s, not done; land refused (wait for it        to finish%s)"
      name w_state
      (if List.mem w_state [ "error"; "killed"; "idle" ] then
         ", or pass force:true to land its branch anyway"
       else "");
  if w_branch = "" then begin
    transact (fun st ->
        match find_worker st name with
        | Some w when w.run_id = w_run_id ->
            w.land_status <- "nothing-to-land";
            touch w;
            ((), true)
        | _ -> ((), false));
    Json.Object
      [
        ("name", str name);
        ("landed", Json.Bool false);
        ("landStatus", str "nothing-to-land");
        ( "note",
          str
            (Printf.sprintf
               "worker ran %s in %s (no branch); its files are already \
                in that directory, nothing to merge"
               (if w_isolation = "" then "shared" else w_isolation)
               w_worktree) );
      ]
  end
  else begin
    (* auto-commit first, outside the merge lock *)
    auto_commit_worker ~expected_run:w_run_id name;
    let commit_sha, _ =
      try
        commit_worktree ~name ~worktree:w_worktree
          ~message:(Printf.sprintf "swarm: %s (land)" name)
      with Swarm_error message -> fail "%s" message
    in
    let target =
      match jstr_any [ "target"; "targetBranch"; "into" ] input with
      | Some target -> target
      | None ->
          let code, current =
            git w_repo [ "symbolic-ref"; "--short"; "HEAD" ]
          in
          if code <> 0 then
            fail
              "swarm: land needs a target branch (repo %s is on a \
               detached HEAD)"
              w_repo;
          String.trim current
    in
    (* merge lock, one landing at a time (land.sh) *)
    let _, git_dir = git w_repo [ "rev-parse"; "--git-common-dir" ] in
    let git_dir =
      let git_dir = String.trim git_dir in
      if Filename.is_relative git_dir then Filename.concat w_repo git_dir
      else git_dir
    in
    let lock_fd =
      Unix.openfile
        (Filename.concat git_dir "swarm-land.lock")
        [ Unix.O_CREAT; Unix.O_RDWR ]
        0o644
    in
    Fun.protect
      ~finally:(fun () ->
        (try Unix.lockf lock_fd Unix.F_ULOCK 0 with _ -> ());
        try Unix.close lock_fd with _ -> ())
      (fun () ->
        let deadline = Unix.gettimeofday () +. 20.0 in
        let rec acquire () =
          match Unix.lockf lock_fd Unix.F_TLOCK 0 with
          | () -> ()
          | exception Unix.Unix_error _ ->
              if Unix.gettimeofday () >= deadline then
                fail "swarm: merge lock busy for %s; retry land" w_repo;
              sleep_ms 100;
              acquire ()
        in
        acquire ();
        (* recheck under the merge lock: the worker may
           have been redispatched (new run) or queued
           while this land waited for the lock / committed *)
        let current_state, current_run =
          transact (fun st ->
              match find_worker st name with
              | None -> fail "swarm: no worker named %S" name
              | Some w -> ((w.state, w.run_id), false))
        in
        if current_run <> w_run_id || not (landable current_state) then
          fail
            "swarm: worker %S changed during land (now %s, run %d;              was %s, run %d); land refused, retry when it is done"
            name current_state current_run w_state w_run_id;
        let code, status = git w_repo [ "status"; "--porcelain" ] in
        if code <> 0 then fail "swarm: git status failed in %s: %s" w_repo status;
        if String.trim status <> "" then
          fail
            "swarm: cannot land %S: main worktree %s is dirty (commit \
             or stash first):\n%s"
            name w_repo status;
        let _, current = git w_repo [ "symbolic-ref"; "--short"; "HEAD" ] in
        if String.trim current <> target then begin
          let code, output = git w_repo [ "checkout"; target ] in
          if code <> 0 then
            fail "swarm: cannot checkout target %S in %s: %s" target w_repo
              output
        end;
        let code, output =
          run_capture (git_bin ())
            (git_identity_args w_repo
            @ [
                "-C";
                w_repo;
                "merge";
                "--no-ff";
                "-m";
                Printf.sprintf "swarm: land %s (%s)" name w_branch;
                w_branch;
              ])
        in
        if code <> 0 then begin
          let _, conflicts =
            git w_repo [ "diff"; "--name-only"; "--diff-filter=U" ]
          in
          ignore (git w_repo [ "merge"; "--abort" ]);
          transact (fun st ->
              match find_worker st name with
              | Some w when w.run_id = w_run_id ->
                  w.land_status <- "conflict";
                  touch w;
                  ignore
                    (append_board st ~channel:"swarm" ~kind:"land-conflict"
                       ~text:
                         (Printf.sprintf
                            "land %s into %s conflicts: %s" name target
                            (String.trim conflicts))
                       ~from_:"coordinator" ~to_:"coordinator" ~task_id:""
                       ~claim_ref:"" ~meta:Json.Null);
                  ((), true)
              | _ -> ((), false));
          Json.Object
            [
              ("name", str name);
              ("landed", Json.Bool false);
              ("landStatus", str "conflict");
              ("branch", str w_branch);
              ("target", str target);
              ( "conflictFiles",
                Json.Array
                  (String.split_on_char '\n' (String.trim conflicts)
                  |> List.filter (fun s -> s <> "")
                  |> List.map str) );
              ("error", str output);
              ( "note",
                str
                  "merge aborted, main worktree untouched; resolve on \
                   the worker branch, then land again" );
            ]
        end
        else begin
          let _, sha = git w_repo [ "rev-parse"; "HEAD" ] in
          let sha = String.trim sha in
          let push_note =
            if jbool "push" input = Some true then
              let code, output = git w_repo [ "push"; "origin"; target ] in
              if code = 0 then "pushed origin/" ^ target
              else "push failed: " ^ output
            else ""
          in
          transact (fun st ->
              match find_worker st name with
              | Some w ->
                  if w.run_id = w_run_id then begin
                    w.land_status <- "landed";
                    w.landed_sha <- sha;
                    (match commit_sha with
                     | Some c -> w.committed_sha <- c
                     | None -> ());
                    touch w
                  end;
                  ignore
                    (append_board st ~channel:"swarm" ~kind:"landed"
                       ~text:
                         (Printf.sprintf "landed %s (%s) into %s as %s"
                            name w_branch target sha)
                       ~from_:"coordinator" ~to_:"coordinator" ~task_id:""
                       ~claim_ref:"" ~meta:Json.Null);
                  ((), true)
              | None -> ((), false));
          Json.Object
            [
              ("name", str name);
              ("landed", Json.Bool true);
              ("landStatus", str "landed");
              ("branch", str w_branch);
              ("target", str target);
              ("landedSha", str sha);
              ("note", str push_note);
            ]
        end)
  end

let land_action input =
  let names =
    match jstr_any [ "name"; "worker" ] input with
    | Some name -> [ name ]
    | None -> (
        match jarr "names" input with
        | Some items ->
            List.filter_map
              (function Json.String s -> Some s | _ -> None)
              items
        | None -> (
            match jarr "workers" input with
            | Some items ->
                List.filter_map
                  (function Json.String s -> Some s | _ -> None)
                  items
            | None ->
                if jbool "all" input = Some true then
                  transact (fun st ->
                      let dirty = refresh_all_local st in
                      ( List.filter_map
                          (fun (w : worker) ->
                            if
                              w.state = "done" && w.branch <> ""
                              && w.land_status <> "landed"
                            then Some w.name
                            else None)
                          st.workers,
                        dirty ))
                else
                  fail
                    "swarm: land needs name, names:[...] or all:true \
                     (land every done, unlanded worker)"))
  in
  let results =
    List.map
      (fun name ->
        try land_one input name
        with Swarm_error message ->
          Json.Object
            [
              ("name", str name);
              ("landed", Json.Bool false);
              ("landStatus", str "error");
              ("error", str message);
            ])
      names
  in
  let landed =
    List.length
      (List.filter (fun r -> Json.find "landed" r = Some (Json.Bool true)) results)
  in
  Json.Object
    [
      ("ok", Json.Bool true);
      ("landed", num landed);
      ("total", num (List.length results));
      ("results", Json.Array results);
    ]

(* Host wakeup timer registration. A schedule is not just a
   local board entry waiting for the next tool call: creating
   one registers wakeup.schedule with the host, whose timer
   fires a TUI toast plus an on_event wakeup back to this
   plugin (which appends the board entry and promotes the
   queue). The local scheduler tick remains the fallback and
   the board truth when the host has no wakeup handler;
   on_host_event dedupes tick-vs-host firing via the
   schedule's fired flag so exactly one board entry lands.
   Call only where the host services reverse RPCs: tool
   calls and plugin load. Result is surfaced to the caller,
   never silent. *)
let host_wakeup_schedule (sched : schedule) =
  if env "OPENCODE_SWARM_WAKEUP_HOST" = Some "0" then
    Error "host wakeup disabled by OPENCODE_SWARM_WAKEUP_HOST=0"
  else
    try
      Plugin_sdk.call_host "wakeup.schedule"
        (Json.Object
           [
             ("id", str sched.id);
             ("atEpochMs", num sched.at_ms);
             ( "event",
               Json.Object
                 [
                   ( "text",
                     str
                       (if sched.event <> "" then sched.event
                        else "scheduled wakeup " ^ sched.id) );
                   ("channel", str sched.channel);
                   ("scheduleId", str sched.id);
                 ] );
           ])
    with exn -> Error (Printexc.to_string exn)

let host_wakeup_cancel id =
  if env "OPENCODE_SWARM_WAKEUP_HOST" = Some "0" then
    Error "host wakeup disabled by OPENCODE_SWARM_WAKEUP_HOST=0"
  else
    try
      Plugin_sdk.call_host "wakeup.cancel"
        (Json.Object [ ("id", str id) ])
    with exn -> Error (Printexc.to_string exn)

let host_wakeup_json = function
  | Ok result -> result
  | Error message -> Json.Object [ ("error", str message) ]

(* Fire due schedules into the board (kind "wakeup") and
   reap finished workers, posting worker-done/error board
   entries: the coordinator wakeup surface. Runs on the
   scheduler thread and at the head of every tool call, so
   wakeups land even without the thread. Never calls the
   host (stdin belongs to the main loop); the host timer
   registered at schedule creation is the event-driven
   path, this tick is the fallback/board truth. *)
let tick () =
  let finished_done = ref [] in
  (* tick never calls the host: it runs at the head of
     every tool call and on the scheduler thread, and a
     session.status RPC per running worker here made
     board/list calls queue behind host round-trips *)
  let saved = !host_calls_allowed in
  host_calls_allowed := false;
  Fun.protect
    ~finally:(fun () -> host_calls_allowed := saved)
    (fun () ->
  ignore
    (with_state (fun st ->
         let now = now_ms () in
         let dirty = ref false in
         List.iter
           (fun (sched : schedule) ->
             if (not sched.fired) && sched.at_ms <= now then begin
               sched.fired <- true;
               dirty := true;
               ignore
                 (append_board st ~channel:sched.channel ~kind:"wakeup"
                    ~text:
                      (if sched.event <> "" then sched.event
                       else "scheduled wakeup " ^ sched.id)
                    ~from_:"swarm" ~to_:"coordinator" ~task_id:""
                    ~claim_ref:""
                    ~meta:
                      (Json.Object
                         [
                           ("scheduleId", str sched.id);
                           ("atEpochMs", num sched.at_ms);
                         ]))
             end)
           st.schedules;
         List.iter
           (fun (w : worker) ->
             let before = w.state in
             (* board evidence settles without a duplicate
                board post (the entry is already there) *)
             let from_board = settle_from_board st w in
             if from_board then begin
               dirty := true;
               if before = "running" && w.state = "done" then
                 finished_done := w.name :: !finished_done
             end;
             if (not from_board) && refresh_worker w then begin
               dirty := true;
               if before = "running" && w.state = "done" then
                 finished_done := w.name :: !finished_done;
               if
                 before = "running"
                 && (w.state = "done" || w.state = "error")
               then
                 ignore
                   (append_board st ~channel:"swarm"
                      ~kind:
                        (if w.state = "done" then "worker-done"
                         else "worker-error")
                      ~text:
                        (Printf.sprintf "worker %s %s (exit %s)" w.name
                           w.state
                           (match w.exit_code with
                            | Some code -> string_of_int code
                            | None -> "unknown"))
                      ~from_:w.name ~to_:"coordinator" ~task_id:""
                      ~claim_ref:""
                      ~meta:
                        (Json.Object
                           [
                             ("worker", str w.name);
                             ("taskRunId", num w.run_id);
                             ("state", str w.state);
                             ("exitCode", opt_num w.exit_code);
                           ]))
             end)
           st.workers;
         (* also catch workers settled by a pool.list /
            wait refresh, not only tick transitions *)
         List.iter
           (fun (w : worker) ->
             if
               w.state = "done" && w.branch <> "" && w.committed_sha = ""
               && w.land_status <> "landed"
               && not (List.mem w.name !finished_done)
             then finished_done := w.name :: !finished_done)
           st.workers;
         ((), !dirty))));
  (* auto-commit finished worktree workers outside the
     state lock; on the scheduler thread this is free, at
     a tool-call head it is one small git commit *)
  List.iter auto_commit_worker !finished_done

let scheduler_started = ref false

(* Called from on_load, inside the load request where the
   host services reverse RPCs: subscribe to the board,
   re-register persisted unfired schedules with the host
   timer (host timers do not survive a host/plugin restart;
   past-due ones fire immediately and dedupe against tick),
   and promote any queued dispatch a restart left behind a
   free slot. All best-effort: the local tick/board remain
   the fallback when the host lacks the handlers. *)
let start_scheduler () =
  if not !scheduler_started then begin
    scheduler_started := true;
    ensure_board_subscription ();
    (try
       let pending =
         transact (fun st ->
             (List.filter (fun (s : schedule) -> not s.fired) st.schedules, false))
       in
       List.iter (fun sched -> ignore (host_wakeup_schedule sched)) pending
     with _ -> ());
    (try promote_queued () with _ -> ());
    ignore
      (Thread.create
         (fun () ->
           while true do
             (try tick () with _ -> ());
             (* Advance the queue whenever a slot is free,
                not only on the coordinator's next tool call:
                inline in subprocess mode (spawn needs no
                host), via the detached promotion thread in
                host-session mode (its session.spawn frame is
                serviced at the next host request). Completion
                events promote synchronously in on_host_event;
                this covers pid-fallback workers settling in
                tick, which produce no host event. *)
             (try
                let advance =
                  transact (fun st ->
                      (queued_count st > 0 && slot_free st, false))
                in
                if advance then
                  if host_session_enabled () then promote_queued_async ()
                  else promote_queued ()
              with _ -> ());
             Unix.sleepf 0.5
           done)
         ())
  end

let schedule_action input =
  let at_ms =
    match jint "atEpochMs" input with
    | Some value -> Some value
    | None -> (
        match
          jint "delayMs" input
          |> Option.fold ~none:(jint "afterMs" input) ~some:(fun v -> Some v)
        with
        | Some delay -> Some (now_ms () + delay)
        | None -> None)
  in
  match at_ms with
  | None ->
      (* bare schedule with no time = list *)
      let schedules =
        transact (fun st -> (List.map schedule_to_json st.schedules, false))
      in
      Json.Object
        [ ("ok", Json.Bool true); ("schedules", Json.Array schedules) ]
  | Some at_ms ->
      let sched =
        transact (fun st ->
            let id =
              match jstr "id" input with
              | Some id -> id
              | None ->
                  let id = Printf.sprintf "sched-%d" st.next_schedule in
                  st.next_schedule <- st.next_schedule + 1;
                  id
            in
            (* same id replaces, per the wakeup hook design *)
            st.schedules <-
              List.filter (fun (s : schedule) -> s.id <> id) st.schedules;
            let sched =
              {
                id;
                at_ms;
                event =
                  Option.value
                    (jstr_any [ "event"; "text"; "message" ] input)
                    ~default:"";
                channel =
                  Option.value (jstr "channel" input) ~default:"swarm";
                fired = false;
                schedule_created_at = now_ms ();
                schedule_extras = [];
              }
            in
            st.schedules <- st.schedules @ [ sched ];
            (sched, true))
      in
      (* Register the host timer now (same id replaces host
         side too); the local tick stays as fallback. Host
         absence is explicit in the result, not silent. *)
      let host = host_wakeup_schedule sched in
      Json.Object
        [
          ("ok", Json.Bool true);
          ("schedule", schedule_to_json sched);
          ("hostWakeup", host_wakeup_json host);
        ]

let schedule_cancel input =
  let id =
    match jstr "id" input with
    | Some id -> id
    | None -> fail "swarm: schedule cancel needs id"
  in
  let removed =
    transact (fun st ->
        let before = List.length st.schedules in
        st.schedules <-
          List.filter (fun (s : schedule) -> s.id <> id) st.schedules;
        (List.length st.schedules < before, true))
  in
  (* Cancel the host timer too (idempotent host side), even
     when the local record was already gone. *)
  let host = host_wakeup_cancel id in
  Json.Object
    [
      ("ok", Json.Bool true);
      ("id", str id);
      ("removed", Json.Bool removed);
      ("hostWakeup", host_wakeup_json host);
    ]

(* ---------- config / quota ---------- *)

let config_json st =
  Json.Object
    [
      ("config", config_to_json st.config);
      ("allocationRules", allocation_rules_json);
      ("statePath", str (state_path ()));
      ("activeWorkers", num (active_count st));
      ("runningWorkers", num (running_count st));
      ("queuedWorkers", num (queued_count st));
      ("threads", num st.config.threads);
      ("retiredNames", Json.Array (List.map str st.retired_names));
    ]

let config_get () =
  transact (fun st -> (config_json st, false))
  |> fun json ->
  match json with
  | Json.Object fields -> Json.Object (("ok", Json.Bool true) :: fields)
  | other -> other

let config_set input =
  let result =
    transact (fun st ->
        let cfg = st.config in
        let models =
          Option.value (jobj "models" input) ~default:(Json.Object [])
        in
        let tiers =
          Option.value (jobj "tiers" input) ~default:(Json.Object [])
        in
        let set_model field sources =
          match List.find_map (fun source -> jstr field source) sources with
          | Some value -> Some value
          | None -> None
        in
        (match jint "maxWorkers" input with
         | Some value ->
             if value < 1 || value > 256 then
               fail "swarm: maxWorkers must be between 1 and 256 (got %d)"
                 value;
             cfg.max_workers <- value
         | None -> ());
        (match
           set_model "coordinator" [ models ]
           |> Option.fold
                ~none:(jstr "coordinatorModel" input)
                ~some:(fun v -> Some v)
         with
         | Some value -> cfg.coordinator_model <- value
         | None -> ());
        (match
           set_model "worker" [ models ]
           |> Option.fold ~none:(jstr "workerModel" input) ~some:(fun v -> Some v)
         with
         | Some value -> cfg.worker_model <- value
         | None -> ());
        (match
           set_model "reviewer" [ models ]
           |> Option.fold
                ~none:(jstr "reviewerModel" input)
                ~some:(fun v -> Some v)
         with
         | Some value -> cfg.reviewer_model <- value
         | None -> ());
        (match set_model "cheap" [ tiers ] with
         | Some value -> cfg.tier_cheap <- value
         | None -> ());
        (match set_model "standard" [ tiers ] with
         | Some value -> cfg.tier_standard <- value
         | None -> ());
        (match set_model "strong" [ tiers ] with
         | Some value -> cfg.tier_strong <- value
         | None -> ());
        (match jint "threads" input with
         | Some value ->
             if value < 0 || value > 64 then
               fail
                 "swarm: threads must be between 0 and 64 (0 = \
                  unlimited, got %d)"
                 value;
             cfg.threads <- value;
             (* pool cap must not block requested concurrency:
                /swarm-threads 32 works even though maxWorkers
                defaults to 12 *)
             if value > cfg.max_workers then cfg.max_workers <- value
         | None -> ());
        (match jint "wakeupIntervalMs" input with
         | Some value -> cfg.wakeup_interval_ms <- value
         | None -> ());
        (config_json st, true))
  in
  match result with
  | Json.Object fields -> Json.Object (("ok", Json.Bool true) :: fields)
  | other -> other

(* Quota: ask the host (generic quota.query reverse RPC,
   docs/SWARM-HOOKS.md). Unknown is explicit, never
   invented numbers and never relabelled "ok"; allocation
   judges the target model's provider from the recorded
   per-provider entries (quota_status_for_model) and
   treats unknown/exhausted as "use the role default".
   The headline quotaStatus here is that provider's
   status when one was requested, else a worst-of summary
   for display only. OPENCODE_SWARM_QUOTA_HOST=0 skips
   the host call (offline tests). *)
let quota_action input =
  let provider = jstr "providerID" input in
  let host_result =
    if env "OPENCODE_SWARM_QUOTA_HOST" = Some "0" then
      Error "host quota query disabled by OPENCODE_SWARM_QUOTA_HOST=0"
    else
      try
        Plugin_sdk.call_host "quota.query"
          (Json.Object
             (match provider with
              | Some provider -> [ ("providerID", str provider) ]
              | None -> []))
      with exn -> Error (Printexc.to_string exn)
  in
  let providers, source, host_error =
    match host_result with
    | Ok (Json.Array items) ->
        ( items,
          "host",
          if items = [] then "host returned no providers" else "" )
    | Ok (Json.Object _ as json) -> (
        match jarr "providers" json with
        | Some items ->
            ( items,
              "host",
              if items = [] then "host returned no providers" else "" )
        | None -> ([], "unknown", "host returned no providers"))
    | Ok _ -> ([], "unknown", "host returned unexpected shape")
    | Error message -> ([], "unknown", message)
  in
  let providers = List.map annotate_quota_entry providers in
  let quota_status =
    match provider with
    | Some provider -> quota_status_for_provider providers provider
    | None -> quota_status_of_providers providers
  in
  let summary =
    transact (fun st ->
        let _ = refresh_all_local st in
        let record =
          Json.Object
            [
              ("source", str source);
              ("providerID", opt_str provider);
              ("quotaStatus", str quota_status);
              ("providers", Json.Array providers);
              ("hostError", str host_error);
              ("checkedAt", num (now_ms ()));
            ]
        in
        st.last_quota <- Some record;
        st.quota_checked_at <- Some (now_ms ());
        ( Json.Object
            [
              ("ok", Json.Bool true);
              ("source", str source);
              ("providerID", opt_str provider);
              ("quotaStatus", str quota_status);
              ("providers", Json.Array providers);
              ("hostError", str host_error);
              ( "pool",
                Json.Object
                  [
                    ("activeWorkers", num (active_count st));
                    ( "runningWorkers",
                      num
                        (List.length
                           (List.filter
                              (fun (w : worker) -> w.state = "running")
                              st.workers)) );
                    ("maxWorkers", num st.config.max_workers);
                  ] );
              ("models", config_to_json st.config);
              ("allocationRules", allocation_rules_json);
            ],
          true ))
  in
  summary

(* ---------- workflow ---------- *)

let prompt_of input =
  match jstr_any [ "prompt"; "task"; "text"; "message" ] input with
  | Some prompt -> prompt
  | None -> fail "swarm: this action needs a prompt/task"

(* Ensure a worker for a workflow task: existing idle
   member by name, else create (worktree + allocation). *)
let ensure_worker input context =
  match jstr "name" input with
  | Some name ->
      let exists =
        transact (fun st ->
            let dirty = refresh_all_local st in
            (find_worker st name <> None, dirty))
      in
      if exists then name else create_worker input context
  | None -> create_worker input context

(* A synchronous join inside one tool call blocks the
   single plugin host lock for the whole wave: the host
   tool timeout (30s) kills the call, and every board.post
   / pool.list / board.list queued behind it times out too
   (real-use failure). So workflow actions spawn and
   return by default; the coordinator is woken by
   worker-done. await:true joins, but the wait is capped
   below the host tool timeout and returns running
   workers instead of dying. *)
let join_cap_ms = 20_000

let join_timeout_ms input =
  match jint "timeoutMs" input with
  | Some ms when ms > 0 -> min ms join_cap_ms
  | _ -> join_cap_ms

let want_await input =
  jbool "await" input = Some true || jbool "background" input = Some false

let agent_action input context =
  let prompt = prompt_of input in
  let name = ensure_worker input context in
  let pid =
    start_run ?parent_session_id:(jstr "sessionID" context) name input prompt
  in
  if not (want_await input) then
    Json.Object
      [
        ("ok", Json.Bool true);
        ("worker", worker_snapshot name);
        ("pid", num pid);
        ("background", Json.Bool true);
        ( "note",
          str
            "worker running in background; coordinator is woken on \
             worker-done, or poll pool.list / board.list" );
      ]
  else
    let snapshot, timed_out =
      wait_worker name
        ~timeout_ms:(Some (join_timeout_ms input))
        ~kill_on_timeout:
          (Option.value (jbool "killOnTimeout" input) ~default:false)
    in
    if not timed_out then auto_commit_worker name;
    Json.Object
      [
        ("ok", Json.Bool true);
        ("worker", (if timed_out then snapshot else worker_snapshot name));
        ("pid", num pid);
        ("timedOut", Json.Bool timed_out);
      ]

let merge_input defaults item =
  match (defaults, item) with
  | Json.Object default_fields, Json.Object item_fields ->
      let item_keys = List.map fst item_fields in
      Json.Object
        (item_fields
        @ List.filter
            (fun (key, _) -> not (List.mem key item_keys))
            default_fields)
  | _, item -> item

(* Wave: spawn every task first, then join on terminal
   states. A spawn failure is recorded per task and does
   not abort the wave. *)
let parallel_action input context =
  let tasks =
    match jarr "tasks" input with
    | Some tasks -> tasks
    | None -> (
        match jarr "prompts" input with
        | Some prompts ->
            List.map
              (fun prompt ->
                match prompt with
                | Json.String text ->
                    Json.Object [ ("prompt", Json.String text) ]
                | other -> other)
              prompts
        | None -> (
            match jarr "workers" input with
            | Some names ->
                let prompt = prompt_of input in
                List.map
                  (fun name ->
                    Json.Object
                      [ ("name", name); ("prompt", Json.String prompt) ])
                  names
            | None ->
                fail
                  "swarm: parallel needs tasks:[{name?,prompt,...}], \
                   prompts:[...] or workers:[names] with a prompt"))
  in
  if tasks = [] then fail "swarm: parallel needs at least one task";
  let defaults =
    Json.Object
      (List.filter
         (fun (key, _) ->
           List.mem key
             [
               "repo";
               "directory";
               "workspace";
               "model";
               "tier";
               "role";
               "kind";
               "taskKind";
               "quota";
               "agent";
               "worktree";
               "baseRef";
             ])
         (match input with Json.Object fields -> fields | _ -> []))
  in
  (* wave-start lands BEFORE spawning: if anything dies
     mid-wave, the board shows the intended wave and the
     missing worker can be re-dispatched by name *)
  ignore
    (with_state (fun st ->
         ignore
           (append_board st ~channel:"swarm" ~kind:"wave-start"
              ~text:
                (Printf.sprintf "parallel wave: %d task(s) [%s]"
                   (List.length tasks)
                   (String.concat ", "
                      (List.map
                         (fun item ->
                           Option.value (jstr "name" item)
                             ~default:"(unnamed)")
                         tasks)))
              ~from_:"coordinator" ~to_:"" ~task_id:"" ~claim_ref:""
              ~meta:Json.Null);
         ((), true)));
  (* Spawn phase: every task isolated -- one failure
     (non-git explicit worktree, name clash, host error)
     is recorded per task and never stops the rest of the
     wave. spawnMs per task makes a slow spawn visible
     instead of a silent missing worker. *)
  let started =
    List.map
      (fun item ->
        let item = merge_input defaults item in
        let t0 = Unix.gettimeofday () in
        let spawn_ms () =
          int_of_float ((Unix.gettimeofday () -. t0) *. 1000.0)
        in
        try
          let prompt = prompt_of item in
          let name = ensure_worker item context in
          let pid =
            start_run ?parent_session_id:(jstr "sessionID" context) name item
              prompt
          in
          (name, Ok pid, spawn_ms ())
        with Swarm_error message ->
          ( Option.value (jstr "name" item) ~default:"(unnamed)",
            Error message,
            spawn_ms () ))
      tasks
  in
  let await = want_await input in
  let kill_on_timeout =
    Option.value (jbool "killOnTimeout" input) ~default:false
  in
  let deadline =
    if await then
      Some
        (Unix.gettimeofday ()
        +. (float_of_int (join_timeout_ms input) /. 1000.0))
    else None
  in
  let results =
    List.map
      (fun (name, outcome, spawn_ms) ->
        match outcome with
        | Error message ->
            Json.Object
              [
                ("name", str name);
                ("state", str "error");
                ("error", str message);
                ("spawnMs", num spawn_ms);
              ]
        | Ok pid ->
            if not await then
              match worker_snapshot name with
              | Json.Object fields ->
                  Json.Object
                    (fields
                    @ [ ("pid", num pid); ("spawnMs", num spawn_ms) ])
              | other -> other
            else
              let remaining =
                match deadline with
                | Some limit ->
                    Some
                      (max 1
                         (int_of_float
                            ((limit -. Unix.gettimeofday ()) *. 1000.0)))
                | None -> None
              in
              let snapshot, timed_out =
                wait_worker name ~timeout_ms:remaining ~kill_on_timeout
              in
              if not timed_out then auto_commit_worker name;
              let snapshot =
                if timed_out then snapshot else worker_snapshot name
              in
              (match snapshot with
               | Json.Object fields ->
                   Json.Object
                     (fields
                     @ [
                         ("pid", num pid);
                         ("spawnMs", num spawn_ms);
                         ("timedOut", Json.Bool timed_out);
                       ])
               | other -> other))
      started
  in
  let count_state state =
    List.length
      (List.filter
         (fun result -> jstr "state" result = Some state)
         results)
  in
  let degraded =
    List.length
      (List.filter
         (fun result -> jstr "isolation" result = Some "degraded-shared")
         results)
  in
  let auto_init =
    List.length
      (List.filter
         (fun result -> jstr "isolation" result = Some "worktree-auto-init")
         results)
  in
  ignore
    (with_state (fun st ->
         ignore
           (append_board st ~channel:"swarm"
              ~kind:(if await then "wave-done" else "wave-spawned")
              ~text:
                (Printf.sprintf
                   "parallel wave %s: %d done, %d error, %d killed, %d \
                    running%s"
                   (if await then "joined" else "spawned (background)")
                   (count_state "done") (count_state "error")
                   (count_state "killed") (count_state "running")
                   ((if auto_init > 0 then
                       Printf.sprintf
                         ", %d worktree-auto-init (non-git dir auto git \
                          init)"
                         auto_init
                     else "")
                   ^ if degraded > 0 then
                       Printf.sprintf
                         ", %d degraded-shared (git unavailable, no \
                          worktree isolation)"
                         degraded
                     else ""))
              ~from_:"coordinator" ~to_:"" ~task_id:"" ~claim_ref:""
              ~meta:Json.Null);
         ((), true)));
  Json.Object
    [
      ("ok", Json.Bool true);
      ("background", Json.Bool (not await));
      ( "wave",
        Json.Object
          [
            ("total", num (List.length results));
            ("done", num (count_state "done"));
            ("error", num (count_state "error"));
            ("killed", num (count_state "killed"));
            ("running", num (count_state "running"));
            ("queued", num (count_state "queued"));
            ("degradedShared", num degraded);
            ("autoGitInit", num auto_init);
          ] );
      ( "note",
        str
          (if await then
             "joined with a capped wait; still-running workers keep \
              going and wake the coordinator on worker-done"
           else
             "workers running in background; coordinator is woken per \
              worker-done, then land with action land {all:true} or \
              pool.land {name}") );
      ("results", Json.Array results);
    ]

(* ---------- dispatch ---------- *)

(* Session-scoped by default: a coordinator sees its own
   workers; other sessions' (and legacy unbound) workers are
   counted, not listed as residue. scope:"all" is the
   explicit global view. No session in context (panel/CLI)
   keeps the global list, labelled scope "all". *)
let pool_list input context =
  let scope_session =
    match jstr "scope" input with
    | Some "all" -> None
    | _ -> (
        match jstr "sessionID" context with
        | Some id when id <> "" -> Some id
        | _ -> None)
  in
  transact (fun st ->
      let dirty = refresh_all_local st in
      let visible, other =
        match scope_session with
        | None -> (st.workers, 0)
        | Some id ->
            List.partition
              (fun (w : worker) -> w.coordinator_session_id = id)
              st.workers
            |> fun (own, rest) -> (own, List.length rest)
      in
      ( Json.Object
          [
            ("ok", Json.Bool true);
            ( "scope",
              str
                (match scope_session with
                 | Some _ -> "session"
                 | None -> "all") );
            ( "scopeSessionID",
              str (Option.value scope_session ~default:"") );
            ("otherSessionWorkers", num other);
            ("workers", Json.Array (List.map worker_to_json visible));
            ( "retiredNames",
              Json.Array (List.map str st.retired_names) );
            ("config", config_to_json st.config);
            ("allocationRules", allocation_rules_json);
            ("statePath", str (state_path ()));
          ],
        dirty ))

let pool_add input context =
  let name = create_worker input context in
  let prompt = jstr_any [ "prompt"; "task" ] input in
  match prompt with
  | Some prompt when jbool "spawn" input <> Some false ->
      let pid =
        start_run ?parent_session_id:(jstr "sessionID" context) name input
          prompt
      in
      let await =
        Option.value (jbool "await" input) ~default:false
      in
      if await then
        let snapshot, timed_out =
          wait_worker name ~timeout_ms:(Some (join_timeout_ms input))
            ~kill_on_timeout:
              (Option.value (jbool "killOnTimeout" input) ~default:false)
        in
        if not timed_out then auto_commit_worker name;
        Json.Object
          [
            ("ok", Json.Bool true);
            ("worker", (if timed_out then snapshot else worker_snapshot name));
            ("pid", num pid);
            ("timedOut", Json.Bool timed_out);
          ]
      else
        Json.Object
          [
            ("ok", Json.Bool true);
            ("worker", worker_snapshot name);
            ("pid", num pid);
          ]
  | _ ->
      Json.Object
        [ ("ok", Json.Bool true); ("worker", worker_snapshot name) ]

let name_of input =
  match jstr_any [ "name"; "worker" ] input with
  | Some name -> name
  | None -> fail "swarm: this action needs a worker name"

let normalize_action input =
  let raw =
    match jstr "action" input with
    | Some action -> action
    | None -> fail "swarm: missing action (try action:\"help\")"
  in
  let action =
    raw |> lowercase
    |> String.map (fun c -> if c = ' ' || c = '_' || c = '-' then '.' else c)
  in
  let action =
    match jstr_any [ "op"; "subaction" ] input with
    | Some op when not (contains action ".") ->
        action ^ "." ^ lowercase op
    | _ -> action
  in
  match action with
  | "add" -> "pool.add"
  | "kill" -> "pool.kill"
  | "retire" -> "pool.retire"
  | "list" | "status" | "pool" | "pool.status" -> "pool.list"
  | "post" -> "board.post"
  | "claim" -> "board.claim"
  | "review" -> "board.review"
  | "log" | "workflow.log" -> "board.post"
  | "agent" -> "workflow.agent"
  | "land" | "merge" -> "pool.land"
  | "parallel" -> "workflow.parallel"
  | "settings" | "config.get" -> "config"
  | other -> other

let help_json =
  Json.Object
    [
      ("ok", Json.Bool true);
      ( "actions",
        Json.Array
          (List.map str
             [
               "pool.add {name?,prompt?,role?,model?,tier?,kind?,repo?,worktree?,branch?,baseRef?,await?,spawn?}";
               "pool.kill {name}";
               "pool.retire {name,removeWorktree?} (name burned, never reusable)";
               "pool.list {scope? session|all} (default: this coordinator session only)";
               "board.post {text,channel?,kind?,from?,to?,taskId?,meta?} (workflow log = kind log)";
               "board.claim {taskId,from?,repo?} (git refs/claims/<taskId>)";
               "board.review {taskId?,verdict:approve|reject|changes|comment,text,from?}";
               "board.list {channel?,limit?}";
               "schedule {id?,atEpochMs|delayMs,event,channel?} / schedule.list / schedule.cancel {id}";
               "quota {providerID?}";
               "workflow.agent {name?,prompt,role?,model?,tier?,background?,timeoutMs?}";
               "workflow.parallel {tasks:[{name?,prompt,...}],await?,timeoutMs?} (spawn wave, background by default; await joins capped)";
               "pool.land {name,force?} / land {names:[...]|all:true,target?,push?,force?} (done workers only by default, force:true lands error/killed/idle; auto-commit worker branch, merge into target under merge lock, conflict reported)";
               "config / config.set {maxWorkers?,threads? (0..64 concurrency cap, 0=unlimited; /swarm-threads),models:{coordinator,worker,reviewer},tiers:{cheap,standard,strong}}";
             ]) );
      ("allocationRules", allocation_rules_json);
      ( "toolPriority",
        str
          "swarm and sa_vm_run layer, they do not conflict: \
           single-task reads/writes/commands prefer sa_vm_run \
           when present; multi-task parallel work is dispatched \
           with swarm first and each worker then prefers \
           sa_vm_run inside its worktree. Workers cannot \
           dispatch nested swarm waves (board/log/claim/review \
           only)." );
      ("statePath", str (state_path ()));
    ]

(* Host board/wakeup events: append to the local board (dedupe
   worker-done by sessionID+state) so the panel and the next
   coordinator tool call see the wakeup without polling. The
   coordinator session itself is woken by the host notice.
   Completion and wakeup events also advance the queued
   dispatch queue synchronously here: emit_event is a host
   request, so the host services the session.spawn reverse
   RPC promotion issues -- the queue no longer waits for the
   coordinator's next tool call to move. Promotion refresh
   stays local (host_calls_allowed false outside handle):
   the settled worker is already recorded from the event,
   and a session.status round-trip per running worker would
   eat the host's emit_event timeout. *)
let on_host_event event =
  try
    match jstr "type" event with
    | Some "board.message" ->
        let kind = Option.value (jstr "kind" event) ~default:"message" in
        let text = Option.value (jstr "text" event) ~default:"" in
        let meta =
          Option.value (Json.find "meta" event) ~default:Json.Null
        in
        ignore
          (with_state (fun st ->
               let duplicate =
                 (* own mirrored post echoes back via subscription *)
                 (match meta with
                  | Json.Object fields -> List.mem_assoc "localSeq" fields
                  | _ -> false)
                 || kind = "worker-done"
                 && List.exists
                      (fun (entry : board_entry) ->
                        entry.kind = "worker-done" && entry.text = text)
                      st.board
               in
               (* board dedupe must not skip settling the
                  pool record: a redelivered worker-done (or
                  one whose first delivery raced the
                  sessionID recording) is still terminal
                  evidence (audit R5) *)
               let settled = ref false in
               if not duplicate then
                 ignore
                   (append_board st
                      ~channel:
                        (Option.value (jstr "channel" event)
                           ~default:"swarm")
                      ~kind ~text ~from_:"host" ~to_:"coordinator"
                      ~task_id:"" ~claim_ref:"" ~meta);
               (* host child settled: settle the pool record
                  here too, so pool.list (local-only) and
                  auto-commit/land see done without a host
                  session.status round-trip per worker *)
               (if kind = "worker-done" then
                  match (jstr "sessionID" meta, jstr "state" meta) with
                  | Some session_id, Some state ->
                      List.iter
                        (fun (w : worker) ->
                          if
                            w.session_id = session_id && w.state = "running"
                            && (match jint "taskRunId" meta with
                                | Some run_id -> run_id = w.run_id
                                | None -> true)
                          then begin
                            w.state <-
                              (if w.kill_requested then "killed"
                               else if state = "done" then "done"
                               else "error");
                            w.finished_at <- Some (now_ms ());
                            touch w;
                            settled := true
                          end)
                        st.workers
                  | _ -> ());
               ((), (not duplicate) || !settled)));
        if kind = "worker-done" && jstr "state" meta = Some "done" then
          (match jstr "sessionID" meta with
           | Some session_id ->
               let names =
                 transact (fun st ->
                     ( List.filter_map
                         (fun (w : worker) ->
                           if
                             w.session_id = session_id && w.state = "done"
                             && (match jint "taskRunId" meta with
                                 | Some run_id -> run_id = w.run_id
                                 | None -> true)
                           then Some (w.name, w.run_id)
                           else None)
                         st.workers,
                       false ))
               in
               List.iter
                 (fun (name, run_id) ->
                   auto_commit_worker ~expected_run:run_id name)
                 names
           | None -> ());
        (* Any terminal worker-done (done/error/killed, even a
           redelivery) frees a threads slot: promote queued
           dispatches now, inside this event, instead of
           waiting for the next tool call. *)
        if kind = "worker-done" then
          (try promote_queued () with _ -> ())
    | Some "wakeup" ->
        let id = Option.value (jstr "id" event) ~default:"" in
        (* Host event payload is the object registered with
           wakeup.schedule ({text, channel, scheduleId}) or a
           bare string from a host-internal schedule. *)
        let payload = Json.find "event" event in
        let text =
          match payload with
          | Some (Json.String text) when text <> "" -> text
          | Some ((Json.Object _) as object_) -> (
              match jstr_any [ "text"; "message" ] object_ with
              | Some text -> text
              | None -> "scheduled wakeup")
          | _ -> "scheduled wakeup"
        in
        ignore
          (with_state (fun st ->
               (* Dedupe against the local tick: whichever of
                  host timer / tick fires first marks the
                  schedule fired and appends the one board
                  entry; the other sees fired and skips. An
                  unknown id (host-internal wakeup) appends
                  as before. *)
               let sched =
                 if id = "" then None
                 else
                   List.find_opt
                     (fun (s : schedule) -> s.id = id)
                     st.schedules
               in
               match sched with
               | Some sched when sched.fired -> ((), false)
               | Some sched ->
                   sched.fired <- true;
                   ignore
                     (append_board st ~channel:sched.channel
                        ~kind:"wakeup"
                        ~text:
                          (if sched.event <> "" then sched.event
                           else text)
                        ~from_:"swarm" ~to_:"coordinator" ~task_id:""
                        ~claim_ref:""
                        ~meta:
                          (Json.Object
                             [
                               ("scheduleId", str sched.id);
                               ("atEpochMs", num sched.at_ms);
                             ]));
                   ((), true)
               | None ->
                   ignore
                     (append_board st ~channel:"swarm" ~kind:"wakeup"
                        ~text ~from_:"host" ~to_:"coordinator"
                        ~task_id:"" ~claim_ref:"" ~meta:Json.Null);
                   ((), true)));
        (* A wakeup is also a queue-advance point: a slot may
           have freed out-of-band (another process settling a
           worker) with no completion event of its own. *)
        (try promote_queued () with _ -> ())
    | _ -> ()
  with _ -> ()

(* Is the caller itself a swarm worker? Host child sessions
   are recognised by their sessionID in the pool record;
   subprocess workers carry OPENCODE_SWARM_WORKER in the
   environment their plugin host inherits. Workers keep
   board/log/claim/review/list (progress reporting) but may
   not dispatch nested waves, land, kill, or reconfigure --
   dispatch is the coordinator's layer, sa_vm_run is the
   worker's own execution layer. *)
let caller_is_worker context =
  env "OPENCODE_SWARM_WORKER" <> None
  ||
  match jstr "sessionID" context with
  | None -> false
  | Some session_id ->
      transact (fun st ->
          ( List.exists
              (fun (w : worker) ->
                w.session_id <> "" && w.session_id = session_id)
              st.workers,
            false ))

let worker_allowed_action = function
  | "help" | "pool.list" | "board.post" | "board.claim"
  | "board.review" | "board.list" | "quota" | "config" -> true
  | _ -> false

let handle ~input ~context =
  host_calls_allowed := true;
  Fun.protect
    ~finally:(fun () -> host_calls_allowed := false)
    (fun () ->
  try
    ensure_board_subscription ();
    tick ();
    (try promote_queued () with _ -> ());
    let action = normalize_action input in
    if
      (not (worker_allowed_action action)) && caller_is_worker context
    then
      fail
        "swarm: workers do not dispatch nested swarm work \
         (action %s is coordinator-only); do your own task, \
         preferring sa_vm_run when available, and report via \
         workflow.log/board.post"
        action;
    let result =
      match action with
      | "help" -> help_json
      | "pool.add" -> pool_add input context
      | "pool.kill" ->
          let snapshot, warning =
            kill_or_retire (name_of input) ~retire:false
              ~remove_worktree:false
          in
          Json.Object
            [
              ("ok", Json.Bool true);
              ("worker", snapshot);
              ("warning", str warning);
            ]
      | "pool.retire" ->
          let snapshot, warning =
            kill_or_retire (name_of input) ~retire:true
              ~remove_worktree:
                (Option.value (jbool "removeWorktree" input) ~default:false)
          in
          Json.Object
            [
              ("ok", Json.Bool true);
              ("worker", snapshot);
              ("warning", str warning);
            ]
      | "pool.list" -> pool_list input context
      | "board.post" ->
          (* workflow log is a board post with kind log *)
          let input =
            match jstr "action" input with
            | Some raw
              when contains (lowercase raw) "log"
                   && jstr "kind" input = None -> (
                match input with
                | Json.Object fields ->
                    Json.Object (("kind", str "log") :: fields)
                | other -> other)
            | _ -> input
          in
          board_post input
      | "board.claim" -> board_claim input context
      | "board.review" -> board_review input
      | "board.list" -> board_list input
      | "schedule" | "schedule.add" -> schedule_action input
      | "schedule.list" ->
          schedule_action (Json.Object [])
      | "schedule.cancel" -> schedule_cancel input
      | "quota" -> quota_action input
      | "workflow.agent" -> agent_action input context
      | "workflow.parallel" -> parallel_action input context
      | "pool.land" | "workflow.land" | "land" -> land_action input
      | "config" -> config_get ()
      | "config.set" ->
          let result = config_set input in
          (try promote_queued () with _ -> ());
          result
      | other ->
          fail
            "swarm: unknown action %S (try action:\"help\"; actions: \
             pool.add/kill/retire/list, board.post/claim/review/list, \
             schedule, quota, workflow.agent/parallel/log, pool.land, config)"
            other
    in
    Ok result
  with
  | Swarm_error message -> Error message
  | exn -> Error ("swarm: " ^ Printexc.to_string exn))
