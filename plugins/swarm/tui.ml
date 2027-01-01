(* swarm tui part: /swarm panel plus user-named
   /swarm-threads concurrency slash (2026-12-26), panel inside
   the TUI (pool / board / wave / quota / settings), design
   in docs/SWARM-HOOKS.md. Reads and writes the same state
   file as the server part (OPENCODE_SWARM_STATE etc.) via
   Swarm_common: config and pool add/kill/retire go through
   Swarm_common.handle (identical semantics to the swarm
   tool, same lockf + atomic save), so a model set here is
   the model the server allocates from. Per-worker model /
   role / tier edits transact on the same state. Opening
   the panel never spawns workers; every load/write runs
   under dialog_loading (Esc cancels the wait). *)
open Plugin_sdk

module S = Swarm_common

let opt ?description ?category ?(disabled = false) title =
  dialog_option ?description ?category ~disabled title

let sidebar_collapsed_path () =
  Filename.concat (Filename.dirname (S.state_path ()))
    "swarm-sidebar-collapsed"

let sidebar_collapsed () =
  Sys.file_exists (sidebar_collapsed_path ())

(* sidebar.json is shared user config (host reads the same
   <config dir>/sidebar.json for section order, resolved
   through the unified config_dir like the host/cxu --
   a hardcoded $HOME/.config path broke on native Windows
   with no HOME and under custom XDG_CONFIG_HOME):
   preserve unknown top-level fields, never overwrite a
   file we cannot parse, respect an explicit plugins list
   that omits swarm (section disabled -- moving must not
   silently re-enable it), and write atomically so the
   host's per-tick read never sees a torn file. A boundary
   move (already first/last) writes nothing, so pressing
   up on a fresh install does not freeze the defaults
   into a new config file. Failures toast instead of
   raising out of the panel loop (which closed /swarm). *)
let move_sidebar delta =
  let warn message = dialog_toast ~variant:"warning" message in
  let path = Filename.concat (S.config_dir ()) "sidebar.json" in
  (
      (* defaults must name every section visible with no
         sidebar.json: writing this list on the first move
         otherwise silently hides the omitted cxu-lang
         section (listing plugins selects which show) *)
      let defaults =
        [ "swarm"; "cxu-relay"; "cxu-lang"; "todo"; "token" ]
      in
      (* (fields to preserve, current order, explicit?) *)
      let parsed =
        if not (Sys.file_exists path) then Ok ([], defaults, false)
        else
          try
            let ic = open_in path in
            let text =
              Fun.protect ~finally:(fun () -> close_in ic)
                (fun () ->
                  really_input_string ic (in_channel_length ic))
            in
            match Json.parse text with
            | Ok (Json.Object fields) -> (
                match List.assoc_opt "plugins" fields with
                | Some (Json.Array items) ->
                    Ok
                      ( fields,
                        List.filter_map
                          (function
                            | Json.String n -> Some n | _ -> None)
                          items,
                        true )
                | Some _ ->
                    Error
                      "swarm sidebar: sidebar.json plugins is \
                       not a list; not overwriting it"
                | None -> Ok (fields, defaults, false))
            | _ ->
                Error
                  "swarm sidebar: sidebar.json is not valid \
                   JSON; not overwriting it"
          with exn ->
            Error
              ("swarm sidebar: cannot read sidebar.json: "
              ^ Printexc.to_string exn)
      in
      match parsed with
      | Error message -> warn message
      | Ok (_, current, true) when not (List.mem "swarm" current) ->
          warn
            "swarm sidebar section is disabled in \
             sidebar.json (add \"swarm\" to plugins to show it)"
      | Ok (fields, current, _) ->
          (* dedupe preserving first occurrence: with duplicate
             entries the index counted the first swarm while
             removal deleted every copy, so one move jumped
             more than one position *)
          let current =
            List.fold_left
              (fun acc n -> if List.mem n acc then acc else acc @ [ n ])
              [] current
          in
          let index =
            let rec find i = function
              | [] -> 0
              | n :: rest ->
                  if n = "swarm" then i else find (i + 1) rest
            in
            find 0 current
          in
          let target =
            max 0 (min (List.length current - 1) (index + delta))
          in
          if target = index then
            warn
              (if delta < 0 then "swarm sidebar is already first"
               else "swarm sidebar is already last")
          else
            let without =
              List.filter (fun n -> n <> "swarm") current
            in
            let rec insert i = function
              | [] -> [ "swarm" ]
              | x :: rest ->
                  if i = 0 then "swarm" :: x :: rest
                  else x :: insert (i - 1) rest
            in
            let next = insert target without in
            let fields =
              ("plugins",
               Json.Array (List.map (fun n -> Json.String n) next))
              :: List.remove_assoc "plugins" fields
            in
            (try
               S.mkdir_p (Filename.dirname path);
               (* unique tmp: two panels/processes moving at
                  once must not interleave writes into one
                  shared tmp and rename a torn file *)
               let tmp =
                 Printf.sprintf "%s.tmp.%d" path (Unix.getpid ())
               in
               let oc = open_out tmp in
               Fun.protect
                 ~finally:(fun () -> close_out_noerr oc)
                 (fun () ->
                   output_string oc
                     (Json.to_string (Json.Object fields) ^ "\n"));
               Unix.rename tmp path
             with exn ->
               warn
                 ("swarm sidebar: cannot write sidebar.json: "
                 ^ Printexc.to_string exn)))

let toggle_sidebar () =
  let path = sidebar_collapsed_path () in
  try
    if Sys.file_exists path then Sys.remove path
    else begin
      S.mkdir_p (Filename.dirname path);
      let oc = open_out path in
      Fun.protect
        ~finally:(fun () -> close_out_noerr oc)
        (fun () -> output_string oc "1\n")
    end
  with exn ->
    dialog_toast ~variant:"warning"
      ("swarm sidebar: cannot toggle collapse: "
      ^ Printexc.to_string exn)

let trunc n text =
  if String.length text <= n then text
  else S.utf8_truncate text (n - 1) ^ "…"

let or_default model = if model = "" then "(opencode default)" else model

(* S.t falls back to the key itself for unknown keys; a
   state/gate status the locale pack does not know must
   show the raw value, never "swarm.state.<x>" in the UI. *)
let state_label_or_raw state =
  let label = S.state_label state in
  if label = "swarm.state." ^ state then state else label

(* Panel row title state: localized label, plus the raw
   [running] marker the host dialog animator keys on --
   in zh the label alone ([运行中]) never matched it and
   running rows froze again. *)
let state_marker state =
  let label = state_label_or_raw state in
  "[" ^ label ^ "]"
  ^ if state = "running" && label <> "running" then " [running]" else ""

let gate_label_or_raw status =
  let label = S.t ("swarm.gate." ^ status) in
  if label = "swarm.gate." ^ status then status else label

(* ---------- snapshot ---------- *)

type worker_view = {
  name : string;
  role : string;
  model : string;
  model_rule : string;
  model_source : string;
  tier : string;
  task_kind : string;
  state : string;
  pid : int option;
  worktree : string;
  branch : string;
  task : string;
  output_tail : string;
  exit_code : int option;
  allocations : Json.t list;
  isolation : string;
  land_status : string;
  landed_sha : string;
  coordinator_session_id : string;
  session_id : string;
  run_id : int;
  gates : (string * S.gate) list;
  (* branch tip + worktree dirt at snapshot time, only
     computed when a required gate stands passed: land
     re-checks the approve against the tip it actually
     merges (gate_tip_blocking), so a pass followed by a
     manual commit -- or uncommitted edits land would
     auto-commit into a new tip -- is stale-approve there
     while the record still reads passed *)
  tip_sha : string;
  worktree_dirty : bool;
  module_name : string;
  fixed_slot : int;
  round_no : int;
  files_scope : string list;
  audit_status : string;
  delivery_status : string;
  usage : Json.t;
    (* last host session.usage aggregate persisted by the
       server part; Null / available=false renders as an
       em dash, never fabricated zeroes *)
}

type snapshot = {
  cfg : S.config;
  workers : worker_view list;
  retired : string list;
  board : S.board_entry list;
  schedules : S.schedule list;
  last_quota : Json.t option;
  quota_checked_at : int option;
  ledger : Json.t list;
  interfaces : Json.t list;
  efficiency : Json.t;
}

(* Effective gate status as land sees it (blocking_gates):
   required but never recorded (gate enabled after the
   worker finished) is pending, not "off"; a pass recorded
   for an older run, an older branch tip, or before
   uncommitted edits land would auto-commit is stale,
   not passed. *)
let gate_effective_status cfg (w : worker_view) gate (g : S.gate) =
  if g.gate_status = "" then
    if S.gate_required cfg gate then "pending" else "off"
  else if
    g.gate_status = "passed" && S.gate_required cfg gate
    && ((g.gate_run_id <> 0 && g.gate_run_id <> w.run_id)
       || (w.tip_sha <> "" && g.gate_committed_sha <> w.tip_sha)
       || w.worktree_dirty)
  then "stale-approve"
  else g.gate_status

let load_snapshot () : snapshot =
  (* never block on the state lock: fast snapshot read *)
  let st = S.read_snapshot_fast () in
  begin
      (* settle finished pid/board-evidence workers before
         rendering: a bare state read showed completed
         tasks as running in the panel (audit R5). Local
         only -- no host round-trip from the panel load. *)
      ignore (S.refresh_all_local st);
      let workers =
        List.map
          (fun (w : S.worker) ->
            {
              name = w.name;
              role = w.role;
              model = w.model;
              model_rule = w.model_rule;
              model_source = w.model_source;
              tier = w.tier;
              task_kind = w.task_kind;
              state = w.state;
              pid = w.pid;
              worktree = w.worktree;
              branch = w.branch;
              task = w.task;
              output_tail = w.output_tail;
              exit_code = w.exit_code;
              allocations = w.allocations;
              isolation = w.isolation;
              land_status = w.land_status;
              landed_sha = w.landed_sha;
              coordinator_session_id = w.coordinator_session_id;
              session_id = w.session_id;
              run_id = w.run_id;
              gates =
                List.map (fun name -> (name, S.gate_of w name)) S.gate_names;
              tip_sha =
                (if
                   w.branch = "" || w.repo = ""
                   || not
                        (List.exists
                           (fun name ->
                             S.gate_required st.config name
                             && (S.gate_of w name).S.gate_status
                                = "passed")
                           S.gate_names)
                 then ""
                 else
                   let code, sha =
                     S.run_capture (S.git_bin ())
                       [
                         "-C";
                         w.repo;
                         "rev-parse";
                         "--verify";
                         "--quiet";
                         w.branch;
                       ]
                   in
                   if code = 0 then String.trim sha else "");
              worktree_dirty =
                w.branch <> "" && w.worktree <> ""
                && w.worktree <> w.repo
                && List.exists
                     (fun name ->
                       S.gate_required st.config name
                       && (S.gate_of w name).S.gate_status = "passed")
                     S.gate_names
                && Sys.file_exists w.worktree
                && S.worktree_dirty w.worktree;
              module_name = w.module_name;
              fixed_slot = w.fixed_slot;
              round_no = w.round_no;
              files_scope = w.files_scope;
              audit_status = w.audit_status;
              delivery_status = w.delivery_status;
              usage = w.usage;
            })
          st.workers
      in
      {
          cfg = st.config;
          workers;
          retired = st.retired_names;
          board = st.board;
          schedules = st.schedules;
          last_quota = st.last_quota;
          quota_checked_at = st.quota_checked_at;
          ledger = st.ledger;
          interfaces = st.interfaces;
          efficiency = S.efficiency_json st;
        }
  end

(* Async load: None = Esc cancelled the wait. *)
let load_async () =
  (* default 80ms grace: the local snapshot read settles
     inside it, so no Loading dialog flash + dialog
     round-trip on every panel open (grace_ms:0 forced
     one; Esc then raced the panel appearing) *)
  dialog_loading ~title:(S.t "swarm.panel.title")
    ~message:(S.t "swarm.panel.loading")
    load_snapshot

let call_action fields =
  S.handle
    ~input:(Json.Object fields)
    ~context:
      (Json.Object
         ([
            ("directory", Json.String (Sys.getcwd ()));
            (* human panel operator, not the session's agent:
               after Open live session the panel is invoked
               from a worker session, and the nested-dispatch
               guard must not refuse the human's land/kill/
               settings (context is host/panel-constructed,
               a worker agent cannot forge it via tool input) *)
            ("panel", Json.Bool true);
          ]
         @
         match current_session_id () with
         | "" -> []
         | id -> [ ("sessionID", Json.String id) ]))

(* Run a write under the loading dialog; toast on success,
   alert on error/cancel. Returns true when it landed. *)
let run_write_with ~title ~ok_message_of work =
  match
    dialog_loading ~title ~message:(S.t "swarm.panel.working") work
  with
  | None ->
      dialog_toast ~variant:"warning"
        "swarm: cancelled waiting (the write may still land; reopen to check)";
      false
  | Some (Ok result) ->
      dialog_toast (ok_message_of result);
      true
  | Some (Error message) ->
      dialog_alert ~title:"swarm" ~message ();
      false

let run_write ~title ~ok_message work =
  run_write_with ~title ~ok_message_of:(fun _ -> ok_message) work

(* Re-judge from the recorded per-provider entries with
   the same function allocation uses; a stored blanket
   quotaStatus (possibly written by the old float-blind
   code) is never trusted on its own. *)
let quota_status snap =
  match snap.last_quota with
  | Some json ->
      S.quota_status_of_providers
        (Option.value (S.jarr "providers" json) ~default:[])
  | None -> "unknown (never checked)"

let fmt_quota_number = function
  | Some value -> Printf.sprintf "%g" value
  | None -> "?"

let quota_lines snap =
  let head =
    [
      "quota status: " ^ quota_status snap;
      (match snap.quota_checked_at with
       | Some ms ->
           "checked at epoch ms " ^ string_of_int ms
       | None -> "never checked");
    ]
  in
  let providers =
    match snap.last_quota with
    | Some json -> (
        match S.jarr "providers" json with
        | Some [] | None -> [ "providers: none reported" ]
        | Some items ->
            List.map
              (fun item ->
                Printf.sprintf "%s: used %s / limit %s [%s] (source %s)"
                  (Option.value (S.jstr "providerID" item) ~default:"?")
                  (fmt_quota_number (S.jfloat "used" item))
                  (fmt_quota_number (S.jfloat "limit" item))
                  (S.quota_status_of_entry item)
                  (Option.value (S.jstr "source" item) ~default:"?"))
              items)
    | None -> [ "providers: none reported" ]
  in
  let host_error =
    match snap.last_quota with
    | Some json -> (
        match S.jstr "hostError" json with
        | Some "" | None -> []
        | Some message -> [ "host: " ^ message ])
    | None -> []
  in
  head @ providers @ host_error
  @ [
      "";
      "Refresh runs in the server part: ask the coordinator to call";
      "the swarm tool with action \"quota\" (host quota.query RPC);";
      "the result lands here and feeds allocation rule 3.";
      "Unknown quota is shown as unknown, never invented.";
    ]

let rules_text cfg =
  String.concat "\n"
    ([
       "Automatic allocation rules (explicit, in order):";
       "";
     ]
    @ S.allocation_rules
    @ [
        "";
        "Configured models:";
        "  coordinator: " ^ or_default cfg.S.coordinator_model;
        "  worker:      " ^ or_default cfg.S.worker_model;
        "  reviewer:    " ^ or_default cfg.S.reviewer_model;
        "  tier cheap:    " ^ or_default cfg.S.tier_cheap;
        "  tier standard: " ^ or_default cfg.S.tier_standard;
        "  tier strong:   " ^ or_default cfg.S.tier_strong;
        "";
        "Every worker row shows its model + the rule that fired;";
        "open a worker to change its model/role/tier by hand.";
      ])

(* ---------- model picker (select or type) ---------- *)

(* None = cancelled; Some model ("" = opencode default). *)
let model_picker ~title ~current (cfg : S.config) =
  let configured =
    [
      ("coordinator", cfg.coordinator_model);
      ("worker", cfg.worker_model);
      ("reviewer", cfg.reviewer_model);
      ("tier cheap", cfg.tier_cheap);
      ("tier standard", cfg.tier_standard);
      ("tier strong", cfg.tier_strong);
    ]
    |> List.filter (fun (_, model) -> model <> "")
    |> List.fold_left
         (fun acc (label, model) ->
           if List.exists (fun (_, m) -> m = model) acc then acc
           else acc @ [ (label, model) ])
         []
  in
  let rows =
    List.map
      (fun (label, model) ->
        ( model,
          (if model = current then "current · " else "") ^ label ^ " model"
        ))
      configured
    @ [
        ("Custom model id…", "type provider/model by hand");
        ("Clear — opencode default", "no --model flag passed");
      ]
  in
  match
    dialog_select ~title
      ~placeholder:"pick a configured model or type one"
      (List.map (fun (t, d) -> opt ~description:d t) rows)
  with
  | None -> None
  | Some index ->
      let n = List.length configured in
      if index < n then Some (snd (List.nth configured index))
      else if index = n then
        match
          dialog_prompt ~title:(title ^ " — model id")
            ~description:"provider/model, empty clears to the opencode default"
            ~value:current ()
        with
        | None -> None
        | Some text -> Some (String.trim text)
      else Some ""

(* ---------- settings ---------- *)

let save_config fields ok_message =
  ignore
    (run_write ~title:"swarm settings" ~ok_message (fun () ->
         call_action (("action", Json.String "config.set") :: fields)))

(* /swarm-threads (user-named 2026-12-26, a second slash
   beyond /swarm): concurrency cap. No argument opens this
   panel showing current value + running/queued; a number
   argument sets it directly (see command below). Range
   0..64, 0 = unlimited; setting 32 also raises maxWorkers
   to 32 server-side so the pool cap never blocks it. *)
let threads_label threads =
  if threads = 0 then "unlimited" else string_of_int threads

let set_threads n =
  save_config
    [ ("threads", Json.Number (string_of_int n)) ]
    (Printf.sprintf "swarm threads = %s%s" (threads_label n)
       (if n > 0 then " (excess workers queue)" else ""))

let threads_panel () =
  match load_async () with
  | None -> ()
  | Some snap ->
      let running =
        List.length (List.filter (fun w -> w.state = "running") snap.workers)
      in
      let queued =
        List.length (List.filter (fun w -> w.state = "queued") snap.workers)
      in
      (match
         dialog_prompt ~title:"swarm threads (concurrency)"
           ~description:
             (Printf.sprintf
                "current %s · %d running · %d queued · maxWorkers %d. \
                 Enter 1..64 (e.g. 32), 0 = unlimited. Workers beyond \
                 the cap queue FIFO instead of failing."
                (threads_label snap.cfg.S.threads) running queued
                snap.cfg.S.max_workers)
           ~value:(string_of_int snap.cfg.S.threads) ()
       with
      | None -> ()
      | Some text -> (
          match int_of_string_opt (String.trim text) with
          | Some n when n >= 0 && n <= 64 -> set_threads n
          | _ ->
              dialog_alert ~title:"swarm threads"
                ~message:"threads must be an integer in 0..64 (0 = unlimited)"
                ()))

let settings_panel () =
  let rec loop ?current () =
    match load_async () with
    | None -> ()
    | Some snap ->
        let cfg = snap.cfg in
        let model_row label model =
          (label ^ ": " ^ or_default model, "pick or type a model")
        in
        let rows =
          [
            ( "maxWorkers: " ^ string_of_int cfg.S.max_workers,
              S.t "swarm.settings.maxWorkers" );
            ( "threads: "
              ^ (if cfg.S.threads = 0 then "unlimited"
                 else string_of_int cfg.S.threads),
              S.t "swarm.settings.threads" );
            model_row "coordinator model" cfg.coordinator_model;
            model_row "worker model" cfg.worker_model;
            model_row "reviewer model" cfg.reviewer_model;
            model_row "tier cheap model" cfg.tier_cheap;
            model_row "tier standard model" cfg.tier_standard;
            model_row "tier strong model" cfg.tier_strong;
            ( "wakeupIntervalMs: " ^ string_of_int cfg.wakeup_interval_ms,
              "coordinator wakeup interval, 0 = off" );
            ( S.t "swarm.gate.review" ^ " · "
              ^ (if cfg.S.require_review then S.t "swarm.gate.required"
                 else S.t "swarm.gate.off"),
              "land blocked until review gate passed" );
            ( S.t "swarm.gate.test" ^ " · "
              ^ (if cfg.S.require_test then S.t "swarm.gate.required"
                 else S.t "swarm.gate.off"),
              "land blocked until independent test gate passed" );
            ( S.t "swarm.gate.acceptance" ^ " · "
              ^ (if cfg.S.require_acceptance then S.t "swarm.gate.required"
                 else S.t "swarm.gate.off"),
              "land blocked until acceptance gate passed" );
            (S.t "swarm.settings.rules", "how models are picked automatically");
            (S.t "swarm.settings.stateFile", S.state_path ());
            (S.t "swarm.panel.back", "");
          ]
        in
        (match
           dialog_select ?current ~title:(S.t "swarm.settings.title")
             (List.map (fun (t, d) -> opt ~description:d t) rows)
         with
        | None -> ()
        | Some index ->
            let again () = loop ~current:index () in
            let pick_model label current apply =
              match model_picker ~title:label ~current cfg with
              | None -> again ()
              | Some model ->
                  apply model;
                  again ()
            in
            (match index with
             | 0 -> (
                 match
                   dialog_prompt ~title:"maxWorkers"
                     ~value:(string_of_int cfg.max_workers) ()
                 with
                 | None -> again ()
                 | Some text -> (
                     match int_of_string_opt (String.trim text) with
                     | Some n when n >= 1 && n <= 256 ->
                         save_config
                           [ ("maxWorkers", Json.Number (string_of_int n)) ]
                           ("swarm maxWorkers = " ^ string_of_int n);
                         again ()
                     | _ ->
                         dialog_alert ~title:"swarm settings"
                           ~message:"maxWorkers must be an integer in 1..256"
                           ();
                         again ()))
             | 1 -> threads_panel ();
                 again ()
             | 2 ->
                 pick_model "coordinator model" cfg.coordinator_model
                   (fun model ->
                     save_config
                       [
                         ( "models",
                           Json.Object
                             [ ("coordinator", Json.String model) ] );
                       ]
                       ("coordinator model = " ^ or_default model))
             | 3 ->
                 pick_model "worker model" cfg.worker_model (fun model ->
                     save_config
                       [
                         ( "models",
                           Json.Object [ ("worker", Json.String model) ] );
                       ]
                       ("worker model = " ^ or_default model))
             | 4 ->
                 pick_model "reviewer model" cfg.reviewer_model (fun model ->
                     save_config
                       [
                         ( "models",
                           Json.Object [ ("reviewer", Json.String model) ] );
                       ]
                       ("reviewer model = " ^ or_default model))
             | 5 ->
                 pick_model "tier cheap model" cfg.tier_cheap (fun model ->
                     save_config
                       [
                         ( "tiers",
                           Json.Object [ ("cheap", Json.String model) ] );
                       ]
                       ("tier cheap model = " ^ or_default model))
             | 6 ->
                 pick_model "tier standard model" cfg.tier_standard
                   (fun model ->
                     save_config
                       [
                         ( "tiers",
                           Json.Object [ ("standard", Json.String model) ] );
                       ]
                       ("tier standard model = " ^ or_default model))
             | 7 ->
                 pick_model "tier strong model" cfg.tier_strong (fun model ->
                     save_config
                       [
                         ( "tiers",
                           Json.Object [ ("strong", Json.String model) ] );
                       ]
                       ("tier strong model = " ^ or_default model))
             | 8 -> (
                 match
                   dialog_prompt ~title:"wakeupIntervalMs"
                     ~value:(string_of_int cfg.wakeup_interval_ms) ()
                 with
                 | None -> again ()
                 | Some text -> (
                     match int_of_string_opt (String.trim text) with
                     | Some n when n >= 0 ->
                         save_config
                           [
                             ( "wakeupIntervalMs",
                               Json.Number (string_of_int n) );
                           ]
                           ("wakeupIntervalMs = " ^ string_of_int n);
                         again ()
                     | _ ->
                         dialog_alert ~title:"swarm settings"
                           ~message:"wakeupIntervalMs must be an integer >= 0"
                           ();
                         again ()))
             | 9 ->
                 save_config
                   [
                     ( "gates",
                       Json.Object
                         [
                           ( "requireReview",
                             Json.Bool (not cfg.S.require_review) );
                         ] );
                   ]
                   "swarm review gate toggled";
                 again ()
             | 10 ->
                 save_config
                   [
                     ( "gates",
                       Json.Object
                         [
                           ( "requireTest",
                             Json.Bool (not cfg.S.require_test) );
                         ] );
                   ]
                   "swarm test gate toggled";
                 again ()
             | 11 ->
                 save_config
                   [
                     ( "gates",
                       Json.Object
                         [
                           ( "requireAcceptance",
                             Json.Bool (not cfg.S.require_acceptance) );
                         ] );
                   ]
                   "swarm acceptance gate toggled";
                 again ()
             | 12 ->
                 dialog_alert ~title:"swarm allocation rules"
                   ~message:(rules_text cfg) ();
                 again ()
             | 13 ->
                 dialog_alert ~title:"swarm state"
                   ~message:
                     ("state file: " ^ S.state_path ()
                    ^ "\nshared with the server part (same lock, atomic \
                       writes);\nmodels set here are read by the server on \
                       its next allocation.")
                   ();
                 again ()
             | _ -> ()))
  in
  loop ()

(* ---------- worker detail / edit ---------- *)

(* Per-worker token usage formatting (user 2027-01-01):
   same fields and cache-rate formula as the sidebar Token
   usage detail. Unavailable usage is an em dash. *)
let fmt_tokens value =
  let n = int_of_float (Float.round value) in
  let digits = string_of_int (abs n) in
  let len = String.length digits in
  let buf = Buffer.create (len + len / 3) in
  if n < 0 then Buffer.add_char buf '-';
  String.iteri
    (fun i c ->
      if i > 0 && (len - i) mod 3 = 0 then Buffer.add_char buf ',';
      Buffer.add_char buf c)
    digits;
  Buffer.contents buf

let usage_available usage = S.jbool "available" usage = Some true

let usage_costs_label usage =
  match S.jarr "costs" usage with
  | Some (_ :: _ as costs) ->
      costs
      |> List.filter_map (fun entry ->
             match (S.jstr "currency" entry, S.jfloat "amount" entry) with
             | Some currency, Some amount ->
                 let symbol =
                   match currency with
                   | "USD" -> "$"
                   | "CNY" -> "\u{00a5}"
                   | other -> other ^ " "
                 in
                 Some (Printf.sprintf "%s%.4f" symbol amount)
             | _ -> None)
      |> String.concat " + "
  | _ -> "\u{2014}"

let usage_cache_rate usage =
  let input = Option.value (S.jfloat "input" usage) ~default:0. in
  let cache_read = Option.value (S.jfloat "cacheRead" usage) ~default:0. in
  let cache_write =
    Option.value (S.jfloat "cacheWrite" usage) ~default:0.
  in
  let denom = input +. cache_read +. cache_write in
  if denom <= 0. then None else Some (cache_read *. 100. /. denom)

(* Compact roster suffix: tokens + cost, or em dash. *)
let usage_compact usage =
  if not (usage_available usage) then "tokens \u{2014}"
  else
    Printf.sprintf "In %s Out %s Cache %s%s \u{00b7} %s \u{00b7} %d steps"
      (fmt_tokens (Option.value (S.jfloat "input" usage) ~default:0.))
      (fmt_tokens (Option.value (S.jfloat "output" usage) ~default:0.))
      (fmt_tokens
         (Option.value (S.jfloat "cacheRead" usage) ~default:0.
          +. Option.value (S.jfloat "cacheWrite" usage) ~default:0.))
      (match usage_cache_rate usage with
       | Some rate -> Printf.sprintf " (%.1f%%)" rate
       | None -> "")
      (usage_costs_label usage)
      (Option.value (S.jint "steps" usage) ~default:0)


let worker_detail cfg (w : worker_view) =
  (* dialog_alert is a plain-text surface like every other
     host dialog (only sidebar slot texts render ANSI):
     coloring here showed literal "[32;1m✓ w1[0m". Keep
     the detail plain, and strip escapes embedded in
     field text (task/output tail) for the same reason. *)
  let color _code text = text in
  let strip_ansi text =
    let buf = Buffer.create (String.length text) in
    let i = ref 0 in
    while !i < String.length text do
      if
        text.[!i] = '\027' && !i + 1 < String.length text
        && text.[!i + 1] = '['
      then begin
        i := !i + 2;
        while
          !i < String.length text
          && not (text.[!i] >= '@' && text.[!i] <= '~')
        do
          incr i
        done;
        if !i < String.length text then incr i
      end
      else begin
        Buffer.add_char buf text.[!i];
        incr i
      end
    done;
    Buffer.contents buf
  in
  let state_icon, state_color =
    match w.state with
    | "running" -> ("●", "36;1")
    | "done" -> ("✓", "32;1")
    | "error" | "killed" -> ("✗", "31;1")
    | "queued" | "creating" -> ("◐", "33;1")
    | _ -> ("○", "90")
  in
  let row label value =
    "  " ^ color "90" (Printf.sprintf "%-12s" label) ^ value
  in
  strip_ansi
    (String.concat "\n"
    ([
       color state_color (state_icon ^ " " ^ w.name)
       ^ "  " ^ color state_color ("[" ^ state_label_or_raw w.state ^ "]")
       ^ (match w.pid with
          | Some pid -> color "90" ("  pid " ^ string_of_int pid)
          | None -> "")
       ^ (match w.exit_code with
          | Some code -> color "90" ("  exit " ^ string_of_int code)
          | None -> "");
       "";
       color "1" (S.t "swarm.detail.model");
       row "model" (or_default w.model);
       row "rule"
         ((if w.model_rule = "" then "(none recorded)" else w.model_rule)
          ^ if w.model_source = "" then ""
            else " (source: " ^ w.model_source ^ ")");
       row "role"
         (w.role
          ^ (if w.task_kind <> "" then " · kind " ^ w.task_kind else "")
          ^ if w.tier <> "" then " · tier " ^ w.tier else "");
       "";
       color "1" (S.t "swarm.detail.workspace");
       row "worktree" (if w.worktree = "" then "(repo dir)" else w.worktree);
       row "branch" w.branch;
       row "isolation" (if w.isolation = "" then "-" else w.isolation);
       row "land"
         ((if w.land_status = "" then "(not landed)" else w.land_status)
          ^ if w.landed_sha = "" then "" else " " ^ w.landed_sha);
       "";
       color "1" (S.t "swarm.detail.task");
       "  " ^ (if w.task = "" then "(none)" else w.task);
       "";
       color "1" (S.t "swarm.detail.session");
       row "worker"
         (if w.session_id = "" then "(not started)" else w.session_id);
       row "coordinator"
         (if w.coordinator_session_id = "" then "(legacy/unbound)"
          else w.coordinator_session_id);
       color "90" "  Open live session for the realtime waterfall.";
       "";
       color "1" "Token usage";
       (if not (usage_available w.usage) then
          row "usage" "\u{2014} (no usage recorded for this worker session)"
        else
          row "steps"
            (string_of_int
               (Option.value (S.jint "steps" w.usage) ~default:0)));
       (if not (usage_available w.usage) then ""
        else
          row "input"
            (fmt_tokens
               (Option.value (S.jfloat "input" w.usage) ~default:0.)));
       (if not (usage_available w.usage) then ""
        else
          row "output"
            (fmt_tokens
               (Option.value (S.jfloat "output" w.usage) ~default:0.)));
       (if not (usage_available w.usage) then ""
        else
          row "reasoning"
            (fmt_tokens
               (Option.value (S.jfloat "reasoning" w.usage) ~default:0.)));
       (if not (usage_available w.usage) then ""
        else
          row "cache read"
            (fmt_tokens
               (Option.value (S.jfloat "cacheRead" w.usage) ~default:0.)));
       (if not (usage_available w.usage) then ""
        else
          row "cache write"
            (fmt_tokens
               (Option.value (S.jfloat "cacheWrite" w.usage) ~default:0.)));
       (match usage_cache_rate w.usage with
        | Some rate when usage_available w.usage ->
            row "cache rate" (Printf.sprintf "%.1f%%" rate)
        | _ -> "");
       (if not (usage_available w.usage) then ""
        else row "cost" (usage_costs_label w.usage));
       "";
       color "1" (S.t "swarm.detail.gates");
     ]
     @ List.concat_map
         (fun (gate, (g : S.gate)) ->
           let status = gate_effective_status cfg w gate g in
           (* classification/evidence describe a fail verdict;
              the server keeps them after a later pass, and
              showing them under "passed" reads as a current
              failure. Pending keeps the evidence: it is the
              feedback the re-review checks against. *)
           let failing =
             status = "failed" || status = "changes-requested"
           in
           row (S.t ("swarm.gate." ^ gate))
             (gate_label_or_raw status
              ^ (if g.gate_by = "" then "" else " · " ^ g.gate_by)
              ^ (if g.gate_rounds > 0 then
                   " · round " ^ string_of_int g.gate_rounds
                 else "")
              ^ if (not failing) || g.gate_classification = ""
                then ""
                else " · " ^ gate_label_or_raw g.gate_classification)
           ::
           (if
              status = "passed" || status = "off"
              || (g.gate_file = "" && g.gate_evidence = "")
            then []
            else
              [
                "    "
                ^ (if g.gate_file = "" then ""
                   else
                     g.gate_file
                     ^ (if g.gate_line > 0 then
                          ":" ^ string_of_int g.gate_line
                        else "")
                     ^ " ")
                ^ trunc 100 g.gate_evidence;
              ]))
         w.gates
    @ (match w.allocations with
       | [] -> []
       | allocations ->
           "" :: color "1" (S.t "swarm.detail.allocations")
           :: List.map
                (fun alloc ->
                  "  "
                  ^ Option.value (S.jstr "model" alloc) ~default:"(default)"
                  ^ color "90" " via "
                  ^ Option.value
                      (match S.jstr "rule" alloc with
                       | Some rule -> Some rule
                       | None -> S.jstr "modelRule" alloc)
                      ~default:"?"
                  ^ (match S.jstr "modelSource" alloc with
                     | Some source -> color "90" (" (source: " ^ source ^ ")")
                     | None -> ""))
                allocations)
    @
    if w.output_tail = "" then []
    else [ ""; color "1" (S.t "swarm.detail.output"); trunc 1200 w.output_tail ]))

(* Per-worker edits transact on the shared state file. *)
let edit_worker name apply =
  run_write ~title:"swarm worker" ~ok_message:("swarm worker " ^ name ^ " updated")
    (fun () ->
      try
        S.transact (fun st ->
            match S.find_worker st name with
            | None -> S.fail "swarm: no worker named %S" name
            | Some worker ->
                apply worker;
                S.touch worker;
                (Json.Object [ ("ok", Json.Bool true) ], true))
        |> fun json -> Ok json
      with S.Swarm_error message -> Error message)

(* Returns `Opened when the user asked to open the live
   session: open_session only records the request, the
   host switches when the /swarm command returns, so the
   caller must not reopen the swarm panel (that bounced
   the user back to the list and the switch never landed
   until they closed the panel by hand). *)
let worker_panel name =
  let rec loop ?current () =
    match load_async () with
    | None -> `Back
    | Some snap -> (
        match List.find_opt (fun w -> w.name = name) snap.workers with
        | None ->
            dialog_alert ~title:"swarm"
              ~message:
                (S.t ~values:[ ("name", name) ] "swarm.worker.gone")
              ();
            `Back
        | Some w ->
            let required_gates =
              List.filter
                (fun gate -> S.gate_required snap.cfg gate)
                S.gate_names
            in
            let gate_rows =
              List.concat_map
                (fun gate ->
                  let g = List.assoc gate w.gates in
                  let label = S.t ("swarm.gate." ^ gate) in
                  let desc =
                    gate_label_or_raw
                      (gate_effective_status snap.cfg w gate g)
                    ^ (if g.gate_by = "" then "" else " · " ^ g.gate_by)
                    ^ if g.gate_rounds > 0 then
                        " · round " ^ string_of_int g.gate_rounds
                      else ""
                  in
                  [
                    ( S.t ~values:[ ("gate", label) ] "swarm.gate.pass",
                      desc );
                    ( S.t ~values:[ ("gate", label) ] "swarm.gate.fail",
                      desc
                      ^ if gate = "test" then
                          " · evidence + classification required"
                        else " · evidence required" );
                  ])
                required_gates
            in
            let rows =
              [
                ( w.name ^ " " ^ state_marker w.state ^ " "
                  ^ or_default w.model,
                  "rule: "
                  ^ (if w.model_rule = "" then "-" else w.model_rule)
                  ^ " · " ^ w.role );
                ( S.t "swarm.worker.openSession",
                  "main TUI waterfall: messages, tools, progress, realtime" );
                (S.t "swarm.worker.details",
                 "worktree, task, allocation history, output");
                (S.t "swarm.worker.setModel",
                 "manual pick/type; sticks (explicit)");
                (S.t "swarm.worker.setRole",
                 "coordinator / worker / reviewer");
                (S.t "swarm.worker.setTier",
                 "cheap / standard / strong / none");
                ( S.t "swarm.worker.land",
                  "auto-commit branch + merge into current branch; conflict reported, main untouched" );
                (S.t "swarm.worker.kill",
                 "SIGTERM process group, SIGKILL after grace");
                ( S.t "swarm.worker.retire",
                  "free the slot; the name is burned (next dispatch \
                   auto-increments, e.g. foo-2)" );
              ]
              @ gate_rows
              @ [ (S.t "swarm.panel.back", "") ]
            in
            (match
               dialog_select ?current ~title:("swarm worker " ^ name)
                 (List.map (fun (t, d) -> opt ~description:d t) rows)
             with
            | None -> `Back
            | Some index ->
                let again () = loop ~current:index () in
                (match index with
                 | 1 ->
                     if w.session_id <> "" then begin
                       open_session w.session_id;
                       `Opened
                     end
                     else begin
                       dialog_alert ~title:("swarm worker " ^ name)
                         ~message:
                           "no live session yet (queued/idle worker)"
                         ();
                       again ()
                     end
                 | 0 | 2 ->
                     dialog_alert ~title:("swarm worker " ^ name)
                       ~message:(worker_detail snap.cfg w) ();
                     again ()
                 | 3 -> (
                     match
                       model_picker ~title:(name ^ " model") ~current:w.model
                         snap.cfg
                     with
                     | None -> again ()
                     | Some model ->
                         ignore
                           (edit_worker name (fun worker ->
                                (* Fixed manual pick: the unified
                                   model_source field is what the
                                   scheduler sticks on; model_rule
                                   is display text only. *)
                                worker.S.model <- model;
                                worker.model_rule <- "explicit";
                                worker.model_source <- "panel";
                                worker.allocations <-
                                  worker.allocations
                                  @ [
                                      Json.Object
                                        [
                                          ("model", Json.String model);
                                          ("rule", Json.String "explicit");
                                          ( "modelRule",
                                            Json.String "explicit" );
                                          ( "modelSource",
                                            Json.String "panel" );
                                          ("at", S.num (S.now_ms ()));
                                        ];
                                    ]));
                         again ())
                 | 4 -> (
                     match
                       dialog_select ~title:(name ^ " role")
                         (List.map opt
                            [ "coordinator"; "worker"; "reviewer" ])
                     with
                     | None -> again ()
                     | Some i ->
                         let role =
                           List.nth [ "coordinator"; "worker"; "reviewer" ] i
                         in
                         ignore
                           (edit_worker name (fun worker ->
                                (* A role pick must move the
                                   model too: allocation only
                                   reads role from the dispatch
                                   input, so writing w.role alone
                                   was re-inferred away on the
                                   next run and the row changed
                                   nothing. Record it as a fixed
                                   panel assignment of the role
                                   model, like a model pick. *)
                                let model =
                                  S.role_model snap.cfg role
                                in
                                worker.S.role <- role;
                                worker.model <- model;
                                worker.model_rule <-
                                  "role:" ^ role ^ " (panel)";
                                worker.model_source <- "panel";
                                worker.tier <- "";
                                worker.allocations <-
                                  worker.allocations
                                  @ [
                                      Json.Object
                                        [
                                          ("model", Json.String model);
                                          ( "rule",
                                            Json.String
                                              ("role:" ^ role
                                             ^ " (panel)") );
                                          ( "modelRule",
                                            Json.String
                                              ("role:" ^ role
                                             ^ " (panel)") );
                                          ( "modelSource",
                                            Json.String "panel" );
                                          ("role", Json.String role);
                                          ("at", S.num (S.now_ms ()));
                                        ];
                                    ]));
                         again ())
                 | 5 -> (
                     match
                       dialog_select ~title:(name ^ " tier")
                         (List.map opt
                            [ "cheap"; "standard"; "strong"; "(none)" ])
                     with
                     | None -> again ()
                     | Some i ->
                         let tier =
                           List.nth [ "cheap"; "standard"; "strong"; "" ] i
                         in
                         ignore
                           (edit_worker name (fun worker ->
                                (* Same for tier: w.tier alone is
                                   never read by allocation (the
                                   dispatch input is), so resolve
                                   the tier model now and mark
                                   the assignment source "tier"
                                   (sticky), exactly as an
                                   explicit tier dispatch records
                                   it. "(none)" returns the worker
                                   to automatic allocation on its
                                   next run. *)
                                worker.S.tier <- tier;
                                if tier = "" then begin
                                  worker.model_rule <- "";
                                  worker.model_source <- "auto"
                                end
                                else begin
                                  let tier_model =
                                    S.tier_model snap.cfg tier
                                  in
                                  let model, rule =
                                    if tier_model <> "" then
                                      (tier_model, "tier:" ^ tier)
                                    else
                                      ( S.role_model snap.cfg
                                          worker.S.role,
                                        "tier:" ^ tier
                                        ^ "-unconfigured:role:"
                                        ^ worker.S.role )
                                  in
                                  worker.model <- model;
                                  worker.model_rule <- rule;
                                  worker.model_source <- "tier";
                                  worker.allocations <-
                                    worker.allocations
                                    @ [
                                        Json.Object
                                          [
                                            ( "model",
                                              Json.String model );
                                            ("rule", Json.String rule);
                                            ( "modelRule",
                                              Json.String rule );
                                            ( "modelSource",
                                              Json.String "tier" );
                                            ("tier", Json.String tier);
                                            ("at", S.num (S.now_ms ()));
                                          ];
                                      ]
                                end));
                         again ())
                 | 6 ->
                     if
                       dialog_confirm ~title:("Land " ^ name ^ "?")
                         ~message:
                           "Auto-commit the worker branch and merge it \
                            into the repo current branch (merge lock, \
                            one at a time). Conflict aborts cleanly."
                         ~confirm_label:"Land" ()
                     then
                       ignore
                         (run_write ~title:"swarm land"
                            ~ok_message:("swarm worker " ^ name ^ " land attempted (see board)")
                            (fun () ->
                              call_action
                                [
                                  ("action", Json.String "pool.land");
                                  ("name", Json.String name);
                                ]));
                     again ()
                 | 7 ->
                     if
                       dialog_confirm ~title:("Kill " ^ name ^ "?")
                         ~message:
                           "SIGTERM the worker process group (SIGKILL \
                            after 2s grace)."
                         ~confirm_label:"Kill" ()
                     then
                       ignore
                         (run_write_with ~title:"swarm kill"
                            ~ok_message_of:(fun result ->
                              (* kill on an idle/done worker is
                                 a no-op in the pool; saying
                                 "killed" would lie about the
                                 state the panel then shows *)
                              match
                                match Json.find "worker" result with
                                | Some worker -> S.jstr "state" worker
                                | None -> None
                              with
                              | Some "killed" ->
                                  "swarm worker " ^ name ^ " killed"
                              | Some state ->
                                  "swarm worker " ^ name ^ " is "
                                  ^ state ^ "; nothing to kill"
                              | None ->
                                  "swarm worker " ^ name
                                  ^ " kill attempted (see board)")
                            (fun () ->
                              call_action
                                [
                                  ("action", Json.String "pool.kill");
                                  ("name", Json.String name);
                                ]));
                     again ()
                 | 8 ->
                     if
                       dialog_confirm ~title:("Retire " ^ name ^ "?")
                         ~message:
                           "Kill if running, free the pool slot. The name \
                            is burned; dispatching it again \
                            auto-increments (e.g. foo-2). Worktree \
                            is kept."
                         ~confirm_label:"Retire" ()
                     then
                       if
                         run_write ~title:"swarm retire"
                           ~ok_message:("swarm worker " ^ name ^ " retired")
                           (fun () ->
                             call_action
                               [
                                 ("action", Json.String "pool.retire");
                                 ("name", Json.String name);
                               ])
                       then `Back
                       else again ()
                     else again ()
                 | index
                   when index >= 9
                        && index < 9 + (2 * List.length required_gates) ->
                     let gate = List.nth required_gates ((index - 9) / 2) in
                     let passed = (index - 9) mod 2 = 0 in
                     if passed then begin
                       ignore
                         (run_write ~title:"swarm gate"
                            ~ok_message:("swarm gate " ^ gate ^ " passed")
                            (fun () ->
                              call_action
                                [
                                  ("action", Json.String "pool.gate");
                                  ("name", Json.String name);
                                  ("gate", Json.String gate);
                                  ("status", Json.String "passed");
                                  ("by", Json.String "panel");
                                  (* human operator verdict: the
                                     same-reviewer / loop-cap rules
                                     guard agent re-review loops;
                                     without these the panel row
                                     dead-ends whenever another
                                     reviewer (or the cap) got
                                     there first *)
                                  ("reassign", Json.Bool true);
                                  ("planChange", Json.Bool true);
                                ]));
                       again ()
                     end
                     else
                       (match
                          dialog_prompt
                            ~title:("swarm gate " ^ gate ^ " evidence")
                            ~description:
                              "precise evidence: file:line and/or test output"
                            ()
                        with
                        | None -> again ()
                        | Some raw_evidence -> (
                            let evidence = String.trim raw_evidence in
                            if evidence = "" then begin
                              (* whitespace-only passed the
                                 server's evidence <> "" check *)
                              dialog_alert ~title:"swarm gate"
                                ~message:
                                  "evidence is required: file:line \
                                   and/or test output"
                                ();
                              again ()
                            end
                            else
                              (* classification is only required
                                 (and only meaningful) for the
                                 test gate; asking it for review /
                                 acceptance stored a bogus
                                 product/test-error on them *)
                              let classification =
                                if gate <> "test" then Some None
                                else
                                  match
                                    dialog_select
                                      ~title:"classification"
                                      (List.map opt
                                         [
                                           S.t
                                             "swarm.gate.product-error";
                                           S.t "swarm.gate.test-error";
                                         ])
                                  with
                                  | None -> None
                                  | Some cls ->
                                      Some
                                        (Some
                                           (if cls = 0 then
                                              "product-error"
                                            else "test-error"))
                              in
                              match classification with
                              | None -> again ()
                              | Some classification ->
                                  ignore
                                    (run_write ~title:"swarm gate"
                                       ~ok_message:
                                         ("swarm gate " ^ gate
                                        ^ " failed")
                                       (fun () ->
                                         call_action
                                           ([
                                              ( "action",
                                                Json.String "pool.gate" );
                                              ("name", Json.String name);
                                              ("gate", Json.String gate);
                                              ( "status",
                                                Json.String
                                                  "changes-requested" );
                                              ("by", Json.String "panel");
                                              ( "evidence",
                                                Json.String evidence );
                                              ("reassign", Json.Bool true);
                                              ( "planChange",
                                                Json.Bool true );
                                            ]
                                           @
                                           match classification with
                                           | None -> []
                                           | Some cls ->
                                               [
                                                 ( "classification",
                                                   Json.String cls );
                                               ])));
                                  again ()))
                 | _ -> `Back)))
  in
  loop ()

(* ---------- add worker form ---------- *)

let add_worker_form () =
  match
    dialog_prompt ~title:"swarm add worker — name"
      ~description:
        "empty = auto name; a retired name auto-increments (foo-2)"
      ~placeholder:"e.g. fix-auth" ()
  with
  | None -> ()
  | Some name_text -> (
      let name = String.trim name_text in
      match
        dialog_select ~title:"swarm add worker — role"
          (List.map
             (fun (t, d) -> opt ~description:d t)
             [
               ("worker", "code/test tasks");
               ("reviewer", "review tasks");
               ("coordinator", "plan tasks");
             ])
      with
      | None -> ()
      | Some role_index -> (
          let role =
            List.nth [ "worker"; "reviewer"; "coordinator" ] role_index
          in
          match load_async () with
          | None -> ()
          | Some snap -> (
              (* model: allocation rules, or manual pick/type *)
              let model_choice =
                match
                  dialog_select ~title:"swarm add worker — model"
                    [
                      opt
                        ~description:
                          "explicit rules decide; result + rule shown on \
                           the worker row"
                        "Automatic (allocation rules)";
                      opt ~description:"pick or type a model by hand"
                        "Manual model…";
                    ]
                with
                | None -> None
                | Some 0 -> Some None
                | Some _ -> (
                    match
                      model_picker ~title:"worker model" ~current:"" snap.cfg
                    with
                    | None -> None
                    | Some model -> Some (Some model))
              in
              match model_choice with
              | None -> ()
              | Some model -> (
                  match
                    dialog_prompt ~title:"swarm add worker — task"
                      ~description:
                        "empty = create idle; with a task it starts \
                         running in its own git worktree"
                      ~placeholder:"task prompt" ()
                  with
                  | None -> ()
                  | Some task_text ->
                      let task = String.trim task_text in
                      let fields =
                        [ ("action", Json.String "pool.add");
                          ("role", Json.String role) ]
                        @ (if name = "" then []
                           else [ ("name", Json.String name) ])
                        @ (match model with
                           | Some model -> [ ("model", Json.String model) ]
                           | None -> [])
                        @
                        if task = "" then []
                        else [ ("prompt", Json.String task) ]
                      in
                      ignore
                        (run_write_with ~title:"swarm add worker"
                           (* toast the actual created name: a
                              retired requested name
                              auto-increments (foo-2), and an
                              empty name is auto-generated *)
                           ~ok_message_of:(fun result ->
                             let actual =
                               match Json.find "worker" result with
                               | Some worker -> S.jstr "name" worker
                               | None -> None
                             in
                             "swarm worker added"
                             ^
                             match actual with
                             | Some actual when actual <> "" ->
                                 ": " ^ actual
                             | _ ->
                                 if name = "" then "" else ": " ^ name)
                           (fun () -> call_action fields))))))

(* ---------- board / wave ---------- *)

let wave_lines ?workers snap =
  let snap =
    match workers with
    | None -> snap
    | Some workers -> { snap with workers }
  in
  let counts =
    [ "running"; "queued"; "idle"; "creating"; "done"; "error"; "killed";
      "retired" ]
    |> List.map (fun state ->
           ( state,
             List.length
               (List.filter (fun w -> w.state = state) snap.workers) ))
    |> List.filter (fun (_, n) -> n > 0)
    |> List.map (fun (state, n) -> state ^ " " ^ string_of_int n)
  in
  let wave_entries =
    List.filter
      (fun (e : S.board_entry) ->
        e.kind = "wave-start" || e.kind = "wave-done")
      snap.board
  in
  let last_wave =
    match List.rev wave_entries with
    | [] -> [ "no wave yet (workflow.parallel posts wave-start/wave-done)" ]
    | entries ->
        List.filteri (fun i _ -> i < 4) entries
        |> List.map (fun (e : S.board_entry) ->
               Printf.sprintf "#%d [%s] %s" e.seq e.kind e.text)
  in
  [
    "pool: "
    ^ (if counts = [] then "empty" else String.concat " · " counts);
    Printf.sprintf "active %d / pool cap %d"
      (List.length
         (List.filter
            (fun w ->
              w.state <> "retired"
              && not (w.state = "queued" && w.isolation = "pending-pool"))
            snap.workers))
      (max snap.cfg.S.max_workers snap.cfg.S.threads);
    Printf.sprintf "threads %s · running %d · queued %d"
      (threads_label snap.cfg.S.threads)
      (List.length (List.filter (fun w -> w.state = "running") snap.workers))
      (List.length (List.filter (fun w -> w.state = "queued") snap.workers));
    "";
    "latest wave events:";
  ]
  @ last_wave
  @ [
      "";
      (let stats =
         Json.Object
           [
             ("total", S.num (List.length snap.ledger));
           ]
       in
       ignore stats;
       Printf.sprintf
         "ledger: %d entries (transcribed %d · verified %d · pending %d) · interfaces %d"
         (List.length snap.ledger)
         (List.length
            (List.filter
               (fun e -> S.jstr "status" e = Some "transcribed")
               snap.ledger))
         (List.length
            (List.filter
               (fun e -> S.jstr "status" e = Some "verified")
               snap.ledger))
         (List.length
            (List.filter
               (fun e -> S.jstr "status" e = Some "pending")
               snap.ledger))
         (List.length snap.interfaces));
      Printf.sprintf
        "efficiency: rounds %d · files %d/%d (%d%%) · queue %dms · run %dms · audit %dms · reused %d · handoffs %d"
        (Option.value (S.jint "rounds" snap.efficiency) ~default:0)
        (Option.value (S.jint "filesDone" snap.efficiency) ~default:0)
        (Option.value (S.jint "filesTotal" snap.efficiency) ~default:0)
        (Option.value (S.jint "completionPct" snap.efficiency) ~default:0)
        (Option.value (S.jint "queueWaitMs" snap.efficiency) ~default:0)
        (Option.value (S.jint "runMs" snap.efficiency) ~default:0)
        (Option.value (S.jint "auditMs" snap.efficiency) ~default:0)
        (Option.value (S.jint "reusedRounds" snap.efficiency) ~default:0)
        (Option.value (S.jint "handoffCreations" snap.efficiency)
           ~default:0);
    ]
  @ (let available =
       List.filter (fun w -> usage_available w.usage) snap.workers
     in
     if available = [] then
       [ "tokens: \u{2014} (no worker usage yet)" ]
     else
       let sum name =
         List.fold_left
           (fun acc w ->
             acc +. Option.value (S.jfloat name w.usage) ~default:0.)
           0. available
       in
       let steps =
         List.fold_left
           (fun acc w ->
             acc + Option.value (S.jint "steps" w.usage) ~default:0)
           0 available
       in
       let costs = ref [] in
       List.iter
         (fun w ->
           List.iter
             (fun entry ->
               match (S.jstr "currency" entry, S.jfloat "amount" entry) with
               | Some currency, Some amount ->
                   let prev =
                     Option.value (List.assoc_opt currency !costs)
                       ~default:0.
                   in
                   costs :=
                     (currency, prev +. amount)
                     :: List.remove_assoc currency !costs
               | _ -> ())
             (Option.value (S.jarr "costs" w.usage) ~default:[]))
         available;
       let costs_label divisor =
         !costs
         |> List.map (fun (currency, amount) ->
                let symbol =
                  match currency with
                  | "USD" -> "$"
                  | "CNY" -> "\u{00a5}"
                  | other -> other ^ " "
                in
                Printf.sprintf "%s%.4f" symbol (amount /. divisor))
         |> String.concat " + "
       in
       let verified =
         List.length
           (List.filter
              (fun e -> S.jstr "status" e = Some "verified")
              snap.ledger)
       in
       let input = sum "input" in
       let cache_read = sum "cacheRead" in
       let cache_write = sum "cacheWrite" in
       let denom = input +. cache_read +. cache_write in
       [
         Printf.sprintf
           "tokens (wave, %d/%d workers): In %s \u{00b7} Out %s \u{00b7} Reason %s \u{00b7} Cache read %s \u{00b7} Cache write %s%s \u{00b7} Cost %s \u{00b7} Steps %d"
           (List.length available) (List.length snap.workers)
           (fmt_tokens input)
           (fmt_tokens (sum "output"))
           (fmt_tokens (sum "reasoning"))
           (fmt_tokens cache_read) (fmt_tokens cache_write)
           (if denom <= 0. then ""
            else
              Printf.sprintf " \u{00b7} Cache rate %.1f%%"
                (cache_read *. 100. /. denom))
           (if !costs = [] then "\u{2014}" else costs_label 1.)
           steps;
       ]
       @
       if verified = 0 || !costs = [] then
         [ "cost per verified item: \u{2014} (nothing verified yet)" ]
       else
         [
           Printf.sprintf "cost per verified item (%d verified): %s"
             verified
             (costs_label (float_of_int verified));
         ])
  @ (match S.jarr "suggestions" snap.efficiency with
     | Some (_ :: _ as items) ->
         "efficiency hints:"
         :: List.filter_map
              (fun item ->
                match Json.as_string item with
                | Some text -> Some ("- " ^ text)
                | None -> None)
              items
     | _ -> [])
  @ (match snap.schedules with
     | [] -> []
     | schedules ->
         "" :: "pending wakeups:"
         :: List.map
              (fun (s : S.schedule) ->
                Printf.sprintf "%s at %d%s: %s" s.id s.at_ms
                  (if s.fired then " (fired)" else "")
                  s.event)
              schedules)

(* ---------- main panel: agy-style swarm board ----------
   User 2026-12-28: agy /swarm board confirmed working,
   copy its shape -- title Swarm board "name" · N posts ·
   [follow: on/off]; Roster (members, waiting, model,
   status dots, killed); Posts (#seq time author @to
   summary, selected highlighted); Message (selected post
   full text); footer Post x/y + tab switch pane · enter
   hide message · space expand · p filter · f follow ·
   z zoom · esc back. Zoom expands each roster member
   (role/model/conversation id) and the title carries the
   visible range (2-4 of 10). Data is the real board/pool
   snapshot, session-scoped by default as before; the
   management rows (add/wave/quota/settings/sidebar)
   stay as a Controls section so no function is lost.
   Keys ride the generic dialog_select_actions interface;
   follow redraws live via its watch (new board seq). *)

let swarm_panel () =
  let session_id = current_session_id () in
  let follow = ref true in
  let zoom = ref false in
  let expanded = ref false in
  let show_message = ref true in
  let board_filter = ref "" in
  let pane = ref `Posts in
  let selected_seq = ref None in
  let rec loop ?current ?(global = false) () =
    match load_async () with
    | None -> Ok []
    | Some snap ->
        let own, other =
          List.partition
            (fun w ->
              session_id <> "" && w.coordinator_session_id = session_id)
            snap.workers
        in
        let visible = if global then snap.workers else own in
        let members =
          List.filter (fun w -> w.state <> "retired" && w.state <> "killed") visible
        in
        let killed =
          List.filter
            (fun w -> w.state = "killed" || w.state = "retired")
            visible
          |> List.map (fun w -> w.name)
        in
        let killed =
          killed
          @ List.filter (fun n -> not (List.mem n killed)) snap.retired
        in
        let waiting =
          List.length
            (List.filter
               (fun w ->
                 w.state = "queued" || w.state = "idle"
                 || w.state = "creating")
               members)
        in
        let models =
          List.map (fun w -> or_default w.model) members
          |> List.sort_uniq String.compare
        in
        let model_label =
          match models with
          | [] -> ""
          | [ one ] -> " · all on " ^ one
          | _ -> " · mixed models"
        in
        (* board scoped like the old panel: this session's
           workers (from/to/task/meta), global = everything *)
        let scoped_board =
          if global then snap.board
          else
            let names = List.map (fun w -> w.name) visible in
            let session_ids =
              List.filter_map
                (fun w ->
                  if w.session_id = "" then None else Some w.session_id)
                visible
            in
            List.filter
              (fun (e : S.board_entry) ->
                List.mem e.from_ names || List.mem e.to_ names
                || List.mem e.task_id names
                || (match S.jstr "worker" e.meta with
                    | Some name -> List.mem name names
                    | None -> false)
                || match S.jstr "sessionID" e.meta with
                   | Some id -> List.mem id session_ids
                   | None -> false)
              snap.board
        in
        let contains_ci hay needle =
          let hay = String.lowercase_ascii hay in
          let needle = String.lowercase_ascii needle in
          let nh = String.length hay and nn = String.length needle in
          let rec go i =
            i + nn <= nh
            && (String.sub hay i nn = needle || go (i + 1))
          in
          nn = 0 || go 0
        in
        let posts =
          if !board_filter = "" then scoped_board
          else
            List.filter
              (fun (e : S.board_entry) ->
                contains_ci e.text !board_filter
                || contains_ci e.from_ !board_filter
                || contains_ci e.to_ !board_filter
                || contains_ci e.kind !board_filter)
              scoped_board
        in
        (* follow pins selection to the latest post; otherwise
           keep the user's selected seq across redraws *)
        let selected_post =
          match posts with
          | [] -> None
          | _ ->
              if !follow then Some (List.nth posts (List.length posts - 1))
              else
                (match !selected_seq with
                 | Some seq -> (
                     match
                       List.find_opt
                         (fun (e : S.board_entry) -> e.seq = seq)
                         posts
                     with
                     | Some _ as found -> found
                     | None ->
                         Some (List.nth posts (List.length posts - 1)))
                 | None -> Some (List.nth posts (List.length posts - 1)))
        in
        (match selected_post with
         | Some e -> selected_seq := Some e.seq
         | None -> ());
        let time_label ms =
          if ms <= 0 then "--:--"
          else
            let tm = Unix.localtime (float_of_int ms /. 1000.0) in
            Printf.sprintf "%02d:%02d" tm.Unix.tm_hour tm.Unix.tm_min
        in
        let state_dot state =
          match state with
          | "running" -> "●"
          | "creating" | "queued" -> "◐"
          | "done" -> "✓"
          | "error" | "killed" -> "✗"
          | _ -> "○"
        in
        let roster_header =
          Printf.sprintf "%s · %d members, %d waiting%s"
            (S.t "swarm.board.roster")
            (List.length members) waiting model_label
        in
        let roster_rows =
          List.map
            (fun w ->
              let status = state_label_or_raw w.state in
              let detail =
                if !zoom then
                  Printf.sprintf "role %s · model %s · conversation %s"
                    (if w.role = "" then "-" else w.role)
                    (or_default w.model)
                    (if w.session_id = "" then "-" else w.session_id)
                else
                  (if w.module_name = "" then ""
                   else w.module_name ^ " r" ^ string_of_int w.round_no ^ " · ")
                  ^ (if w.delivery_status = "empty" then "EMPTY-DELIVERY · "
                     else if w.audit_status <> "" then
                       "audit:" ^ w.audit_status ^ " · "
                     else "")
                  ^ (if w.role = "" then "" else w.role ^ " · ")
                  ^ or_default w.model
                  ^ " · " ^ usage_compact w.usage
                  ^ if w.task = "" then ""
                    else " · " ^ trunc 50 w.task
              in
              ( `Worker w.name,
                Printf.sprintf "%s %s  %s" (state_dot w.state) w.name
                  status,
                detail,
                roster_header ))
            members
          @ (match killed with
             | [] -> []
             | names ->
                 [
                   ( `Noop,
                     Printf.sprintf "· killed (%d): %s"
                       (List.length names)
                       (String.concat ", " names),
                     "",
                     roster_header );
                 ])
          @ (if members = [] then
               [
                 ( `Noop,
                   S.t "swarm.board.noMembers",
                   "",
                   roster_header );
               ]
             else [])
        in
        (* pixel bee (user 2026-12-28, self-drawn terminal
           art after the agy board mark, not their asset):
           wings, yellow body, black stripes; rows truncate
           harmlessly on narrow terminals, footer/sidebar
           degrade to the single bee glyph *)
        let bee_rows =
          [
            (`Noop, "  \\  /", "", roster_header);
            (`Noop, " \u{2584}\u{2588}\u{2588}\u{2584}  swarm", "", roster_header);
            (`Noop, " \u{2588}\u{25ac}\u{2588}\u{25ac}\u{2588}", "", roster_header);
            (`Noop, "  \u{2580}\u{2588}\u{2580}", "", roster_header);
          ]
        in
        let posts_header =
          Printf.sprintf "%s · %d total%s" (S.t "swarm.board.posts")
            (List.length posts)
            (if !board_filter = "" then ""
             else " · filter: " ^ !board_filter)
        in
        let post_rows =
          List.map
            (fun (e : S.board_entry) ->
              let marker =
                match selected_post with
                | Some sel when sel.seq = e.seq -> "> "
                | _ -> "  "
              in
              ( `Post e.seq,
                Printf.sprintf "%s#%d %s %s %s%s" marker e.seq
                  (time_label e.board_created_at)
                  (if e.from_ = "" then "-" else e.from_)
                  (if e.to_ = "" then "" else "@" ^ e.to_ ^ " ")
                  (trunc (if !zoom then 140 else 90)
                     (String.map
                        (fun c -> if c = '\n' then ' ' else c)
                        e.text)),
                e.kind
                ^ (if e.channel = "" then "" else " · " ^ e.channel),
                posts_header ))
            posts
          @ (if posts = [] then
               [
                 ( `Noop,
                   S.t "swarm.board.noPosts",
                   "",
                   posts_header );
               ]
             else [])
        in
        let message_rows =
          if not !show_message then []
          else
            match selected_post with
            | None -> []
            | Some e ->
                let header =
                  Printf.sprintf "%s · #%d %s · %s"
                    (S.t "swarm.board.message") e.seq
                    (if e.from_ = "" then "-" else e.from_)
                    (time_label e.board_created_at)
                in
                let lines = String.split_on_char '\n' e.text in
                let limit = if !zoom || !expanded then 200 else 8 in
                let shown, more =
                  if List.length lines <= limit then (lines, 0)
                  else
                    ( List.filteri (fun i _ -> i < limit) lines,
                      List.length lines - limit )
                in
                List.map
                  (fun line -> (`Noop, line, "", header))
                  shown
                @ (if more > 0 then
                     [
                       ( `Noop,
                         Printf.sprintf "… +%d lines (space/z expand)"
                           more,
                         "",
                         header );
                     ]
                   else [])
        in
        let pool_cap = max snap.cfg.S.max_workers snap.cfg.S.threads in
        let running =
          List.length (List.filter (fun w -> w.state = "running") members)
        in
        let controls_header = S.t "swarm.board.controls" in
        let control_rows =
          [
            ( `Scope,
              (if global then S.t "swarm.panel.showSession"
               else S.t "swarm.panel.showAll"),
              Printf.sprintf "%d other-session/legacy hidden · quota %s"
                (List.length other) (quota_status snap),
              controls_header );
            ( `Add,
              S.t "swarm.panel.addWorker",
              "name / role / model / task form; own git worktree",
              controls_header );
            ( `Wave,
              S.t "swarm.panel.wave",
              Printf.sprintf "%d running / threads %s · pool cap %d"
                running
                (threads_label snap.cfg.S.threads)
                pool_cap,
              controls_header );
            ( `Quota,
              S.t ~values:[ ("status", quota_status snap) ]
                "swarm.panel.quota",
              "last host quota.query result; unknown stays unknown",
              controls_header );
            ( `Settings,
              S.t "swarm.panel.settings",
              "maxWorkers, threads, role/tier models, allocation rules",
              controls_header );
            ( `Refresh,
              S.t "swarm.panel.refresh",
              S.state_path (),
              controls_header );
            ( `Sidebar,
              (if sidebar_collapsed () then "Sidebar: expand swarm ▼"
               else "Sidebar: collapse swarm ▶"),
              "right sidebar worker list, persisted",
              controls_header );
            (`SidebarUp, "Sidebar: move swarm ↑", "accordion order", controls_header);
            (`SidebarDown, "Sidebar: move swarm ↓", "accordion order", controls_header);
            (`Close, S.t "swarm.panel.close", "", controls_header);
          ]
        in
        let rows = bee_rows @ roster_rows @ post_rows @ message_rows @ control_rows in
        let pane_first pane_name =
          let rec find i = function
            | [] -> 0
            | (action, _, _, _) :: rest ->
                let hit =
                  match (pane_name, action) with
                  | `Roster, `Worker _ -> true
                  | `Posts, `Post _ -> true
                  | `Message, `Noop -> i >= List.length bee_rows + List.length roster_rows + List.length post_rows
                  | _ -> false
                in
                if hit then i else find (i + 1) rest
          in
          find 0 rows
        in
        let current_index =
          match current with
          | Some i -> i
          | None -> (
              match selected_post with
              | Some e ->
                  let rec find i = function
                    | [] -> pane_first !pane
                    | (`Post seq, _, _, _) :: _ when seq = e.seq -> i
                    | _ :: rest -> find (i + 1) rest
                  in
                  find 0 rows
              | None -> 0)
        in
        (* visible range indicator (agy zoom title 2-4 of 10):
           window of roster members around the selection *)
        let range_label =
          let total = List.length members in
          if total = 0 then ""
          else
            let sel =
              max 0 (min (total - 1) current_index)
            in
            let lo = max 1 (sel - 1) in
            let hi = min total (lo + 2) in
            Printf.sprintf " · %d-%d of %d" lo hi total
        in
        let post_label =
          match selected_post with
          | None -> "Post 0/0"
          | Some e ->
              let rec index i = function
                | [] -> i
                | (p : S.board_entry) :: rest ->
                    if p.seq = e.seq then i + 1 else index (i + 1) rest
              in
              Printf.sprintf "Post %d/%d (seq #%d by %s)" (index 0 posts)
                (List.length posts) e.seq
                (if e.from_ = "" then "-" else e.from_)
        in
        let title =
          Printf.sprintf "Swarm board \"swarm\" · %d posts · [follow: %s]%s%s"
            (List.length posts)
            (if !follow then "on" else "off")
            (if !zoom then range_label else "")
            (if !board_filter = "" then ""
             else " · filter: " ^ !board_filter)
        in
        let last_seq =
          match List.rev snap.board with
          | (e : S.board_entry) :: _ -> e.seq
          | [] -> 0
        in
        let watch =
          if not !follow then None
          else
            Some
              (fun () ->
                let st = S.read_snapshot_fast () in
                match List.rev st.board with
                | (e : S.board_entry) :: _ -> e.seq > last_seq
                | [] -> false)
        in
        let actions =
          [
            { bind = "tab"; title = S.t "swarm.board.keyPane" };
            { bind = "space"; title = S.t "swarm.board.keyExpand" };
            { bind = "p"; title = S.t "swarm.board.keyFilter" };
            { bind = "f"; title = S.t "swarm.board.keyFollow" };
            { bind = "z"; title = S.t "swarm.board.keyZoom" };
          ]
        in
        (match
           dialog_select_actions ~title
             ~placeholder:post_label ~current:current_index ~size:"xlarge" ?watch
             ~actions
             (List.map
                (fun (_, t, d, category) ->
                  opt ~description:d ~category t)
                rows)
         with
         | `Cancelled _ -> Ok []
         | `Refresh -> loop ~global ()
         | `Action (index, selected) -> (
             (match selected with
              | Some i -> (
                  match List.nth_opt rows i with
                  | Some (`Post seq, _, _, _) -> selected_seq := Some seq
                  | _ -> ())
              | None -> ());
             match index with
             | 0 ->
                 pane :=
                   (match !pane with
                    | `Roster -> `Posts
                    | `Posts -> `Message
                    | `Message -> `Roster);
                 loop ~current:(pane_first !pane) ~global ()
             | 1 ->
                 expanded := not !expanded;
                 show_message := true;
                 loop ~current:current_index ~global ()
             | 2 -> (
                 match
                   dialog_prompt
                     ~title:(S.t "swarm.board.keyFilter")
                     ~description:
                       "substring on author/@to/kind/text; empty clears"
                     ~value:!board_filter ()
                 with
                 | Some text ->
                     board_filter := String.trim text;
                     loop ~global ()
                 | None -> loop ~current:current_index ~global ())
             | 3 ->
                 follow := not !follow;
                 loop ~current:current_index ~global ()
             | 4 ->
                 zoom := not !zoom;
                 loop ~current:current_index ~global ()
             | _ -> loop ~current:current_index ~global ())
         | `Selected (index, _) -> (
             let action, _, _, _ = List.nth rows index in
             let again () = loop ~current:index ~global () in
             match action with
             | `Worker name -> (
                 match worker_panel name with
                 | `Opened -> Ok []
                 | `Back -> again ())
             | `Post seq ->
                 (* enter: hide/show message (agy), selection sticks *)
                 selected_seq := Some seq;
                 follow := false;
                 show_message := not !show_message;
                 loop ~current:index ~global ()
             | `Noop -> again ()
             | `Scope -> loop ~global:(not global) ()
             | `Add ->
                 add_worker_form ();
                 again ()
             | `Wave ->
                 dialog_alert ~title:"swarm wave"
                   ~message:
                     (String.concat "\n" (wave_lines ~workers:members snap))
                   ();
                 again ()
             | `Quota ->
                 dialog_alert ~title:"swarm quota"
                   ~message:(String.concat "\n" (quota_lines snap))
                   ();
                 again ()
             | `Settings ->
                 settings_panel ();
                 again ()
             | `Refresh -> again ()
             | `Sidebar ->
                 toggle_sidebar ();
                 again ()
             | `SidebarUp ->
                 move_sidebar (-1);
                 again ()
             | `SidebarDown ->
                 move_sidebar 1;
                 again ()
             | `Close -> Ok []))
  in
  loop ()


(* footer indicator while workers run: spinner + count,
   gone when done (user 2026-12-26 background animation) *)

let sidebar_plugin_enabled name =
  try
    (* unified config resolution, same file host/cxu read *)
    let path = Filename.concat (S.config_dir ()) "sidebar.json" in
    if not (Sys.file_exists path) then true
    else
      let ic = open_in path in
      let text =
        Fun.protect ~finally:(fun () -> close_in ic) (fun () ->
            really_input_string ic (in_channel_length ic))
      in
      match Json.parse text with
      | Ok (Json.Object fields) -> (
          match List.assoc_opt "plugins" fields with
          | Some (Json.Array items) ->
              List.exists
                (function Json.String n -> n = name | _ -> false)
                items
          | _ -> true)
      | _ -> true
  with _ -> true

(* One snapshot read serves both slots. slot_render can
   arrive every 80ms while the host animates (and the RPC
   times out at 200ms), while read_snapshot_fast loads and
   parses the whole state file; the old code did that
   twice per render plus a sidebar.json read. Cache the
   composed texts briefly, keyed by session so a session
   switch is never served the previous session's workers.
   Spinner phase advances 2 frames/sec: the host idle
   tick samples slots at 1Hz, where an 8fps phase aliases
   to stepping backwards (-2 frames per sample). *)
let slot_texts_cache : (float * string * (string * string * string) list) option ref =
  ref None

let compute_slot_texts () =
  try
    let st = S.read_snapshot_fast () in
    let session_id = current_session_id () in
    (* no session known yet (plugin startup, before the
       first slot_render): show nothing rather than every
       session's workers as residue -- the panel's own
       scope rule for an unknown session *)
    let mine (w : S.worker) =
      session_id <> "" && w.coordinator_session_id = session_id
    in
    let visible =
      List.filter
        (fun (w : S.worker) -> w.state <> "retired" && mine w)
        st.workers
    in
    (* queued counts as active for the footer/header: a wave
       entirely queued behind the threads/pool cap otherwise
       shows no indicator at all and reads as stopped *)
    let active =
      List.length
        (List.filter
           (fun (w : S.worker) ->
             w.state = "running" || w.state = "creating"
             || w.state = "queued")
           visible)
    in
    let frames =
      [| "⠋"; "⠙"; "⠹"; "⠸"; "⠼"; "⠴"; "⠦"; "⠧"; "⠇"; "⠏" |]
    in
    let glyph =
      frames.(
        int_of_float (Unix.gettimeofday () *. 2.)
        mod Array.length frames)
    in
    (* display scope: active workers always, terminal
       (done/error/killed/idle) only while recent. A spawn
       failure / interrupted worker from hours ago must not
       occupy the preview/sidebar forever as residue (user
       2026-12-30 screenshot: failed claims at 195:00); old
       terminal workers fold into the more count and stay
       reachable in the /swarm panel. Legacy records with
       no finish/update timestamp count as old. *)
    let now_ms = int_of_float (Unix.gettimeofday () *. 1000.) in
    let recent_window_ms = 10 * 60 * 1000 in
    let display_visible =
      List.filter
        (fun (w : S.worker) ->
          match w.state with
          | "running" | "creating" | "queued" -> true
          | _ ->
              let settled_at =
                match w.finished_at with
                | Some t -> t
                | None -> w.updated_at
              in
              settled_at > 0 && now_ms - settled_at < recent_window_ms)
        visible
    in
    let hidden_old = List.length visible - List.length display_visible in
    let indicator =
      if active = 0 then []
      else
        [
          ( "append",
            "prompt.footer.indicator",
            Printf.sprintf "\027[33;1m\240\159\144\157%s swarm %d\027[0m" glyph
              active );
        ]
    in
    (* 0 active: auto-hide sidebar + preview (user
       2027-01-01 screenshot Swarm 0 active/3 still occupying
       preview); manual /swarm still shows history *)
    let sidebar =
      if active = 0 || display_visible = []
         || not (sidebar_plugin_enabled "swarm")
      then []
      else
        let collapsed = sidebar_collapsed () in
        let header =
          Printf.sprintf "\240\159\144\157 \027[1mSwarm\027[0m %s  %d active / %d"
            (if collapsed then "▶" else "▼")
            active (List.length display_visible)
        in
        let rows =
          if collapsed then []
          else
            (* running work first: with >8 workers the cap
               must not hide the running ones behind old
               done/idle rows *)
            let rank (w : S.worker) =
              match w.state with
              | "running" | "creating" -> 0
              | "queued" -> 1
              | "error" | "killed" -> 2
              | _ -> 3
            in
            let ordered =
              List.stable_sort
                (fun a b -> compare (rank a) (rank b))
                display_visible
            in
            List.map
              (fun (w : S.worker) ->
                let icon =
                  match w.state with
                  | "running" | "creating" ->
                      "\027[36;1m" ^ glyph ^ "\027[0m"
                  | "done" -> "\027[32m✓\027[0m"
                  | "error" | "killed" -> "\027[31m✗\027[0m"
                  | "queued" -> "\027[33m◐\027[0m"
                  | _ -> "○"
                in
                Printf.sprintf "  %s %s [%s]" icon w.name w.state)
              (List.filteri (fun i _ -> i < 8) ordered)
            @ (if List.length display_visible + hidden_old > 8 then
                 [
                   Printf.sprintf "  +%d more (/swarm)"
                     (List.length display_visible + hidden_old - 8);
                 ]
               else [])
        in
        [
          ( "append",
            "sidebar.content",
            String.concat "\n" (header :: rows) );
        ]
    in
    (* session preview (user 2026-12-28 4 lines; moved
       2026-12-30 into the coordinator session, not home):
       under the composer -- coordinator latest post +
       posts count, then 3 worker action/elapsed rows,
       more-fold line after; no swarm, no rows. Rides the
       same cached slot poll, never blocks first frame. *)
    (* preview is bound to the coordinator session like
       indicator/sidebar: a new conversation / home must
       not show another session's swarm (user 2026-12-30).
       No fallback to all running workers. *)
    let preview_visible = display_visible in
    let preview =
      if active = 0 || preview_visible = [] then []
      else
        let names = List.map (fun (w : S.worker) -> w.name) preview_visible in
        let board =
          List.filter
            (fun (e : S.board_entry) ->
              List.mem e.from_ names || List.mem e.to_ names
              || List.mem e.task_id names
              || (e.from_ = "coordinator"
                  && e.board_created_at > 0
                  && now_ms - e.board_created_at < recent_window_ms))
            st.board
        in
        let latest = match List.rev board with e :: _ -> Some e | [] -> None in
        let one_line text =
          trunc 72
            (String.map (fun c -> if c = '\n' then ' ' else c) text)
        in
        let coord_line =
          if board = [] then
            Printf.sprintf "\240\159\144\157 Swarm · %d workers · /swarm"
              (List.length preview_visible)
          else
            (match latest with
             | Some e ->
                 Printf.sprintf "\240\159\144\157 Swarm · %s: %s · %d posts"
                   (if e.from_ = "" then "coordinator" else e.from_)
                   (one_line e.text) (List.length board)
             | None -> "")
        in
        let rank (w : S.worker) =
          match w.state with
          | "running" | "creating" -> 0
          | "queued" -> 1
          | "error" | "killed" -> 2
          | _ -> 3
        in
        let ordered =
          List.stable_sort (fun a b -> compare (rank a) (rank b)) preview_visible
        in
        let elapsed (w : S.worker) =
          match w.started_at with
          | Some started when started > 0 ->
              (* terminal workers freeze at finish time; the
                 old now-started kept counting to 195:00 on
                 a long-dead spawn failure *)
              let ended_ms =
                match w.finished_at with
                | Some finished when finished > started -> finished
                | _ -> now_ms
              in
              let secs = max 0 ((ended_ms - started) / 1000) in
              Printf.sprintf " %d:%02d" (secs / 60) (secs mod 60)
          | _ -> ""
        in
        let worker_lines =
          List.map
            (fun (w : S.worker) ->
              let action =
                let tail =
                  match List.rev (String.split_on_char '\n' w.output_tail) with
                  | last :: _ -> String.trim last
                  | [] -> ""
                in
                if tail <> "" then tail
                else if w.task <> "" then w.task
                else state_label_or_raw w.state
              in
              Printf.sprintf "  Agent(%s) %s%s" w.name
                (one_line action) (elapsed w))
            (List.filteri (fun i _ -> i < 3) ordered)
        in
        let more =
          let folded =
            max 0 (List.length preview_visible - 3) + hidden_old
          in
          if folded > 0 then
            [
              Printf.sprintf "  \226\134\147 %d more (/swarm)" folded;
            ]
          else []
        in
        [
          ( "append",
            "session.preview",
            String.concat "\n" (coord_line :: worker_lines @ more) );
        ]
    in
    indicator @ sidebar @ preview
  with _ -> []

let slot_texts () =
  let now = Unix.gettimeofday () in
  let session_id = current_session_id () in
  match !slot_texts_cache with
  | Some (at, cached_session, texts)
    when cached_session = session_id && now -. at < 0.45 ->
      texts
  | _ ->
      let texts = compute_slot_texts () in
      slot_texts_cache := Some (now, session_id, texts);
      texts

let () =
  set_slot_texts_provider slot_texts;
  set_indicator_meta_provider (fun () ->
      let running =
        List.exists
          (fun (_placement, path, text) ->
            path = "prompt.footer.indicator"
            && String.length text > 0)
          (slot_texts ())
      in
      [
        {
          icon = "\240\159\144\157";
          name = "swarm";
          meaning =
            "Bee: swarm workers are running (bee + spinner + active count)";
          command = "/swarm";
          state = (if running then "running" else "idle");
        };
      ]);
  serve_tui
    {
      id = "swarm";
      commands =
        [
          {
            (default_tui_command ~key:"swarm") with
            id = Some "swarm";
            title = Some "swarm";
            description =
              Some "swarm pool panel: workers, board, wave, quota, settings";
            slash_name = Some "swarm";
            slash_arguments = false;
            run =
              (fun _ ->
                try swarm_panel ()
                with
                | S.Swarm_error message ->
                    dialog_alert ~title:"swarm" ~message ();
                    Ok []
                | exn ->
                    dialog_alert ~title:"swarm failed"
                      ~message:(Printexc.to_string exn)
                      ();
                    Ok []);
          };
          {
            (default_tui_command ~key:"swarm-threads") with
            id = Some "swarm-threads";
            title = Some "swarm threads";
            description =
              Some
                "set swarm concurrency (running workers, 0..64, \
                 0=unlimited); no argument opens the panel, e.g. \
                 /swarm-threads 32";
            slash_name = Some "swarm-threads";
            slash_arguments = true;
            run =
              (fun input ->
                try
                  let arg =
                    String.trim (Option.value input ~default:"")
                  in
                  if arg = "" then threads_panel ()
                  else
                    (match int_of_string_opt arg with
                     | Some n when n >= 0 && n <= 64 -> set_threads n
                     | _ ->
                         dialog_alert ~title:"swarm threads"
                           ~message:
                             "usage: /swarm-threads [0..64] (0 = \
                              unlimited, e.g. /swarm-threads 32)"
                           ());
                  Ok []
                with
                | S.Swarm_error message ->
                    dialog_alert ~title:"swarm threads" ~message ();
                    Ok []
                | exn ->
                    dialog_alert ~title:"swarm threads failed"
                      ~message:(Printexc.to_string exn)
                      ();
                    Ok []);
          };
        ];
      toasts = [];
      slots = [ "append:prompt.footer.indicator"; "append:sidebar.content"; "append:session.preview" ];
      slot_texts = slot_texts ();
      on_cleanup = (fun () -> ());
    }
