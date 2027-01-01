(* Plugin load wiring: discovery + configured entries -> OCaml
   plugin processes (Plugin_js RPC client) -> hook dispatch +
   tool registration into the tool loop. JS/TS entries fail
   with Plugin_ocaml.migration_error; no JS host exists.

   Semantics transcribed from the original (read as plain text):
   - core/config/plugin/source.ts: discovered plugins first,
     explicit config last (it can remove auto-discovered ones with
     "-target"); "./" "../" resolve against the config directory,
     "file://" unwraps; a configured local path that is a file is
     warned about ("configured plugin path must be a directory")
     and skipped, while auto-discovered standalone .ts/.js files
     are the legacy form and fail with a migration error.
   - core/plugin/source-directory.ts: each config directory's
     "plugin"/"plugins" children, sorted by target path.
   - core/plugin/module.ts: a directory loads its server
     entrypoint; failures become Plugin.Info state failed with the
     original message, never abort the remaining plugins.
   - core/plugin/hooks.ts: callbacks run in registration (load)
     order over a shared mutable event; provider-scoped callbacks
     only run for that provider; only tool execute.before may
     fail and reject the call, every other failure is swallowed.
   - plugin tool transform: tools a plugin adds join the tool
     registry by name and execute through the same settlement as
     built-in tools (tool/runtime.ts content normalization:
     string content becomes one text part).

   Package (npm/git) specifiers install through the caller's
   installer (Cli_wire.load_plugins ~install, Npm.add) and then
   load as installed {directory, name}; without an installer they
   are reported failed with the entrypoint wording. *)

type target_kind = Discovered | Configured

type plan_item = {
  target : string;
  options : (string * Json.t) list;
  kind : target_kind;
  (* Installed package name (plugin/module.ts Host.resolve
     installed {directory, name, ...}); [None] for local targets,
     whose manifest name only applies with declared exports. *)
  name : string option;
}

type plan = { items : plan_item list; diagnostics : string list }

(* Lexical cleanup so "./mine" resolved against the config
   directory and a discovered path naming the same directory
   compare equal for remove operations. One implementation
   (Plugin.normalize_path) so a discovered Windows drive path
   and the same directory named in config normalize to the
   same [C:/...] spelling instead of one keeping backslashes
   and the other gaining a bogus leading '/'. *)
let normalize_path = Plugin.normalize_path

let is_local_path target =
  String.starts_with ~prefix:"/" target
  || String.starts_with ~prefix:"./" target
  || String.starts_with ~prefix:"../" target
  || String.starts_with ~prefix:".\\" target
  || String.starts_with ~prefix:"..\\" target
  || String.starts_with ~prefix:"\\\\" target
  || (String.length target >= 3
      && ((target.[0] >= 'a' && target.[0] <= 'z')
         || (target.[0] >= 'A' && target.[0] <= 'Z'))
      && target.[1] = ':'
      && (target.[2] = '/' || target.[2] = '\\'))
  || Sys.file_exists target

(* Build the load plan: discovery across [config_directories] in
   order, then configured [entries] resolved against
   [config_directory]; remove operations and skipped targets
   (wildcards, builtin ids) drop out through Plugin.apply_operations
   and Plugin.is_skipped_target. *)
let plan ~config_directories ~config_directory (entries : Plugin.entry list) :
    plan =
  let discovered =
    List.concat_map Plugin.discover_in config_directories
    |> List.map normalize_path
    |> List.map (fun target ->
           ( Plugin.Add { target; options = [] },
             { target; options = []; kind = Discovered; name = None } ))
  in
  let diagnostics = ref [] in
  let configured =
    List.filter_map
      (fun entry ->
        match Plugin.operation_of_entry entry with
        | Error message ->
            diagnostics := message :: !diagnostics;
            None
        | Ok operation ->
            let operation =
              match
                Plugin.operation_resolved ~config_directory operation
              with
              | Plugin.Add { target; options } ->
                  Plugin.Add { target = normalize_path target; options }
              | Plugin.Remove target -> Plugin.Remove (normalize_path target)
            in
            let item =
              match operation with
              | Plugin.Add { target; options } ->
                  Some { target; options; kind = Configured; name = None }
              | Plugin.Remove _ -> None
            in
            Some (operation, item))
      entries
  in
  let operations =
    List.map fst discovered @ List.map fst configured
    |> Plugin.apply_operations
  in
  let lookup target kind =
    let pool =
      match kind with
      | Discovered -> List.map snd discovered
      | Configured -> List.filter_map snd configured
    in
    List.find_opt (fun item -> item.target = target) pool
  in
  (* apply_operations keeps Add order; recover each surviving Add's
     origin so configured-file warnings only apply to configured
     targets. A target present in both keeps the configured item
     (explicit config wins, matching source.ts layering). *)
  let items =
    List.filter_map
      (function
        | Plugin.Remove _ -> None
        | Plugin.Add { target; options } ->
            if Plugin.is_skipped_target target then None
            else
              let item =
                match lookup target Configured with
                | Some item -> { item with options }
                | None -> (
                    match lookup target Discovered with
                    | Some item -> item
                    | None -> { target; options; kind = Configured; name = None })
              in
              if
                item.kind = Configured && is_local_path target
                && Sys.file_exists target && not (Sys.is_directory target)
              then begin
                diagnostics :=
                  Plugin.configured_path_must_be_directory :: !diagnostics;
                None
              end
              else Some item)
      operations
  in
  (* one load per target: discovered + configured naming the
     same directory (mergePluginTargets) must not spawn two
     hosts / a duplicate-id failure; first position wins, the
     item itself is already the configured copy via lookup *)
  let items =
    List.fold_left
      (fun kept item ->
        if List.exists (fun (k : plan_item) -> k.target = item.target) kept
        then kept
        else kept @ [ item ])
      [] items
  in
  { items; diagnostics = List.rev !diagnostics }

(* ---------- loaded set ---------- *)

type loaded_plugin = {
  info : Plugin.info;
  loaded : Plugin_js.loaded option;
  (* The plugin's own OCaml plugin process. *)
  host : Plugin_js.host option;
  plugin_target : string;
  plugin_revision : string;
  dispose_transforms : unit -> unit;
}

type t = {
  plugins : loaded_plugin list;
  diagnostics : string list;
  registry : Plugin_transform.domain_registry;
  (* Generation reuse (plugin supervisor): a retained wiring's
     plugin processes survive context close and are reused by
     the next load with an unchanged plan; only a superseding
     generation disposes them. *)
  retained : bool ref;
}


(* experimental.artifact reload: the host replays transform
   callbacks and pushes the fresh provider snapshot through the
   artifact.reload reverse RPC; the loaded record updates in
   place and listeners (the cli artifact registry) refresh
   without waiting for the next refresh_artifact_providers. *)
let artifact_loaded_by_id : (string, Plugin_js.loaded) Hashtbl.t =
  Hashtbl.create 8

let artifact_reload_listener : (unit -> unit) option ref = ref None

(* A reload issued from setup arrives before load returns and the
   plugin is registered; stash its snapshot for registration. *)
let artifact_reload_pending : (string, Json.t) Hashtbl.t = Hashtbl.create 8

let on_artifact_reload listener = artifact_reload_listener := Some listener

(* tui.* bus publish (schema/tui-event.ts): a server plugin
   publishes {type, data, location:{directory}}; the host
   delivers it to the in-process TUI mailbox and, through the
   registered publisher, to serve SSE subscribers -- the two
   consumers the original bus feeds. Cli registers the serve
   half; without it (run/TUI local) the mailbox is the channel. *)
let tui_event_publisher : (Json.t -> unit) option ref = ref None

let set_tui_event_publisher publisher =
  tui_event_publisher := Some publisher

let publish_tui_params params =
  match Tui_app.decode_tui_event params with
  | Some (directory, event) ->
      Tui_app.notify_tui_event ?directory event;
      Option.iter (fun publish -> publish params) !tui_event_publisher;
      Ok Json.Null
  | None ->
      Error
        "event.publish expects a tui.* event \
         (tui.prompt.append, tui.command.execute, \
         tui.toast.show, tui.session.select)"

(* ---------- generic host hooks (docs/SWARM-HOOKS.md) ----------

   Reverse-RPC surface any server plugin may call through
   Plugin_sdk.call_host; nothing here is swarm-specific and an
   absent plugin changes nothing (no tool/prompt surface).
   Methods: board.post / board.subscribe, wakeup.schedule /
   wakeup.cancel, quota.query, session.spawn / session.status /
   session.abort / session.list. Unknown methods and invalid
   params are explicit errors, never silent or fake success.

   Delivery: board/wakeup events reach plugins through
   Plugin_js.emit_event (their on_event). Delivery is queued
   on one dispatcher thread, in enqueue order: a synchronous
   emit back into the posting plugin would deadlock (it is
   blocked awaiting this reverse reply; the SDK stashes the
   emit_event request and serves it after), and per-event
   threads could reorder a channel's monotonic seq. A hung
   plugin delays the queue by at most the emit timeout.
   Semantics are wakeup hints: seq is monotonic per
   channel, subscribers dedupe by seq, and the board log /
   plugin state remain the truth. *)

let hooks_mutex = Mutex.create ()

let with_hooks_lock run =
  Mutex.lock hooks_mutex;
  Fun.protect ~finally:(fun () -> Mutex.unlock hooks_mutex) run

let now_epoch_ms () = Unix.gettimeofday () *. 1000.

let epoch_ms_json ms = Json.Number (Printf.sprintf "%.0f" ms)

(* Loaded plugin hosts, for board subscriptions and wakeup
   delivery. Registered at spawn, removed at shutdown; closed
   hosts are pruned lazily as a backstop. *)
type host_entry = {
  entry_host : Plugin_js.host;
  mutable subscriptions : string list;
}

let host_registry : host_entry list ref = ref []

(* Wakeups by id: (generation, owner pid). Scheduling an id
   replaces it (generation bump retires the old timer thread);
   cancelling removes it. Owner [None] (host-internal caller)
   broadcasts to every registered host. *)
let wakeups : (string, int * int option) Hashtbl.t = Hashtbl.create 8

let wakeup_generation = ref 0

let prune_closed_hosts_locked () =
  host_registry :=
    List.filter
      (fun entry -> not entry.entry_host.Plugin_js.closed)
      !host_registry

let register_host (host : Plugin_js.host) =
  with_hooks_lock (fun () ->
      prune_closed_hosts_locked ();
      if
        not
          (List.exists
             (fun entry -> entry.entry_host.Plugin_js.pid = host.pid)
             !host_registry)
      then
        host_registry :=
          { entry_host = host; subscriptions = [] } :: !host_registry)

let unregister_host (host : Plugin_js.host) =
  with_hooks_lock (fun () ->
      host_registry :=
        List.filter
          (fun entry -> entry.entry_host.Plugin_js.pid <> host.pid)
          !host_registry;
      (* A dead plugin's wakeups die with it. *)
      let dead =
        Hashtbl.fold
          (fun id (_, owner) acc ->
            if owner = Some host.pid then id :: acc else acc)
          wakeups []
      in
      List.iter (Hashtbl.remove wakeups) dead)

let shutdown_host (host : Plugin_js.host) =
  unregister_host host;
  Plugin_js.shutdown host

let entry_of_host_locked (host : Plugin_js.host) =
  prune_closed_hosts_locked ();
  match
    List.find_opt
      (fun entry -> entry.entry_host.Plugin_js.pid = host.pid)
      !host_registry
  with
  | Some entry -> entry
  | None ->
      let entry = { entry_host = host; subscriptions = [] } in
      host_registry := entry :: !host_registry;
      entry

(* Ordered async event delivery to plugin hosts. *)
let delivery_queue : (Plugin_js.host * Json.t) Queue.t = Queue.create ()

let delivery_mutex = Mutex.create ()

let delivery_condition = Condition.create ()

let delivery_started = ref false

let delivery_loop () =
  let rec loop () =
    Mutex.lock delivery_mutex;
    while Queue.is_empty delivery_queue do
      Condition.wait delivery_condition delivery_mutex
    done;
    let host, event = Queue.pop delivery_queue in
    Mutex.unlock delivery_mutex;
    (try ignore (Plugin_js.emit_event ~timeout_ms:5_000 host event)
     with _ -> ());
    loop ()
  in
  loop ()

let enqueue_event_delivery (host : Plugin_js.host) event =
  if not host.closed then begin
    Mutex.lock delivery_mutex;
    if not !delivery_started then begin
      delivery_started := true;
      ignore (Thread.create delivery_loop ())
    end;
    (* Bounded: a hung subscriber must not grow RSS without
       limit; oldest drops first and the seq gap is the
       signal to re-read state. *)
    if Queue.length delivery_queue >= 4096 then
      ignore (Queue.pop delivery_queue);
    Queue.push (host, event) delivery_queue;
    Condition.signal delivery_condition;
    Mutex.unlock delivery_mutex
  end

(* Board: in-memory append log per channel, seq monotonic
   from 1 per channel. The log is capped (oldest dropped);
   seq never resets while the process lives. *)
type board_channel = { mutable seq : int; mutable log : Json.t list }

let board_channels : (string, board_channel) Hashtbl.t =
  Hashtbl.create 8

let board_log_cap = 1000

(* Entries for [channel], oldest first (host-internal read for
   panels/tests; plugins receive board.message events). *)
let board_log ~channel =
  with_hooks_lock (fun () ->
      match Hashtbl.find_opt board_channels channel with
      | Some board -> List.rev board.log
      | None -> [])

(* Session hooks are supplied by the cli layer (it owns
   sessions, worktrees and permission modes); the wiring only
   validates params and dispatches. Until cli registers a
   handler, session.* is an explicit error, never a fake
   success. The handler must enforce that [directory] is
   inside the workspace or a registered worktree root and
   that a spawned session inherits (never exceeds) the
   caller's permission mode (docs/SWARM-HOOKS.md). *)
type session_handler = {
  spawn : Json.t -> (Json.t, string) result;
  status : Json.t -> (Json.t, string) result;
  abort : Json.t -> (Json.t, string) result;
  list : Json.t -> (Json.t, string) result;
  usage : Json.t -> (Json.t, string) result;
    (* session.usage: per-session token/cost aggregate in
       the sidebar Token usage caliber (user 2027-01-01,
       swarm per-worker token usage). Result carries
       [available] explicitly: a session with no usage yet
       is available=false, never fabricated zeroes. *)
}

let session_handler_slot : session_handler option ref = ref None

let set_session_handler handler = session_handler_slot := Some handler

let clear_session_handler () = session_handler_slot := None

(* Quota likewise has no data source in the wiring: without a
   registered handler the answer is one explicit
   source:"unknown" entry with null numbers, never invented
   usage. A handler returns the full result array. *)
let quota_handler_slot :
    (string option -> (Json.t, string) result) option ref =
  ref None

let set_quota_handler handler = quota_handler_slot := Some handler

(* provider.exists: does a provider id resolve anywhere the
   host can route (catalog / config)? Plugins validating a
   user-typed provider/model (cxu save mode custom entry)
   ask instead of guessing; the model name itself is never
   whitelist-checked. Without a handler the answer is an
   explicit exists:false/source:"unknown". *)
let provider_exists_handler_slot :
    (string -> (Json.t, string) result) option ref =
  ref None

let set_provider_exists_handler handler =
  provider_exists_handler_slot := Some handler

let clear_provider_exists_handler () =
  provider_exists_handler_slot := None

(* model.list: the host's available enabled models (same
   caliber as /model) for plugin model pickers. Result
   {models:[{providerID, providerName, modelID, name,
   source}]}. Without a handler the list is explicitly
   empty; plugins then fall back to their own candidates
   plus the custom entry. *)
let model_list_handler_slot :
    (unit -> (Json.t, string) result) option ref =
  ref None

let set_model_list_handler handler =
  model_list_handler_slot := Some handler

let clear_model_list_handler () = model_list_handler_slot := None

(* model.probe: one minimal real call to provider/model
   through the host's own routing (credentials and relay
   gateways live host-side, a plugin cannot reach them).
   Params {providerID, modelID, sessionID?}; result
   {ok, latencyMs, error?, errorType?, status?} with the
   upstream error verbatim. Used as the gate before enabling
   a cheap compaction model (cxu save mode test button). *)
let model_probe_handler_slot :
    (string -> string -> string option -> (Json.t, string) result)
    option ref =
  ref None

let set_model_probe_handler handler =
  model_probe_handler_slot := Some handler

let clear_model_probe_handler () = model_probe_handler_slot := None

(* save.status: host truth for the cxu save call limit of one
   session {count, limit, rotate, saveModel, model}. The
   plugin mirrors it for the indicator/panel; counting and
   triggering are host-side. Without a handler the answer is
   an explicit zero/off status. *)
let save_status_handler_slot :
    (string -> (Json.t, string) result) option ref =
  ref None

let set_save_status_handler handler =
  save_status_handler_slot := Some handler

let clear_save_status_handler () = save_status_handler_slot := None

(* priten.status: host truth for priten auto-follow-up
   （自动追问） of one session {enabled, model, interval,
   count, maxConsecutive, consecutive, note}. The plugin
   mirrors it for the blue P indicator/panel; counting and
   triggering are host-side. Without a handler the answer
   is an explicit off status. *)
let priten_status_handler_slot :
    (string -> (Json.t, string) result) option ref =
  ref None

let set_priten_status_handler handler =
  priten_status_handler_slot := Some handler

let clear_priten_status_handler () =
  priten_status_handler_slot := None

(* session.upstream_id: generic upstream session id override
   hook {sessionID, action: set|clear|rotate, upstreamID?}
   -> {upstreamID: string|null}. Memory only; the UI session
   is unchanged. Without a handler the answer is an explicit
   null (no override installed). *)
let upstream_session_handler_slot :
    (string -> string -> string option -> (Json.t, string) result)
    option ref =
  ref None

let set_upstream_session_handler handler =
  upstream_session_handler_slot := Some handler

let clear_upstream_session_handler () =
  upstream_session_handler_slot := None

let clear_quota_handler () = quota_handler_slot := None

(* ---- param validation ---- *)

let params_object method_name params =
  match params with
  | Json.Object _ -> Ok params
  | _ -> Error (method_name ^ " expects an object params")

let required_string method_name params field ~max_length =
  match Json.find field params with
  | Some (Json.String value)
    when String.trim value <> "" && String.length value <= max_length ->
      Ok value
  | Some (Json.String value) when String.length value > max_length ->
      Error
        (Printf.sprintf "%s params.%s exceeds %d characters" method_name
           field max_length)
  | _ ->
      Error
        (Printf.sprintf "%s requires a non-empty string params.%s"
           method_name field)

let optional_string method_name params field ~max_length =
  match Json.find field params with
  | None | Some Json.Null -> Ok None
  | Some (Json.String value)
    when String.trim value <> "" && String.length value <= max_length ->
      Ok (Some value)
  | _ ->
      Error
        (Printf.sprintf
           "%s params.%s must be a non-empty string of at most %d \
            characters when present"
           method_name field max_length)

let optional_bool method_name params field =
  match Json.find field params with
  | None | Some Json.Null -> Ok None
  | Some (Json.Bool value) -> Ok (Some value)
  | _ ->
      Error
        (Printf.sprintf "%s params.%s must be a boolean when present"
           method_name field)

let is_absolute_path path =
  String.starts_with ~prefix:"/" path
  || (String.length path >= 3
      && path.[1] = ':'
      && (path.[2] = '/' || path.[2] = '\\')
      && ((path.[0] >= 'a' && path.[0] <= 'z')
          || (path.[0] >= 'A' && path.[0] <= 'Z')))

let ( let* ) = Result.bind

(* ---- board ---- *)

let board_post params =
  let* params = params_object "board.post" params in
  let* channel =
    required_string "board.post" params "channel" ~max_length:256
  in
  let* kind = required_string "board.post" params "kind" ~max_length:256 in
  let* text =
    required_string "board.post" params "text" ~max_length:65_536
  in
  let meta = Json.find "meta" params in
  let seq, event, subscribers =
    with_hooks_lock (fun () ->
        let board =
          match Hashtbl.find_opt board_channels channel with
          | Some board -> board
          | None ->
              let board = { seq = 0; log = [] } in
              Hashtbl.replace board_channels channel board;
              board
        in
        board.seq <- board.seq + 1;
        let event =
          Json.Object
            ([
               ("type", Json.String "board.message");
               ("channel", Json.String channel);
               ("kind", Json.String kind);
               ("text", Json.String text);
               ("seq", Json.Number (string_of_int board.seq));
               ("atEpochMs", epoch_ms_json (now_epoch_ms ()));
             ]
            @
            match meta with
            | Some meta -> [ ("meta", meta) ]
            | None -> [])
        in
        board.log <- event :: board.log;
        if List.length board.log > board_log_cap then
          board.log <-
            List.filteri (fun index _ -> index < board_log_cap) board.log;
        prune_closed_hosts_locked ();
        let subscribers =
          !host_registry
          |> List.filter (fun entry ->
                 List.mem channel entry.subscriptions)
          |> List.map (fun entry -> entry.entry_host)
        in
        (board.seq, event, subscribers))
  in
  List.iter (fun host -> enqueue_event_delivery host event) subscribers;
  Ok (Json.Object [ ("seq", Json.Number (string_of_int seq)) ])

(* Host-side board post (cli layer signalling worker terminal
   state to subscribed plugins); same log/delivery as the
   plugin board.post reverse RPC. *)
let host_board_post ~channel ~kind ~text ?meta () =
  board_post
    (Json.Object
       ([
          ("channel", Json.String channel);
          ("kind", Json.String kind);
          ("text", Json.String text);
        ]
       @ match meta with Some meta -> [ ("meta", meta) ] | None -> []))

let board_subscribe caller params =
  let* params = params_object "board.subscribe" params in
  let* channel =
    required_string "board.subscribe" params "channel" ~max_length:256
  in
  match caller with
  | None ->
      Error
        "board.subscribe requires a plugin host caller; there is no \
         host to deliver board.message events to"
  | Some host ->
      with_hooks_lock (fun () ->
          let entry = entry_of_host_locked host in
          if not (List.mem channel entry.subscriptions) then
            entry.subscriptions <- channel :: entry.subscriptions);
      Ok (Json.Object [])

(* ---- wakeup ---- *)

let wakeup_toast id event =
  let message =
    let from_event =
      match event with
      | Json.Object _ -> (
          match Json.find "message" event with
          | Some (Json.String text) when String.trim text <> "" ->
              Some text
          | _ -> (
              match Json.find "text" event with
              | Some (Json.String text) when String.trim text <> "" ->
                  Some text
              | _ -> None))
      | Json.String text when String.trim text <> "" -> Some text
      | _ -> None
    in
    match from_event with
    | Some text ->
        if String.length text > 500 then String.sub text 0 500 else text
    | None -> "Wakeup: " ^ id
  in
  ignore
    (publish_tui_params
       (Json.Object
          [
            ("type", Json.String "tui.toast.show");
            ( "data",
              Json.Object
                [
                  ("message", Json.String message);
                  ("variant", Json.String "info");
                ] );
          ]))

let fire_wakeup id owner event at_epoch_ms =
  let envelope =
    Json.Object
      [
        ("type", Json.String "wakeup");
        ("id", Json.String id);
        ("event", event);
        ("atEpochMs", epoch_ms_json at_epoch_ms);
      ]
  in
  let targets =
    with_hooks_lock (fun () ->
        prune_closed_hosts_locked ();
        match owner with
        | Some pid ->
            !host_registry
            |> List.filter (fun entry ->
                   entry.entry_host.Plugin_js.pid = pid)
            |> List.map (fun entry -> entry.entry_host)
        | None -> List.map (fun entry -> entry.entry_host) !host_registry)
  in
  List.iter (fun host -> enqueue_event_delivery host envelope) targets;
  wakeup_toast id event

let wakeup_schedule caller params =
  let* params = params_object "wakeup.schedule" params in
  let* id =
    required_string "wakeup.schedule" params "id" ~max_length:256
  in
  let* at_epoch_ms =
    match Json.find "atEpochMs" params with
    | Some value -> (
        match Json.as_float value with
        | Some at
          when Float.is_finite at && at > 0.
               && at <= now_epoch_ms () +. (366. *. 24. *. 3600. *. 1000.) ->
            Ok at
        | _ ->
            Error
              "wakeup.schedule params.atEpochMs must be a finite epoch \
               millisecond time at most 366 days ahead")
    | None ->
        Error "wakeup.schedule requires a numeric params.atEpochMs"
  in
  let* event =
    match Json.find "event" params with
    | Some (Json.Object _ as event) -> Ok event
    | Some (Json.String text) when String.trim text <> "" ->
        Ok (Json.String text)
    | _ ->
        Error
          "wakeup.schedule requires params.event as an object or a \
           non-empty string"
  in
  let owner =
    Option.map (fun (host : Plugin_js.host) -> host.pid) caller
  in
  let generation =
    with_hooks_lock (fun () ->
        incr wakeup_generation;
        Hashtbl.replace wakeups id (!wakeup_generation, owner);
        !wakeup_generation)
  in
  let timer () =
    let rec wait () =
      let current =
        with_hooks_lock (fun () ->
            match Hashtbl.find_opt wakeups id with
            | Some (current, _) when current = generation -> true
            | _ -> false)
      in
      if current then begin
        let remaining_ms = at_epoch_ms -. now_epoch_ms () in
        if remaining_ms <= 0. then begin
          let still_current =
            with_hooks_lock (fun () ->
                match Hashtbl.find_opt wakeups id with
                | Some (current, _) when current = generation ->
                    Hashtbl.remove wakeups id;
                    true
                | _ -> false)
          in
          if still_current then fire_wakeup id owner event at_epoch_ms
        end
        else begin
          (* Slice the sleep so cancel/replace retire promptly
             and long schedules survive clock adjustments. *)
          Unix.sleepf (min 5. (remaining_ms /. 1000.));
          wait ()
        end
      end
    in
    wait ()
  in
  ignore (Thread.create timer ());
  Ok (Json.Object [])

let wakeup_cancel params =
  let* params = params_object "wakeup.cancel" params in
  let* id = required_string "wakeup.cancel" params "id" ~max_length:256 in
  with_hooks_lock (fun () -> Hashtbl.remove wakeups id);
  Ok (Json.Object [])

(* ---- quota ---- *)

let quota_query params =
  let* params = params_object "quota.query" params in
  let* provider_id =
    optional_string "quota.query" params "providerID" ~max_length:256
  in
  match !quota_handler_slot with
  | Some handler -> (
      match
        (try handler provider_id
         with exn -> Error (Printexc.to_string exn))
      with
      | Ok (Json.Array _ as result) -> Ok result
      | Ok _ -> Error "quota.query handler returned a non-array result"
      | Error message -> Error ("quota.query handler failed: " ^ message))
  | None ->
      Ok
        (Json.Array
           [
             Json.Object
               [
                 ( "providerID",
                   match provider_id with
                   | Some provider_id -> Json.String provider_id
                   | None -> Json.Null );
                 ("used", Json.Null);
                 ("limit", Json.Null);
                 ("resetsAt", Json.Null);
                 ("source", Json.String "unknown");
               ];
           ])

(* ---- session ---- *)

let session_dispatch method_name validate pick params =
  let* params = params_object method_name params in
  let* () = validate params in
  match !session_handler_slot with
  | None ->
      Error
        (method_name
         ^ " is not available: no session handler registered by the \
            host")
  | Some handler -> (
      match
        (try pick handler params with exn -> Error (Printexc.to_string exn))
      with
      | Ok result -> Ok result
      | Error message -> Error (method_name ^ " handler failed: " ^ message))

let session_spawn params =
  let validate params =
    let* directory =
      required_string "session.spawn" params "directory" ~max_length:4096
    in
    let* _prompt =
      required_string "session.spawn" params "prompt" ~max_length:262_144
    in
    let* _agent =
      optional_string "session.spawn" params "agent" ~max_length:256
    in
    let* _model =
      optional_string "session.spawn" params "model" ~max_length:512
    in
    let* _title =
      optional_string "session.spawn" params "title" ~max_length:512
    in
    let* _background = optional_bool "session.spawn" params "background" in
    if is_absolute_path directory then Ok ()
    else
      Error "session.spawn params.directory must be an absolute path"
  in
  let* result =
    session_dispatch "session.spawn" validate
      (fun handler params -> handler.spawn params)
      params
  in
  match Json.find "sessionID" result with
  | Some (Json.String session_id) when String.trim session_id <> "" ->
      Ok result
  | _ ->
      Error
        "session.spawn handler returned no sessionID; refusing to \
         report a spawn that cannot be addressed"

let session_status params =
  let validate params =
    let* _session_id =
      required_string "session.status" params "sessionID" ~max_length:256
    in
    Ok ()
  in
  let* result =
    session_dispatch "session.status" validate
      (fun handler params -> handler.status params)
      params
  in
  match Json.find "state" result with
  | Some (Json.String ("running" | "idle" | "done" | "error")) -> Ok result
  | _ ->
      Error
        "session.status handler returned no valid state \
         (running|idle|done|error)"

let session_abort params =
  let validate params =
    let* _session_id =
      required_string "session.abort" params "sessionID" ~max_length:256
    in
    Ok ()
  in
  session_dispatch "session.abort" validate
    (fun handler params -> handler.abort params)
    params

let session_list params =
  let validate params =
    let* directory =
      optional_string "session.list" params "directory" ~max_length:4096
    in
    match directory with
    | Some directory when not (is_absolute_path directory) ->
        Error "session.list params.directory must be an absolute path"
    | _ -> Ok ()
  in
  let* result =
    session_dispatch "session.list" validate
      (fun handler params -> handler.list params)
      params
  in
  match result with
  | Json.Array _ -> Ok result
  | _ -> Error "session.list handler returned a non-array result"

let session_usage params =
  let validate params =
    let* _session_id =
      required_string "session.usage" params "sessionID" ~max_length:256
    in
    Ok ()
  in
  let* result =
    session_dispatch "session.usage" validate
      (fun handler params -> handler.usage params)
      params
  in
  match Json.find "available" result with
  | Some (Json.Bool _) -> Ok result
  | _ ->
      Error
        "session.usage handler returned no available flag \
         (true|false); refusing to report usage that may be \
         fabricated zeroes"

let on_reverse_from (caller : Plugin_js.host option) method_name params =
  if method_name = "event.publish" then publish_tui_params params
  else if method_name = "board.post" then board_post params
  else if method_name = "board.subscribe" then board_subscribe caller params
  else if method_name = "wakeup.schedule" then
    wakeup_schedule caller params
  else if method_name = "wakeup.cancel" then wakeup_cancel params
  else if method_name = "quota.query" then quota_query params
  else if method_name = "provider.exists" then
    let* params = params_object "provider.exists" params in
    let* provider_id =
      required_string "provider.exists" params "providerID"
        ~max_length:512
    in
    (match !provider_exists_handler_slot with
     | Some handler -> (
         match
           (try handler provider_id
            with exn -> Error (Printexc.to_string exn))
         with
         | Ok (Json.Object _ as result) -> Ok result
         | Ok _ ->
             Error "provider.exists handler returned a non-object result"
         | Error message ->
             Error ("provider.exists handler failed: " ^ message))
     | None ->
         Ok
           (Json.Object
              [
                ("exists", Json.Bool false);
                ("source", Json.String "unknown");
              ]))
  else if method_name = "model.list" then
    let* _params = params_object "model.list" params in
    (match !model_list_handler_slot with
     | Some handler -> (
         match
           (try handler () with exn -> Error (Printexc.to_string exn))
         with
         | Ok (Json.Object _ as result) -> Ok result
         | Ok _ ->
             Error "model.list handler returned a non-object result"
         | Error message ->
             Error ("model.list handler failed: " ^ message))
     | None -> Ok (Json.Object [ ("models", Json.Array []) ]))
  else if method_name = "model.probe" then
    let* params = params_object "model.probe" params in
    let* provider_id =
      required_string "model.probe" params "providerID" ~max_length:512
    in
    let* model_id =
      required_string "model.probe" params "modelID" ~max_length:1024
    in
    let* session_id =
      optional_string "model.probe" params "sessionID" ~max_length:512
    in
    (match !model_probe_handler_slot with
     | Some handler -> (
         match
           (try handler provider_id model_id session_id
            with exn -> Error (Printexc.to_string exn))
         with
         | Ok (Json.Object _ as result) -> Ok result
         | Ok _ ->
             Error "model.probe handler returned a non-object result"
         | Error message ->
             Error ("model.probe handler failed: " ^ message))
     | None ->
         Ok
           (Json.Object
              [
                ("ok", Json.Bool false);
                ("latencyMs", Json.Number "0");
                ( "error",
                  Json.String
                    "model probe is not available on this host" );
              ]))
  else if method_name = "save.status" then
    let* params = params_object "save.status" params in
    let* session_id =
      required_string "save.status" params "sessionID" ~max_length:512
    in
    (match !save_status_handler_slot with
     | Some handler -> (
         match
           (try handler session_id
            with exn -> Error (Printexc.to_string exn))
         with
         | Ok (Json.Object _ as result) -> Ok result
         | Ok _ ->
             Error "save.status handler returned a non-object result"
         | Error message ->
             Error ("save.status handler failed: " ^ message))
     | None ->
         Ok
           (Json.Object
              [
                ("count", Json.Number "0");
                ("limit", Json.Null);
                ("rotate", Json.Bool false);
                ("saveModel", Json.Null);
                ("model", Json.Null);
              ]))
  else if method_name = "priten.status" then
    let* params = params_object "priten.status" params in
    let* session_id =
      required_string "priten.status" params "sessionID" ~max_length:512
    in
    (match !priten_status_handler_slot with
     | Some handler -> (
         match
           (try handler session_id
            with exn -> Error (Printexc.to_string exn))
         with
         | Ok (Json.Object _ as result) -> Ok result
         | Ok _ ->
             Error "priten.status handler returned a non-object result"
         | Error message ->
             Error ("priten.status handler failed: " ^ message))
     | None ->
         Ok
           (Json.Object
              [
                ("enabled", Json.Bool false);
                ("model", Json.Null);
                ("interval", Json.Number "5");
                ("count", Json.Number "0");
                ("maxConsecutive", Json.Number "3");
                ("consecutive", Json.Number "0");
                ("note", Json.String "");
              ]))
  else if method_name = "session.upstream_id" then
    let* params = params_object "session.upstream_id" params in
    let* session_id =
      required_string "session.upstream_id" params "sessionID"
        ~max_length:512
    in
    let* action =
      required_string "session.upstream_id" params "action"
        ~max_length:16
    in
    let* upstream_id =
      optional_string "session.upstream_id" params "upstreamID"
        ~max_length:512
    in
    if action <> "set" && action <> "clear" && action <> "rotate" then
      Error "session.upstream_id action must be set, clear, or rotate"
    else if action = "set" && upstream_id = None then
      Error "session.upstream_id set requires upstreamID"
    else
      (match !upstream_session_handler_slot with
       | Some handler -> (
           match
             (try handler session_id action upstream_id
              with exn -> Error (Printexc.to_string exn))
           with
           | Ok (Json.Object _ as result) -> Ok result
           | Ok _ ->
               Error
                 "session.upstream_id handler returned a \
                  non-object result"
           | Error message ->
               Error ("session.upstream_id handler failed: " ^ message))
       | None ->
           Ok (Json.Object [ ("upstreamID", Json.Null) ]))
  else if method_name = "session.spawn" then session_spawn params
  else if method_name = "session.status" then session_status params
  else if method_name = "session.abort" then session_abort params
  else if method_name = "session.list" then session_list params
  else if method_name = "session.usage" then session_usage params
  else if method_name = "vcs.reload" || method_name = "worktree.reload"
  then begin
    let kind = if method_name = "vcs.reload" then "vcs" else "worktree" in
    (match Json.find "pluginID" params with
     | Some (Json.String plugin_id) -> (
         match Hashtbl.find_opt artifact_loaded_by_id plugin_id with
         | Some loaded -> Plugin_js.apply_callback_reload loaded kind params
         | None -> Hashtbl.replace artifact_reload_pending plugin_id params)
     | _ -> ());
    Ok Json.Null
  end
  else if method_name = "artifact.reload" then begin
    (match Json.find "pluginID" params with
     | Some (Json.String plugin_id) -> (
         match Hashtbl.find_opt artifact_loaded_by_id plugin_id with
         | Some loaded ->
             Plugin_js.apply_artifact_reload loaded params;
             Option.iter (fun listener -> listener ())
               !artifact_reload_listener
         | None -> Hashtbl.replace artifact_reload_pending plugin_id params)
     | _ -> ());
    Ok Json.Null
  end
  else Error ("Unknown reverse method: " ^ method_name)

(* Caller-less dispatch (host-internal / tests): board.post,
   wakeup (broadcast), quota and session work; board.subscribe
   needs a host identity and errors explicitly. *)
let on_reverse method_name params = on_reverse_from None method_name params

let spawn_ocaml_host ~program () =
  (* Per-host reverse closure: the caller identity is what
     board.subscribe and wakeup ownership key on. The cell is
     filled before load runs, so on_load may already subscribe. *)
  let caller : Plugin_js.host option ref = ref None in
  match
    Plugin_js.spawn_ocaml
      ~on_reverse:(fun method_name params ->
        on_reverse_from !caller method_name params)
      ~program ()
  with
  | Ok host ->
      caller := Some host;
      register_host host;
      Ok host
  | Error _ as error -> error

let register_artifact_loaded (loaded : Plugin_js.loaded) =
  Hashtbl.replace artifact_loaded_by_id loaded.id loaded;
  match Hashtbl.find_opt artifact_reload_pending loaded.id with
  | Some params ->
      Hashtbl.remove artifact_reload_pending loaded.id;
      Plugin_js.apply_artifact_reload loaded params;
      Option.iter (fun listener -> listener ()) !artifact_reload_listener
  | None -> ()

let infos wiring = List.map (fun plugin -> plugin.info) wiring.plugins

let active wiring =
  List.filter_map
    (fun plugin ->
      match plugin.loaded with
      | Some loaded -> Some (plugin, loaded)
      | None -> None)
    wiring.plugins

let entrypoint_of (item : plan_item) =
  if not (is_local_path item.target) then
    Error (Plugin.no_entrypoint_package item.target)
  else if not (Sys.file_exists item.target) then
    Error (Plugin.entrypoint_not_found item.target)
  else if Sys.is_directory item.target then
    (* OCaml executable entry wins; a JS-only directory is an
       explicit migration failure. *)
    match Plugin_ocaml.resolve_server_entry item.target with
    | Some path -> Ok path
    | None -> (
        match (Plugin.resolve_entrypoints ?name:item.name item.target).server with
        | Some path -> Error (Plugin_ocaml.migration_error path)
        | None -> Error (Plugin.entrypoint_not_found item.target))
  else
    match Plugin_ocaml.classify item.target with
    | Plugin_ocaml.Js_entry ->
        Error (Plugin_ocaml.migration_error item.target)
    | Plugin_ocaml.Ocaml_source ->
        Error (Plugin_ocaml.source_error item.target)
    | Plugin_ocaml.Other ->
        (* Not executable and not a known source form: it cannot
           run as an OCaml plugin. *)
        Error (Plugin_ocaml.migration_error item.target)
    | Plugin_ocaml.Ocaml_executable -> Ok item.target

let features_of (item : plan_item) =
  if is_local_path item.target && Sys.file_exists item.target
     && Sys.is_directory item.target
  then
    let entrypoints = Plugin.resolve_entrypoints ?name:item.name item.target in
    {
      Plugin.server =
        entrypoints.server <> None
        || Plugin_ocaml.resolve_server_entry item.target <> None;
      tui =
        entrypoints.tui <> None
        || Plugin_ocaml.resolve_tui_entry item.target <> None;
      rpc = entrypoints.rpc <> None;
      gui = entrypoints.gui <> None;
    }
  else { Plugin.no_features with server = true }

let source_of (item : plan_item) =
  if is_local_path item.target then Plugin.Local item.target
  else
    Plugin.Package
      { target = item.target; version = None; outdated = false; updating = false }

(* plugin/module.ts package branch: Npm.add/resolve yields the
   installed directory and package name; Host.resolve then reads
   entrypoints under that name. *)
let installed item ~directory ~name =
  { item with target = directory; name }

(* Plugin revision: digest of the entrypoint bytes + options.
   Reading and hashing a multi-MB binary on every load/reload
   check is pure waste when the file is unchanged, so cache by
   (path, mtime, size, options); a rebuilt binary changes at
   least one of them. *)
let revision_cache :
    (string * float * int * string, string) Hashtbl.t =
  Hashtbl.create 16

let revision_of_item (item : plan_item) =
  match entrypoint_of item with
  | Error _ -> ""
  | Ok path -> (
      let options = Json.to_string (Json.Object item.options) in
      let stamp =
        match Unix.stat path with
        | exception Unix.Unix_error _ -> None
        | stat -> Some (stat.Unix.st_mtime, stat.Unix.st_size)
      in
      match stamp with
      | Some (mtime, size) -> (
          match
            Hashtbl.find_opt revision_cache (path, mtime, size, options)
          with
          | Some revision -> revision
          | None ->
              (* Digest.file streams in C: no whole-binary string
                 plus concat copy just to hash it. The revision
                 is only compared inside this process. *)
              let file_digest =
                match Digest.file path with
                | exception Sys_error _ -> Digest.string ""
                | digest -> digest
              in
              let revision =
                Digest.to_hex
                  (Digest.string (Digest.to_hex file_digest ^ options))
              in
              Hashtbl.replace revision_cache
                (path, mtime, size, options) revision;
              revision)
      | None ->
          let file_digest =
            match Digest.file path with
            | exception Sys_error _ -> Digest.string ""
            | digest -> digest
          in
          Digest.to_hex
            (Digest.string (Digest.to_hex file_digest ^ options)))

(* Load every planned plugin: each OCaml plugin spawns its own
   process; JS entries fail in [entrypoint_of] with a migration
   error. One plugin's failure is its own failed state; the
   rest still load, in plan order. *)
let load ?timeout_ms ?(location = Json.Object []) ?registry_seed
    ?on_registry_event ?registry:given_registry
    ?(state = Json.Object []) (plan : plan) : t =
  let registry =
    match given_registry with
    | Some registry -> registry
    | None ->
        Plugin_transform.create_registry_lazy ?seed:registry_seed
          ?on_event:on_registry_event ()
  in
  (* Explicit [state] wins for every plugin; otherwise each plugin
     loads over the registry as merged so far (seeded from
     [registry_seed], then each transform snapshot applied), as
     core/state.ts replay presents the live registries. *)
  let state_of () =
    if state = Json.Object [] then
      Plugin_transform.registry_seed_json registry
    else state
  in
  let plugins =
    List.map
      (fun (item : plan_item) ->
        let load_started = Unix.gettimeofday () in
        let plugin =
        let base_info =
          {
            Plugin.id = None;
            source = source_of item;
            features = features_of item;
            state = Plugin.Active;
          }
        in
        Tui_util.timing_log
          ("plugins.server_features " ^ Filename.basename item.target)
          load_started;
        let revision_started = Unix.gettimeofday () in
        let revision = revision_of_item item in
        Tui_util.timing_log
          ("plugins.server_revision " ^ Filename.basename item.target)
          revision_started;
        let spawn_started = Unix.gettimeofday () in
        let failed error =
          {
            info = { base_info with state = Plugin.failed_state error };
            loaded = None;
            host = None;
            plugin_target = item.target;
            plugin_revision = revision;
            dispose_transforms = (fun () -> ());
          }
        in
        match entrypoint_of item with
        | Error message -> failed message
        | Ok path -> (
            let host_result =
              match Plugin_ocaml.classify path with
              | Plugin_ocaml.Ocaml_executable ->
                  spawn_ocaml_host ~program:path ()
              | Plugin_ocaml.Js_entry | Plugin_ocaml.Other ->
                  Error (Plugin_ocaml.migration_error path)
              | Plugin_ocaml.Ocaml_source ->
                  Error (Plugin_ocaml.source_error path)
            in
            Tui_util.timing_log
              ("plugins.server_spawn " ^ Filename.basename item.target)
              spawn_started;
            let handshake_started = Unix.gettimeofday () in
            match host_result with
            | Error message -> failed message
            | Ok host -> (
                let load_result =
                  Plugin_js.load ?timeout_ms ~state:state_of
                    ~options:(Json.Object item.options) ~location host ~path
                in
                Tui_util.timing_log
                  ("plugins.server_handshake "
                   ^ Filename.basename item.target)
                  handshake_started;
                let post_started = Unix.gettimeofday () in
                let result =
                match load_result with
                | Error message ->
                    shutdown_host host;
                    failed message
                | Ok loaded ->
                    register_artifact_loaded loaded;
                    let diagnostics = ref [] in
                    let dispose_transforms =
                      Plugin_transform.apply_snapshot registry
                        ~report:(fun state cause ->
                          diagnostics :=
                            Printf.sprintf
                              "plugin %s transform failed in %s: %s" loaded.id
                              state cause
                            :: !diagnostics)
                        loaded.transforms
                    in
                    {
                      info = { base_info with id = Some loaded.id };
                      loaded = Some loaded;
                      host = Some host;
                      plugin_target = item.target;
                      plugin_revision = revision;
                      dispose_transforms;
                    }
                in
                Tui_util.timing_log
                  ("plugins.server_post " ^ Filename.basename item.target)
                  post_started;
                result))
        in
        Tui_util.timing_log
          ("plugins.server_load_one " ^ Filename.basename item.target)
          load_started;
        plugin)
      plan.items
  in
  { plugins; diagnostics = plan.diagnostics; registry;
    retained = ref false }

let retain wiring = wiring.retained := true

let shutdown wiring =
  if !(wiring.retained) then ()
  else begin
    let seen = Hashtbl.create 8 in
    let stop = function
      | Some (host : Plugin_js.host) when not (Hashtbl.mem seen host.pid) ->
          Hashtbl.replace seen host.pid ();
          shutdown_host host
      | _ -> ()
    in
    List.iter (fun (plugin : loaded_plugin) -> stop (plugin : loaded_plugin).host) wiring.plugins
  end

(* Dispose a superseded retained generation. *)
let dispose wiring =
  wiring.retained := false;
  shutdown wiring

(* ---------- hook dispatch ---------- *)

let has_hook loaded ~domain ~name ~provider_id =
  List.exists
    (fun (hook : Plugin_js.hook_registration) ->
      hook.domain = domain && hook.name = name
      && (hook.provider_id = None || hook.provider_id = provider_id))
    loaded.Plugin_js.hooks

(* Thread the mutable event through every active plugin that
   registered this hook point, in load order. Only tool
   execute.before propagates an error (rejecting the call); any
   other failure keeps the event as it was before that plugin. *)
(* Whether any active plugin registered this hook point
   (PluginHooks.has); the push watcher only takes the hook path
   when one exists, otherwise the send stays inline. *)
let has_hook_point wiring ~domain ~name =
  List.exists
    (fun (_, loaded) -> has_hook loaded ~domain ~name ~provider_id:None)
    (active wiring)

let trigger ?timeout_ms ?provider_id wiring ~domain ~name event =
  let may_fail = Plugin.hook_may_fail domain name in
  let rec go event = function
    | [] -> Ok event
    | (plugin, loaded) :: rest ->
        if not (has_hook loaded ~domain ~name ~provider_id) then
          go event rest
        else (
          match (plugin : loaded_plugin).host with
          | None -> go event rest
          | Some host -> (
              match
                Plugin_js.trigger_hook ?timeout_ms ?provider_id host
                  ~plugin_id:loaded.id ~domain ~name event
              with
              | Ok mutated -> go mutated rest
              | Error message ->
                  if may_fail then Error message else go event rest))
  in
  go event (active wiring)

(* ---------- tool registration into the tool loop ---------- *)

type plugin_tool = {
  plugin_id : string;
  info : Plugin_js.tool_info;
  host : Plugin_js.host option;
}

let plugin_tools wiring =
  List.concat_map
    (fun (plugin, loaded) ->
      List.map
        (fun info ->
          { plugin_id = loaded.Plugin_js.id; info; host = (plugin : loaded_plugin).host })
        loaded.tools)
    (active wiring)

let rec json_of_message : Message.json -> Json.t = function
  | Message.Null -> Json.Null
  | Message.Bool value -> Json.Bool value
  | Message.Int value -> Json.Number (string_of_int value)
  | Message.Float value -> Json.Number (Printf.sprintf "%g" value)
  | Message.String value -> Json.String value
  | Message.Array items -> Json.Array (List.map json_of_message items)
  | Message.Object fields ->
      Json.Object
        (List.map (fun (key, value) -> (key, json_of_message value)) fields)

let rec message_of_json : Json.t -> Message.json = function
  | Json.Null -> Message.Null
  | Json.Bool value -> Message.Bool value
  | Json.Number text -> (
      match int_of_string_opt text with
      | Some value -> Message.Int value
      | None -> (
          match float_of_string_opt text with
          | Some value -> Message.Float value
          | None -> Message.String text))
  | Json.String value -> Message.String value
  | Json.Array items -> Message.Array (List.map message_of_json items)
  | Json.Object fields ->
      Message.Object
        (List.map (fun (key, value) -> (key, message_of_json value)) fields)

(* Registry view (tool.ts editor.add/commit): transforms apply in
   load order over the built-in registry; a plugin tool whose
   effective name already exists replaces that entry in place
   (Map.set keeps position), a new name appends. Later plugins
   win over earlier ones with the same tool name. *)
let definition_of_tool (tool : plugin_tool) : Tool_loop.definition =
  {
    Tool_loop.name = tool.info.name;
    id = tool.plugin_id ^ "." ^ tool.info.name;
    description = tool.info.description;
    codemode_description = None;
    permission_action =
      Option.value tool.info.permission ~default:tool.info.name;
    codemode =
      (match tool.info.codemode with
       | Some false -> Tool_loop.Direct
       | _ -> Tool_loop.Codemode);
    namespace = None;
    leaf_name = tool.info.name;
    idempotent = false;
    pinned = false;
    async_ = tool.info.async_;
    native = Option.map message_of_json tool.info.native;
    freeform = tool.info.freeform;
  }

let definitions wiring : Tool_loop.definition list =
  List.fold_left
    (fun registry tool ->
      let definition = definition_of_tool tool in
      if
        List.exists
          (fun (existing : Tool_loop.definition) ->
            existing.name = definition.name)
          registry
      then
        List.map
          (fun (existing : Tool_loop.definition) ->
            if existing.name = definition.name then definition else existing)
          registry
      else registry @ [ definition ])
    Tool_loop.registry (plugin_tools wiring)

(* Plugin tools for the model surface (Runner_provider.model_tools):
   definition plus the declared input schema. Later registrations
   win on a name clash, matching commit. *)
let surface_tools wiring :
    (Tool_loop.definition * Message.json option) list =
  List.fold_left
    (fun acc tool ->
      let entry =
        ( definition_of_tool tool,
          Option.map message_of_json tool.info.input )
      in
      if
        List.exists
          (fun ((existing : Tool_loop.definition), _) ->
            existing.name = tool.info.name)
          acc
      then
        List.map
          (fun (((existing : Tool_loop.definition), _) as item) ->
            if existing.name = tool.info.name then entry else item)
          acc
      else acc @ [ entry ])
    [] (plugin_tools wiring)

(* Whether the plugin layer can affect a turn's tool surface or
   settlement at all; when false the caller keeps the plain
   Tool_loop path so the tool surface and prompt shape are
   byte-identical to a plugin-free run. *)
let has_tool_surface wiring =
  plugin_tools wiring <> []
  || has_hook_point wiring ~domain:"tool" ~name:"execute.before"
  || has_hook_point wiring ~domain:"tool" ~name:"execute.after"

(* Later registrations win on a name clash (commit Map.set). *)
let find_plugin_tool wiring name =
  List.fold_left
    (fun found tool -> if tool.info.name = name then Some tool else found)
    None (plugin_tools wiring)

(* session.experimental.step hook output (plugin session.ts
   SessionStep.messages): {text, description?, metadata?} items
   become synthetic history messages; malformed items drop. *)
let step_messages edited =
  match Json.find "messages" edited with
  | Some (Json.Array items) ->
      List.filter_map
        (fun item ->
          match Json.find "text" item with
          | Some (Json.String text) ->
              let description =
                match Json.find "description" item with
                | Some (Json.String description) -> Some description
                | _ -> None
              in
              let metadata =
                match Json.find "metadata" item with
                | Some (Json.Object fields) ->
                    Some
                      (List.map
                         (fun (key, value) ->
                           (key, message_of_json value))
                         fields)
                | _ -> None
              in
              Some (Message.synthetic ?metadata ?description text)
          | _ -> None)
        items
  | _ -> []

(* experimental.artifact providers from OCaml plugins: metadata
   registered here, callbacks invoked in the plugin process
   through Plugin_js.artifact_call (bytes base64 on the wire). *)
let artifact_providers wiring : Artifact_provider.provider list =
  List.concat_map
    (fun (plugin, (loaded : Plugin_js.loaded)) ->
      match (plugin : loaded_plugin).host with
      | None -> []
      | Some host ->
          List.map
            (fun (info : Plugin_js.artifact_provider_info) ->
              let call op input =
                Plugin_js.artifact_call host ~plugin_id:loaded.id
                  ~provider_id:info.artifact_id ~op ~input
              in
              let target_input (target : Artifact_provider.target) =
                Json.Object
                  ([
                     ("id", Json.String target.id);
                     ("title", Json.String target.title);
                   ]
                  @
                  match target.receipt with
                  | Some receipt -> [ ("receipt", receipt) ]
                  | None -> [])
              in
              let publish_input (input : Artifact_provider.publish_input) =
                Json.Object
                  ([
                     ("id", Json.String input.id);
                     ("title", Json.String input.title);
                     ("entry", Json.String input.entry);
                     ("visibility", Json.String input.visibility);
                     ("destination", Json.String input.destination);
                     ("manifest", input.manifest);
                     ( "assets",
                       Json.Object
                         (List.map
                            (fun (path, bytes) ->
                              ( path,
                                Json.Object
                                  [
                                    ( "bytesBase64",
                                      Json.String
                                        (Catalog_fetch.base64_encode bytes)
                                    );
                                    ( "contentType",
                                      Json.String
                                        (Option.value (Mime.file_media_type bytes path) ~default:"application/octet-stream") );
                                  ] ))
                            input.assets) );
                     ( "serverFiles",
                       Json.Object
                         (List.map
                            (fun (path, bytes) ->
                              ( path,
                                Json.String
                                  (Catalog_fetch.base64_encode bytes) ))
                            input.server_files) );
                   ]
                  @ (match input.receipt with
                     | Some receipt -> [ ("receipt", receipt) ]
                     | None -> [])
                  @
                  match input.session_id with
                  | Some session_id ->
                      [ ("sessionID", Json.String session_id) ]
                  | None -> [])
              in
              let published result =
                Result.map
                  (fun json ->
                    {
                      Artifact_provider.url =
                        (match Json.find "url" json with
                         | Some (Json.String url) -> Some url
                         | _ -> None);
                      receipt = Json.find "receipt" json;
                    })
                  result
              in
              {
                Artifact_provider.id = info.artifact_id;
                name = info.artifact_name;
                capabilities = info.capabilities;
                audiences = info.audiences;
                default_audience = info.default_audience;
                prompt = info.prompt;
                destination =
                  (fun target ->
                    match call "destination" (target_input target) with
                    | Ok json -> (
                        match Json.find "destination" json with
                        | Some (Json.String destination) -> Ok destination
                        | _ ->
                            Error
                              "Artifact provider returned no destination")
                    | Error _ as error -> error);
                create =
                  (fun input -> published (call "create" (publish_input input)));
                update =
                  (fun _id input ->
                    published (call "update" (publish_input input)));
                read =
                  (fun id receipt ->
                    if not info.has_read then
                      Error
                        ("Artifact provider does not support read: "
                        ^ info.artifact_id)
                    else
                      match
                        call "read"
                          (Json.Object
                             ([ ("id", Json.String id) ]
                             @
                             match receipt with
                             | Some receipt -> [ ("receipt", receipt) ]
                             | None -> []))
                      with
                      | Error _ as error -> error
                      | Ok json -> (
                          match Json.find "files" json with
                          | Some (Json.Object fields) ->
                              Ok
                                (List.filter_map
                                   (fun (path, value) ->
                                     match value with
                                     | Json.String encoded ->
                                         Option.map
                                           (fun bytes -> (path, bytes))
                                           (Catalog_fetch.base64_decode
                                              encoded)
                                     | _ -> None)
                                   fields)
                          | _ -> Ok []));
                delete =
                  (fun id receipt ->
                    match
                      call "delete"
                        (Json.Object
                           ([ ("id", Json.String id) ]
                           @
                           match receipt with
                           | Some receipt -> [ ("receipt", receipt) ]
                           | None -> []))
                    with
                    | Ok _ -> Ok ()
                    | Error _ as error -> error);
              })
            loaded.Plugin_js.artifact_providers)
        (active wiring)

(* The last plugin artifact default.set wins, as transform replay
   order in the original. *)
let artifact_default wiring =
  List.fold_left
    (fun acc (_, loaded) ->
      match loaded.Plugin_js.artifact_default with
      | Some _ as default -> default
      | None -> acc)
    None (active wiring)

(* tool/runtime.ts normalization: a string result (or {content:
   string}) is one text part; {content: [...]} parts pass through
   text/file shapes; anything else is kept as structured output. *)
let normalize_result (result : Json.t) :
    Message.tool_content list * Message.json option =
  let text_part text = [ Message.ToolText { text } ] in
  match result with
  | Json.String text -> (text_part text, None)
  | Json.Object _ -> (
      let output =
        match Json.find "output" result with
        | Some value -> Some (message_of_json value)
        | None -> None
      in
      match Json.find "content" result with
      | Some (Json.String text) -> (text_part text, output)
      | Some (Json.Array parts) ->
          let content =
            List.filter_map
              (fun part ->
                match Json.find "type" part with
                | Some (Json.String "text") -> (
                    match Json.find "text" part with
                    | Some (Json.String text) ->
                        Some (Message.ToolText { text })
                    | _ -> None)
                | Some (Json.String "file") -> (
                    match (Json.find "uri" part, Json.find "mime" part) with
                    | Some (Json.String uri), Some (Json.String mime) ->
                        Some
                          (Message.ToolFile
                             {
                               uri;
                               mime;
                               name =
                                 (match Json.find "name" part with
                                  | Some (Json.String name) -> Some name
                                  | _ -> None);
                             })
                    | _ -> None)
                | _ -> None)
              parts
          in
          (* runtime.ts normalizeContent: empty content falls
             back to the stringified output *)
          ( (match content with
             | [] ->
                 text_part
                   (match output with
                    | Some (Message.String text) -> text
                    | Some value -> Json.to_string (json_of_message value)
                    | None -> Json.to_string result)
             | _ -> content),
            output )
      | _ ->
          ( text_part
              (match output with
               | Some (Message.String text) -> text
               | _ -> Json.to_string result),
            Some (message_of_json result) ))
  | other ->
      (text_part (Json.to_string other), Some (message_of_json other))

(* Permission resources for a plugin tool call: a multiplexed
   tool (one name, many sub-operations selected by an [action]
   field, optionally batched under [parallel]) asserts each
   sub-action as its resource, so a user rule can ask/deny the
   risky sub-actions without asking on every call; a plain tool
   asserts the whole-tool resource. Without this assert the
   whole-tool permission only filtered the model surface on
   deny, and ask rules (e.g. a permission preset that asks
   before shell) never applied to plugin tools that subsume
   shell/write, while a denied name the model called anyway
   still executed. *)
let permission_resources (input : Message.json) =
  let action_of = function
    | Message.Object fields -> (
        match List.assoc_opt "action" fields with
        | Some (Message.String action) when action <> "" -> Some action
        | _ -> None)
    | _ -> None
  in
  let actions =
    match input with
    | Message.Object fields -> (
        match List.assoc_opt "parallel" fields with
        | Some (Message.Array items) ->
            List.filter_map action_of items
        | _ -> (
            match action_of input with
            | Some action -> [ action ]
            | None -> []))
    | _ -> []
  in
  match actions with
  | [] -> [ "*" ]
  | _ ->
      List.fold_left
        (fun acc action ->
          if List.mem action acc then acc else acc @ [ action ])
        [] actions

(* Run a plugin-registered tool in its host process, without the
   execute.before/after hooks (the Code Mode runtime fires those
   itself for inner calls). [None] when no plugin tool claims the
   name, so the caller falls through to the built-ins. A plugin
   tool shadowing a built-in name claims it (commit replacement).
   The whole-tool permission assert runs here, after the
   execute.before hooks (a hook rejection never asks) and before
   the host call, settling deny/decline like a built-in leaf. *)
let execute_plugin_tool ?timeout_ms wiring (context : Tool_loop.context)
    (call : Tool_loop.call) : Tool_loop.settled option =
  match find_plugin_tool wiring call.name with
  | None -> None
  | Some tool ->
      Some
        (if call.provider_executed then
           Tool_loop.settle call (Tool_loop.Failed Tool_loop.result_missing)
         else if
           context.last_step && Some call.name <> context.ends_turn_tool
         then
           Tool_loop.failed call "tool.execution"
             "Tools are disabled on the last step."
         else
           match tool.host with
           | None ->
               Tool_loop.failed call "tool.execution"
                 "Plugin host is not running"
           | Some host -> (
               match
                 let resources = permission_resources call.input in
                 try
                   ignore
                     (Tool_loop.authorize context call
                        ~action:
                          (Option.value tool.info.permission
                             ~default:tool.info.name)
                        ~resources ~save:(Some resources));
                   None
                 with
                 | Tool_loop.Blocked_call blocked ->
                     Some
                       (Tool_loop.failed call "permission.rejected"
                          (Permission.blocked_message blocked))
                 | Tool_loop.Corrected_call feedback ->
                     Some
                       (Tool_loop.failed call "permission.rejected"
                          feedback)
                 | Tool_loop.Declined_call ->
                     Some (Tool_loop.settle call Tool_loop.Declined)
                 | Tool_loop.Interrupted_call ->
                     Some
                       (Tool_loop.settle call
                          (Tool_loop.Failed
                             Tool_loop.tools_interrupted))
               with
               | Some settled -> settled
               | None ->
               let tool_context =
                 Json.Object
                   [
                     ("sessionID", Json.String context.session_id);
                     ("callID", Json.String call.id);
                     ("directory", Json.String context.cwd);
                     ( "agent",
                       match context.agent_id with
                       | Some agent -> Json.String agent
                       | None -> Json.Null );
                     ( "messageID",
                       match context.message_id with
                       | Some id -> Json.String id
                       | None -> Json.Null );
                     ("codemode", Json.Bool context.codemode);
                   ]
               in
               match
                 Plugin_js.call_tool ?timeout_ms ~context:tool_context host
                   ~plugin_id:tool.plugin_id ~name:call.name
                   ~input:(json_of_message call.input)
               with
               | Error message ->
                   Tool_loop.failed call "tool.execution" message
               | Ok result ->
                   let content, output = normalize_result result in
                   Tool_loop.settle call
                     (Tool_loop.Completed
                        { content; metadata = None; output })))

let content_json content =
  Json.Array
    (List.map
       (fun part ->
         match part with
         | Message.ToolText { text } ->
             Json.Object
               [ ("type", Json.String "text"); ("text", Json.String text) ]
         | Message.ToolFile { uri; mime; name } ->
             Json.Object
               ([
                  ("type", Json.String "file");
                  ("uri", Json.String uri);
                  ("mime", Json.String mime);
                ]
               @
               match name with
               | Some name -> [ ("name", Json.String name) ]
               | None -> []))
       content)

let content_of_json = function
  | Json.Array items ->
      List.filter_map
        (fun item ->
          match (Json.find "type" item, Json.find "text" item) with
          | Some (Json.String "text"), Some (Json.String text) ->
              Some (Message.ToolText { text })
          | Some (Json.String "file"), _ -> (
              match (Json.find "uri" item, Json.find "mime" item) with
              | Some (Json.String uri), Some (Json.String mime) ->
                  Some
                    (Message.ToolFile
                       {
                         uri;
                         mime;
                         name =
                           (match Json.find "name" item with
                            | Some (Json.String name) -> Some name
                            | _ -> None);
                       })
              | _ -> None)
          | _ -> None)
        items
  | Json.String text -> [ Message.ToolText { text } ]
  | _ -> []

(* Execute one direct call with plugin hooks around it (tool.ts
   snapshot.execute + run): execute.before may mutate the input,
   rename the call to another registered tool, or reject it with
   an error the model sees; plugin tools run in the host,
   built-ins delegate to Tool_loop.execute_call; execute.after
   observes status/result (or error) and may rewrite the result,
   but cannot fail the call. The settled call keeps the name the
   model used. *)
let execute_call ?timeout_ms wiring (context : Tool_loop.context)
    (call : Tool_loop.call) : Tool_loop.settled =
  let hook_event name input =
    Json.Object
      ([
         ("tool", Json.String name);
         ("sessionID", Json.String context.session_id);
         ("callID", Json.String call.id);
         ("codemode", Json.Bool context.codemode);
         ("input", json_of_message input);
       ]
      @
      match context.agent_id with
      | Some agent -> [ ("agent", Json.String agent) ]
      | None -> [])
  in
  match
    trigger ?timeout_ms wiring ~domain:"tool" ~name:"execute.before"
      (hook_event call.name call.input)
  with
  | Error message -> Tool_loop.failed call "tool.execution" message
  | Ok mutated ->
      let input =
        match Json.find "input" mutated with
        | Some input -> message_of_json input
        | None -> call.input
      in
      let renamed =
        match Json.find "tool" mutated with
        | Some (Json.String name) when name <> "" -> name
        | _ -> call.name
      in
      let dispatch = { call with name = renamed; input } in
      let settled =
        match execute_plugin_tool ?timeout_ms wiring context dispatch with
        | Some settled -> settled
        | None -> Tool_loop.execute_call context dispatch
      in
      (* settle under the model's call name with the mutated input *)
      let settled =
        if renamed = call.name then settled
        else
          Tool_loop.settle ?error_metadata:settled.error_metadata
            { call with input } settled.outcome
      in
      let after_fields =
        match settled.outcome with
        | Tool_loop.Completed { content; metadata; output } ->
            [
              ("status", Json.String "completed");
              ( "result",
                Json.Object
                  ((match output with
                    | Some output -> [ ("output", json_of_message output) ]
                    | None -> [])
                  @ [ ("content", content_json content) ]
                  @
                  match metadata with
                  | Some metadata ->
                      [
                        ( "metadata",
                          Json.Object
                            (List.map
                               (fun (key, value) ->
                                 (key, json_of_message value))
                               metadata) );
                      ]
                  | None -> []) );
              ( "output",
                match output with
                | Some output -> json_of_message output
                | None -> content_json content );
            ]
        | Tool_loop.Failed error ->
            [
              ("status", Json.String "error");
              ( "error",
                Json.Object [ ("message", Json.String error.message) ] );
              ("output", Json.String error.message);
            ]
        | Tool_loop.Declined ->
            [
              ("status", Json.String "error");
              ( "error",
                Json.Object
                  [
                    ( "message",
                      Json.String Tool_loop.declined_error.message );
                  ] );
              ("output", Json.String Tool_loop.declined_error.message);
            ]
      in
      let after_event =
        match hook_event renamed input with
        | Json.Object fields -> Json.Object (fields @ after_fields)
        | other -> other
      in
      (match
         trigger ?timeout_ms wiring ~domain:"tool" ~name:"execute.after"
           after_event
       with
       | Ok mutated -> (
           (* complete(): the after hook's result is what settles *)
           match (settled.outcome, Json.find "result" mutated) with
           | Tool_loop.Completed _, Some (Json.Object _ as result) ->
               let content =
                 match Json.find "content" result with
                 | Some content -> content_of_json content
                 | None -> (
                     match settled.outcome with
                     | Tool_loop.Completed { content; _ } -> content
                     | _ -> [])
               in
               let output =
                 match Json.find "output" result with
                 | Some output -> Some (message_of_json output)
                 | None -> None
               in
               let metadata =
                 match Json.find "metadata" result with
                 | Some (Json.Object fields) ->
                     Some
                       (List.map
                          (fun (key, value) ->
                            (key, message_of_json value))
                          fields)
                 | _ -> None
               in
               Tool_loop.settle settled.call
                 (Tool_loop.Completed { content; metadata; output })
           | _ -> settled)
       | Error _ -> settled)

(* Code Mode execute hooks (codemode/tool.ts progressHooks over the
   registry): inner tool calls fire the plugin tool
   execute.before/after points once. The hooks type cannot carry a
   mutated input back, so a before-hook input rewrite is observed
   but not applied (the direct-call path above applies it); a
   before failure rejects the inner call. *)
let codemode_hooks wiring ~session_id : Codemode_exec.hooks =
  {
    tool_before =
      Some
        (fun (invocation : Codemode_exec.tool_invocation) ->
          let event =
            Json.Object
              [
                ("tool", Json.String invocation.name);
                ("sessionID", Json.String session_id);
                ("callID", Json.String invocation.key);
                ("codemode", Json.Bool true);
                ("input", json_of_message invocation.input);
              ]
          in
          match
            trigger wiring ~domain:"tool" ~name:"execute.before" event
          with
          | Ok _ -> Ok ()
          | Error message -> Error message);
    tool_after =
      Some
        (fun (invocation : Codemode_exec.tool_invocation) result ->
          let output =
            match result with
            | Codemode_exec.Success_result value -> json_of_message value
            | Codemode_exec.Failure_result diagnostic ->
                Json.String diagnostic.message
            | Codemode_exec.Interrupted_result ->
                Json.String Tool_loop.declined_error.message
          in
          let status, extra =
            match result with
            | Codemode_exec.Success_result value ->
                ( "completed",
                  [
                    ( "result",
                      Json.Object
                        [ ("output", json_of_message value) ] );
                  ] )
            | Codemode_exec.Failure_result diagnostic ->
                ( "error",
                  [
                    ( "error",
                      Json.Object
                        [
                          ("message", Json.String diagnostic.message);
                        ] );
                  ] )
            | Codemode_exec.Interrupted_result ->
                ( "error",
                  [
                    ( "error",
                      Json.Object
                        [
                          ( "message",
                            Json.String
                              Tool_loop.declined_error.message );
                        ] );
                  ] )
          in
          let event =
            Json.Object
              ([
                 ("tool", Json.String invocation.name);
                 ("sessionID", Json.String session_id);
                 ("callID", Json.String invocation.key);
                 ("codemode", Json.Bool true);
                 ("input", json_of_message invocation.input);
                 ("status", Json.String status);
                 ("output", output);
               ]
              @ extra)
          in
          ignore
            (trigger wiring ~domain:"tool" ~name:"execute.after" event));
    extension_before = None;
    extension_after = None;
  }

(* A step's calls concurrently, sharing Tool_loop's decline
   settlement. *)
let execute_calls ?timeout_ms wiring context calls =
  Tool_loop.reset_declined context;
  Tool_loop.execute_calls_with
    (execute_call ?timeout_ms wiring context)
    calls

(* A whole step through the plugin layer: every direct call in the
   main and subagent turns settles here when has_tool_surface. *)
let settle_turn wiring context turn =
  Tool_loop.settle_turn_with (execute_calls wiring) context turn

(* ---------- generation activation (core/src/plugin.ts,
   core/src/plugin/supervisor.ts) ---------- *)

(* Supervisor resolve: operations select already-known generations
   by id selector ("*", "<prefix>.*", exact, "opencode.*" builtin
   ids), remove drops non-guarded matches, other targets load.
   A failed load keeps the running generation in place and records
   a failure; blocked drops the target; pending waits for install.
   Duplicate ids keep the first in boot order and fail the rest. *)
type generation = {
  id : string;
  revision : string;
  source : Plugin.source option;
  features : Plugin.features option;
}

type load_outcome =
  | Loaded of generation
  | Blocked
  | Pending
  | Load_failed of string

type resolve_result = {
  plugins : generation list;
  packages : (string * generation) list;
  failures : Plugin.info list;
  pending : string list;
}

let selector_matches selector target =
  selector = "*"
  || (String.ends_with ~suffix:".*" selector
      && String.starts_with
           ~prefix:(String.sub selector 0 (String.length selector - 1))
           target)
  || selector = target

let resolve ~pre ~post ~guarded ~running ~load operations =
  let definitions = pre @ post in
  let enabled = ref (List.map (fun plugin -> plugin.id) definitions) in
  let packages = ref [] in
  let pending = ref [] in
  let failures = ref [] in
  let plugins () = definitions @ List.map snd !packages in
  let enable id =
    if not (List.mem id !enabled) then enabled := !enabled @ [ id ]
  in
  let disable id = enabled := List.filter (fun other -> other <> id) !enabled in
  List.iter
    (function
      | Plugin.Remove target ->
          if target = "*" then failures := [];
          plugins ()
          |> List.filter (fun plugin ->
                 selector_matches target plugin.id
                 && not (List.mem plugin.id guarded))
          |> List.iter (fun plugin -> disable plugin.id)
      | Plugin.Add { target; _ } ->
          let matched =
            List.filter
              (fun plugin -> selector_matches target plugin.id)
              (plugins ())
          in
          let selects =
            matched <> [] || target = "*"
            || String.ends_with ~suffix:".*" target
            || String.starts_with ~prefix:"opencode." target
          in
          if selects then List.iter (fun plugin -> enable plugin.id) matched
          else (
            match load target with
            | Blocked ->
                (match List.assoc_opt target !packages with
                 | Some previous -> disable previous.id
                 | None -> ());
                packages := List.remove_assoc target !packages;
                failures := List.remove_assoc target !failures
            | Pending -> pending := target :: !pending
            | Load_failed error ->
                failures :=
                  ( target,
                    {
                      Plugin.id = None;
                      source =
                        (if is_local_path target then Plugin.Local target
                         else
                           Plugin.Package
                             {
                               target;
                               version = None;
                               outdated = false;
                               updating = false;
                             });
                      features = { Plugin.no_features with server = true };
                      state = Plugin.failed_state error;
                    } )
                  :: List.remove_assoc target !failures;
                (* The new revision never became a generation, so the
                   one already running keeps its place. *)
                let retained =
                  match List.assoc_opt target !packages with
                  | Some _ as found -> found
                  | None -> List.assoc_opt target running
                in
                (match retained with
                 | Some kept ->
                     packages :=
                       (target, kept) :: List.remove_assoc target !packages;
                     enable kept.id
                 | None -> ())
            | Loaded plugin ->
                failures := List.remove_assoc target !failures;
                (match List.assoc_opt target !packages with
                 | Some previous -> disable previous.id
                 | None -> ());
                packages :=
                  (target, plugin) :: List.remove_assoc target !packages;
                enable plugin.id))
    operations;
  let ordered =
    List.filter (fun plugin -> List.mem plugin.id !enabled) pre
    @ List.filter
        (fun plugin -> List.mem plugin.id !enabled)
        (List.map snd (List.rev !packages))
    @ List.filter (fun plugin -> List.mem plugin.id !enabled) post
  in
  let seen = ref [] in
  let kept, duplicates =
    List.partition
      (fun plugin ->
        if List.mem plugin.id !seen then false
        else begin
          seen := plugin.id :: !seen;
          true
        end)
      ordered
  in
  {
    plugins = kept;
    packages =
      List.filter (fun (_, plugin) -> List.mem plugin.id !enabled) !packages;
    failures =
      List.map snd (List.rev !failures)
      @ List.map
          (fun plugin ->
            {
              Plugin.id = Some plugin.id;
              source = Option.value plugin.source ~default:Plugin.Builtin;
              features =
                Option.value plugin.features
                  ~default:{ Plugin.no_features with server = true };
              state =
                Plugin.failed_state ("Duplicate plugin ID: " ^ plugin.id);
            })
          duplicates;
    pending = List.rev !pending;
  }

(* Registry activation: only the unchanged prefix (same id and
   revision, index-aligned) stays alive; the suffix closes in
   reverse order and reloads in order. A failed new revision
   restores the previous activation when there is one; a failed
   revision is not retried until it changes. Duplicate ids are a
   hard error, as in Plugin.activate. *)
type 'a generation_def = {
  def_id : string;
  def_revision : string;
  def_load : unit -> ('a, string) result;
  def_close : 'a -> unit;
}

type 'a slot = {
  slot_def : 'a generation_def;
  slot_value : 'a option;
  slot_error : string option;
  slot_failed_revision : bool;
}

type 'a registry = { mutable slots : 'a slot list }

let create_registry () = { slots = [] }

let activate registry (definitions : 'a generation_def list) :
    (unit, string) result =
  let ids = List.map (fun def -> def.def_id) definitions in
  match
    List.find_opt
      (fun id -> List.length (List.filter (fun other -> other = id) ids) > 1)
      ids
  with
  | Some id -> Error ("Duplicate plugin ID: " ^ id)
  | None ->
      let current = registry.slots in
      let rec prefix_length index = function
        | [] -> index
        | def :: rest -> (
            match List.nth_opt current index with
            | Some slot
              when slot.slot_def.def_id = def.def_id
                   && slot.slot_def.def_revision = def.def_revision ->
                prefix_length (index + 1) rest
            | _ -> index)
      in
      let prefix = prefix_length 0 definitions in
      if prefix = List.length definitions
         && List.length current = List.length definitions
      then begin
        registry.slots <-
          List.map2
            (fun slot def -> { slot with slot_def = def })
            current definitions;
        Ok ()
      end
      else begin
        let prefix_slots =
          List.filteri (fun index _ -> index < prefix) current
          |> List.mapi (fun index slot ->
                 { slot with slot_def = List.nth definitions index })
        in
        let previous =
          List.filteri (fun index _ -> index >= prefix) current
        in
        (* Close the suffix in reverse order; a failing finalizer
           must not abort the swap. *)
        List.iter
          (fun slot ->
            match slot.slot_value with
            | Some value when not slot.slot_failed_revision ->
                (try slot.slot_def.def_close value with _ -> ())
            | _ -> ())
          (List.rev previous);
        let suffix_defs =
          List.filteri (fun index _ -> index >= prefix) definitions
        in
        let suffix_slots =
          List.map
            (fun def ->
              let slot =
                List.find_opt
                  (fun slot -> slot.slot_def.def_id = def.def_id)
                  previous
              in
              match slot with
              | Some slot
                when slot.slot_failed_revision
                     && slot.slot_def.def_revision = def.def_revision ->
                  { slot with slot_def = def }
              | _ -> (
                  match def.def_load () with
                  | Ok value ->
                      {
                        slot_def = def;
                        slot_value = Some value;
                        slot_error = None;
                        slot_failed_revision = false;
                      }
                  | Error error -> (
                      (* Restore the previous activation if it was
                         healthy; the requested revision stays failed. *)
                      match slot with
                      | Some
                          {
                            slot_value = Some _;
                            slot_def = old;
                            slot_failed_revision = false;
                            _;
                          } -> (
                          match old.def_load () with
                          | Ok value ->
                              {
                                slot_def = def;
                                slot_value = Some value;
                                slot_error = Some error;
                                slot_failed_revision = false;
                              }
                          | Error _ ->
                              {
                                slot_def = def;
                                slot_value = None;
                                slot_error = Some error;
                                slot_failed_revision = true;
                              })
                      | _ ->
                          {
                            slot_def = def;
                            slot_value = None;
                            slot_error = Some error;
                            slot_failed_revision = true;
                          })))
            suffix_defs
        in
        registry.slots <- prefix_slots @ suffix_slots;
        Ok ()
      end

let registry_slots registry = registry.slots

(* Reload the wiring against a new plan: unchanged target+revision
   plugins keep running, removed/changed ones dispose in reverse
   order, new/changed ones load in plan order, and a failed reload
   keeps the previously running plugin with a failed info. *)
let reload ?timeout_ms ?(location = Json.Object []) (previous : t)
    (plan : plan) : t =
  let revision_of = revision_of_item in
  let wanted =
    List.map (fun (item : plan_item) -> (item.target, revision_of item)) plan.items
  in
  let keep plugin =
    List.exists
      (fun (target, revision) ->
        target = plugin.plugin_target && revision = plugin.plugin_revision
        && plugin.loaded <> None)
      wanted
  in
  previous.plugins
  |> List.filter (fun plugin -> not (keep plugin))
  |> List.rev
  |> List.iter (fun plugin ->
         plugin.dispose_transforms ();
         match ((plugin : loaded_plugin).host, plugin.loaded) with
         | Some host, Some loaded ->
             ignore
               (Plugin_js.dispose ?timeout_ms host ~plugin_id:loaded.id);
             shutdown_host host
         | _ -> ());
  let plugins =
    List.map
      (fun (item : plan_item) ->
        let revision = revision_of item in
        let existing =
          List.find_opt
            (fun plugin ->
              plugin.plugin_target = item.target && plugin.plugin_revision = revision
              && plugin.loaded <> None)
            previous.plugins
        in
        match existing with
        | Some plugin -> plugin
        | None -> (
            let old =
              List.find_opt
                (fun plugin ->
                  plugin.plugin_target = item.target && plugin.loaded <> None)
                previous.plugins
            in
            let fresh =
              load ?timeout_ms ~location ~registry:previous.registry
                { items = [ item ]; diagnostics = [] }
            in
            match fresh.plugins with
            | [ plugin ] when plugin.loaded <> None -> plugin
            | [ plugin ] -> (
                match old with
                | Some old ->
                    {
                      old with
                      info =
                        {
                          old.info with
                          state =
                            (match plugin.info.state with
                             | Plugin.Failed _ as state -> state
                             | Plugin.Active -> old.info.state);
                        };
                    }
                | None -> plugin)
            | _ -> assert false))
      plan.items
  in
  { plugins; diagnostics = plan.diagnostics;
    registry = previous.registry; retained = previous.retained }

(* Process serving [rpc_id]: the plugin that registered it. *)
let host_for_rpc wiring ~rpc_id =
  List.find_map
    (fun (plugin, (loaded : Plugin_js.loaded)) ->
      if List.mem rpc_id loaded.rpcs then (plugin : loaded_plugin).host else None)
    (active wiring)
