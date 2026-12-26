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

let trunc n text =
  if String.length text <= n then text
  else String.sub text 0 (n - 1) ^ "…"

let or_default model = if model = "" then "(opencode default)" else model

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
}

type snapshot = {
  cfg : S.config;
  workers : worker_view list;
  retired : string list;
  board : S.board_entry list;
  schedules : S.schedule list;
  last_quota : Json.t option;
  quota_checked_at : int option;
}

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
        }
  end

(* Async load: None = Esc cancelled the wait. *)
let load_async () =
  (* default 80ms grace: the local snapshot read settles
     inside it, so no Loading dialog flash + dialog
     round-trip on every panel open (grace_ms:0 forced
     one; Esc then raced the panel appearing) *)
  dialog_loading ~title:"swarm" ~message:"Loading swarm state…\nEsc to cancel"
    load_snapshot

let call_action fields =
  S.handle
    ~input:(Json.Object fields)
    ~context:
      (Json.Object
         ([ ("directory", Json.String (Sys.getcwd ())) ]
         @
         match current_session_id () with
         | "" -> []
         | id -> [ ("sessionID", Json.String id) ]))

(* Run a write under the loading dialog; toast on success,
   alert on error/cancel. Returns true when it landed. *)
let run_write ~title ~ok_message work =
  match
    dialog_loading ~title ~message:"Working…\nEsc to cancel waiting" work
  with
  | None ->
      dialog_toast ~variant:"warning"
        "swarm: cancelled waiting (the write may still land; reopen to check)";
      false
  | Some (Ok _) ->
      dialog_toast ok_message;
      true
  | Some (Error message) ->
      dialog_alert ~title:"swarm" ~message ();
      false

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
              "pool cap (active workers)" );
            ( "threads: "
              ^ (if cfg.S.threads = 0 then "unlimited"
                 else string_of_int cfg.S.threads),
              "concurrency cap (running workers, 0..64; excess queues)" );
            model_row "coordinator model" cfg.coordinator_model;
            model_row "worker model" cfg.worker_model;
            model_row "reviewer model" cfg.reviewer_model;
            model_row "tier cheap model" cfg.tier_cheap;
            model_row "tier standard model" cfg.tier_standard;
            model_row "tier strong model" cfg.tier_strong;
            ( "wakeupIntervalMs: " ^ string_of_int cfg.wakeup_interval_ms,
              "coordinator wakeup interval, 0 = off" );
            ("Allocation rules", "how models are picked automatically");
            ("State file", S.state_path ());
            ("Back", "");
          ]
        in
        (match
           dialog_select ?current ~title:"swarm settings"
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
                 dialog_alert ~title:"swarm allocation rules"
                   ~message:(rules_text cfg) ();
                 again ()
             | 10 ->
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

let worker_detail (w : worker_view) =
  String.concat "\n"
    ([
       "name: " ^ w.name;
       "state: " ^ w.state
       ^ (match w.pid with Some pid -> " (pid " ^ string_of_int pid ^ ")" | None -> "")
       ^ (match w.exit_code with
          | Some code -> " exit " ^ string_of_int code
          | None -> "");
       "role: " ^ w.role
       ^ (if w.task_kind <> "" then " · kind " ^ w.task_kind else "")
       ^ (if w.tier <> "" then " · tier " ^ w.tier else "");
       "model: " ^ or_default w.model;
       "model rule: "
       ^ (if w.model_rule = "" then "(none recorded)" else w.model_rule)
       ^ (if w.model_source = "" then ""
          else " (source: " ^ w.model_source ^ ")");
       "worktree: " ^ (if w.worktree = "" then "(repo dir)" else w.worktree);
       "branch: " ^ w.branch;
       "isolation: " ^ (if w.isolation = "" then "-" else w.isolation);
       "land: " ^ (if w.land_status = "" then "(not landed)" else w.land_status)
       ^ (if w.landed_sha = "" then "" else " " ^ w.landed_sha);
       "task: " ^ (if w.task = "" then "(none)" else w.task);
       "coordinator session: "
       ^ (if w.coordinator_session_id = "" then "(legacy/unbound)"
          else w.coordinator_session_id);
     ]
    @ (match w.allocations with
       | [] -> []
       | allocations ->
           "" :: "allocation history:"
           :: List.map
                (fun alloc ->
                  "  "
                  ^ Option.value (S.jstr "model" alloc) ~default:"(default)"
                  ^ " via "
                  ^ Option.value
                      (match S.jstr "rule" alloc with
                       | Some rule -> Some rule
                       | None -> S.jstr "modelRule" alloc)
                      ~default:"?"
                  ^ (match S.jstr "modelSource" alloc with
                     | Some source -> " (source: " ^ source ^ ")"
                     | None -> ""))
                allocations)
    @
    if w.output_tail = "" then []
    else [ ""; "output tail:"; trunc 1200 w.output_tail ])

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

let worker_panel name =
  let rec loop ?current () =
    match load_async () with
    | None -> ()
    | Some snap -> (
        match List.find_opt (fun w -> w.name = name) snap.workers with
        | None ->
            dialog_alert ~title:"swarm"
              ~message:("worker " ^ name ^ " is gone (retired?)") ()
        | Some w ->
            let rows =
              [
                ( w.name ^ " [" ^ w.state ^ "] " ^ or_default w.model,
                  "rule: "
                  ^ (if w.model_rule = "" then "-" else w.model_rule)
                  ^ " · " ^ w.role );
                ("Details", "worktree, task, allocation history, output");
                ("Set model…", "manual pick/type; sticks (explicit)");
                ("Set role…", "coordinator / worker / reviewer");
                ("Set tier…", "cheap / standard / strong / none");
                ( "Land",
                  "auto-commit branch + merge into current branch;                    conflict reported, main untouched" );
                ("Kill", "SIGTERM process group, SIGKILL after grace");
                ( "Retire",
                  "free the slot; the name is burned, never reusable" );
                ("Back", "");
              ]
            in
            (match
               dialog_select ?current ~title:("swarm worker " ^ name)
                 (List.map (fun (t, d) -> opt ~description:d t) rows)
             with
            | None -> ()
            | Some index ->
                let again () = loop ~current:index () in
                (match index with
                 | 0 | 1 ->
                     dialog_alert ~title:("swarm worker " ^ name)
                       ~message:(worker_detail w) ();
                     again ()
                 | 2 -> (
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
                 | 3 -> (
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
                                worker.S.role <- role));
                         again ())
                 | 4 -> (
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
                                worker.S.tier <- tier));
                         again ())
                 | 5 ->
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
                 | 6 ->
                     if
                       dialog_confirm ~title:("Kill " ^ name ^ "?")
                         ~message:
                           "SIGTERM the worker process group (SIGKILL \
                            after 2s grace)."
                         ~confirm_label:"Kill" ()
                     then
                       ignore
                         (run_write ~title:"swarm kill"
                            ~ok_message:("swarm worker " ^ name ^ " killed")
                            (fun () ->
                              call_action
                                [
                                  ("action", Json.String "pool.kill");
                                  ("name", Json.String name);
                                ]));
                     again ()
                 | 7 ->
                     if
                       dialog_confirm ~title:("Retire " ^ name ^ "?")
                         ~message:
                           "Kill if running, free the pool slot. The name \
                            is burned and can never be reused. Worktree \
                            is kept."
                         ~confirm_label:"Retire" ()
                     then begin
                       ignore
                         (run_write ~title:"swarm retire"
                            ~ok_message:("swarm worker " ^ name ^ " retired")
                            (fun () ->
                              call_action
                                [
                                  ("action", Json.String "pool.retire");
                                  ("name", Json.String name);
                                ]));
                       ()
                     end
                     else again ()
                 | _ -> ())))
  in
  loop ()

(* ---------- add worker form ---------- *)

let add_worker_form () =
  match
    dialog_prompt ~title:"swarm add worker — name"
      ~description:"empty = auto name; retired names are burned"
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
                        (run_write ~title:"swarm add worker"
                           ~ok_message:
                             ("swarm worker added"
                             ^ if name = "" then "" else ": " ^ name)
                           (fun () -> call_action fields))))))

(* ---------- board / wave ---------- *)

let board_panel ?(visible_names = None) snap =
  let tail =
    let entries =
      match visible_names with
      | None -> snap.board
      | Some names ->
          List.filter
            (fun (e : S.board_entry) ->
              List.mem e.from_ names || List.mem e.task_id names)
            snap.board
    in
    let n = List.length entries in
    List.filteri (fun i _ -> i >= n - 30) entries |> List.rev
  in
  match tail with
  | [] ->
      dialog_alert ~title:"swarm board"
        ~message:"board is empty (posts, claims, reviews, wakeups land here)"
        ()
  | entries ->
      let rows =
        List.map
          (fun (e : S.board_entry) ->
            ( Printf.sprintf "#%d [%s] %s" e.seq e.kind
                (trunc 60 e.text),
              (if e.from_ = "" then "" else e.from_ ^ " ")
              ^ (if e.to_ = "" then "" else "-> " ^ e.to_ ^ " ")
              ^ e.channel ))
          entries
        @ [ ("Back", "") ]
      in
      (match
         dialog_select ~title:"swarm board (latest first)"
           (List.map (fun (t, d) -> opt ~description:d t) rows)
       with
      | Some index when index < List.length entries ->
          let e = List.nth entries index in
          dialog_alert
            ~title:(Printf.sprintf "board #%d [%s]" e.seq e.kind)
            ~message:
              (String.concat "\n"
                 [
                   "channel: " ^ e.channel;
                   "from: " ^ e.from_ ^ "  to: " ^ e.to_;
                   (if e.task_id = "" then "" else "task: " ^ e.task_id);
                   (if e.claim_ref = "" then ""
                    else "claim ref: " ^ e.claim_ref);
                   "";
                   e.text;
                 ])
            ()
      | _ -> ())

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
    Printf.sprintf "active %d / maxWorkers %d"
      (List.length
         (List.filter (fun w -> w.state <> "retired") snap.workers))
      snap.cfg.S.max_workers;
    Printf.sprintf "threads %s · running %d · queued %d"
      (threads_label snap.cfg.S.threads)
      (List.length (List.filter (fun w -> w.state = "running") snap.workers))
      (List.length (List.filter (fun w -> w.state = "queued") snap.workers));
    "";
    "latest wave events:";
  ]
  @ last_wave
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

(* ---------- main panel ---------- *)

let swarm_panel () =
  (* Session-scoped by default (user 2026-12-26): a new
     conversation must not show the previous conversation's
     workers as residue. Workers bind to their coordinator
     session at create/dispatch; legacy unbound and other
     sessions' workers appear only in the explicit global
     view, labelled. *)
  let session_id = current_session_id () in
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
        let active =
          List.filter (fun w -> w.state <> "retired") visible
        in
        let running =
          List.length (List.filter (fun w -> w.state = "running") active)
        in
        let owner_label w =
          if not global then ""
          else if session_id <> "" && w.coordinator_session_id = session_id
          then " · this session"
          else if w.coordinator_session_id = "" then " · legacy/unbound"
          else " · other session"
        in
        let worker_rows =
          List.map
            (fun w ->
              ( `Worker w.name,
                Printf.sprintf "%s [%s] %s · %s" w.name w.state w.role
                  (or_default w.model),
                (if w.model_rule = "" then ""
                 else "rule " ^ w.model_rule ^ " · ")
                ^ (if w.worktree = "" then "(repo dir)"
                   else trunc 70 w.worktree)
                ^ (if w.task = "" then "" else " · " ^ trunc 50 w.task)
                ^ owner_label w ))
            visible
        in
        let scope_row =
          if global then
            ( `Scope,
              "Show this session only",
              Printf.sprintf "%d worker(s) in this session"
                (List.length own) )
          else
            ( `Scope,
              "Show all sessions (global)…",
              Printf.sprintf
                "%d other-session/legacy worker(s) hidden"
                (List.length other) )
        in
        let rows =
          worker_rows
          @ [
              scope_row;
              ( `Add,
                "Add worker…",
                "name / role / model / task form; own git worktree" );
              ( `Board,
                "Board tail…",
                (if global then
                   string_of_int (List.length snap.board)
                   ^ " entries (post/claim/review/wakeup)"
                 else "this session's workers only") );
              ( `Wave,
                "Wave progress…",
                Printf.sprintf
                  "%d running / threads %s · %d queued · %d active / %d max"
                  running
                  (threads_label snap.cfg.S.threads)
                  (List.length
                     (List.filter (fun w -> w.state = "queued") active))
                  (List.length active) snap.cfg.S.max_workers );
              ( `Quota,
                "Quota: " ^ quota_status snap,
                "last host quota.query result; unknown stays unknown" );
              ( `Settings,
                "Settings…",
                "maxWorkers, threads, role/tier models, allocation rules" );
              (`Refresh, "Refresh", S.state_path ());
              (`Close, "Close", "");
            ]
        in
        let title =
          Printf.sprintf
            "swarm — %s %d/%d workers, %d running, quota %s"
            (if global then "all sessions"
             else if session_id = "" then "no session"
             else "this session")
            (List.length active) snap.cfg.max_workers running
            (quota_status snap)
        in
        (match
           dialog_select ?current ~title
             ~placeholder:"pool / board / wave / quota / settings"
             (List.map
                (fun (_, t, d) ->
                  opt ~description:d ~category:"swarm" t)
                rows)
         with
        | None -> Ok []
        | Some index -> (
            let action, _, _ = List.nth rows index in
            let again () = loop ~current:index ~global () in
            match action with
            | `Worker name ->
                worker_panel name;
                again ()
            | `Scope -> loop ~global:(not global) ()
            | `Add ->
                add_worker_form ();
                again ()
            | `Board ->
                board_panel
                  ~visible_names:
                    (if global then None
                     else Some (List.map (fun w -> w.name) visible))
                  snap;
                again ()
            | `Wave ->
                dialog_alert ~title:"swarm wave"
                  ~message:
                    (String.concat "\n" (wave_lines ~workers:visible snap))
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
            | `Close -> Ok []))
  in
  loop ()

let () =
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
      slots = [];
      slot_texts = [];
      on_cleanup = (fun () -> ());
    }
