(* Server gap handlers, 1:1 semantic replica of opencode.
   Covers the protocol routes Server_handlers does not own:
   server.pair/connect (packages/server/src/pairing.ts +
   handlers/server.ts), experimental.machine.* (handlers/machine.ts),
   and the remaining groups' handler surface (list/get/create/update/
   remove envelopes and tagged errors from packages/protocol/src/
   groups/*.ts + errors.ts). Deep service semantics that need a live
   worker/runner (machine link frames, generate, voice, space sync)
   answer with the original tagged errors instead of inventing
   payloads. PTY / persistent-PTY / shell routes run on the real
   registries (lib/pty.ml, lib/shell_registry.ml) with websocket
   connect handled in lib/pty_socket.ml. No route, name or wording
   is invented here. *)

type machine = {
  name : string;
  mutable paired : bool;
  mutable online : bool;
}

(* randomUUID (automation ownerID): version-4 shape from urandom. *)
let random_uuid () =
  let bytes = Bytes.create 16 in
  (try Bytes.blit (Platform.Process.random_bytes 16) 0 bytes 0 16
   with _ ->
     let seed =
       int_of_float (Unix.gettimeofday () *. 1_000_000.) lxor Unix.getpid ()
     in
     for i = 0 to 15 do
       Bytes.set bytes i
         (Char.chr (((seed lsr ((i mod 4) * 8)) lxor (i * 37)) land 0xff))
     done);
  Bytes.set bytes 6
    (Char.chr ((Char.code (Bytes.get bytes 6) land 0x0f) lor 0x40));
  Bytes.set bytes 8
    (Char.chr ((Char.code (Bytes.get bytes 8) land 0x3f) lor 0x80));
  let hex i = Printf.sprintf "%02x" (Char.code (Bytes.get bytes i)) in
  String.concat ""
    [
      hex 0; hex 1; hex 2; hex 3; "-"; hex 4; hex 5; "-"; hex 6; hex 7;
      "-"; hex 8; hex 9; "-"; hex 10; hex 11; hex 12; hex 13; hex 14;
      hex 15;
    ]

type push_device = {
  id : string;
  name : string;
  platform : string;
  callback_url : string;
  phone_key : string;
  server_key : string;
  secret : string;
  expires_at : int;
  mutable default_level : string;
  mutable paused : bool;
  mutable sessions : (string * Json.t) list;
  created : int;
  mutable updated : int;
}

(* Browser tunnel gateway (core/experimental/browser-tunnel.ts):
   single-use attachment-bound tickets, 30s TTL, at most 2048
   pending. The binding's on_upgrade receives the binary socket and
   returns its inbound event handlers. *)
type browser_socket = {
  send_binary : string -> unit;
  close : int -> string -> unit;
  ping : unit -> unit;
  buffered_amount : unit -> int;
  ready_state : unit -> int;
  terminate : unit -> unit;
}

type browser_handlers = {
  on_binary : string -> unit;
  on_text : string -> unit;
  on_close : int -> string -> unit;
  on_pong : unit -> unit;
}

type browser_binding = {
  session_id : string;
  connection_id : string;
  generation : int;
  directory : string;
  workspace_id : string option;
  protocol : int;
  on_upgrade : browser_socket -> browser_handlers;
  expires_at : int;
}

type state = {
  mutable auth : Server_auth.config;
  mutable machines_enabled : bool;
  mutable pair_denied : string option;
  mutable directory : string;
  mutable project_id : string;
  started_ms : float;
  (* Locations opened so far (directory, created_ms, active_ms) in
     open order: debug.location lists them, project.list sorts by
     active descending. A location opens on the first request that
     names it (location[directory] / x-opencode-directory); the
     serve directory is open from the start. *)
  mutable opened_locations : (string * float * float) list;
  pair_codes : (string, float) Hashtbl.t;
  machines : (string, machine) Hashtbl.t;
  collections : (string, Json.t list ref) Hashtbl.t;
  mutable counter : int;
  mutable policies : Json.t list;
  mutable flags : Json.t;
  mutable registry : Machine_link.registry option;
  mutable handshakes : int;
  (* Real PTY / persistent-PTY / shell registries. Lifecycle events
     queue here for the serve loop to publish on the event bus. *)
  mutable events : (string * Json.t * string option * string option) list;
  resolved_projects : (string, unit) Hashtbl.t;
  activated_projects : (string, unit) Hashtbl.t;
  activation_seen : (string, unit) Hashtbl.t;
  pty : (string, Pty.registry) Hashtbl.t;
  mutable persistent_pty : Pty.Persistent.registry option;
  shell : (string, Shell_registry.registry) Hashtbl.t;
  tickets : Pty.Ticket.t;
  mutable migration_status : (unit -> Json.t) option;
  mutable db : Sqlite_store.t option;
  (* experimental.machine_relays from the base config (handlers/
     machine.ts machineRelays), fed to Iroh.listen / configureRelays
     when the registry is made. *)
  mutable machine_relays : Machine_iroh.relays;
  (* OPENCODE_PTY_HANDOFF inherited from the replaced server
     (cli/server-process.ts), fed to Persistent.make. *)
  mutable pty_handoff : Json.t option;
  (* PushList state (push/list.ts): kv-backed when a database is
     attached, process tables otherwise. Callback URL and keys are
     stored, never echoed in device JSON. *)
  mutable push_settings : Json.t;
  push_devices : (string, push_device) Hashtbl.t;
  push_session_bells : (string, Json.t) Hashtbl.t;
  (* Real integration executor (oauth/command attempts), built
     lazily over this state's credential store. *)
  mutable oauth_executor : Oauth_exec.executor option;
  (* push:sent records when no database is attached. *)
  push_sent : (string, Json.t) Hashtbl.t;
  mutable push_watcher : Push_sender.watcher option;
  mutable push_session_lookup :
    (string -> Push_sender.session_info option) option;
  mutable push_hook :
    (Push_sender.notification ->
     (Push_sender.notification option, string) result)
    option;
  (* Automation prompt admission, registered by the session
     handlers that own the store: automation, run number, prompt,
     target -> (outcome, output, last_message_id) or error. *)
  mutable automation_prompt :
    (Json.t ->
     int ->
     string ->
     Json.t ->
     (string * string option * string option, string) result)
    option;
  browser_tickets : (string, browser_binding) Hashtbl.t;
  (* Server-owned local ports page traffic must never reach
     (gateway reservedLocalPorts; the serve bound port registers). *)
  browser_reserved_ports : (int, unit) Hashtbl.t;
  (* Client-hosted MCP servers attached over mcp.client sockets,
     stacked by name; the most recent live one serves the name
     (core/mcp/index.ts attach). *)
  mcp_attached : (string, Mcp.socket_attach list ref) Hashtbl.t;
  (* Automation scheduler (automation.ts): leader lease owner,
     leadership, RUN_CONCURRENCY slots, in-flight counts (the
     [running] info flag), Run-now exclusivity, watch delivery
     serialization and the last SEEN_EVENTS event ids per watch. *)
  automation_owner : string;
  mutable automation_leadership : [ `Unchecked | `Leader | `Follower ];
  automation_mutex : Mutex.t;
  automation_slot_cond : Condition.t;
  mutable automation_slots_used : int;
  automation_inflight : (string, int) Hashtbl.t;
  automation_manual : (string, unit) Hashtbl.t;
  automation_scheduled : (string, unit) Hashtbl.t;
  automation_delivery : (string, Mutex.t) Hashtbl.t;
  automation_seen : (string, string list) Hashtbl.t;
  (* checkWatch re-authorization, fed by the session layer: item ->
     server -> Ok, or the InvalidError reason that pauses the watch.
     Unfed, the placement checks that need no session store still
     run (see automation_check_watch). *)
  mutable automation_watch_check :
    (Json.t -> string -> (unit, string) result) option;
  (* MCP follow source, fed by the MCP wiring: server -> name ->
     arguments -> cursor -> on_update -> result. Unfed, watches
     cannot open and pause with the not-connected wording. *)
  mutable automation_event_source :
    (string ->
     string ->
     Json.t option ->
     string option ->
     (automation_watch_update -> bool) ->
     (unit, string) result)
    option;
  (* Doorbell latch (automation.ts Latch): create/update/resume/
     run-now-done/scheduled-run-done ring it; the scheduler loop
     sleeps on it up to MAX_SLEEP/nextWake. *)
  automation_doorbell_mutex : Mutex.t;
  automation_doorbell_cond : Condition.t;
  mutable automation_doorbell_open : bool;
  (* Open watches (FiberMap watches): id -> generation; removing
     an entry closes the watch (its delivery stops on the next
     update, and a blocked follow is abandoned). *)
  automation_watches : (string, int) Hashtbl.t;
  mutable automation_watch_generation : int;
  (* Leader heartbeat fiber (beat): claims every LEADER_TTL/3
     while this process leads; stopped on demote/release. *)
  mutable automation_heartbeat_stop : bool ref option;
  (* execution.wake for rewake, fed by the session layer. *)
  mutable automation_wake : (string -> unit) option;
  (* Creating session's agent, fed by the session layer: a watch
     records it as its authorizing agent (event_position.agent). *)
  mutable automation_session_agent : (string -> string option) option;
  (* Creating/target Session resolution for automation create,
     update and list (automation.ts prepare/resolveAction/list):
     session id -> (projectID, location directory, workspaceID),
     fed by the session layer. Unfed, the attached database's
     session rows answer; with neither, existence is unverifiable
     and the payload sessionID rides as before. *)
  mutable automation_session_lookup :
    (string -> (string * string * string option) option) option;
  (* Per-directory config (location config): whether automations
     are enabled for an automation's directory, fed by the cli
     config loader. None from the hook = no per-directory
     opinion, fall back to the process flag. *)
  mutable automation_directory_config : (string -> bool option) option;
  (* Automation race guard (Server9): promoted on becoming leader,
     demoted on losing it; a tick captures the generation and its
     runs may not start after a demote. *)
  automation_guard : Server9.race_guard;
  (* Session asset follow (session/asset.ts): sessions a client
     listed since this process started, kept current by durable
     session events. Per-session mutex serializes its writer. *)
  asset_follows : (string, Server9.follow) Hashtbl.t;
  asset_follow_locks : (string, Mutex.t) Hashtbl.t;
  (* Asset diff publication, fed by the handlers that own the
     asset Info shape: type -> session -> row (None = removed id
     in the type payload is handled by the hook). *)
  mutable asset_publish :
    (string -> string -> Sqlite_store.asset_row -> unit) option;
  (* Config reload after experimental.config.update writes the
     global document (core/src/config.ts update reloads before
     answering, publishing config.updated when entries changed),
     fed by the serve wiring that owns the config context. *)
  mutable config_reload : (unit -> unit) option;
  (* Per-location skill registry (handlers/skill.ts skill.list is
     location-scoped): directory -> Skill.Info rows for that
     location, fed by the cli skill discovery. Unfed, skill.list
     answers the static seed for every location. *)
  mutable skill_provider : (string -> Json.t list) option;
  (* Live MCP registry (handlers/mcp.ts reads the location MCP
     service): list/add/remove/connect/disconnect/resource catalog
     and the MCP Apps calls, fed by the cli serve wiring that owns
     the registry. Unfed, the seeded collections answer. *)
  mutable mcp_provider : mcp_provider option;
}

and mcp_provider = {
  (* Every entry point takes the request location directory:
     handlers/mcp.ts reads that location's MCP service, so a
     server added or configured under one directory is invisible
     (and not found) under another (dual-serve par151). *)
  mcp_list : string -> Json.t list;
  mcp_add : string -> string -> Json.t -> unit;
  mcp_remove : string -> string -> bool;
  mcp_connect : string -> string -> bool;
  mcp_disconnect : string -> string -> bool;
  mcp_catalog : string -> Json.t;
  mcp_app_resource : string -> string -> string -> (Json.t, string) result;
  mcp_app_call :
    string -> string -> string -> Json.t -> (Json.t, string) result;
}

and automation_watch_update =
  | Watch_pending
  | Watch_position of { cursor : string option }
  | Watch_event of {
      event : Json.t;
      cursor : string option;
      truncated : bool;
    }

let record_event state type_ data =
  state.events <- state.events @ [ (type_, data, None, None) ]

(* Envelope location directory for location-context publishes
   (project.updated on location activation carries the activated
   directory, which may differ from the serve directory). *)
let record_event_loc state ~location type_ data =
  state.events <- state.events @ [ (type_, data, None, Some location) ]

(* Bus publish with a caller-chosen event id (session.ts shell:
   the started event id is the shell message id with msg_ swapped
   to evt_, so the projector fold and clients agree on the
   message identity). *)
let record_event_id state ~id type_ data =
  state.events <- state.events @ [ (type_, data, Some id, None) ]

let drain_events state =
  let events = state.events in
  state.events <- [];
  List.map (fun (type_, data, _, _) -> (type_, data)) events

let drain_events_with_id state =
  let events = state.events in
  state.events <- [];
  events

(* PTY and shell registries are per-location (handlers/pty.ts,
   handlers/shell.ts resolve the location service): a session
   created under one directory is invisible from another. *)
let pty_registry_for state directory =
  match Hashtbl.find_opt state.pty directory with
  | Some registry -> registry
  | None ->
      let registry =
        Pty.make_registry ~on_event:(record_event state) ~directory ()
      in
      Hashtbl.replace state.pty directory registry;
      registry

let pty_registry state = pty_registry_for state state.directory

let persistent_registry state =
  match state.persistent_pty with
  | Some registry -> registry
  | None ->
      let registry =
        Pty.Persistent.make ~on_event:(record_event state)
          ~root:
            (Filename.concat (Platform.Paths.current ()).Platform.Paths.state
               "pty")
          ?handoff:state.pty_handoff ()
      in
      state.persistent_pty <- Some registry;
      registry

let shell_registry_for state directory =
  match Hashtbl.find_opt state.shell directory with
  | Some registry -> registry
  | None ->
      let output_dir =
        Filename.concat
          (Filename.concat (Platform.Paths.current ()).data
             Shell_registry.directory_name)
          (if state.project_id = "" then "global" else state.project_id)
      in
      let registry =
        Shell_registry.make ~on_event:(record_event state) ~output_dir
          ~directory ()
      in
      Hashtbl.replace state.shell directory registry;
      registry

let shell_registry state = shell_registry_for state state.directory

let poll_registries state =
  Hashtbl.iter (fun _ registry -> Pty.poll registry) state.pty;
  (match state.persistent_pty with
   | Some registry -> Pty.Persistent.poll registry
   | None -> ());
  Hashtbl.iter (fun _ registry -> Shell_registry.poll registry) state.shell

let make_state ?(password = None) ?(machines_enabled = false)
    ?pair_denied ?(directory = Sys.getcwd ()) ?(project_id = "") () =
  {
    auth = { Server_auth.password; username = "opencode" };
    machines_enabled;
    pair_denied;
    directory;
    project_id;
    started_ms = Unix.gettimeofday () *. 1000.;
    opened_locations = [];
    pair_codes = Hashtbl.create 16;
    machines = Hashtbl.create 16;
    collections = Hashtbl.create 32;
    counter = 0;
    policies = [];
    flags = Json.Object [];
    registry = None;
    handshakes = 0;
    events = [];
    resolved_projects = Hashtbl.create 8;
    activated_projects = Hashtbl.create 8;
    activation_seen = Hashtbl.create 8;
    pty = Hashtbl.create 4;
    persistent_pty = None;
    shell = Hashtbl.create 4;
    tickets = Pty.Ticket.make ();
    migration_status = None;
    db = None;
    machine_relays = None;
    pty_handoff = None;
    push_settings = Json.Object [ ("paused", Json.Bool false) ];
    push_devices = Hashtbl.create 8;
    push_session_bells = Hashtbl.create 8;
    oauth_executor = None;
    push_sent = Hashtbl.create 8;
    push_watcher = None;
    push_session_lookup = None;
    push_hook = None;
    automation_prompt = None;
    browser_tickets = Hashtbl.create 16;
    browser_reserved_ports = Hashtbl.create 4;
    mcp_attached = Hashtbl.create 8;
    automation_owner = random_uuid ();
    automation_leadership = `Unchecked;
    automation_mutex = Mutex.create ();
    automation_slot_cond = Condition.create ();
    automation_slots_used = 0;
    automation_inflight = Hashtbl.create 8;
    automation_manual = Hashtbl.create 8;
    automation_scheduled = Hashtbl.create 8;
    automation_delivery = Hashtbl.create 8;
    automation_seen = Hashtbl.create 8;
    automation_watch_check = None;
    automation_event_source = None;
    automation_doorbell_mutex = Mutex.create ();
    automation_doorbell_cond = Condition.create ();
    automation_doorbell_open = false;
    automation_watches = Hashtbl.create 8;
    automation_watch_generation = 0;
    automation_heartbeat_stop = None;
    automation_wake = None;
    automation_session_agent = None;
    automation_session_lookup = None;
    automation_directory_config = None;
    automation_guard = Server9.make_guard ();
    asset_follows = Hashtbl.create 8;
    asset_follow_locks = Hashtbl.create 8;
    asset_publish = None;
    config_reload = None;
    skill_provider = None;
    mcp_provider = None;
  }

let default_state = make_state ()

(* Space rows/epoch and machine registry/invitations persist in the
   shared database (space + machine + kv tables), as in the
   original Database-backed services. Attach before serving. *)
(* Filled by the persistence section below (artifact/automation/
   blob/secret/credential/push load on attach). *)
let load_persisted_hook : (state -> Sqlite_store.t -> unit) ref =
  ref (fun _ _ -> ())

let attach_db state db =
  state.db <- Some db;
  (* Legacy project ID adoption (upstream 2.7) before persisted
     collections load, so they never carry the old ID. *)
  (if Project_id.legacy_ids state.directory <> [] then
     ignore
       (Sqlite_store.upsert_project db
          ~id:
            (if state.project_id <> "" then state.project_id
             else Project_id.resolve state.directory)
          ~worktree:(Project_id.canonical state.directory) ()));
  !load_persisted_hook state db;
  Server_media.attach_db Server_media.default_state db;
  match state.registry with
  | Some registry -> Machine_link.attach_db registry db
  | None -> ()

let configure ?password ?machines_enabled ?pair_denied ?directory
    ?project_id ?db ?machine_relays ?pty_handoff () =
  (match password with
   | Some password ->
       default_state.auth <-
         { Server_auth.password = Some password; username = "opencode" }
   | None -> ());
  (match machines_enabled with
   | Some value -> default_state.machines_enabled <- value
   | None -> ());
  (match pair_denied with
   | Some message -> default_state.pair_denied <- Some message
   | None -> ());
  (match directory with
   | Some directory ->
       default_state.directory <- directory
   | None -> ());
  (match project_id with
   | Some project_id -> default_state.project_id <- project_id
   | None -> ());
  (match machine_relays with
   | Some relays ->
       default_state.machine_relays <- relays;
       (match default_state.registry with
        | Some registry ->
            Machine_link.configure_relays registry
              (Machine_iroh.relay_mode_of ~offline:false relays)
        | None -> ())
   | None -> ());
  (match pty_handoff with
   | Some handoff -> default_state.pty_handoff <- handoff
   | None -> ());
  match db with Some db -> attach_db default_state db | None -> ()

(* --- envelopes / errors (same shapes as Server_handlers) --- *)

let json ?status value = Http_server.json_response ?status value
let data ?status value = json ?status (Json.Object [ ("data", value) ])

let location_data state value =
  json
    (Json.Object
       [
         ( "location",
           Json.Object [ ("directory", Json.String state.directory) ] );
         ("data", value);
       ])

(* Location resolution (server/src/location.ts): location[directory]
   query, then x-opencode-directory header, then the server default
   directory. The response envelope names the resolved location,
   not the serve directory. *)
(* Lexical path normalization (location.ts): trailing slash and
   dot segments collapse, ".." pops, "." alone stays ".", symlinks
   are NOT resolved here (only the project canonical resolves). *)
let normalize_directory path =
  if path = "" then path
  else
    let absolute = path.[0] = '/' in
    let parts =
      List.fold_left
        (fun acc part ->
          match part with
          | "" | "." -> acc
          | ".." -> (
              match acc with
              | ".." :: _ -> ".." :: acc
              | _ :: rest -> rest
              | [] -> if absolute then [] else [ ".." ])
          | part -> part :: acc)
        [] (String.split_on_char '/' path)
      |> List.rev
    in
    match parts with
    | [] -> if absolute then "/" else "."
    | _ -> (if absolute then "/" else "") ^ String.concat "/" parts

let requested_directory state request =
  match Http_server.query_param request "location[directory]" with
  | Some directory when directory <> "" -> normalize_directory directory
  | _ -> (
      match Http_server.header request "x-opencode-directory" with
      | Some directory when directory <> "" ->
          normalize_directory (Http_server.decode_uri_component_or_raw directory)
      | _ -> state.directory)

(* persistent-shell configured shell (46334e0f): when a persistent
   pty create names no command, the host resolves the configured
   shell for the session's location directory (falling back to the
   requested directory when the session is unknown); None keeps
   the pty layer's default command. Ordinary pty.create is not
   affected. *)
let configured_shell_hook :
    (session_id:string -> request_directory:string -> string option) ref =
  ref (fun ~session_id:_ ~request_directory:_ -> None)

let location_data_for state request value =
  json
    (Json.Object
       [
         ( "location",
           Json.Object
             [
               ( "directory",
                 Json.String (requested_directory state request) );
             ] );
         ("data", value);
       ])

let set_skill_provider state provider = state.skill_provider <- Some provider

let set_mcp_provider state provider = state.mcp_provider <- Some provider


let no_content = { Http_server.status = 204; headers = []; body = "" }

(* TaggedError encode order follows protocol/errors.ts field order:
   InvalidRequest/Conflict/ServiceUnavailable/Unknown put message
   first, Rpc puts type then message then data, the rest put their
   id fields before message. *)
let error tag fields message =
  let status = Option.value (Protocol.error_status tag) ~default:500 in
  let ordered =
    match tag with
    | "InvalidRequestError" | "ConflictError" | "ServiceUnavailableError"
    | "UnknownError" ->
        ("message", Json.String message) :: fields
    | "RpcError" | "RpcInternalError" ->
        let type_field = List.filter (fun (k, _) -> k = "type") fields in
        let rest = List.filter (fun (k, _) -> k <> "type") fields in
        type_field @ [ ("message", Json.String message) ] @ rest
    | _ -> fields @ [ ("message", Json.String message) ]
  in
  json ~status (Json.Object (("_tag", Json.String tag) :: ordered))

let invalid ?field ?kind message =
  error "InvalidRequestError"
    ((match kind with
      | Some kind -> [ ("kind", Json.String kind) ]
      | None -> [])
    @
    match field with
    | Some field -> [ ("field", Json.String field) ]
    | None -> [])
    message

let forbidden message = error "ForbiddenError" [] message
let unauthorized message = error "UnauthorizedError" [] message

let unavailable service message =
  error "ServiceUnavailableError" [ ("service", Json.String service) ] message

let unknown_error_ref () =
  let hex = "0123456789abcdef" in
  "err_" ^ String.init 8 (fun _ -> hex.[Random.int 16])

(* Payload decode failures: message first, then kind:"Payload". *)
let payload_error message =
  json ~status:400
    (Json.Object
       [ ("_tag", Json.String "InvalidRequestError");
         ("message", Json.String message);
         ("kind", Json.String "Payload") ])

let parse_body (request : Http_server.request) =
  let body = Http_server.trim request.body in
  if body = "" then Ok (Json.Object [])
  else
    match Json.parse_strict body with
    | Ok (Json.Object _ as value) -> Ok value
    | Ok _ -> Error (payload_error "Expected object")
    | Error _ -> Error (payload_error "Expected a valid JSON body")

let string_field payload name =
  match Json.find name payload with
  | Some (Json.String value) -> Some value
  | _ -> None

let now_ms () = int_of_float (Unix.gettimeofday () *. 1000.)

let random_bytes count = Bytes.to_string (Platform.Process.random_bytes count)

(* Home identity (machine/identity.ts): raw 32-byte seed at
   <data>/machine/home-key, created owner-only, never replaced. *)
let load_home_identity () =
  let paths = Platform.Paths.current () in
  let dir = Filename.concat paths.data "machine" in
  let file = Filename.concat dir "home-key" in
  let invalid reason =
    failwith
      (Printf.sprintf
         "Cannot use the home key at %s: %s. Every paired machine trusts \
          this key, so it is never replaced."
         file reason)
  in
  let seed =
    if Sys.file_exists file then begin
      let ic = open_in_bin file in
      let contents = really_input_string ic (in_channel_length ic) in
      close_in ic;
      if String.length contents <> 32 then
        invalid
          (Printf.sprintf "expected 32 bytes, found %d"
             (String.length contents));
      contents
    end
    else begin
      (* Recursive: on a fresh HOME even <data>'s parents
         (~/.local/share) may not exist yet. *)
      Platform.Paths.mkdir_p dir;
      let seed = random_bytes 32 in
      let fd =
        Unix.openfile file [ Unix.O_CLOEXEC; Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL ] 0o600
      in
      Http_server.write_all fd seed;
      Unix.close fd;
      seed
    end
  in
  match Machine_link.identity_of_seed seed with
  | Some identity -> identity
  | None -> invalid "openssl could not derive the Ed25519 public key"

let registry_of state =
  match state.registry with
  | Some registry -> registry
  | None ->
      let registry = Machine_link.make_registry (load_home_identity ()) in
      (match state.db with
       | Some db -> Machine_link.attach_db registry db
       | None -> ());
      (* handlers/machine.ts: Iroh.listen(enabled, {relays}) records
         the relay mode on the registry; without a binding the home
         logs once and links keep coming over WebSockets only. *)
      Machine_link.configure_relays registry
        (Machine_iroh.relay_mode_of ~offline:false state.machine_relays);
      ignore
        (Machine_iroh.listen registry ~admit:(fun _ -> true)
           ~relays:state.machine_relays ());
      state.registry <- Some registry;
      registry

let set_registry state registry =
  (match state.db with
   | Some db -> Machine_link.attach_db registry db
   | None -> ());
  state.registry <- Some registry


(* Managed policy over the seeded statements (entry order,
   earliest-loaded wins): handlers/integration.ts requireConnectable
   and server/src/remote-access.ts. *)
let policy_statement state action resource =
  List.find_map
    (fun policy ->
      match
        ( string_field policy "action",
          string_field policy "resource",
          string_field policy "effect" )
      with
      | Some a, Some r, Some effect
        when a = action && Permission.wildcard_match resource r ->
          Some
            ( effect,
              Option.value (string_field policy "message")
                ~default:"Blocked by configuration policy" )
      | _ -> None)
    state.policies

let policy_effect state action resource =
  Option.map fst (policy_statement state action resource)

let pair_denied_message state =
  match state.pair_denied with
  | Some _ as message -> message
  | None ->
      match policy_statement state "experimental.server.pair" "*" with
      | Some ("deny", message) ->
          Some (message ^ ": remote access is turned off")
      | _ -> None

(* --- server.pair / server.connect (pairing.ts: 16 random bytes
   base64url, 5 minute TTL, single use, capacity 1000) --- *)

let pair_ttl_seconds = 300

let pair_issue state =
  match pair_denied_message state with
  | Some message -> forbidden message
  | None ->
      if Hashtbl.length state.pair_codes >= 1000 then
        (* Cache capacity: oldest entries expire first in the
           original; drop expired, then refuse like a full cache. *)
        Hashtbl.filter_map_inplace
          (fun _ expires ->
            if expires > Unix.gettimeofday () then Some expires else None)
          state.pair_codes;
      let code =
        Server_auth.base64url_encode (random_bytes 16)
      in
      Hashtbl.replace state.pair_codes code
        (Unix.gettimeofday () +. float_of_int pair_ttl_seconds);
      json
        (Json.Object
           [
             ("code", Json.String code);
             ("expires_in", Json.Number (string_of_int pair_ttl_seconds));
           ])

let pair_connect state request params =
  match pair_denied_message state with
  | Some message -> forbidden message
  | None -> (
      let code = Option.value (List.assoc_opt "code" params) ~default:"" in
      let accept =
        Option.value (Http_server.header request "accept") ~default:""
      in
      let contains hay needle =
        let lh = String.length hay and ln = String.length needle in
        let rec go i =
          i + ln <= lh && (String.sub hay i ln = needle || go (i + 1))
        in
        go 0
      in
      (* handlers/server.ts: browser navigations redirect to the web
         app with the code in the fragment, without consuming it or
         setting a cookie; JSON redemption consumes it once. *)
      if contains accept "text/html" then
        (* encodeURIComponent(code): A-Za-z0-9 and - _ . ! ~ * ' ( )
           stay literal, every other UTF-8 byte is %XX uppercase *)
        let encoded =
          let buf = Buffer.create (String.length code) in
          String.iter
            (fun c ->
              match c with
              | 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '-' | '_' | '.'
              | '!' | '~' | '*' | '\'' | '(' | ')' ->
                  Buffer.add_char buf c
              | c -> Printf.bprintf buf "%%%02X" (Char.code c))
            code;
          Buffer.contents buf
        in
        {
          Http_server.status = 302;
          headers =
            [
              ("location", "/#pair=" ^ encoded);
              ("cache-control", "no-store");
            ];
          body = "";
        }
      else
        let valid =
          match Hashtbl.find_opt state.pair_codes code with
          | Some expires ->
              Hashtbl.remove state.pair_codes code;
              expires > Unix.gettimeofday ()
          | None -> false
        in
        let token =
          if valid then
            Server_auth.issue_session state.auth ~now_ms:(now_ms ())
          else None
        in
        match token with
        | Some token -> json (Json.Object [ ("token", Json.String token) ])
        | None -> unauthorized "Pairing link expired or already used")

(* --- experimental.machine.* (handlers/machine.ts) --- *)

let valid_machine_name name =
  let len = String.length name in
  len >= 2 && len <= 63 && name <> "local"
  && name.[0] >= 'a' && name.[0] <= 'z'
  && String.for_all
       (fun c ->
         (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c = '-')
       name

let machine_disabled () =
  forbidden "Machines are disabled; enable experimental.machines"

let machine_not_found name =
  error "MachineNotFoundError"
    [ ("machine", Json.String name) ]
    (Printf.sprintf "No machine named %s." (Json.to_string (Json.String name)))

let machine_info (machine : machine) =
  Json.Object
    [
      ("id", Json.String machine.name);
      ( "status",
        Json.Object
          [
            ( "type",
              Json.String
                (if machine.online then "online"
                 else if machine.paired then "offline"
                 else "unpaired") );
          ] );
    ]

let machine_list state =
  if not state.machines_enabled then machine_disabled ()
  else data (Machine_link.list_json (registry_of state))

let invite_ttl_ms = 5 * 60 * 1000

let machine_add state request =
  if not state.machines_enabled then machine_disabled ()
  else
    match parse_body request with
    | Error response -> response
    | Ok payload -> (
        let name = Option.value (string_field payload "name") ~default:"" in
        if not (valid_machine_name name) then
          invalid ~kind:"invalid_name" ~field:"name"
            (Printf.sprintf
               "%s is not a machine name. Use lowercase letters, digits \
                and hyphens, starting with a letter, 2 to 63 characters, \
                and not \"local\"."
               (Json.to_string (Json.String name)))
        else
          (* Payload decode strips excess keys inside each
             Machine.Reach element and yields the struct fields
             in schema order, so the join-length check, the join
             string, and the Invite reach only ever carry
             { type, url } (schema/src/machine.ts Reach;
             server/handlers/machine.ts add). *)
          let reach =
            match Json.find "reach" payload with
            | Some (Json.Array items) ->
                List.map
                  (fun item ->
                    Json.Object
                      [
                        ( "type",
                          Json.String
                            (Option.value (string_field item "type")
                               ~default:"url") );
                        ( "url",
                          Json.String
                            (Option.value (string_field item "url")
                               ~default:"") );
                      ])
                  items
            | _ -> []
          in
          let replace =
            match Json.find "replace" payload with
            | Some (Json.Bool value) -> value
            | _ -> false
          in
          let registry = registry_of state in
          match
            Machine_link.invite registry ~name ~reach ~replace
          with
          | Error (Machine_link.Already_paired machine) ->
              error "ConflictError"
                [ ("resource", Json.String machine) ]
                (Printf.sprintf
                   "%s is already paired. Use replace to pair it again."
                   (Json.to_string (Json.String machine)))
          | Error (Machine_link.Join_too_long length) ->
              invalid ~kind:"join_too_long" ~field:"reach"
                (Printf.sprintf
                   "Join string is %d characters, exceeding the %d-character \
                    limit."
                   length Machine_link.Join.max_length)
          | Error (Machine_link.Invalid_name _) ->
              invalid ~kind:"invalid_name" ~field:"name"
                (Printf.sprintf
                   "%s is not a machine name. Use lowercase letters, digits \
                    and hyphens, starting with a letter, 2 to 63 characters, \
                    and not \"local\"."
                   (Json.to_string (Json.String name)))
          | Ok (join, expires) ->
              data
                (Json.Object
                   [
                     ("name", Json.String name);
                     ("join", Json.String join);
                     ("expires", Json.Number (string_of_int expires));
                     ("reach", Json.Array reach);
                   ]))

let machine_remove state params =
  if not state.machines_enabled then machine_disabled ()
  else
    let name = Option.value (List.assoc_opt "name" params) ~default:"" in
    if Machine_link.remove (registry_of state) name then no_content
    else machine_not_found name

let valid_version version =
  match String.split_on_char '.' version with
  | [ a; b; c ] ->
      List.for_all
        (fun part ->
          part <> ""
          && String.for_all (fun ch -> ch >= '0' && ch <= '9') part
          && (part = "0" || part.[0] <> '0'))
        [ a; b; c ]
  | _ -> false

let machine_update state request params =
  if not state.machines_enabled then machine_disabled ()
  else
    let name = Option.value (List.assoc_opt "name" params) ~default:"" in
    match parse_body request with
    | Error response -> response
    | Ok payload -> (
        match string_field payload "version" with
        | Some version when not (valid_version version) ->
            invalid ~kind:"invalid_version" ~field:"version"
              (Printf.sprintf "Invalid version: %s" version)
        | version -> (
            let registry = registry_of state in
            if not (Machine_link.known registry name) then
              machine_not_found name
            else
              match Machine_link.connection_of registry name with
              | None ->
                  unavailable name
                    (Printf.sprintf
                       "%s is offline; its worker updates once it \
                        reconnects and is asked again."
                       name)
              | Some connection -> (
                  let version =
                    Option.value version ~default:Machine_link.worker_version
                  in
                  let mode = string_field payload "mode" in
                  match
                    Machine_link.remote_update connection ~version ~mode
                  with
                  | None ->
                      unavailable name
                        (Printf.sprintf
                           "Lost connection to %s; the update may or may \
                            not have started."
                           name)
                  | Some reply -> (
                      match Json.find "ok" reply with
                      | Some (Json.Bool true) ->
                          data
                            (Json.Object
                               ([
                                  ("machine", Json.String name);
                                  ("version", Json.String version);
                                  ( "state",
                                    Json.String
                                      (Option.value
                                         (string_field reply "state")
                                         ~default:"downloading") );
                                ]
                               @ (match Json.find "runningProcesses" reply with
                                  | Some value -> [ ("runningProcesses", value) ]
                                  | None -> [])
                               @
                               match Json.find "activeForwards" reply with
                               | Some value -> [ ("activeForwards", value) ]
                               | None -> []))
                      | _ ->
                          unavailable name
                            (Option.value (string_field reply "message")
                               ~default:
                                 (Printf.sprintf
                                    "Lost connection to %s; the update may \
                                     or may not have started."
                                    name))))))

(* Machine file paths: <machine>:/… or <machine>:~/… *)
let parse_machine_path text =
  match String.index_opt text ':' with
  | Some i when i > 0 ->
      let machine = String.sub text 0 i in
      let rest = String.sub text (i + 1) (String.length text - i - 1) in
      if
        (valid_machine_name machine
        || (String.length machine > 4
            && String.sub machine 0 4 = "wrk_"))
        && (String.length rest > 0 && (rest.[0] = '/' || rest.[0] = '~'))
        && not (String.contains text '\000')
      then Some (machine, rest)
      else None
  | _ -> None

let machine_file_ticket state request =
  if not state.machines_enabled then machine_disabled ()
  else
    let text =
      Option.value (Http_server.query_param request "path") ~default:""
    in
    match parse_machine_path text with
    | None ->
        invalid ~field:"path"
          (Printf.sprintf
             "Not a machine path: %s. Write <machine>:/… or \
              <machine>:~/…"
             (Json.to_string (Json.String text)))
    | Some _ -> (
        let encoded =
          (* URLSearchParams encoding for the path value. *)
          let buf = Buffer.create (String.length text) in
          String.iter
            (fun c ->
              match c with
              | 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '-' | '_' | '.'
              | '~' ->
                  Buffer.add_char buf c
              | ' ' -> Buffer.add_char buf '+'
              | c ->
                  Buffer.add_string buf (Printf.sprintf "%%%02X" (Char.code c)))
            text;
          Buffer.contents buf
        in
        match
          Server_auth.issue_file_ticket state.auth ~path:text
            ~now_ms:(now_ms ())
        with
        | None ->
            data
              (Json.Object
                 [
                   ( "url",
                     Json.String
                       ("/api/experimental/machine/file/read?path="
                       ^ encoded) );
                 ])
        | Some (ticket, expires) ->
            data
              (Json.Object
                 [
                   ( "url",
                     Json.String
                       ("/api/experimental/machine/file/read?path="
                       ^ encoded ^ "&ticket=" ^ ticket) );
                   ("expires", Json.Number (string_of_int expires));
                 ]))

let resolve_machine_path connection rest =
  if rest = "~" then connection.Machine_link.hello.home
  else if String.length rest >= 2 && String.sub rest 0 2 = "~/" then
    connection.Machine_link.hello.home
    ^ String.sub rest 1 (String.length rest - 1)
  else rest

let machine_file_error machine text kind (fs_error : Machine_link.fs_error) =
  match fs_error.kind with
  | "not_found" | "wrong_kind" ->
      error "FileNotFoundError"
        [ ("path", Json.String text) ]
        (Printf.sprintf "%s not found: %s" kind text)
  | _ ->
      let message =
        Printf.sprintf "%s could not serve %s: %s" machine text fs_error.message
      in
      let lowered = String.lowercase_ascii fs_error.message in
      let contains needle =
        let rec go i =
          i + String.length needle <= String.length lowered
          && (String.sub lowered i (String.length needle) = needle
              || go (i + 1))
        in
        go 0
      in
      if
        contains "eacces" || contains "eperm"
        || contains "permission denied" || contains "access is denied"
      then forbidden message
      else
        error "ConflictError" [ ("resource", Json.String text) ] message

(* --- generic collections (artifact/automation/blob/secret/push/
   credential/project/worktree/shell/pty/form/permission saved) --- *)

let collection state name =
  match Hashtbl.find_opt state.collections name with
  | Some items -> items
  | None ->
      let items = ref [] in
      Hashtbl.replace state.collections name items;
      items

let seed state name items = (collection state name) := items

(* Skill.Info rows for a location: the fed per-location registry,
   rescanned on every read. The original watches skill sources
   and rescans on change (config/plugin/skill.ts), so a skill
   added, edited, or deleted after serve start shows up in the
   next list; a static seed for the serve directory never did
   (par182 dual-serve). *)
let skill_rows state request =
  let directory = requested_directory state request in
  match state.skill_provider with
  | Some provider -> provider directory
  | _ -> !(collection state "skill")

let set_policies state policies = state.policies <- policies
let set_flags state flags = state.flags <- flags
let set_migration_status state status = state.migration_status <- Some status

let item_id item =
  match Json.find "id" item with
  | Some (Json.String id) -> Some id
  | _ -> None

let find_item state name id =
  List.find_opt (fun item -> item_id item = Some id) !(collection state name)

let next_id state prefix =
  state.counter <- state.counter + 1;
  Printf.sprintf "%s_%d" prefix state.counter

let with_id payload id =
  match payload with
  | Json.Object fields ->
      Json.Object
        (("id", Json.String id)
        :: List.filter (fun (key, _) -> key <> "id") fields)
  | other -> other

let merge payload item =
  match (payload, item) with
  | Json.Object updates, Json.Object fields ->
      Json.Object
        (List.map
           (fun (key, value) ->
             ( key,
               Option.value (List.assoc_opt key updates) ~default:value ))
           fields
        @ List.filter
            (fun (key, _) -> not (List.mem_assoc key fields))
            updates)
  | _ -> item

(* --- DB persistence (artifact/automation/blob/secret/credential/
   push) ---
   Original storage: artifact + automation + blob_v2 + env_secret +
   credential tables (core/src/{artifact,automation,blob-store,
   env-secret,credential}/sql.ts), artifact file snapshots under
   <data>/artifacts/<id> (artifact.ts saveSnapshot), blob bytes at
   <data>/blobs/<sha256> (blob-store/sql.ts), push devices/bells/
   settings in kv under push:device:/push:session:/push:settings
   (push/list.ts). attach_db loads them into the collections;
   handlers write through on every mutation. Without a database
   the collections stay process-local, as before. *)

let int_field payload name =
  Option.bind (Json.find name payload) Json.as_int

let exec_db state script =
  match state.db with
  | Some db -> ignore (Sqlite_store.exec db script)
  | None -> ()

(* Credential/secret writes must not fake success: callers that
   persist secrets use this and surface the failure (original
   Credential/EnvSecret services orDie on DB errors). *)
let exec_db_result state script =
  match state.db with
  | Some db ->
      Sqlite_store.exec db script
      |> Result.map_error Sqlite_store.error_to_string
      |> Result.map ignore
  | None -> Ok ()

let data_dir state =
  match state.db with
  | Some db when db.Sqlite_store.path <> ":memory:" ->
      Filename.dirname db.Sqlite_store.path
  | _ -> (Platform.Paths.current ()).Platform.Paths.data

let sql_text_opt = Sqlite_store.sql_text_opt
let sql_int_opt = function None -> "NULL" | Some n -> string_of_int n

let sql_json_opt = function
  | None -> "NULL"
  | Some value -> Sqlite_store.sql_text (Json.to_string value)

let parse_json_opt = function
  | None -> None
  | Some text -> (
      match Json.parse text with Ok value -> Some value | Error _ -> None)

let rec mkdir_p dir =
  if dir <> "/" && dir <> "." && dir <> "" && not (Sys.file_exists dir)
  then begin
    mkdir_p (Filename.dirname dir);
    try Unix.mkdir dir 0o755 with Unix.Unix_error _ -> ()
  end

let write_file path contents =
  mkdir_p (Filename.dirname path);
  let channel = open_out_bin path in
  output_string channel contents;
  close_out channel

let read_file_opt path =
  try
    let channel = open_in_bin path in
    let contents = really_input_string channel (in_channel_length channel) in
    close_in channel;
    Some contents
  with Sys_error _ | End_of_file -> None

let rec remove_tree path =
  if Sys.file_exists path then
    if Sys.is_directory path then begin
      Array.iter
        (fun entry -> remove_tree (Filename.concat path entry))
        (Sys.readdir path);
      try Unix.rmdir path with Unix.Unix_error _ -> ()
    end
    else try Sys.remove path with Sys_error _ -> ()

(* Ids become directory names (artifact snapshots); refuse anything
   that could escape the artifacts root, as the original ID schema
   does. *)
let safe_id id =
  id <> "" && id <> "." && id <> ".."
  && not (String.contains id '/')
  && not (String.contains id '\x00')

let ensure_project state project_id directory =
  if project_id <> "" then
    exec_db state
      ("INSERT OR IGNORE INTO project (id, worktree, sandboxes, \
        time_created, time_updated) VALUES ("
      ^ String.concat ", "
          [
            Sqlite_store.sql_text project_id;
            Sqlite_store.sql_text directory;
            Sqlite_store.sql_text "[]";
            string_of_int (now_ms ());
            string_of_int (now_ms ());
          ]
      ^ ");")

let time_field item name =
  match Json.find "time" item with
  | Some time -> int_field time name
  | None -> None

(* --- artifact --- *)

let artifact_snapshot_dir state id =
  Filename.concat (Filename.concat (data_dir state) "artifacts") id

let persist_artifact state item =
  match state.db with
  | None -> ()
  | Some _ -> (
      let info =
        match Json.find "info" item with Some info -> info | None -> item
      in
      match string_field info "id" with
      | None -> ()
      | Some id ->
          let project_id =
            Option.value (string_field item "projectID")
              ~default:state.project_id
          in
          let directory =
            Option.value (string_field item "directory")
              ~default:state.directory
          in
          ensure_project state project_id directory;
          let now = now_ms () in
          exec_db state
            ("INSERT OR REPLACE INTO artifact (id, project_id, \
              session_id, directory, provider, title, entry, url, \
              visibility, destination, manifest, receipt, \
              time_created, time_updated) VALUES ("
            ^ String.concat ", "
                [
                  Sqlite_store.sql_text id;
                  Sqlite_store.sql_text project_id;
                  sql_text_opt (string_field info "sessionID");
                  Sqlite_store.sql_text directory;
                  Sqlite_store.sql_text
                    (Option.value (string_field info "provider")
                       ~default:"local");
                  Sqlite_store.sql_text
                    (Option.value (string_field info "title") ~default:"");
                  Sqlite_store.sql_text
                    (Option.value (string_field info "entry") ~default:"");
                  Sqlite_store.sql_text
                    (Option.value (string_field info "url") ~default:"");
                  sql_text_opt (string_field info "visibility");
                  sql_text_opt (string_field item "destination");
                  sql_json_opt
                    (Some
                       (Option.value (Json.find "manifest" item)
                          ~default:
                            (Json.Object
                               [
                                 ("spa", Json.Bool false);
                                 ("bindings", Json.Array []);
                                 ("crons", Json.Array []);
                               ])));
                  sql_json_opt (Json.find "receipt" item);
                  string_of_int
                    (Option.value (time_field info "created") ~default:now);
                  string_of_int
                    (Option.value (time_field info "updated") ~default:now);
                ]
            ^ ");");
          if safe_id id then begin
            let dir = artifact_snapshot_dir state id in
            remove_tree dir;
            match Json.find "files" item with
            | Some (Json.Object files) ->
                List.iter
                  (fun (path, value) ->
                    match value with
                    | Json.String contents
                      when not
                             (List.exists
                                (fun part -> part = ".." || part = "")
                                (String.split_on_char '/' path)) ->
                        write_file (Filename.concat dir path) contents
                    | _ -> ())
                  files
            | _ -> ()
          end)

let delete_artifact state id =
  exec_db state
    ("DELETE FROM artifact WHERE id = " ^ Sqlite_store.sql_text id ^ ";");
  if state.db <> None && safe_id id then
    remove_tree (artifact_snapshot_dir state id)

let load_artifacts state db =
  match
    Sqlite_store.query db
      [
        "id"; "project_id"; "session_id"; "directory"; "provider";
        "title"; "entry"; "url"; "visibility"; "destination";
        "manifest"; "receipt"; "time_created"; "time_updated";
      ]
      "FROM artifact ORDER BY time_updated DESC, id DESC"
  with
  | Error _ -> ()
  | Ok rows ->
      let items =
        List.filter_map
          (function
            | [
                Some id; Some project_id; session_id; Some directory;
                Some provider; Some title; Some entry; Some url;
                visibility; destination; manifest; receipt;
                Some created; Some updated;
              ] ->
                let info =
                  Json.Object
                    ([ ("id", Json.String id);
                       ("provider", Json.String provider) ]
                    @ (match session_id with
                      | Some session_id ->
                          [ ("sessionID", Json.String session_id) ]
                      | None -> [])
                    @ [
                        ("title", Json.String title);
                        ("entry", Json.String entry);
                        ("url", Json.String url);
                      ]
                    @ (match visibility with
                      | Some visibility ->
                          [ ("visibility", Json.String visibility) ]
                      | None -> [])
                    @ [
                        ( "time",
                          Json.Object
                            [
                              ("created", Json.Number created);
                              ("updated", Json.Number updated);
                            ] );
                      ])
                in
                let files =
                  if not (safe_id id) then []
                  else
                    let root = artifact_snapshot_dir state id in
                    let rec walk dir relative acc =
                      let entries =
                        try Array.to_list (Sys.readdir dir)
                        with Sys_error _ -> []
                      in
                      List.fold_left
                        (fun acc entry ->
                          let path = Filename.concat dir entry in
                          let relative =
                            if relative = "" then entry
                            else relative ^ "/" ^ entry
                          in
                          if
                            try (Unix.stat path).Unix.st_kind = Unix.S_DIR
                            with _ -> false
                          then walk path relative acc
                          else
                            match read_file_opt path with
                            | Some contents ->
                                (relative, Json.String contents) :: acc
                            | None -> acc)
                        acc entries
                    in
                    walk root "" [] |> List.sort compare
                in
                Some
                  (Json.Object
                     ([
                        ("info", info);
                        ("files", Json.Object files);
                        ("projectID", Json.String project_id);
                        ("directory", Json.String directory);
                      ]
                     @ (match destination with
                       | Some destination ->
                           [ ("destination", Json.String destination) ]
                       | None -> [])
                     @ (match parse_json_opt manifest with
                       | Some manifest -> [ ("manifest", manifest) ]
                       | None -> [])
                     @ match parse_json_opt receipt with
                       | Some receipt -> [ ("receipt", receipt) ]
                       | None -> []))
            | _ -> None)
          rows
      in
      seed state "artifact" items

(* --- automation --- *)

let persist_automation state item =
  match state.db with
  | None -> ()
  | Some _ -> (
      match string_field item "id" with
      | None -> ()
      | Some id ->
          let project_id =
            Option.value (string_field item "projectID")
              ~default:state.project_id
          in
          let directory =
            Option.value (string_field item "directory")
              ~default:state.directory
          in
          ensure_project state project_id directory;
          let now = now_ms () in
          exec_db state
            ("INSERT OR REPLACE INTO automation (id, project_id, \
              session_id, directory, name, trigger, tz, action, \
              status, next_due_at, expires_at, run_count, failures, \
              last_run_at, last_message_id, last_outcome, \
              last_output, timeout, retry_at, state, event_position, \
              time_created, time_updated) VALUES ("
            ^ String.concat ", "
                [
                  Sqlite_store.sql_text id;
                  Sqlite_store.sql_text project_id;
                  sql_text_opt (string_field item "sessionID");
                  Sqlite_store.sql_text directory;
                  Sqlite_store.sql_text
                    (Option.value (string_field item "name") ~default:"");
                  sql_json_opt (Json.find "trigger" item);
                  Sqlite_store.sql_text
                    (Option.value (string_field item "tz") ~default:"UTC");
                  sql_json_opt (Json.find "action" item);
                  Sqlite_store.sql_text
                    (Option.value (string_field item "status")
                       ~default:"active");
                  sql_int_opt (int_field item "nextDueAt");
                  sql_int_opt (int_field item "expiresAt");
                  string_of_int
                    (Option.value (int_field item "runCount") ~default:0);
                  string_of_int
                    (Option.value (int_field item "failures") ~default:0);
                  sql_int_opt (int_field item "lastRunAt");
                  sql_text_opt (string_field item "lastMessageID");
                  sql_text_opt (string_field item "lastOutcome");
                  sql_text_opt (string_field item "lastOutput");
                  sql_text_opt (string_field item "timeout");
                  sql_int_opt (int_field item "retryAt");
                  sql_json_opt (Json.find "state" item);
                  sql_json_opt (Json.find "eventPosition" item);
                  string_of_int
                    (Option.value (time_field item "created") ~default:now);
                  string_of_int
                    (Option.value (time_field item "updated") ~default:now);
                ]
            ^ ");"))

let delete_automation state id =
  exec_db state
    ("DELETE FROM automation WHERE id = " ^ Sqlite_store.sql_text id ^ ";")

let load_automations state db =
  match
    Sqlite_store.query db
      [
        "id"; "project_id"; "session_id"; "directory"; "name";
        "trigger"; "tz"; "action"; "status"; "next_due_at";
        "expires_at"; "run_count"; "failures"; "last_run_at";
        "last_message_id"; "last_outcome"; "last_output"; "timeout";
        "retry_at"; "state"; "event_position"; "time_created";
        "time_updated";
      ]
      "FROM automation ORDER BY time_created ASC, id ASC"
  with
  | Error _ -> ()
  | Ok rows ->
      let opt_string name = function
        | Some value -> [ (name, Json.String value) ]
        | None -> []
      in
      let opt_number name = function
        | Some value -> [ (name, Json.Number value) ]
        | None -> []
      in
      let opt_json name value =
        match parse_json_opt value with
        | Some value -> [ (name, value) ]
        | None -> []
      in
      let items =
        List.filter_map
          (function
            | [
                Some id; Some project_id; session_id; Some directory;
                Some name; trigger; Some tz; action; Some status;
                next_due_at; expires_at; Some run_count; failures;
                last_run_at; last_message_id; last_outcome;
                last_output; timeout; retry_at; state_json;
                event_position; Some created; Some updated;
              ] ->
                Some
                  (Json.Object
                     ([
                        ("id", Json.String id);
                        ("name", Json.String name);
                        ("projectID", Json.String project_id);
                      ]
                     @ opt_string "sessionID" session_id
                     @ [
                         ("directory", Json.String directory);
                       ]
                     @ opt_json "trigger" trigger
                     @ [ ("tz", Json.String tz) ]
                     @ opt_json "action" action
                     @ [
                         ("status", Json.String status);
                         ("runCount", Json.Number run_count);
                       ]
                     @ (match failures with
                       | Some ("0" | "") | None -> []
                       | Some failures ->
                           [ ("failures", Json.Number failures) ])
                     @ opt_number "nextDueAt" next_due_at
                     @ opt_number "expiresAt" expires_at
                     @ opt_number "lastRunAt" last_run_at
                     @ opt_string "lastMessageID" last_message_id
                     @ opt_string "lastOutcome" last_outcome
                     @ opt_string "lastOutput" last_output
                     @ opt_string "timeout" timeout
                     @ opt_number "retryAt" retry_at
                     @ opt_json "state" state_json
                     @ opt_json "eventPosition" event_position
                     @ [
                         ( "time",
                           Json.Object
                             [
                               ("created", Json.Number created);
                               ("updated", Json.Number updated);
                             ] );
                       ]))
            | _ -> None)
          rows
      in
      seed state "automation" items

(* --- env secret --- *)

let secret_scope_key scope project_id =
  if scope = "global" then "global"
  else "project:" ^ Option.value project_id ~default:""

let persist_secret state item =
  match state.db with
  | None -> Ok ()
  | Some _ -> (
      match
        ( string_field item "id", string_field item "name",
          string_field item "scope", string_field item "value" )
      with
      | Some id, Some name, Some scope, Some value ->
          let project_id = string_field item "projectID" in
          (* No project row is fabricated here: secret.set rejects
             an unknown projectID before persisting, like the
             original ProjectTable lookup in env-secret.ts. *)
          let now = now_ms () in
          exec_db_result state
            ("INSERT INTO env_secret (id, name, scope, scope_key, \
              project_id, value, time_created, time_updated) VALUES ("
            ^ String.concat ", "
                [
                  Sqlite_store.sql_text id;
                  Sqlite_store.sql_text name;
                  Sqlite_store.sql_text scope;
                  Sqlite_store.sql_text (secret_scope_key scope project_id);
                  sql_text_opt project_id;
                  Sqlite_store.sql_text value;
                  string_of_int
                    (Option.value (int_field item "timeCreated")
                       ~default:now);
                  string_of_int
                    (Option.value (int_field item "timeUpdated")
                       ~default:now);
                ]
            ^ ") ON CONFLICT(scope_key, name) DO UPDATE SET id = \
               excluded.id, scope = excluded.scope, project_id = \
               excluded.project_id, value = excluded.value, \
               time_created = excluded.time_created, time_updated = \
               excluded.time_updated;")
      | _ -> Error "secret record is incomplete")

let delete_secret state ~name ~scope ~project_id =
  match (name, scope) with
  | Some name, Some scope ->
      exec_db_result state
        ("DELETE FROM env_secret WHERE scope_key = "
        ^ Sqlite_store.sql_text (secret_scope_key scope project_id)
        ^ " AND name = " ^ Sqlite_store.sql_text name ^ ";")
  | _ -> Ok ()

let load_secrets state db =
  match
    Sqlite_store.query db
      [
        "id"; "name"; "scope"; "project_id"; "value"; "time_created";
        "time_updated";
      ]
      "FROM env_secret ORDER BY name ASC, scope ASC, time_created ASC"
  with
  | Error error -> Error (Sqlite_store.error_to_string error)
  | Ok rows ->
      let items =
        List.filter_map
          (function
            | [
                Some id; Some name; Some scope; project_id; Some value;
                Some created; Some updated;
              ] ->
                Some
                  (Json.Object
                     ([
                        ("id", Json.String id);
                        ("name", Json.String name);
                        ("scope", Json.String scope);
                      ]
                     @ (match project_id with
                       | Some project_id ->
                           [ ("projectID", Json.String project_id) ]
                       | None -> [])
                     @ [
                         ("value", Json.String value);
                         ("timeCreated", Json.Number created);
                         ("timeUpdated", Json.Number updated);
                       ]))
            | _ -> None)
          rows
      in
      seed state "secret" items;
      Ok ()

(* --- credential ---
   The credential collection mirrors the credential table; with a
   database the Sqlite_store credential service is authoritative
   (active selection, replacement promotion) and the collection is
   re-read after each mutation. *)

let credential_entry_json (entry : Credential.entry) =
  Credential.entry_to_json entry

(* A failed read is not an empty credential list: propagate so
   handlers/startup can fail explicitly instead of presenting
   stale or empty credentials as the stored state. *)
let load_credentials state db =
  match Sqlite_store.credential_all db with
  | Ok entries ->
      seed state "credential" (List.map credential_entry_json entries);
      Ok ()
  | Error error -> Error (Sqlite_store.error_to_string error)

let sync_credentials state =
  match state.db with
  | Some db -> load_credentials state db
  | None -> Ok ()

(* core currentActive / connection.active selection: rows arrive
   in all() order (active ASC, time_created ASC, id ASC) from
   the database and in insertion order on the no-db path;
   resolveConnections reverses them, so the selection is the
   newest stored-active row of the integration, or the newest
   row overall when none is stored active (legacy NULL-active
   rows) -- either way the last matching row (par776-par778). *)
let selected_credential_row rows integration_id =
  let candidates =
    List.filter
      (fun item -> string_field item "integrationID" = Some integration_id)
      rows
  in
  let last items =
    List.fold_left (fun _ item -> Some item) None items
  in
  match
    last
      (List.filter
         (fun item -> Json.find "active" item = Some (Json.Bool true))
         candidates)
  with
  | Some _ as selected -> selected
  | None -> last candidates

(* core/src/integration.ts resolveConnections: connections are
   projected from the credential table at read time (own saved
   credentials newest first, then env), not frozen at seed time.
   Seeded rows carry status/shared-identity annotations; reuse a
   seeded credential row when its credential still exists so those
   survive, drop rows whose credential was removed. *)
let integration_with_connections state item =
  match string_field item "id" with
  | None -> item
  | Some integration_id ->
      ignore (sync_credentials state);
      let credentials = !(collection state "credential") in
      let seeded =
        match Json.find "connections" item with
        | Some (Json.Array rows) -> rows
        | _ -> []
      in
      let seeded_credential id =
        List.find_opt
          (fun row ->
            string_field row "type" = Some "credential"
            && string_field row "id" = Some id)
          seeded
      in
      let own =
        credentials
        |> List.filter (fun cred ->
               string_field cred "integrationID" = Some integration_id)
        |> List.rev
        |> List.map (fun cred ->
               let id =
                 Option.value (string_field cred "id") ~default:""
               in
               match seeded_credential id with
               | Some row -> row
               | None ->
                   let method_name =
                     match Json.find "value" cred with
                     | Some value ->
                         Option.value (string_field value "type")
                           ~default:"key"
                     | None -> "key"
                   in
                   Json.Object
                     [
                       ("type", Json.String "credential");
                       ("id", Json.String id);
                       ( "label",
                         Json.String
                           (Option.value (string_field cred "label")
                              ~default:"default") );
                       ("method", Json.String method_name);
                     ])
      in
      (* Shared sign-in rows (experimental.identity) belong to
         another integration's credentials; keep them while that
         credential exists, ahead of own rows (core order). *)
      let shared =
        List.filter
          (fun row ->
            string_field row "type" = Some "credential"
            && (match Json.find "experimental" row with
               | Some experimental ->
                   string_field experimental "identity" <> None
               | None -> false)
            && List.exists
                 (fun cred -> string_field cred "id" = string_field row "id")
                 credentials)
          seeded
      in
      let env =
        List.filter
          (fun row -> string_field row "type" = Some "env")
          seeded
      in
      merge
        (Json.Object
           [ ("connections", Json.Array (shared @ own @ env)) ])
        item

(* Effect.die in core (unknown oauth/key/command method) surfaces
   as 500 UnknownError with a ref, not a tagged client error. *)
let unknown_defect () =
  error "UnknownError"
    [ ("ref", Json.String (unknown_error_ref ())) ]
    "Server failed to handle the request. Check server logs for details."

(* credential.updated / credential.switched (core credential
   service, dual-serve par184): no envelope location, data
   {integrationID, credentialID} with credentialID null when the
   active credential was removed and none remains. Create and
   connect publish updated then switched (the new credential
   becomes active); a label patch publishes updated only when
   the label actually changes; activate publishes switched
   only when the selection changes; remove publishes updated,
   plus switched to the newest remaining row (or null) when
   the removed row was the selection (par777). *)
let credential_event state type_ integration_id credential_id =
  record_event state type_
    (Json.Object
       [
         ("integrationID", Json.String integration_id);
         ( "credentialID",
           match credential_id with
           | Some id -> Json.String id
           | None -> Json.Null );
       ])

let credential_created_events state integration_id credential_id active =
  credential_event state "credential.updated" integration_id
    (Some credential_id);
  if active then
    credential_event state "credential.switched" integration_id
      (Some credential_id)

(* Integration connect stores a credential (integration.ts
   connection.key / connection.external): key value with form
   answers as metadata, or an external reference by methodID. *)
let store_connect_credential state ~integration_id ~label value =
  (* core createCredential: an unlabeled connect credential is
     named after the integration, deduplicated "Name", "Name 2",
     ... (credential.create keeps its own "default"). *)
  let label =
    match label with
    | Some _ -> label
    | None ->
        ignore (sync_credentials state);
        let name =
          match
            List.find_opt
              (fun item -> string_field item "id" = Some integration_id)
              !(collection state "integration")
          with
          | Some item ->
              Option.value (string_field item "name") ~default:integration_id
          | None -> integration_id
        in
        let labels =
          !(collection state "credential")
          |> List.filter (fun cred ->
                 string_field cred "integrationID" = Some integration_id)
          |> List.filter_map (fun cred -> string_field cred "label")
        in
        let rec pick index =
          let candidate =
            if index = 0 then name
            else name ^ " " ^ string_of_int (index + 1)
          in
          if List.mem candidate labels then pick (index + 1) else candidate
        in
        Some (pick 0)
  in
  match state.db with
  | Some db -> (
      match
        Sqlite_store.credential_create db ?label ~integration_id value
      with
      | Ok entry ->
          credential_created_events state integration_id entry.Credential.id
            entry.Credential.active;
          sync_credentials state
      | Error error -> Error (Sqlite_store.error_to_string error))
  | None ->
      let credentials = collection state "credential" in
      let entry_id = Credential.create_id () in
      let entry =
        Json.Object
          [
            ("id", Json.String entry_id);
            ("integrationID", Json.String integration_id);
            ( "label",
              Json.String (Option.value label ~default:"default") );
            ("active", Json.Bool true);
            ("value", Credential.value_to_json value);
          ]
      in
      credentials :=
        List.map
          (fun item ->
            if string_field item "integrationID" = Some integration_id then
              merge (Json.Object [ ("active", Json.Bool false) ]) item
            else item)
          !credentials
        @ [ entry ];
      credential_created_events state integration_id entry_id true;
      Ok ()

(* --- push (kv) --- *)

let push_device_stored_json (device : push_device) =
  Json.Object
    [
      ("id", Json.String device.id);
      ("name", Json.String device.name);
      ("platform", Json.String device.platform);
      ("callbackURL", Json.String device.callback_url);
      ("expiresAt", Json.Number (string_of_int device.expires_at));
      ("phoneKey", Json.String device.phone_key);
      ("serverKey", Json.String device.server_key);
      ("secret", Json.String device.secret);
      ( "settings",
        Json.Object [ ("default", Json.String device.default_level) ] );
      ("sessions", Json.Object device.sessions);
      ("paused", Json.Bool device.paused);
      ("createdAt", Json.Number (string_of_int device.created));
      ("updatedAt", Json.Number (string_of_int device.updated));
    ]

let persist_push state =
  match state.db with
  | None -> ()
  | Some db ->
      Kv.set db "push:settings" state.push_settings;
      let live =
        Hashtbl.fold
          (fun id device acc -> (id, device) :: acc)
          state.push_devices []
      in
      List.iter
        (fun (id, device) ->
          Kv.set db ("push:device:" ^ id) (push_device_stored_json device))
        live;
      List.iter
        (fun (entry : Kv.entry) ->
          let id =
            String.sub entry.key 12 (String.length entry.key - 12)
          in
          if not (Hashtbl.mem state.push_devices id) then
            Kv.remove db entry.key)
        (Kv.scan_all db "push:device:");
      Hashtbl.iter
        (fun session_id bell ->
          Kv.set db ("push:session:" ^ session_id) bell)
        state.push_session_bells;
      List.iter
        (fun (entry : Kv.entry) ->
          let session_id =
            String.sub entry.key 13 (String.length entry.key - 13)
          in
          if not (Hashtbl.mem state.push_session_bells session_id) then
            Kv.remove db entry.key)
        (Kv.scan_all db "push:session:")

(* Stored-row decode (push/list.ts decodeStored/decodeSettings/
   decodeBell over schema/push.ts): a kv row that fails the struct
   decode is absent whole -- never default-filled -- and excess
   fields strip at every level. DeviceID is a lowercase canonical
   UUID, Time is NonNegativeInt, Level/Platform are literals.
   Devices key by the kv key readDevice resolves; the stored id
   is what toDevice shows. Malformed settings fall back to
   {paused:false} (readSettings). *)
let push_time_field json name =
  match int_field json name with
  | Some value when value >= 0 -> Some value
  | _ -> None

let push_valid_level = function
  | "all" | "attention" | "none" -> true
  | _ -> false

let decode_push_bell json =
  match string_field json "level" with
  | Some level when push_valid_level level -> (
      match Json.find "until" json with
      | None -> Some (Json.Object [ ("level", Json.String level) ])
      | Some _ -> (
          match push_time_field json "until" with
          | Some until ->
              Some
                (Json.Object
                   [
                     ("level", Json.String level);
                     ("until", Json.Number (string_of_int until));
                   ])
          | None -> None))
  | _ -> None

let decode_push_settings json =
  match Json.find "paused" json with
  | Some (Json.Bool paused) -> (
      match Json.find "until" json with
      | None -> Some (Json.Object [ ("paused", Json.Bool paused) ])
      | Some _ -> (
          match push_time_field json "until" with
          | Some until ->
              Some
                (Json.Object
                   [
                     ("paused", Json.Bool paused);
                     ("until", Json.Number (string_of_int until));
                   ])
          | None -> None))
  | _ -> None

let push_device_id_valid id =
  String.length id = 36
  && List.for_all
       (fun index ->
         let c = id.[index] in
         if List.mem index [ 8; 13; 18; 23 ] then c = '-'
         else
           (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))
       (List.init 36 Fun.id)

let decode_push_stored value =
  let sessions =
    match Json.find "sessions" value with
    | Some (Json.Object fields) ->
        List.fold_right
          (fun (session_id, bell) acc ->
            match (acc, decode_push_bell bell) with
            | Some sessions, Some bell -> Some ((session_id, bell) :: sessions)
            | _ -> None)
          fields (Some [])
    | _ -> None
  in
  let default_level =
    match Json.find "settings" value with
    | Some settings -> (
        match string_field settings "default" with
        | Some level when push_valid_level level -> Some level
        | _ -> None)
    | None -> None
  in
  match
    ( string_field value "id", string_field value "name",
      string_field value "platform", string_field value "callbackURL",
      push_time_field value "expiresAt", string_field value "phoneKey",
      string_field value "serverKey", string_field value "secret",
      default_level, sessions,
      (match Json.find "paused" value with
       | Some (Json.Bool paused) -> Some paused
       | _ -> None),
      push_time_field value "createdAt",
      push_time_field value "updatedAt" )
  with
  | ( Some id, Some name, Some platform, Some callback_url,
      Some expires_at, Some phone_key, Some server_key, Some secret,
      Some default_level, Some sessions, Some paused, Some created,
      Some updated )
    when push_device_id_valid id
         && (platform = "android" || platform = "ios") ->
      Some
        {
          id;
          name;
          platform;
          callback_url;
          phone_key;
          server_key;
          secret;
          expires_at;
          default_level;
          paused;
          sessions;
          created;
          updated;
        }
  | _ -> None

let load_push state db =
  state.push_settings <-
    (match Kv.get db "push:settings" with
     | Some settings -> (
         match decode_push_settings settings with
         | Some settings -> settings
         | None -> Json.Object [ ("paused", Json.Bool false) ])
     | None -> Json.Object [ ("paused", Json.Bool false) ]);
  Hashtbl.clear state.push_devices;
  List.iter
    (fun (entry : Kv.entry) ->
      let key_id =
        String.sub entry.key 12 (String.length entry.key - 12)
      in
      match decode_push_stored entry.value with
      | Some device -> Hashtbl.replace state.push_devices key_id device
      | None -> ())
    (Kv.scan_all db "push:device:");
  Hashtbl.clear state.push_session_bells;
  List.iter
    (fun (entry : Kv.entry) ->
      let session_id =
        String.sub entry.key 13 (String.length entry.key - 13)
      in
      match decode_push_bell entry.value with
      | Some bell ->
          Hashtbl.replace state.push_session_bells session_id bell
      | None -> ())
    (Kv.scan_all db "push:session:")

let load_persisted state db =
  load_artifacts state db;
  load_automations state db;
  (match load_secrets state db with
   | Ok () -> ()
   | Error message ->
       failwith ("failed to load stored secrets: " ^ message));
  (match load_credentials state db with
   | Ok () -> ()
   | Error message ->
       failwith ("failed to load stored credentials: " ^ message));
  load_push state db

let () = load_persisted_hook := load_persisted


(* Not-found tags/messages per group (errors.ts + handlers). *)
let strip_experimental operation =
  let prefix = "experimental." in
  if
    String.length operation > String.length prefix
    && String.sub operation 0 (String.length prefix) = prefix
  then
    String.sub operation (String.length prefix)
      (String.length operation - String.length prefix)
  else operation

let not_found operation id =
  let operation = strip_experimental operation in
  let tag, label, field =
    match operation with
    | _ when String.length operation >= 9
             && String.sub operation 0 9 = "artifact." ->
        ("ArtifactNotFoundError", "Artifact", "artifactID")
    | _ when String.length operation >= 11
             && String.sub operation 0 11 = "automation." ->
        ("AutomationNotFoundError", "Automation", "automationID")
    | _ when String.length operation >= 5
             && String.sub operation 0 5 = "blob." ->
        ("BlobNotFoundError", "Blob", "blobID")
    | _ when String.length operation >= 8
             && String.sub operation 0 8 = "project." ->
        ("ProjectNotFoundError", "Project", "projectID")
    | _ when String.length operation >= 6
             && String.sub operation 0 6 = "shell." ->
        ("ShellNotFoundError", "Shell", "id")
    | _ when String.length operation >= 4
             && String.sub operation 0 4 = "pty."
             || String.length operation >= 14
                && String.sub operation 0 14 = "persistentPty." ->
        ("PtyNotFoundError", "Pty", "ptyID")
    | _ when String.length operation >= 5
             && String.sub operation 0 5 = "push." ->
        ("PushDeviceNotFoundError", "Push device", "deviceID")
    | _ when String.length operation >= 6
             && String.sub operation 0 6 = "skill." ->
        ("SkillNotFoundError", "Skill", "skillID")
    | _ when String.length operation >= 7
             && String.sub operation 0 7 = "plugin." ->
        ("PluginNotFoundError", "Plugin", "pluginID")
    | _ when String.length operation >= 4
             && String.sub operation 0 4 = "mcp." ->
        ("McpServerNotFoundError", "MCP server", "server")
    | _ when String.length operation >= 12
             && String.sub operation 0 12 = "integration." ->
        ("IntegrationNotFoundError", "Integration", "integrationID")
    | _ when String.length operation >= 11
             && String.sub operation 0 11 = "permission." ->
        ("PermissionSavedNotFoundError", "Permission", "id")
    | _ when String.length operation >= 5
             && String.sub operation 0 5 = "form." ->
        ("FormNotFoundError", "Form", "formID")
    | _ -> ("UnknownError", "Resource", "id")
  in
  if tag = "UnknownError" then
    error tag
      [ ("ref", Json.String (unknown_error_ref ())) ]
      "Unexpected server error. Check server logs for details."
  else
    error tag [ (field, Json.String id) ]
      (Printf.sprintf "%s not found: %s" label id)

let collection_name operation =
  let operation = strip_experimental operation in
  match operation with
  | "permission.saved.list" | "permission.saved.remove" ->
      "permission_saved"
  | "permission.request.list" | "permission.request.get" -> "permission"
  | _ -> (
      match String.index_opt operation '.' with
      | Some i -> String.sub operation 0 i
      | None -> operation)

let id_param params =
  List.find_map
    (fun name -> List.assoc_opt name params)
    [
      "artifactID";
      "automationID";
      "blobID";
      "credentialID";
      "projectID";
      "ptyID";
      "deviceID";
      "skillID";
      "server";
      "integrationID";
      "id";
      "name";
    ]

(* CRUD over a named collection. [wrap] picks the envelope:
   Location.response for location-scoped groups, {data} otherwise. *)
let crud state request route params ~wrap =
  let operation = route.Protocol.operation in
  let name = collection_name operation in
  let items = collection state name in
  let suffix =
    match String.rindex_opt operation '.' with
    | Some i ->
        String.sub operation (i + 1) (String.length operation - i - 1)
    | None -> operation
  in
  match suffix with
  | "list" | "providers" ->
      (* ManagedPolicy: earliest-loaded statement wins (seeded
         policies are entry order); skill.use deny removes the
         skill, integration.connect deny hides the integration
         except MCP rows. *)
      let denied action resource =
        policy_effect state action resource = Some "deny"
      in
      let items =
        match operation with
        | "skill.list" ->
            List.filter
              (fun item ->
                match item_id item with
                | Some id -> not (denied "skill.use" id)
                | None -> true)
              (skill_rows state request)
        | "integration.list" ->
            (* core Integration.list maps over sortedEntries():
               ref.name.localeCompare, stable for equal names
               (par780). Sort at the list surface so rows
               appended after seeding (wellknown.add) land in
               name order, not at the end. *)
            List.map (integration_with_connections state)
              (List.stable_sort
                 (fun a b ->
                   Fuzzy.locale_compare
                     (Option.value (string_field a "name") ~default:"")
                     (Option.value (string_field b "name") ~default:""))
                 (List.filter
              (fun item ->
                let is_mcp =
                  match Json.find "metadata" item with
                  | Some metadata ->
                      string_field metadata "source" = Some "mcp"
                  | None -> false
                in
                is_mcp
                ||
                match item_id item with
                | Some id -> not (denied "integration.connect" id)
                | None -> true)
                 !items))
        | "websearch.providers" ->
            (* core WebSearch.providers maps the registered
               providers to {id, name} sorted by
               name.localeCompare, stable for equal names
               (par781). Sort at the list surface so dynamic
               rows (hosted / Claude Agent) land in name
               order, not at the end of the seed. *)
            List.stable_sort
              (fun a b ->
                Fuzzy.locale_compare
                  (Option.value (string_field a "name") ~default:"")
                  (Option.value (string_field b "name") ~default:""))
              !items
        | "mcp.list" -> (
            match state.mcp_provider with
            | Some provider ->
                provider.mcp_list (requested_directory state request)
            | None -> !items)
        | "reference.list" ->
            (* PublicInfo/PublicSource: source description/hidden
               are internal and never ride the wire (par753). *)
            List.map Reference.public_info_json !items
        | _ -> !items
      in
      Some (wrap (Json.Array items))
  | "create" | "add" -> (
      match parse_body request with
      | Error response -> Some response
      | Ok payload ->
          let id =
            Option.value (string_field payload "id")
              ~default:(next_id state name)
          in
          let item = with_id payload id in
          items := !items @ [ item ];
          Some (wrap item))
  | "get" -> (
      match id_param params with
      | Some id -> (
          match find_item state name id with
          | Some item -> Some (wrap item)
          | None -> Some (not_found operation id))
      | None -> Some (invalid "id is required"))
  | "update" -> (
      match (id_param params, parse_body request) with
      | Some id, Ok payload -> (
          match find_item state name id with
          | Some item ->
              let updated = merge payload item in
              items :=
                List.map
                  (fun candidate ->
                    if item_id candidate = Some id then updated
                    else candidate)
                  !items;
              Some (wrap updated)
          | None -> Some (not_found operation id))
      | _, Error response -> Some response
      | None, _ -> Some (invalid "id is required"))
  | "remove" | "delete" -> (
      match id_param params with
      | Some id ->
          if find_item state name id = None then
            Some (not_found operation id)
          else begin
            items :=
              List.filter (fun item -> item_id item <> Some id) !items;
            Some no_content
          end
      | None -> Some (invalid "id is required"))
  | _ -> None


(* debug.heapDump (handlers/debug.ts + util/heap-snapshot.ts): write
   the snapshot into the requested absolute directory or the log
   directory, owner-only, and return path/pid/memory. The OCaml heap
   has no V8 snapshot format; the file carries Gc statistics. *)
let heap_dump state request =
  let directory = Http_server.query_param request "directory" in
  match directory with
  | Some dir when dir = "" || dir.[0] <> '/' ->
      invalid ~field:"directory" "directory must be an absolute path"
  | _ ->
      let directory =
        Option.value directory ~default:(Platform.Paths.current ()).log
      in
      let now = Unix.time () in
      let tm = Unix.gmtime now in
      let ms = int_of_float ((now -. floor now) *. 1000.) in
      let stamp =
        Printf.sprintf "%04d-%02d-%02dT%02d%02d%02d%03dZ" (tm.tm_year + 1900)
          (tm.tm_mon + 1) tm.tm_mday tm.tm_hour tm.tm_min tm.tm_sec ms
      in
      let pid = Unix.getpid () in
      let path =
        Filename.concat directory
          (Printf.sprintf "heap-%d-%s.heapsnapshot" pid stamp)
      in
      let rss =
        match Credential_chain.read_file "/proc/self/status" with
        | Some text ->
            List.find_map
              (fun line ->
                if String.length line > 6 && String.sub line 0 6 = "VmRSS:"
                then
                  match
                    String.split_on_char ' ' (String.trim line)
                    |> List.filter (fun part -> part <> "")
                  with
                  | _ :: kb :: _ ->
                      Option.map (fun kb -> kb * 1024) (int_of_string_opt kb)
                  | _ -> None
                else None)
              (String.split_on_char '\n' text)
        | None -> None
      in
      let stat = Gc.quick_stat () in
      let word = Sys.word_size / 8 in
      let heap_total = stat.Gc.heap_words * word in
      let heap_used = stat.Gc.live_words * word in
      (try
         let rec mkdir_p dir =
           if dir <> "/" && dir <> "." && not (Sys.file_exists dir) then begin
             mkdir_p (Filename.dirname dir);
             Unix.mkdir dir 0o755
           end
         in
         mkdir_p directory;
         let fd =
           Unix.openfile path [ Unix.O_CLOEXEC; Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL ] 0o600
         in
         Unix.fchmod fd 0o600;
         Http_server.write_all fd
           (Printf.sprintf
              "{\"pid\":%d,\"rss\":%d,\"heapTotal\":%d,\"heapUsed\":%d}\n" pid
              (Option.value rss ~default:heap_total)
              heap_total heap_used);
         Unix.close fd;
         ignore state;
         json
           (Json.Object
              [
                ("path", Json.String path);
                ("pid", Json.Number (string_of_int pid));
                ( "memory",
                  Json.Object
                    [
                      ( "rss",
                        Json.Number
                          (string_of_int
                             (Option.value rss ~default:heap_total)) );
                      ("heapTotal", Json.Number (string_of_int heap_total));
                      ("heapUsed", Json.Number (string_of_int heap_used));
                      ("external", Json.Number "0");
                      ("arrayBuffers", Json.Number "0");
                    ] );
              ])
       with Unix.Unix_error (err, _, _) ->
         error "UnknownError"
           [ ("ref", Json.String (unknown_error_ref ())) ]
           ("Failed to write heap snapshot: " ^ Unix.error_message err))


(* --- pty / persistentPty / shell (handlers/{pty,persistent-pty,
   shell}.ts over the real registries) --- *)

let pty_not_found pty_id =
  error "PtyNotFoundError"
    [ ("ptyID", Json.String pty_id) ]
    ("PTY session not found: " ^ pty_id)

let shell_not_found id =
  error "ShellNotFoundError"
    [ ("id", Json.String id) ]
    ("Shell command not found: " ^ id)

let strings_field payload name =
  match Json.find name payload with
  | Some (Json.Array items) ->
      List.filter_map (function Json.String s -> Some s | _ -> None) items
  | _ -> []

let env_field payload =
  match Json.find "env" payload with
  | Some (Json.Object fields) ->
      List.filter_map
        (fun (key, value) ->
          match value with Json.String s -> Some (key, s) | _ -> None)
        fields
  | _ -> []

(* Effect Schema Int is a safe integer: finite, integral, and
   within 2^53-1 (1e400, 1e20 and 9007199254740992 all report
   "Expected an integer", ahead of any range check). *)
let pv_safe_int value =
  Float.is_finite value && value = Float.floor value
  && abs_float value <= 9007199254740991.

(* Number-from-string (shell.output cursor/limit): a strict
   decimal pattern, so "+5" and ".5" parse but " 5", "5.", "",
   "0x5", "0b101", "Infinity" and "NaN" report "a string
   representing a finite number"; a pattern-valid overflow such
   as 1e400 then fails the safe-integer check instead. *)
let pv_number_from_string text =
  let n = String.length text in
  let digit i = i < n && text.[i] >= '0' && text.[i] <= '9' in
  let rec digits i = if digit i then digits (i + 1) else i in
  let i = if n > 0 && (text.[0] = '+' || text.[0] = '-') then 1 else 0 in
  let int_end = digits i in
  let mantissa_end, mantissa_ok =
    if int_end > i then
      if int_end < n && text.[int_end] = '.' then
        let frac_end = digits (int_end + 1) in
        (frac_end, frac_end > int_end + 1)
      else (int_end, true)
    else if i < n && text.[i] = '.' then
      let frac_end = digits (i + 1) in
      (frac_end, frac_end > i + 1)
    else (i, false)
  in
  let numeric =
    if not mantissa_ok then false
    else if mantissa_end = n then true
    else if text.[mantissa_end] = 'e' || text.[mantissa_end] = 'E' then
      let j =
        if
          mantissa_end + 1 < n
          && (text.[mantissa_end + 1] = '+' || text.[mantissa_end + 1] = '-')
        then mantissa_end + 2
        else mantissa_end + 1
      in
      let exp_end = digits j in
      exp_end > j && exp_end = n
    else false
  in
  if numeric then float_of_string_opt text else None

let size_field payload =
  match Json.find "size" payload with
  | Some size -> (
      match
        ( Option.bind (Json.find "cols" size) Json.as_int,
          Option.bind (Json.find "rows" size) Json.as_int )
      with
      | Some cols, Some rows when cols > 0 && rows > 0 -> Some (cols, rows)
      | _ -> None)
  | None -> None

let connect_token state request ~pty_id ~scope ~message ~exists =
  let header_ok =
    Http_server.header request "x-opencode-ticket" = Some "1"
    && Pty_socket.origin_allowed request
  in
  if not header_ok then forbidden message
  else if not exists then pty_not_found pty_id
  else
    let token = Pty.Ticket.issue state.tickets scope in
    location_data_for state request (Pty.Ticket.json token)

let pty_handler state request operation params =
  let directory = requested_directory state request in
  let registry = pty_registry_for state directory in
  let pty_id = Option.value (List.assoc_opt "ptyID" params) ~default:"" in
  match operation with
  | "pty.list" ->
      Some
        (location_data_for state request
           (Json.Array (List.map Pty.info_json (Pty.list registry))))
  | "pty.create" -> (
      match parse_body request with
      | Error response -> Some response
      | Ok payload -> (
          match
            Pty.create registry
              {
                Pty.command = string_field payload "command";
                args = strings_field payload "args";
                cwd = string_field payload "cwd";
                title = string_field payload "title";
                env = env_field payload;
              }
          with
          | Ok info -> Some (location_data_for state request (Pty.info_json info))
          | Error _message -> Some (unknown_defect ())))
  | "pty.get" -> (
      match Pty.get registry pty_id with
      | Some info -> Some (location_data_for state request (Pty.info_json info))
      | None -> Some (pty_not_found pty_id))
  | "pty.update" -> (
      match parse_body request with
      | Error response -> Some response
      | Ok payload -> (
          match
            Pty.update registry pty_id
              ~title:(string_field payload "title")
              ~size:(size_field payload)
          with
          | Some info -> Some (location_data_for state request (Pty.info_json info))
          | None -> Some (pty_not_found pty_id)))
  | "pty.remove" ->
      if Pty.remove registry pty_id then Some no_content
      else Some (pty_not_found pty_id)
  | "pty.connectToken" ->
      Some
        (connect_token state request ~pty_id
           ~scope:(Pty.Ticket.scope ~directory pty_id)
           ~message:"Invalid PTY connect token request"
           ~exists:(Pty.get registry pty_id <> None))
  | _ -> None

let persistent_handler state request operation params =
  let registry = persistent_registry state in
  let pty_id = Option.value (List.assoc_opt "ptyID" params) ~default:"" in
  let session_id =
    Option.value (List.assoc_opt "sessionID" params) ~default:""
  in
  match operation with
  | "experimental.persistentPty.read" -> (
      match Http_server.query_param request "lines" with
      | Some text
        when (match int_of_string_opt text with
              | Some lines -> lines < 1 || lines > 65535
              | None -> true) ->
          Some (invalid ~field:"lines" "lines must be an integer between 1 and 65535")
      | lines ->
          let lines = Option.bind lines int_of_string_opt in
          Some
            (data
               (Option.value
                  (Pty.Persistent.read registry ~session_id ~lines)
                  ~default:Json.Null)))
  | "experimental.persistentPty.list" ->
      Some
        (data
           (Json.Array
              (Pty.Persistent.list registry (Some session_id))))
  | "experimental.persistentPty.create" -> (
      match parse_body request with
      | Error response -> Some response
      | Ok payload -> (
          let size = size_field payload in
          let command =
            match string_field payload "command" with
            | Some command when command <> "" -> Some command
            | _ ->
                !configured_shell_hook ~session_id
                  ~request_directory:(requested_directory state request)
          in
          match
            Pty.Persistent.create registry ~session_id
              {
                Pty.Persistent.command;
                args = strings_field payload "args";
                cwd = string_field payload "cwd";
                title =
                  Option.value (string_field payload "title") ~default:"";
                env = env_field payload;
                cols = Option.map fst size;
                rows = Option.map snd size;
              }
          with
          | Ok info -> Some (data info)
          | Error (`Invalid_cwd (_, message)) ->
              Some (invalid ~kind:"invalid_cwd" ~field:"cwd" message)
          | Error (`Unavailable message) ->
              Some (unavailable "opencode-pty" message)))
  | "experimental.persistentPty.shutdown" ->
      Pty.Persistent.shutdown registry;
      Some no_content
  | "experimental.persistentPty.handoff" -> (
      (* persistent-pty-handoff.ts: mark a Code Mode handoff in
         flight whether or not a daemon exists, so running scripts
         suspend for the next server instead of being interrupted;
         a failed preparation clears the signal. Prepare the
         daemon's ticket for the next server; {handoff: null} when
         no daemon is running. *)
      ignore (Codemode_exec.begin_handoff ());
      match
        try Ok (Pty.Persistent.handoff registry)
        with Pty.Persistent.Daemon_error error -> Error error
      with
      | Ok (Some handoff) ->
          Some (json (Json.Object [ ("handoff", handoff) ]))
      | Ok None -> Some (json (Json.Object [ ("handoff", Json.Null) ]))
      | Error error ->
          Codemode_exec.clear_handoff ();
          Some (unavailable "opencode-pty" error.message))
  | "experimental.persistentPty.get" -> (
      match Pty.Persistent.get registry pty_id with
      | Some info -> Some (data info)
      | None -> Some (pty_not_found pty_id))
  | "experimental.persistentPty.update" -> (
      match parse_body request with
      | Error response -> Some response
      | Ok payload -> (
          let resized =
            match size_field payload with
            | Some (cols, rows) ->
                Pty.Persistent.resize registry pty_id ~cols ~rows
                  ~attachment_id:(string_field payload "attachmentID")
            | None -> Pty.Persistent.get registry pty_id <> None
          in
          if not resized then Some (pty_not_found pty_id)
          else
            match Json.find "title" payload with
            | None -> (
                match Pty.Persistent.get registry pty_id with
                | Some info -> Some (data info)
                | None -> Some (pty_not_found pty_id))
            | Some Json.Null -> (
                match Pty.Persistent.rename registry pty_id None with
                | Some info -> Some (data info)
                | None -> Some (pty_not_found pty_id))
            | Some (Json.String title) -> (
                match Pty.Persistent.rename registry pty_id (Some title) with
                | Some info -> Some (data info)
                | None -> Some (pty_not_found pty_id))
            | Some _ -> Some (invalid ~field:"title" "Expected string | null\n  at [\"title\"]")))
  | "experimental.persistentPty.snapshot" -> (
      match Pty.Persistent.snapshot registry pty_id with
      | Some snapshot -> Some (data snapshot)
      | None -> Some (pty_not_found pty_id))
  | "experimental.persistentPty.remove" ->
      if Pty.Persistent.remove registry pty_id then Some no_content
      else Some (pty_not_found pty_id)
  | "experimental.persistentPty.connectToken" ->
      Some
        (connect_token state request ~pty_id
           ~scope:(Pty.Ticket.scope pty_id)
           ~message:"Invalid persistent PTY connect token request"
           ~exists:(Pty.Persistent.get registry pty_id <> None)
        |> fun response ->
        (* Persistent tokens use the {data} envelope, not Location. *)
        match Json.parse response.Http_server.body with
        | Ok body -> (
            match Json.find "data" body with
            | Some token -> data token
            | None -> response)
        | Error _ -> response)
  | _ -> None

let shell_handler state request operation params =
  let registry =
    shell_registry_for state (requested_directory state request)
  in
  let id = Option.value (List.assoc_opt "id" params) ~default:"" in
  match operation with
  | "shell.list" ->
      Some
        (location_data_for state request
           (Json.Array
              (List.map Shell_registry.info_json
                 (Shell_registry.list registry))))
  | "shell.create" -> (
      match parse_body request with
      | Error response -> Some response
      | Ok payload -> (
          match string_field payload "command" with
          | None -> Some (invalid ~field:"command" "command is required")
          | Some command -> (
              match
                Shell_registry.create registry
                  {
                    Shell_registry.command;
                    cwd = string_field payload "cwd";
                    timeout_ms =
                      Option.bind (Json.find "timeout" payload) Json.as_int;
                    metadata =
                      Option.value (Json.find "metadata" payload)
                        ~default:(Json.Object []);
                  }
              with
              | Ok info ->
                  Some (location_data_for state request (Shell_registry.info_json info))
              | Error message -> Some (unavailable "shell" message))))
  | "shell.get" -> (
      match Shell_registry.get registry id with
      | Some info -> Some (location_data_for state request (Shell_registry.info_json info))
      | None -> Some (shell_not_found id))
  | "shell.output" -> (
      let int_param name =
        Option.bind (Http_server.query_param request name) (fun raw ->
            Option.bind (pv_number_from_string raw) (fun value ->
                if pv_safe_int value && value >= 0.0 then
                  Some (int_of_float value)
                else None))
      in
      match
        Shell_registry.output registry id ~cursor:(int_param "cursor")
          ~limit:(int_param "limit")
      with
      | Some output -> Some (location_data_for state request output)
      | None -> Some (shell_not_found id))
  | "shell.remove" ->
      ignore (Shell_registry.remove registry id);
      Some no_content
  | _ -> None

(* --- WebSocket upgrade routes: browser tunnel + client MCP ---
   handlers/experimental/browser-tunnel.ts and handlers/mcp.ts
   mcp.client, taken over by the serve loop through socket_connect
   (the plain-request handlers keep answering the empty-body
   rejection statuses). *)

let ws_directory state request =
  match Http_server.query_param request "location[directory]" with
  | Some directory when directory <> "" -> directory
  | _ -> (
      match Http_server.header request "x-opencode-directory" with
      | Some directory when directory <> "" ->
          Http_server.decode_uri_component_or_raw directory
      | _ -> state.directory)

let browser_ticket_ttl_ms = 30_000
let browser_max_pending_tickets = 2_048

let browser_random_ticket () =
  let bytes = Platform.Process.random_bytes 32 in
  Websocket.base64_encode (Bytes.to_string bytes)
  |> String.map (function '+' -> '-' | '/' -> '_' | c -> c)
  |> fun text ->
  let len = ref (String.length text) in
  while !len > 0 && text.[!len - 1] = '=' do
    decr len
  done;
  String.sub text 0 !len

(* BrowserTunnelGateway.issueTicket: sweep expired, cap pending,
   32 random bytes base64url, expiresIn/protocol/path answer. *)
let issue_browser_ticket state ~session_id ~connection_id ~generation
    ~directory ?workspace_id ~on_upgrade () =
  let now = now_ms () in
  Hashtbl.filter_map_inplace
    (fun _ binding ->
      if binding.expires_at > now then Some binding else None)
    state.browser_tickets;
  if Hashtbl.length state.browser_tickets >= browser_max_pending_tickets
  then Error "Too many pending browser tunnel upgrade tickets."
  else
    let ticket = browser_random_ticket () in
    Hashtbl.replace state.browser_tickets ticket
      {
        session_id;
        connection_id;
        generation;
        directory;
        workspace_id;
        protocol = 1;
        on_upgrade;
        expires_at = now + browser_ticket_ttl_ms;
      };
    Ok
      (Json.Object
         [
           ("ticket", Json.String ticket);
           ( "expiresIn",
             Json.Number (string_of_int (browser_ticket_ttl_ms / 1000)) );
           ("protocol", Json.Number "1");
           ("path", Json.String "/api/experimental/browser/tunnel");
         ])

(* gateway addReservedLocalPort / removeReservedLocalPort /
   reservedLocalPorts *)
let add_browser_reserved_port state port =
  if port >= 1 && port <= 65_535 then
    Hashtbl.replace state.browser_reserved_ports port ()

let remove_browser_reserved_port state port =
  Hashtbl.remove state.browser_reserved_ports port

let browser_reserved_ports state =
  Hashtbl.fold (fun port () acc -> port :: acc) state.browser_reserved_ports []

let revoke_browser_attachment state ~session_id ~connection_id ~generation =
  Hashtbl.filter_map_inplace
    (fun _ binding ->
      if
        binding.session_id = session_id
        && binding.connection_id = connection_id
        && binding.generation = generation
      then None
      else Some binding)
    state.browser_tickets

(* consumeTicket: expired tickets are removed; a binding mismatch
   leaves the ticket in place; success is atomic single-use. *)
let consume_browser_ticket state ~ticket ~directory ~session_id
    ~connection_id ~protocol =
  match Hashtbl.find_opt state.browser_tickets ticket with
  | None -> None
  | Some binding ->
      if binding.expires_at <= now_ms () then begin
        Hashtbl.remove state.browser_tickets ticket;
        None
      end
      else if
        binding.session_id <> session_id
        || binding.connection_id <> connection_id
        || binding.protocol <> protocol
        || binding.directory <> directory
      then None
      else begin
        Hashtbl.remove state.browser_tickets ticket;
        Some binding
      end

let ws_empty status = { Http_server.status; headers = []; body = "" }

let connect_browser_tunnel state ~password request fd =
  if not (Pty_socket.origin_allowed request) then Error (ws_empty 403)
  else if
    request.Http_server.method_ <> "GET"
    || not (Machine_link.is_websocket_upgrade request)
  then Error (ws_empty 400)
  else if Http_server.query_param request "ticket" <> None then
    Error (ws_empty 403)
  else if
    Http_server.header request "x-opencode-browser-ticket" = None
    && password <> None
    && not (Http_server.authorized ?password request)
  then Error (Http_server.unauthorized request)
  else
    let header_or_query header query =
      match Http_server.header request header with
      | Some value -> Some (String.trim value)
      | None ->
          Option.map String.trim (Http_server.query_param request query)
    in
    let ticket =
      Option.map String.trim
        (Http_server.header request "x-opencode-browser-ticket")
    in
    let session_id =
      header_or_query "x-opencode-browser-session" "sessionID"
    in
    let connection_id =
      header_or_query "x-opencode-browser-connection" "connectionID"
    in
    let protocol =
      Option.bind
        (header_or_query "x-opencode-browser-protocol" "protocol")
        int_of_string_opt
    in
    match (ticket, session_id, connection_id, protocol) with
    | Some ticket, Some session_id, Some connection_id, Some 1
      when ticket <> "" && session_id <> "" && connection_id <> "" -> (
        match
          consume_browser_ticket state ~ticket
            ~directory:(ws_directory state request)
            ~session_id ~connection_id ~protocol:1
        with
        | None -> Error (ws_empty 403)
        | Some binding -> (
            match Http_server.header request "sec-websocket-key" with
            | None -> Error (ws_empty 400)
            | Some key ->
                Http_server.write_all fd (Websocket.handshake_response key);
                let conn_ref = ref None in
                let pending = ref [] in
                (* The mux sends from its own threads; the outbound
                   queue is single-writer. *)
                let queue_mutex = Mutex.create () in
                let enqueue frame =
                  Mutex.lock queue_mutex;
                  (match !conn_ref with
                  | Some conn -> Pty_socket.queue conn frame
                  | None -> pending := !pending @ [ frame ]);
                  Mutex.unlock queue_mutex
                in
                let socket =
                  {
                    send_binary =
                      (fun data ->
                        enqueue (Websocket.binary_frame data));
                    close =
                      (fun code reason ->
                        Mutex.lock queue_mutex;
                        (match !conn_ref with
                        | Some conn ->
                            Pty_socket.queue_close conn code reason
                        | None ->
                            pending :=
                              !pending
                              @ [ Websocket.close_frame ~reason code ]);
                        Mutex.unlock queue_mutex);
                    ping =
                      (fun () ->
                        enqueue (Websocket.encode_frame Websocket.Ping ""));
                    buffered_amount =
                      (fun () ->
                        match !conn_ref with
                        | Some conn -> Pty_socket.buffered_amount conn
                        | None ->
                            List.fold_left
                              (fun acc frame -> acc + String.length frame)
                              0 !pending);
                    ready_state =
                      (fun () ->
                        match !conn_ref with
                        | Some conn ->
                            if Pty_socket.is_closed conn then 3 else 1
                        | None -> 1);
                    terminate =
                      (fun () ->
                        match !conn_ref with
                        | Some conn -> Pty_socket.terminate conn
                        | None -> ());
                  }
                in
                let handlers = binding.on_upgrade socket in
                let conn =
                  Pty_socket.make ~fd ~detach:(fun () -> ())
                    ~on_message:handlers.on_binary ~tick:(fun () -> ())
                    ~keepalive:None
                in
                Pty_socket.set_on_binary conn handlers.on_binary;
                Pty_socket.set_on_text conn handlers.on_text;
                Pty_socket.set_on_close conn handlers.on_close;
                Pty_socket.set_on_pong conn handlers.on_pong;
                Mutex.lock queue_mutex;
                conn_ref := Some conn;
                List.iter (Pty_socket.queue conn) !pending;
                pending := [];
                Mutex.unlock queue_mutex;
                Ok conn))
    | _ -> Error (ws_empty 403)

(* mcp.client: origin check, ticket consume when present, server
   auth otherwise, then attach the client-hosted MCP server. The
   handshake runs on its own thread (the serve loop keeps reading
   frames, buffered until the transport starts); a failed attach
   closes 1011 "attach failed" unless the client already left. *)
let connect_mcp_client state ~password request fd =
  (* Order (par170, dual-serve): auth first when no ticket is
     presented, then the name query decode (missing, duplicate,
     RegExp), then origin and ticket checks, then the upgrade. *)
  let ticket = Http_server.query_param request "ticket" in
  let name_error message =
    Error
      (Http_server.json_response ~status:400
         (Json.Object
            [
              ("_tag", Json.String "InvalidRequestError");
              ("message", Json.String message);
              ("kind", Json.String "Query");
            ]))
  in
  (* Bracket keys (name[]=, ticket[foo]=, plain+bracket mixes)
     decode a scalar field as an array/object, same convention
     as pv_validate's q_scalar. Query keys arrive
     percent-decoded, so encoded brackets land here too. *)
  let bracket_key name =
    let prefix = name ^ "[" in
    List.exists
      (fun (key, _) ->
        String.length key > String.length prefix
        && String.sub key 0 (String.length prefix) = prefix
        && key.[String.length key - 1] = ']')
      request.query
  in
  let repeated name =
    List.length (List.filter (fun (n, _) -> n = name) request.query) > 1
  in
  if
    ticket = None
    && password <> None
    && not (Http_server.authorized ?password request)
  then Error (Http_server.unauthorized request)
  else if List.mem_assoc "location" request.query then
    (* McpClientQuery field order: location (object) decodes
       before name/ticket; a bare scalar location= fails
       Expected object, like the generic location layer on the
       non-socket operations. *)
    name_error "Expected object\n  at [\"location\"]"
  else if repeated "name" || bracket_key "name" then
    name_error "Expected string\n  at [\"name\"]"
  else
    match Http_server.query_param request "name" with
    | None -> name_error "Missing key\n  at [\"name\"]"
    | Some name
      when not
             (name <> ""
             && String.for_all
                  (fun c ->
                    (c >= 'a' && c <= 'z')
                    || (c >= 'A' && c <= 'Z')
                    || (c >= '0' && c <= '9') || c = '_' || c = '-')
                  name) ->
        name_error
          "Expected a string matching the RegExp ^[a-zA-Z0-9_-]+$\n  at [\"name\"]"
    | Some name ->
        if repeated "ticket" || bracket_key "ticket" then
          (* ticket is the last McpClientQuery field: its scalar
             decode fails before the origin/ticket gates. *)
          name_error "Expected string\n  at [\"ticket\"]"
        else if not (Pty_socket.origin_allowed request) then
          Error (ws_empty 403)
        else
          let directory = ws_directory state request in
          let ticket_ok =
            match ticket with
            | Some ticket ->
                Pty.Ticket.consume state.tickets
                  {
                    Pty.Ticket.pty_id = None;
                    mcp_client = Some name;
                    directory = Some directory;
                    workspace_id = None;
                  }
                  ticket
            | None -> false
          in
          if ticket <> None && not ticket_ok then Error (ws_empty 403)
          else
      match Http_server.header request "sec-websocket-key" with
      | None -> Error (ws_empty 400)
      | Some key ->
          Http_server.write_all fd (Websocket.handshake_response key);
          let conn_ref = ref None in
          let pending_frames = ref [] in
          let buffered = ref [] in
          let attach_ref = ref None in
          let deliver_ref = ref None in
          let disconnected = ref false in
          let enqueue frame =
            match !conn_ref with
            | Some conn -> Pty_socket.queue conn frame
            | None -> pending_frames := !pending_frames @ [ frame ]
          in
          let stack =
            match Hashtbl.find_opt state.mcp_attached name with
            | Some stack -> stack
            | None ->
                let stack = ref [] in
                Hashtbl.replace state.mcp_attached name stack;
                stack
          in
          let detach () =
            disconnected := true;
            match !attach_ref with
            | Some attach ->
                stack :=
                  List.filter (fun other -> other != attach) !stack;
                attach.Mcp.ended ()
            | None -> ()
          in
          let conn =
            Pty_socket.make ~fd ~detach
              ~on_message:(fun text ->
                match !deliver_ref with
                | Some deliver -> deliver text
                | None -> buffered := !buffered @ [ text ])
              ~tick:(fun () -> ()) ~keepalive:None
          in
          conn_ref := Some conn;
          List.iter (Pty_socket.queue conn) !pending_frames;
          ignore
            (Thread.create
               (fun () ->
                 match
                   Mcp.attach_socket ~directory ~name
                     ~timeout_ms:30_000
                     ~on_transport:(fun deliver _ended ->
                       deliver_ref := Some deliver;
                       let frames = !buffered in
                       buffered := [];
                       List.iter deliver frames)
                     ~send:(fun text ->
                       enqueue (Websocket.text_frame text))
                     ()
                 with
                 | Ok attach ->
                     if !disconnected then attach.Mcp.ended ()
                     else begin
                       attach_ref := Some attach;
                       stack := attach :: !stack
                     end
                 | Error _ ->
                     if not !disconnected then
                       Pty_socket.queue_close conn 1011 "attach failed")
               ());
          Ok conn

(* Attached client MCP tools for [name]: most recent live attach
   serves the name; internal, never listed as a server. *)
let mcp_attached_tools state name =
  match Hashtbl.find_opt state.mcp_attached name with
  | Some ({ contents = attach :: _ }) -> attach.Mcp.client.Mcp.listed_tools
  | _ -> []

let mcp_attached_call state name ~tool ~arguments =
  match Hashtbl.find_opt state.mcp_attached name with
  | Some ({ contents = attach :: _ }) ->
      Mcp.tools_call ~timeout_ms:30_000 attach.Mcp.client ~name:tool
        ~arguments
  | _ -> Error ("MCP server not found: " ^ name)

(* Websocket connect entry for the serve loop. Returns the live
   connection, or the HTTP response to send instead. *)
let socket_connect state ~password request route params fd =
  let pty_id = Option.value (List.assoc_opt "ptyID" params) ~default:"" in
  (* Params decode runs after auth and before the connect
     handler's origin/existence checks: a ptyID without the
     "pty" prefix is a 400 Params error, not a bare 404/403.
     A ticket query stands in for auth here, as in the connect
     handlers. *)
  let params_error =
    let has_ticket = Pty_socket.single_query_param request "ticket" <> None in
    if
      (route.Protocol.operation = "pty.connect"
       || route.Protocol.operation = "experimental.persistentPty.connect")
      && (has_ticket || Http_server.authorized ?password request)
      && not
           (String.length pty_id >= 3 && String.sub pty_id 0 3 = "pty")
    then
      Some
        (Error
           (json ~status:400
              (Json.Object
                 [ ("_tag", Json.String "InvalidRequestError");
                   ( "message",
                     Json.String
                       "Expected a string starting with \"pty\"\n  at \
                        [\"ptyID\"]" );
                   ("kind", Json.String "Params") ])))
    else None
  in
  match params_error with
  | Some error -> Some error
  | None -> (
  match route.Protocol.operation with
  | "pty.connect" ->
      Some
        (let directory = ws_directory state request in
         Pty_socket.connect_pty
           ~registry:(pty_registry_for state directory)
           ~tickets:state.tickets ~password ~directory request pty_id fd)
  | "experimental.persistentPty.connect" ->
      Some
        (Pty_socket.connect_persistent
           ~registry:(persistent_registry state) ~tickets:state.tickets
           ~password request pty_id fd)
  | "experimental.browser.tunnel" ->
      Some (connect_browser_tunnel state ~password request fd)
  | "experimental.mcp.client" ->
      Some (connect_mcp_client state ~password request fd)
  | _ -> None)

(* --- fs / vcs / websearch / rpc / job / skill.file ---
   handlers/{fs,vcs,websearch,rpc,job,skill}.ts over the location
   directory. Location resolution mirrors server/src/location.ts:
   location[directory] query, then x-opencode-directory header, then
   the server default directory. *)

let location_directory state request = requested_directory state request

(* Scratch directories resolve to their scratch-<uuid> project
   before the serve-directory shortcut (core/project.ts
   Project.resolve checks the scratch shape first), so a scratch
   session's projectID, location.get, permission scoping, and
   activation all agree even when the scratch root sits under
   the serve directory. *)
let resolved_project_id state directory =
  match Project_id.scratch_id directory with
  | Some id -> id
  | None ->
      if directory = state.directory && state.project_id <> "" then
        state.project_id
      else Project_id.resolve directory

let activation_project_id state directory =
  match Project_id.scratch_id directory with
  | Some id -> id
  | None ->
      if directory = normalize_directory state.directory
         && state.project_id <> ""
      then state.project_id
      else Project_id.resolve directory

(* Project.resolve persists the resolved project row
   (core/project.ts persist/upsertProject): session create and
   session move resolve their location/destination through it,
   so a moved-to directory lists as a project and a scratch
   row exists but stays invisible (visibleProject). No event:
   resolve publishes project.updated only on unarchive/canonical
   replacement, neither of which a fresh upsert is. *)
let persist_resolved_project state ~id ~directory =
  if id <> "" && id <> "global" then
    match state.db with
    | Some db ->
        ignore
          (Sqlite_store.upsert_project db ~id
             ~worktree:(Project_id.canonical directory)
             ?vcs:
               (if
                  Project_id.scratch_id directory = None
                  && Project_id.git_dir_of directory <> None
                then Some "git"
                else None)
             ())
    | None -> ()

(* worktree.resolved (dual-serve par138): published once per git
   project, ever (durable v1, aggregate = projectID, seq 0),
   when the project is first resolved -- location activation or
   first session creation. directory is the checkout root,
   previous the directory-hash id the project had before git
   resolution. Plain (non-git) directories never resolve.
   Returns the event data when this call is the first. *)
let take_resolved_event state directory =
  match Project_id.git_dir_of directory with
  | None -> None
  | Some (root, _) ->
      let project_id = activation_project_id state directory in
      if Hashtbl.mem state.resolved_projects project_id then None
      else begin
        Hashtbl.replace state.resolved_projects project_id ();
        let already =
          match state.db with
          | None -> false
          | Some db -> (
              match
                Sqlite_store.query db [ "id" ]
                  (Printf.sprintf
                     "FROM event WHERE aggregate_id = %s AND type = \
                      'worktree.resolved' LIMIT 1"
                     (Sqlite_store.sql_text project_id))
              with
              | Ok (_ :: _) -> true
              | _ -> false)
        in
        if already then None
        else
          (* Upstream 2.7: a stored legacy project row (mixed-case
             remote / userless-SCP root commit) is the previous
             ID clients adopt sessions from; otherwise the
             directory-hash ID. *)
          let previous =
            match state.db with
            | None -> None
            | Some db ->
                List.find_opt
                  (fun legacy ->
                    match
                      Sqlite_store.query db [ "id" ]
                        (Printf.sprintf "FROM project WHERE id = %s"
                           (Sqlite_store.sql_text legacy))
                    with
                    | Ok (_ :: _) -> true
                    | _ -> false)
                  (Project_id.legacy_ids directory)
          in
          Some
            (Json.Object
               [
                 ("projectID", Json.String project_id);
                 ("directory", Json.String root);
                 ( "previous",
                   Json.String
                     (Option.value previous
                        ~default:
                          (Project_id.sha1_hex ("directory:" ^ root))) );
               ])
      end

(* project.updated on first location activation in this process
   (dual-serve par138), installed below once the project row
   projection exists. *)
let activation_project_hook : (state -> string -> unit) ref =
  ref (fun _ _ -> ())

(* Activation cascade (dual-serve par157): building a location
   publishes one .updated per registry, data {}, envelope
   location = activated directory, in this order; git locations
   also publish vcs.branch.updated {branch} after model.updated
   (detached HEAD publishes none). Per directory, not per
   project: a subdir activation cascades even when the root is
   already active, and vice versa. The original emits them
   asynchronously as each registry finishes loading; the set
   and order match. *)
let activation_branch directory =
  match Project_id.git_dir_of directory with
  | None -> None
  | Some (_, git_dir) -> (
      match
        (try
           let ic = open_in (Filename.concat git_dir "HEAD") in
           let line = input_line ic in
           close_in ic;
           Some (String.trim line)
         with _ -> None)
      with
      | Some head
        when String.length head > 16
             && String.sub head 0 16 = "ref: refs/heads/" ->
          let branch = String.sub head 16 (String.length head - 16) in
          if branch = "" then None else Some branch
      | _ -> None)

let record_activation_cascade state directory =
  let emit type_ data = record_event_loc state ~location:directory type_ data in
  List.iter
    (fun type_ -> emit type_ (Json.Object []))
    [ "integration.updated"; "provider.updated"; "model.updated" ];
  (match activation_branch directory with
   | Some branch ->
       emit "vcs.branch.updated"
         (Json.Object [ ("branch", Json.String branch) ])
   | None -> ());
  List.iter
    (fun type_ -> emit type_ (Json.Object []))
    [
      "agent.updated";
      "command.updated";
      "skill.updated";
      "artifact.updated";
      "websearch.updated";
      "reference.updated";
      "plugin.updated";
    ]

let record_location ?(events = true) state directory =
  let directory = normalize_directory directory in
  let now = Unix.gettimeofday () *. 1000. in
  let first =
    not
      (List.exists (fun (dir, _, _) -> dir = directory) state.opened_locations)
  in
  if not first then
    state.opened_locations <-
      List.map
        (fun (dir, created, active) ->
          if dir = directory then (dir, created, now) else (dir, created, active))
        state.opened_locations
  else
    state.opened_locations <-
      state.opened_locations @ [ (directory, now, now) ];
  (* ProjectTable.time_active is touched once, on first
     activation in this process (activation_project_hook);
     re-opening an already-activated location does not bump it
     (dual-serve par142: project list order stays). *)
  (* Activation events are gated per project inside the helpers,
     not per directory: subdir activation covers the root, and a
     directory first named by a non-location request still
     activates on its first location-scoped request. *)
  ignore first;
  if events && not (Hashtbl.mem state.activation_seen directory) then begin
    Hashtbl.replace state.activation_seen directory ();
    (match take_resolved_event state directory with
     | Some data -> record_event state "worktree.resolved" data
     | None -> ());
    !activation_project_hook state directory;
    record_activation_cascade state directory
  end

(* location.reload / debug evict (dual-serve par157): only an
   opened location shuts down (location.shutdown, data {},
   envelope location = directory); reload then rebuilds it
   (cascade again, no project.updated / worktree.resolved --
   those gates are per project/process), evict drops it so the
   next activation cascades again. Reloading or evicting a
   location that was never opened is a silent 204. *)
let location_is_open state directory =
  List.exists (fun (dir, _, _) -> dir = directory) state.opened_locations

let reload_location state directory =
  let directory = normalize_directory directory in
  if location_is_open state directory then begin
    record_event_loc state ~location:directory "location.shutdown"
      (Json.Object []);
    Hashtbl.remove state.activation_seen directory;
    record_location state directory
  end

let evict_location state directory =
  let directory = normalize_directory directory in
  if location_is_open state directory then begin
    record_event_loc state ~location:directory "location.shutdown"
      (Json.Object []);
    Hashtbl.remove state.activation_seen directory;
    state.opened_locations <-
      List.filter
        (fun (dir, _, _) -> dir <> directory)
        state.opened_locations
  end

(* debug.location lists activated locations only; the serve
   directory appears once a location-scoped request resolves it
   (dual-serve par127: fresh serve answers []). *)
let opened_locations state = state.opened_locations

let location_data_at directory value =
  json
    (Json.Object
       [
         ("location", Json.Object [ ("directory", Json.String directory) ]);
         ("data", value);
       ])

let normalize_path path =
  let absolute = String.length path > 0 && path.[0] = '/' in
  let parts =
    List.fold_left
      (fun acc part ->
        match part with
        | "" | "." -> acc
        | ".." -> ( match acc with _ :: rest -> rest | [] -> acc)
        | part -> part :: acc)
      [] (String.split_on_char '/' path)
    |> List.rev
  in
  (if absolute then "/" else "") ^ String.concat "/" parts

(* Node path.resolve(directory, path): an absolute path wins, a
   relative directory resolves against the cwd first. *)
let resolve_path directory path =
  if String.length path > 0 && path.[0] = '/' then normalize_path path
  else if String.length directory > 0 && directory.[0] = '/' then
    normalize_path (directory ^ "/" ^ path)
  else normalize_path (Sys.getcwd () ^ "/" ^ directory ^ "/" ^ path)

let path_contains root path =
  let root = normalize_path root in
  path = root
  || (String.length path > String.length root
     && String.sub path 0 (String.length root) = root
     && (root = "/" || path.[String.length root] = '/'))

let relative_path directory path =
  let directory = normalize_path directory in
  if path = directory then "."
  else if path_contains directory path then
    let skip = if directory = "/" then 1 else String.length directory + 1 in
    String.sub path skip (String.length path - skip)
  else
    (* ../ segments back to the common prefix, like path.relative. *)
    let dir_parts =
      List.filter (fun p -> p <> "") (String.split_on_char '/' directory)
    in
    let path_parts =
      List.filter (fun p -> p <> "") (String.split_on_char '/' path)
    in
    let rec common a b =
      match (a, b) with
      | x :: xs, y :: ys when x = y -> common xs ys
      | _ -> (a, b)
    in
    let up, rest = common dir_parts path_parts in
    String.concat "/" (List.map (fun _ -> "..") up @ rest)

let read_file_bytes path =
  try
    let ic = open_in_bin path in
    let buf = Buffer.create 4096 in
    let chunk = Bytes.create 8192 in
    let rec loop () =
      match input ic chunk 0 (Bytes.length chunk) with
      | 0 -> ()
      | n ->
          Buffer.add_subbytes buf chunk 0 n;
          loop ()
    in
    loop ();
    close_in ic;
    Some (Buffer.contents buf)
  with Sys_error _ -> None

let file_not_found path =
  error "FileNotFoundError"
    [ ("path", Json.String path) ]
    ("File not found: " ^ path)

(* server/src/content-headers.ts download/disposition. The
   fallback replaces per UTF-16 code unit (BMP one underscore,
   astral two), filename* is encodeURIComponent with '()*
   additionally escaped, and the mime downgrade regex carries
   a word boundary after the matched type. *)
let content_disposition name =
  if name = "" then "attachment"
  else
    let fallback =
      let buf = Buffer.create (String.length name) in
      let n = String.length name in
      let byte i = Char.code name.[i] in
      let cont i = i < n && byte i land 0xc0 = 0x80 in
      let rec go i =
        if i < n then begin
          let b = byte i in
          if b < 0x80 then begin
            Buffer.add_char buf
              (if b < 0x20 || b > 0x7e || b = 0x22 || b = 0x5c || b = 0x25
               then '_'
               else name.[i]);
            go (i + 1)
          end
          else
            (* decode one UTF-8 sequence; an invalid byte is
               one underscore, as is a BMP character, while an
               astral character is a surrogate pair *)
            let len, cp, min_cp =
              if b land 0xe0 = 0xc0 then (2, b land 0x1f, 0x80)
              else if b land 0xf0 = 0xe0 then (3, b land 0x0f, 0x800)
              else if b land 0xf8 = 0xf0 then (4, b land 0x07, 0x10000)
              else (0, 0, 0)
            in
            let valid =
              len > 0 && i + len <= n
              && List.for_all cont (List.init (len - 1) (fun k -> i + 1 + k))
            in
            if not valid then begin
              Buffer.add_char buf '_';
              go (i + 1)
            end
            else begin
              let cp =
                List.fold_left
                  (fun acc k -> (acc lsl 6) lor (byte (i + k) land 0x3f))
                  cp
                  (List.init (len - 1) (fun k -> k + 1))
              in
              if cp < min_cp || cp > 0x10ffff || (cp >= 0xd800 && cp <= 0xdfff)
              then begin
                Buffer.add_char buf '_';
                go (i + 1)
              end
              else begin
                Buffer.add_string buf (if cp > 0xffff then "__" else "_");
                go (i + len)
              end
            end
        end
      in
      go 0;
      Buffer.contents buf
    in
    let encoded =
      let buf = Buffer.create (String.length name) in
      String.iter
        (fun c ->
          match c with
          | 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '-' | '_' | '.' | '~'
          | '!' ->
              Buffer.add_char buf c
          | c -> Printf.bprintf buf "%%%02X" (Char.code c))
        name;
      Buffer.contents buf
    in
    Printf.sprintf "attachment; filename=\"%s\"; filename*=UTF-8''%s"
      fallback encoded

let download_headers ~path ~mime =
  let lower = String.lowercase_ascii mime in
  let n = String.length lower in
  let word_char c =
    (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c = '_'
  in
  (* regex \b after a match ending at [stop]: the matched type
     ends in a word character, so the next character must be
     absent or non-word *)
  let boundary stop = stop >= n || not (word_char lower.[stop]) in
  let starts_boundary prefix =
    let plen = String.length prefix in
    n >= plen && String.sub lower 0 plen = prefix && boundary plen
  in
  let contains_boundary needle =
    let nlen = String.length needle in
    let rec go i =
      i + nlen <= n
      && ((String.sub lower i nlen = needle && boundary (i + nlen))
          || go (i + 1))
    in
    go 0
  in
  let content_type =
    if
      starts_boundary "text/html" || starts_boundary "text/javascript"
      || starts_boundary "application/javascript"
      || starts_boundary "application/x-javascript"
      || contains_boundary "/xml" || contains_boundary "+xml"
    then "text/plain; charset=utf-8"
    else mime
  in
  [
    ("content-type", content_type);
    ( "content-disposition",
      (* download({mime}) with no path: disposition("") is bare
         "attachment"; Filename.basename "" would give ".". *)
      content_disposition (if path = "" then "" else Filename.basename path)
    );
    ( "content-security-policy",
      "default-src 'none'; img-src 'self'; media-src 'self'; sandbox" );
    ("referrer-policy", "no-referrer");
    ("x-content-type-options", "nosniff");
  ]

let http_date time =
  let tm = Unix.gmtime time in
  let days = [| "Sun"; "Mon"; "Tue"; "Wed"; "Thu"; "Fri"; "Sat" |] in
  let months =
    [|
      "Jan"; "Feb"; "Mar"; "Apr"; "May"; "Jun"; "Jul"; "Aug"; "Sep"; "Oct";
      "Nov"; "Dec";
    |]
  in
  Printf.sprintf "%s, %02d %s %04d %02d:%02d:%02d GMT" days.(tm.tm_wday)
    tm.tm_mday months.(tm.tm_mon) (tm.tm_year + 1900) tm.tm_hour tm.tm_min
    tm.tm_sec

(* range.ts Number(): huge digit strings saturate instead of
   overflowing int_of_string into a 500. *)
let range_int text =
  match int_of_string_opt text with
  | Some n -> n
  | None -> max_int

(* Date.parse for HTTP dates (IMF-fixdate + RFC850 + asctime)
   plus the spec'd ISO 8601 forms Date.parse also accepts
   (par806): a date alone is UTC midnight, a date-time with
   Z or an offset is that instant, a date-time with no offset
   is local time. Fractional seconds keep their value, so an
   ISO form only equals a second-granular last-modified when
   the fraction is zero. *)
let parse_iso_date text =
  let text = Http_server.trim text in
  let n = String.length text in
  let digit i = i < n && text.[i] >= '0' && text.[i] <= '9' in
  let number start len =
    if start + len <= n then
      let rec go i acc =
        if i = start + len then Some acc
        else if digit i then
          go (i + 1) ((acc * 10) + Char.code text.[i] - Char.code '0')
        else None
      in
      go start 0
    else None
  in
  let days_from_civil year month day =
    let year = if month <= 2 then year - 1 else year in
    let era = if year >= 0 then year else year - 399 in
    let era = era / 400 in
    let yoe = year - (era * 400) in
    let mp = (month + 9) mod 12 in
    let doy = ((153 * mp) + 2) / 5 + day - 1 in
    let doe = (yoe * 365) + (yoe / 4) - (yoe / 100) + doy in
    (era * 146097) + doe - 719468
  in
  let valid_date year month day =
    let leap =
      year mod 4 = 0 && (year mod 100 <> 0 || year mod 400 = 0)
    in
    let month_days =
      [| 31; (if leap then 29 else 28); 31; 30; 31; 30; 31; 31; 30; 31; 30; 31 |]
    in
    month >= 1 && month <= 12 && day >= 1 && day <= month_days.(month - 1)
  in
  match (number 0 4, number 5 2, number 8 2) with
  | Some year, Some month, Some day
    when n >= 10 && text.[4] = '-' && text.[7] = '-'
         && valid_date year month day ->
      let day_epoch =
        float_of_int (days_from_civil year month day * 86400)
      in
      if n = 10 then Some day_epoch
      else if text.[10] = 'T' || text.[10] = 't' || text.[10] = ' ' then
        match (number 11 2, number 14 2) with
        | Some hour, Some minute
          when n >= 16 && text.[13] = ':' && hour <= 23 && minute <= 59 ->
            let second, pos =
              if n >= 19 && text.[16] = ':' then
                match number 17 2 with
                | Some second when second <= 59 -> (Some second, 19)
                | _ -> (None, 19)
              else (Some 0, 16)
            in
            (match second with
             | None -> None
             | Some second ->
                 let fraction, pos =
                   if pos < n && (text.[pos] = '.' || text.[pos] = ',')
                   then
                     let rec scan i =
                       if digit i then scan (i + 1) else i
                     in
                     let stop = scan (pos + 1) in
                     if stop = pos + 1 then (None, pos)
                     else
                       ( Some
                           (float_of_string
                              ("0."
                              ^ String.sub text (pos + 1)
                                  (stop - pos - 1))),
                         stop )
                   else (Some 0., pos)
                 in
                 (match fraction with
                  | None -> None
                  | Some fraction ->
                      let local_epoch =
                        day_epoch
                        +. float_of_int
                             ((hour * 3600) + (minute * 60) + second)
                        +. fraction
                      in
                      if pos = n then
                        (* no offset: local time *)
                        let tm =
                          {
                            Unix.tm_sec = second;
                            tm_min = minute;
                            tm_hour = hour;
                            tm_mday = day;
                            tm_mon = month - 1;
                            tm_year = year - 1900;
                            tm_wday = 0;
                            tm_yday = 0;
                            tm_isdst = false;
                          }
                        in
                        let epoch, _ = Unix.mktime tm in
                        Some (epoch +. fraction)
                      else if
                        (text.[pos] = 'Z' || text.[pos] = 'z')
                        && pos + 1 = n
                      then Some local_epoch
                      else if text.[pos] = '+' || text.[pos] = '-' then
                        let sign = if text.[pos] = '-' then -1 else 1 in
                        let offset =
                          match
                            ( number (pos + 1) 2,
                              if pos + 3 < n && text.[pos + 3] = ':'
                              then number (pos + 4) 2
                              else number (pos + 3) 2 )
                          with
                          | Some oh, Some om
                            when oh <= 23 && om <= 59
                                 && (pos + 3 = n
                                    || pos + 5 = n
                                    || (pos + 6 = n
                                       && text.[pos + 3] = ':')) ->
                              Some (sign * ((oh * 3600) + (om * 60)))
                          | Some oh, None
                            when oh <= 23 && pos + 3 = n ->
                              Some (sign * oh * 3600)
                          | _ -> None
                        in
                        Option.map
                          (fun offset ->
                            local_epoch -. float_of_int offset)
                          offset
                      else None))
        | _ -> None
      else None
  | _ -> None

(* Date.parse for the HTTP-date forms (IMF-fixdate, RFC850,
   asctime) plus the ISO forms above (par806/par807). The
   original feeds If-Modified-Since / If-Range straight to
   Date.parse, so this follows the JS engine, not strict
   IMF-fixdate: month and zone names are case-insensitive
   (a month token matches on its first three letters), the
   weekday word and the seconds are optional, two-digit
   years pivot at 49/50, named US zones and numeric offsets
   shift the instant, a missing zone is local time, an
   unknown zone word or extra token is NaN, out-of-range
   day/hour/minute are NaN while in-range overflow days
   normalize (30 Feb -> 2 Mar), 24:00:00 is the next
   midnight, and a seconds field above 59 reads as :00.
   Other Date.parse prose forms (slash dates etc.) are not
   covered. *)
let parse_http_date text =
  let months =
    [
      ("jan", 1); ("feb", 2); ("mar", 3); ("apr", 4); ("may", 5);
      ("jun", 6); ("jul", 7); ("aug", 8); ("sep", 9); ("oct", 10);
      ("nov", 11); ("dec", 12);
    ]
  in
  let is_digit c = c >= '0' && c <= '9' in
  let is_alpha c =
    (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
  in
  let digits_value s =
    if s <> "" && String.for_all is_digit s then int_of_string_opt s
    else None
  in
  let month_of token =
    if String.length token >= 3 && String.for_all is_alpha token then
      List.assoc_opt
        (String.lowercase_ascii (String.sub token 0 3))
        months
    else None
  in
  let year_of token =
    match digits_value token with
    | Some year when String.length token <= 2 ->
        Some (if year <= 49 then 2000 + year else 1900 + year)
    | other -> other
  in
  let day_of token =
    match digits_value token with
    | Some day when day >= 1 && day <= 31 -> Some day
    | _ -> None
  in
  (* (hour, minute, second, fraction) *)
  let time_of token =
    let int_part s =
      match digits_value s with
      | Some value when String.length s <= 2 -> Some value
      | _ -> None
    in
    match String.split_on_char ':' token with
    | [ h; m ] -> (
        match (int_part h, int_part m) with
        | Some hour, Some minute -> Some (hour, minute, 0, 0.)
        | _ -> None)
    | [ h; m; s ] -> (
        let second, fraction =
          match String.split_on_char '.' s with
          | [ sec ] -> (int_part sec, Some 0.)
          | [ sec; frac ] when frac <> "" && String.for_all is_digit frac ->
              let millis =
                String.sub (frac ^ "000") 0 3 |> int_of_string
              in
              (int_part sec, Some (float_of_int millis /. 1000.))
          | _ -> (None, None)
        in
        match (int_part h, int_part m, second, fraction) with
        | Some hour, Some minute, Some second, Some fraction ->
            Some (hour, minute, (if second > 59 then 0 else second), fraction)
        | _ -> None)
    | _ -> None
  in
  (* Zone offset seconds east of UTC; [None] inside [Some]
     means no zone word, i.e. local time. *)
  let offset_of token =
    let upper = String.uppercase_ascii token in
    let named =
      [
        ("EST", -5 * 3600); ("EDT", -4 * 3600); ("CST", -6 * 3600);
        ("CDT", -5 * 3600); ("MST", -7 * 3600); ("MDT", -6 * 3600);
        ("PST", -8 * 3600); ("PDT", -7 * 3600);
      ]
    in
    let numeric s =
      (* [+-]HH, [+-]HHMM, [+-]HH:MM; minutes normalize. *)
      let n = String.length s in
      if n < 3 || (s.[0] <> '+' && s.[0] <> '-') then None
      else
        let sign = if s.[0] = '-' then -1 else 1 in
        let rest = String.sub s 1 (n - 1) in
        let hours_minutes =
          match String.split_on_char ':' rest with
          | [ h ] when String.length h = 2 ->
              Option.map (fun h -> (h, 0)) (digits_value h)
          | [ h ] when String.length h = 4 ->
              Option.bind
                (digits_value (String.sub h 0 2))
                (fun hh ->
                  Option.map
                    (fun mm -> (hh, mm))
                    (digits_value (String.sub h 2 2)))
          | [ h; m ] when String.length h = 2 && String.length m = 2 ->
              Option.bind (digits_value h) (fun hh ->
                  Option.map (fun mm -> (hh, mm)) (digits_value m))
          | _ -> None
        in
        Option.map
          (fun (hh, mm) -> sign * ((hh * 3600) + (mm * 60)))
          hours_minutes
    in
    match List.assoc_opt upper named with
    | Some offset -> Some offset
    | None -> (
        let prefixes = [ "GMT"; "UTC"; "UT"; "Z" ] in
        let rec strip = function
          | [] -> None
          | prefix :: rest ->
              let plen = String.length prefix in
              if
                String.length upper >= plen
                && String.sub upper 0 plen = prefix
              then
                if String.length upper = plen then Some 0
                else numeric (String.sub upper plen (String.length upper - plen))
              else strip rest
        in
        match strip prefixes with
        | Some _ as offset -> offset
        | None -> numeric upper)
  in
  let days_from_civil year month day =
    let year = if month <= 2 then year - 1 else year in
    let era = if year >= 0 then year else year - 399 in
    let era = era / 400 in
    let yoe = year - (era * 400) in
    let mp = (month + 9) mod 12 in
    let doy = ((153 * mp) + 2) / 5 + day - 1 in
    let doe = (yoe * 365) + (yoe / 4) - (yoe / 100) + doy in
    (era * 146097) + doe - 719468
  in
  let epoch ~year ~month ~day ~time ~zone =
    let hour, minute, second, fraction = time in
    if
      minute > 59 || hour > 24
      || (hour = 24 && (minute <> 0 || second <> 0 || fraction <> 0.))
    then None
    else
      let seconds_of_day = (hour * 3600) + (minute * 60) + second in
      match zone with
      | Some offset ->
          (* Overflow days (30 Feb) normalize through the
             day count, like the engine. *)
          let days = days_from_civil year month 1 + (day - 1) in
          Some
            (float_of_int ((days * 86400) + seconds_of_day - offset)
            +. fraction)
      | None ->
          let tm =
            {
              Unix.tm_sec = second;
              tm_min = minute;
              tm_hour = hour;
              tm_mday = day;
              tm_mon = month - 1;
              tm_year = year - 1900;
              tm_wday = 0;
              tm_yday = 0;
              tm_isdst = false;
            }
          in
          let local, _ = Unix.mktime tm in
          Some (local +. fraction)
  in
  (* [zone] is [Some offset] / [None] for local; the outer
     option is parse success. *)
  let finish ~year ~month ~day ~time ~zone_token =
    match (year, month, day, time) with
    | Some year, Some month, Some day, Some time -> (
        match zone_token with
        | None -> epoch ~year ~month ~day ~time ~zone:None
        | Some token -> (
            match offset_of token with
            | Some offset ->
                epoch ~year ~month ~day ~time ~zone:(Some offset)
            | None -> None))
    | _ -> None
  in
  let midnight = (0, 0, 0, 0.) in
  let dashed token =
    match String.split_on_char '-' token with
    | [ day; month; year ] -> Some (day_of day, month_of month, year_of year)
    | _ -> None
  in
  let tokens =
    String.split_on_char ' ' text
    |> List.concat_map (String.split_on_char ',')
    |> List.concat_map (String.split_on_char '\t')
    |> List.filter (fun token -> token <> "")
  in
  let parsed =
    match tokens with
    (* day month year [time [zone]] *)
    | [ day; month; year ] when month_of month <> None && day_of day <> None ->
        finish ~year:(year_of year) ~month:(month_of month)
          ~day:(day_of day) ~time:(Some midnight) ~zone_token:None
    | [ day; month; year; time ]
      when month_of month <> None && day_of day <> None ->
        finish ~year:(year_of year) ~month:(month_of month)
          ~day:(day_of day) ~time:(time_of time) ~zone_token:None
    | [ day; month; year; time; zone ]
      when month_of month <> None && day_of day <> None ->
        finish ~year:(year_of year) ~month:(month_of month)
          ~day:(day_of day) ~time:(time_of time) ~zone_token:(Some zone)
    (* weekday day month year time [zone] *)
    | [ _weekday; day; month; year; time ]
      when month_of month <> None && day_of day <> None ->
        finish ~year:(year_of year) ~month:(month_of month)
          ~day:(day_of day) ~time:(time_of time) ~zone_token:None
    | [ _weekday; day; month; year; time; zone ]
      when month_of month <> None && day_of day <> None ->
        finish ~year:(year_of year) ~month:(month_of month)
          ~day:(day_of day) ~time:(time_of time) ~zone_token:(Some zone)
    (* day-month-year time [zone], optional weekday *)
    | [ date; time ] when dashed date <> None -> (
        match dashed date with
        | Some (day, month, year) ->
            finish ~year ~month ~day ~time:(time_of time) ~zone_token:None
        | None -> None)
    | [ date; time; zone ] when dashed date <> None -> (
        match dashed date with
        | Some (day, month, year) ->
            finish ~year ~month ~day ~time:(time_of time)
              ~zone_token:(Some zone)
        | None -> None)
    | [ _weekday; date; time ] when dashed date <> None -> (
        match dashed date with
        | Some (day, month, year) ->
            finish ~year ~month ~day ~time:(time_of time) ~zone_token:None
        | None -> None)
    | [ _weekday; date; time; zone ] when dashed date <> None -> (
        match dashed date with
        | Some (day, month, year) ->
            finish ~year ~month ~day ~time:(time_of time)
              ~zone_token:(Some zone)
        | None -> None)
    (* asctime: weekday month day time year [zone];
       also weekday month day year time [zone] *)
    | [ _weekday; month; day; time; year ]
      when month_of month <> None && time_of time <> None ->
        finish ~year:(year_of year) ~month:(month_of month)
          ~day:(day_of day) ~time:(time_of time) ~zone_token:None
    | [ _weekday; month; day; time; year; zone ]
      when month_of month <> None && time_of time <> None ->
        finish ~year:(year_of year) ~month:(month_of month)
          ~day:(day_of day) ~time:(time_of time) ~zone_token:(Some zone)
    | [ _weekday; month; day; year; time ]
      when month_of month <> None ->
        finish ~year:(year_of year) ~month:(month_of month)
          ~day:(day_of day) ~time:(time_of time) ~zone_token:None
    | [ _weekday; month; day; year; time; zone ]
      when month_of month <> None ->
        finish ~year:(year_of year) ~month:(month_of month)
          ~day:(day_of day) ~time:(time_of time) ~zone_token:(Some zone)
    (* month day year [time [zone]] *)
    | [ month; day; year ] when month_of month <> None ->
        finish ~year:(year_of year) ~month:(month_of month)
          ~day:(day_of day) ~time:(Some midnight) ~zone_token:None
    | [ month; day; year; time ] when month_of month <> None ->
        finish ~year:(year_of year) ~month:(month_of month)
          ~day:(day_of day) ~time:(time_of time) ~zone_token:None
    | [ month; day; year; time; zone ] when month_of month <> None ->
        finish ~year:(year_of year) ~month:(month_of month)
          ~day:(day_of day) ~time:(time_of time) ~zone_token:(Some zone)
    | _ -> None
  in
  match parsed with Some _ as value -> value | None -> parse_iso_date text

(* handlers/fs.ts serveFile: ETag/Last-Modified validators, 304,
   single-range 206/416 (server/src/range.ts). *)
let serve_file_bytes request ~path ~mime ~mtime body =
  let size = String.length body in
  let etag =
    Printf.sprintf "W/\"%x-%s\"" size
      (match mtime with
      | Some time -> Printf.sprintf "%x" (int_of_float (time *. 1000.))
      | None -> "0")
  in
  let last_modified = Option.map http_date mtime in
  let validators =
    [
      ("cache-control", "private, no-cache, no-transform");
      ("etag", etag);
    ]
    @ (match last_modified with
      | Some value -> [ ("last-modified", value) ]
      | None -> [])
  in
  (* The file success bypasses the compression middleware in the
     original: vary Origin only, never gzip (par175 dual-serve,
     same as skill.file in par152). *)
  let content = download_headers ~path ~mime @ [ ("x-no-compress", "") ] in
  let strip_weak tag =
    let tag = Http_server.trim tag in
    if
      String.length tag >= 2
      && (String.sub tag 0 2 = "W/" || String.sub tag 0 2 = "w/")
    then String.sub tag 2 (String.length tag - 2)
    else tag
  in
  let not_modified =
    match Http_server.header request "if-none-match" with
    | Some value ->
        List.exists
          (fun tag ->
            let tag = Http_server.trim tag in
            tag = "*" || strip_weak tag = strip_weak etag)
          (String.split_on_char ',' value)
    | None -> (
        match
          ( Http_server.header request "if-modified-since", mtime )
        with
        | Some since, Some modified -> (
            match parse_http_date since with
            | Some since_epoch ->
                (* HTTP dates are second-granular *)
                Float.floor modified <= since_epoch
            | None -> false)
        | _ -> false)
  in
  if not_modified then
    { Http_server.status = 304; headers = validators @ content; body = "" }
  else
    (* matchesIfRange (par806): an etag-shaped value (optional
       ws, optional w/, then a quote) only ever compares
       against the etag; anything else is a date and matches
       only on exact equality with the second-granular
       last-modified -- a future date does not match, and a
       quoted date is an etag, never a date. *)
    let if_range_ok =
      match Http_server.header request "if-range" with
      | None -> true
      | Some value ->
          let trimmed = Http_server.trim value in
          let rest =
            if
              String.length trimmed >= 2
              && (trimmed.[0] = 'w' || trimmed.[0] = 'W')
              && trimmed.[1] = '/'
            then String.sub trimmed 2 (String.length trimmed - 2)
            else trimmed
          in
          if rest <> "" && rest.[0] = '"' then
            strip_weak value = strip_weak etag
          else
            match (parse_http_date value, mtime) with
            | Some epoch, Some modified -> epoch = Float.floor modified
            | _ -> false
    in
    let range =
      match
        ( Http_server.header request "x-original-method",
          Http_server.header request "range" )
      with
      | Some "HEAD", _ -> `Whole
      | _, None -> `Whole
      | _, Some _header when not if_range_ok -> `Whole
      | _, Some header -> (
          let header = Http_server.trim header in
          let parse () =
            if
              String.length header < 6
              || String.lowercase_ascii (String.sub header 0 6) <> "bytes="
            then None
            else
              let rest =
                Http_server.trim
                  (String.sub header 6 (String.length header - 6))
              in
              match String.split_on_char '-' rest with
              | [ start; finish ] ->
                  let start = Http_server.trim start in
                  let finish = Http_server.trim finish in
                  let digits s =
                    s = ""
                    || String.for_all
                         (fun c -> c >= '0' && c <= '9')
                         s
                  in
                  if digits start && digits finish then Some (start, finish)
                  else None
              | _ -> None
          in
          match parse () with
          | None | Some ("", "") -> `Whole
          | Some ("", suffix) ->
              let suffix = range_int suffix in
              if suffix = 0 || size = 0 then `Unsatisfiable
              else `Range (max (size - suffix) 0, size - 1)
          | Some (start, finish) ->
              let start = range_int start in
              let finish =
                if finish = "" then size - 1 else range_int finish
              in
              if start > finish || start >= size then `Unsatisfiable
              else `Range (start, min finish (size - 1)))
    in
    match range with
    | `Unsatisfiable ->
        {
          Http_server.status = 416;
          headers =
            [
              ("accept-ranges", "bytes");
              ("cache-control", "private, no-store");
              ("content-range", Printf.sprintf "bytes */%d" size);
            ];
          body = "";
        }
    | `Whole ->
        {
          Http_server.status = 200;
          headers = validators @ content @ [ ("accept-ranges", "bytes") ];
          body;
        }
    | `Range (start, finish) ->
        {
          Http_server.status = 206;
          headers =
            validators @ content
            @ [
                ("accept-ranges", "bytes");
                ( "content-range",
                  Printf.sprintf "bytes %d-%d/%d" start finish size );
              ];
          body = String.sub body start (finish - start + 1);
        }

let machine_file state request ~list =
  if not state.machines_enabled then machine_disabled ()
  else
    let text =
      Option.value (Http_server.query_param request "path") ~default:""
    in
    (* file.read ticket check precedes locating the machine. *)
    let ticket = Http_server.query_param request "ticket" in
    if
      (not list) && Server_auth.required state.auth
      && ticket <> None
      && not
           (Server_auth.verify_file_ticket (Option.get ticket) ~path:text
              state.auth ~now_ms:(now_ms ()))
    then unauthorized "File ticket is invalid, expired or for another path"
    else
      match parse_machine_path text with
      | None ->
          invalid ~field:"path"
            (Printf.sprintf
               "Not a machine path: %s. Write <machine>:/… or \
                <machine>:~/…"
               (Json.to_string (Json.String text)))
      | Some (machine, rest) -> (
          let registry = registry_of state in
          if not (Machine_link.known registry machine) then
            machine_not_found machine
          else
            match Machine_link.connection_of registry machine with
            | None ->
                unavailable machine
                  (Printf.sprintf "machine %s is offline" machine)
            | Some connection ->
                let absolute = resolve_machine_path connection rest in
                if list then
                  match Machine_link.remote_list connection absolute with
                  | Error fs_error ->
                      machine_file_error machine text "Directory" fs_error
                  | Ok items ->
                      let entries =
                        items
                        |> List.filter_map (fun (name, kind) ->
                               if kind = "file" || kind = "directory" then
                                 Some
                                   ( kind,
                                     machine ^ ":"
                                     ^ (if absolute = "/" then "/" ^ name
                                        else absolute ^ "/" ^ name) )
                               else None)
                        |> List.sort (fun (kind_a, path_a) (kind_b, path_b) ->
                               if kind_a = kind_b then
                                 String.compare path_a path_b
                               else if kind_a = "directory" then -1
                               else 1)
                        |> List.map (fun (kind, path) ->
                               Json.Object
                                 [
                                   ("path", Json.String path);
                                   ("type", Json.String kind);
                                 ])
                      in
                      data (Json.Array entries)
                else
                  match Machine_link.remote_read connection absolute with
                  | Error fs_error ->
                      machine_file_error machine text "File" fs_error
                  | Ok (info, bytes) ->
                      (* handlers/machine.ts fileRead: serveFile with
                         ContentHeaders.download({path: name, mime}),
                         mime = FSUtil.mimeType(name), mtime from the
                         probe (mtimeMs > 0), same as fs.read. *)
                      let name = Filename.basename absolute in
                      let mtime_ms =
                        match Json.find "mtimeMs" info with
                        | Some value ->
                            Option.value (Json.as_float value) ~default:0.
                        | None -> 0.
                      in
                      serve_file_bytes request ~path:name
                        ~mime:(Mime.fs_mime_type name)
                        ~mtime:
                          (if mtime_ms > 0. then Some (mtime_ms /. 1000.)
                           else None)
                        bytes)

(* decodeURIComponent: strict percent + UTF-8 validation, '+' stays. *)
let strict_decode_uri s =
  let hex c =
    match c with
    | '0' .. '9' -> Char.code c - Char.code '0'
    | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
    | 'A' .. 'F' -> Char.code c - Char.code 'A' + 10
    | _ -> -1
  in
  let buf = Buffer.create (String.length s) in
  let rec go i =
    if i >= String.length s then Some (Buffer.contents buf)
    else if s.[i] = '%' then
      if i + 2 >= String.length s then None
      else
        let hi = hex s.[i + 1] and lo = hex s.[i + 2] in
        if hi < 0 || lo < 0 then None
        else begin
          Buffer.add_char buf (Char.chr ((hi * 16) + lo));
          go (i + 3)
        end
    else begin
      Buffer.add_char buf s.[i];
      go (i + 1)
    end
  in
  match go 0 with
  | None -> None
  | Some decoded ->
      if String.is_valid_utf_8 decoded then Some decoded else None

(* WHATWG URL pathname normalization on literal segments only:
   '.'/'%2e' dropped, '..' variants pop, backslash is a separator.
   Encoded separators (%2F) are not segments and survive. *)
let url_normalize_pathname path =
  let path = String.map (fun c -> if c = '\\' then '/' else c) path in
  let is_dot seg =
    let l = String.lowercase_ascii seg in
    l = "." || l = "%2e"
  in
  let is_dotdot seg =
    let l = String.lowercase_ascii seg in
    l = ".." || l = "%2e%2e" || l = ".%2e" || l = "%2e."
  in
  let segments = String.split_on_char '/' path in
  let trailing =
    match List.rev segments with
    | last :: _ -> last = "" || is_dot last || is_dotdot last
    | [] -> false
  in
  let stack =
    List.fold_left
      (fun acc seg ->
        if is_dot seg then acc
        else if is_dotdot seg then
          match acc with _ :: rest -> rest | [] -> acc
        else seg :: acc)
      [] segments
    |> List.rev
  in
  let joined = String.concat "/" stack in
  if trailing && joined <> "" && joined.[String.length joined - 1] <> '/'
  then joined ^ "/"
  else joined

let fs_read state request params =
  let directory = location_directory state request in
  (* decodeRequestPath (fs.ts): new URL(url).pathname.slice(13),
     then decodeURIComponent; failure echoes the encoded raw. *)
  let raw =
    (* pathname.slice(13) unconditionally: dot-segment
       normalization can eat into the prefix itself
       (../etc/passwd -> "asswd", .. -> ""). *)
    let path = url_normalize_pathname request.Http_server.path in
    if String.length path <= 13 then ""
    else String.sub path 13 (String.length path - 13)
  in
  let _ = params in
  match strict_decode_uri raw with
  | None ->
      (* The router rejects an undecodable wildcard before the
         handler: bare 404. *)
      { Http_server.status = 404; headers = []; body = "" }
  | Some display ->
      (* Display is the decoded input verbatim; only resolution
         normalizes (path.resolve in filesystem.ts). *)
      if String.contains display '\x00' then file_not_found display
      else
        let absolute = resolve_path directory display in
        if not (path_contains (resolve_path directory ".") absolute) then
          file_not_found display
        else
          let real_root =
            try Unix.realpath directory with Unix.Unix_error _ -> directory
          in
          let real_target =
            try Ok (Unix.realpath absolute)
            with Unix.Unix_error (err, _, _) -> Error err
          in
          match real_target with
          | Error (Unix.ENOENT | Unix.ENOTDIR) -> file_not_found display
          | Error _ -> error "UnknownError" [] "Unknown error"
          | Ok target when not (path_contains real_root target) ->
              file_not_found display
          | Ok target -> (
              match
                (try Ok (Unix.stat target)
                 with Unix.Unix_error (err, _, _) -> Error err)
              with
              | Error (Unix.ENOENT | Unix.ENOTDIR) -> file_not_found display
              | Error _ -> error "UnknownError" [] "Unknown error"
              | Ok stat when stat.Unix.st_kind = Unix.S_REG -> (
                  match read_file_bytes target with
                  | Some body ->
                      serve_file_bytes request ~path:display
                        ~mime:(Mime.fs_mime_type target)
                        ~mtime:
                          (if stat.Unix.st_mtime > 0. then
                             Some stat.Unix.st_mtime
                           else None)
                        body
                  | None -> error "UnknownError" [] "Unknown error")
              | Ok _ -> file_not_found display)

let fs_list state request =
  let directory = location_directory state request in
  let input = Http_server.query_param request "path" in
  (* A NUL in the path makes the original's readdir throw a defect
     (500 UnknownError), not the mapped not-found (par154). *)
  if
    match input with
    | Some path -> String.contains path '\x00'
    | None -> false
  then unknown_defect ()
  else
  let target = resolve_path directory (Option.value input ~default:".") in
  (* No containment: list navigation may leave the location
     (filesystem.ts list). Error shape follows
     environment/local.ts + mapMissing: only ENOENT/ENOTDIR
     and wrong kind (not a directory) map to the 404
     Directory not found; any other I/O failure (EACCES,
     ELOOP, ...) is Environment.Failed and dies as a 500
     UnknownError defect (par792). *)
  let shown = Option.value input ~default:"." in
  let not_found =
    error "FileNotFoundError"
      [ ("path", Json.String shown) ]
      ("Directory not found: " ^ shown)
  in
  let listing =
    match
      (try Ok (Unix.stat target)
       with Unix.Unix_error (err, _, _) -> Error err)
    with
    | Error (Unix.ENOENT | Unix.ENOTDIR) -> `Not_found
    | Error _ -> `Defect
    | Ok stat when stat.Unix.st_kind <> Unix.S_DIR -> `Not_found
    | Ok _ -> (
        match
          (try
             let handle = Unix.opendir target in
             let rec collect acc =
               match
                 (try Some (Unix.readdir handle)
                  with End_of_file -> None)
               with
               | None -> acc
               | Some ("." | "..") -> collect acc
               | Some name -> collect (name :: acc)
             in
             let names = collect [] in
             Unix.closedir handle;
             Ok names
           with Unix.Unix_error (err, _, _) -> Error err)
        with
        | Ok names -> `Names names
        | Error (Unix.ENOENT | Unix.ENOTDIR) -> `Not_found
        | Error _ -> `Defect)
  in
  match listing with
  | `Not_found -> not_found
  | `Defect -> unknown_defect ()
  | `Names names ->
      let names = Array.of_list names in
      (* Entry paths are relative to the location directory,
         resolved absolute first so a relative location ("." or
         "sub") still relativizes (par175 dual-serve). *)
      let base = resolve_path directory "." in
      let entries =
        Array.to_list names
        |> List.filter_map (fun name ->
               let absolute = target ^ "/" ^ name in
               match
                 (try Some (Unix.lstat absolute)
                  with Unix.Unix_error _ -> None)
               with
               | Some stat when stat.Unix.st_kind = Unix.S_DIR ->
                   Some ("directory", relative_path base absolute ^ "/")
               | Some stat when stat.Unix.st_kind = Unix.S_REG ->
                   Some ("file", relative_path base absolute)
               | _ -> None)
        |> List.sort (fun (kind_a, path_a) (kind_b, path_b) ->
               if kind_a = kind_b then Fuzzy.locale_compare path_a path_b
               else if kind_a = "directory" then -1
               else 1)
        |> List.map (fun (kind, path) ->
               Json.Object
                 [ ("path", Json.String path); ("type", Json.String kind) ])
      in
      location_data_at directory (Json.Array entries)

let fs_find state request =
  let directory = location_directory state request in
  let query = Option.value (Http_server.query_param request "query") ~default:"" in
  let kind = Http_server.query_param request "type" in
  let limit =
    Option.value
      (Option.bind (Http_server.query_param request "limit") int_of_string_opt)
      ~default:50
  in
  (* filesystem/search.ts: FFF indexer in VCS locations, ripgrep +
     fuzzysort elsewhere; both over the ignore-aware index. *)
  let ranked =
    Fs_search.find ~directory:(resolve_path directory ".") ~query ~kind ~limit
  in
  location_data_at directory
    (Json.Array
       (List.map
          (fun (entry : Fs_search.entry) ->
            Json.Object
              [
                ("path", Json.String entry.path);
                ("type", Json.String entry.kind);
              ])
          ranked))

let fs_write state request =
  let directory = location_directory state request in
  (* Uint8Array payload: only application/octet-stream is a
     supported content type; anything else is a plain-text 415
     from the HTTP layer before the handler runs. *)
  let content_type =
    Option.value (Http_server.header request "content-type") ~default:""
  in
  let media_type =
    match String.index_opt content_type ';' with
    | Some i -> Http_server.trim (String.sub content_type 0 i)
    | None -> Http_server.trim content_type
  in
  if String.lowercase_ascii media_type <> "application/octet-stream" then
    {
      Http_server.status = 415;
      headers = [ ("content-type", "text/plain") ];
      body = "Unsupported content-type: " ^ content_type;
    }
  else
  match Http_server.query_param request "path" with
  | None -> invalid ~field:"path" "path is required"
  | Some path ->
      let target = resolve_path directory path in
      let rec mkdir_p dir =
        if dir <> "/" && dir <> "." && dir <> "" && not (Sys.file_exists dir)
        then begin
          mkdir_p (Filename.dirname dir);
          try Unix.mkdir dir 0o755 with Unix.Unix_error _ -> ()
        end
      in
      (try
         mkdir_p (Filename.dirname target);
         let oc = open_out_bin target in
         output_string oc request.Http_server.body;
         close_out oc;
         location_data_at directory
           (Json.Object [ ("path", Json.String target) ])
       with Sys_error _ | Unix.Unix_error _ -> unknown_defect ())

(* Watched files: path -> expiry (24h). Change publication joins the
   serve loop event queue through record_event on poll. *)
let watched_files : (string, float * float) Hashtbl.t = Hashtbl.create 16

let fs_watch state request ~watch =
  let directory = location_directory state request in
  match parse_body request with
  | Error response -> response
  | Ok payload -> (
      match string_field payload "path" with
      | None -> invalid ~field:"path" "path is required"
      | Some path ->
          let absolute = resolve_path directory path in
          if watch then
            (* Same confinement as fs.read (handlers/fs.ts runs
               the fs.read probe before watching): NUL and
               lexical escape are 404 FileNotFoundError, and so
               is a realpath escape through a symlink inside
               the location; only ENOENT/ENOTDIR and wrong
               kind map to 404, other I/O failures (ELOOP,
               EACCES) die 500 UnknownError (par792). *)
            if String.contains path '\x00' then file_not_found path
            else if
              not (path_contains (resolve_path directory ".") absolute)
            then file_not_found path
            else
              let real_root =
                try Unix.realpath directory
                with Unix.Unix_error _ -> directory
              in
              match
                (try Ok (Unix.realpath absolute)
                 with Unix.Unix_error (err, _, _) -> Error err)
              with
              | Error (Unix.ENOENT | Unix.ENOTDIR) ->
                  file_not_found path
              | Error _ -> unknown_defect ()
              | Ok target when not (path_contains real_root target) ->
                  file_not_found path
              | Ok target -> (
                  match
                    (try Ok (Unix.stat target)
                     with Unix.Unix_error (err, _, _) -> Error err)
                  with
                  | Error (Unix.ENOENT | Unix.ENOTDIR) ->
                      file_not_found path
                  | Error _ -> unknown_defect ()
                  | Ok stat when stat.Unix.st_kind <> Unix.S_REG ->
                      file_not_found path
                  | Ok stat ->
                      Hashtbl.replace watched_files absolute
                        ( Unix.gettimeofday () +. 86400.,
                          stat.Unix.st_mtime );
                      no_content)
          else begin
            Hashtbl.remove watched_files absolute;
            no_content
          end)

let poll_watched_files state =
  let now = Unix.gettimeofday () in
  let expired = ref [] in
  Hashtbl.iter
    (fun path (expiry, mtime) ->
      if now > expiry then expired := path :: !expired
      else
        match (try Some (Unix.stat path) with Unix.Unix_error _ -> None) with
        | None ->
            record_event state "filesystem.changed"
              (Json.Object
                 [
                   ("file", Json.String path);
                   ("event", Json.String "unlink");
                 ]);
            expired := path :: !expired
        | Some stat when stat.Unix.st_mtime <> mtime ->
            record_event state "filesystem.changed"
              (Json.Object
                 [
                   ("file", Json.String path);
                   ("event", Json.String "change");
                 ]);
            Hashtbl.replace watched_files path (expiry, stat.Unix.st_mtime)
        | Some _ -> ())
    watched_files;
  List.iter (Hashtbl.remove watched_files) !expired

(* --- vcs (handlers/vcs.ts + core/plugin/vcs/git.ts) --- *)

let run_capture_env extra_env argv =
  try
    let out_r, out_w = Unix.pipe ~cloexec:true () in
    let err_r, err_w = Unix.pipe ~cloexec:true () in
    (* Never the caller's stdin (client pipe in the standalone
       server, console in the TUI): a git/hg child or a helper
       it spawns must not read or inherit it. *)
    let devnull =
      Unix.openfile Platform.Process.devnull_path [ Unix.O_RDONLY ] 0
    in
    let pid =
      match
        Platform.Process.create_process_env argv.(0) argv
          (Array.of_list
             (List.filter
                (fun entry ->
                  not
                    (List.exists
                       (fun extra ->
                         match String.index_opt extra '=' with
                         | Some eq ->
                             String.length entry > eq
                             && String.sub entry 0 (eq + 1)
                                = String.sub extra 0 (eq + 1)
                         | None -> false)
                       extra_env))
                (Array.to_list (Unix.environment ()))
             @ extra_env))
          devnull out_w err_w
      with
      | pid -> pid
      | exception exn ->
          Unix.close devnull;
          raise exn
    in
    Unix.close devnull;
    Unix.close out_w;
    Unix.close err_w;
    let read_all fd =
      let buffer = Buffer.create 4096 in
      let chunk = Bytes.create 8192 in
      let rec loop () =
        match Unix.read fd chunk 0 (Bytes.length chunk) with
        | 0 -> ()
        | n ->
            Buffer.add_subbytes buffer chunk 0 n;
            loop ()
      in
      (try loop () with _ -> ());
      Unix.close fd;
      Buffer.contents buffer
    in
    let stderr_ref = ref "" in
    let err_thread =
      Thread.create (fun () -> stderr_ref := read_all err_r) ()
    in
    let stdout = read_all out_r in
    Thread.join err_thread;
    let stderr = !stderr_ref in
    let _, status = Unix.waitpid [] pid in
    let exit_code = match status with Unix.WEXITED code -> code | _ -> 1 in
    (exit_code, stdout, stderr)
  with Unix.Unix_error _ -> (1, "", "")

let run_capture argv = run_capture_env [] argv

let git_cfg =
  [
    "--no-optional-locks";
    "-c";
    "core.fsmonitor=false";
    "-c";
    "core.longpaths=true";
    "-c";
    "core.quotepath=false";
  ]

let git_run directory args =
  run_capture
    (Array.of_list
       (Platform.Git.executable () :: git_cfg @ [ "-C"; directory ] @ args))

let git_text directory args =
  let _, stdout, _ = git_run directory args in
  stdout

let git_lines directory args =
  git_text directory args
  |> String.split_on_char '\n'
  |> List.map String.trim
  |> List.filter (fun line -> line <> "")

let git_is_repo directory =
  Sys.file_exists (directory ^ "/.git")
  || fst (let code, _, _ = git_run directory [ "rev-parse"; "--git-dir" ] in (code, ())) = 0

let git_branch directory =
  let code, stdout, _ =
    git_run directory [ "symbolic-ref"; "--quiet"; "--short"; "HEAD" ]
  in
  if code <> 0 then None
  else
    let name = String.trim stdout in
    if name = "" then None else Some name

let git_default_branch directory =
  let remotes = git_lines directory [ "remote" ] in
  let primary =
    if List.mem "origin" remotes then Some "origin"
    else if List.length remotes = 1 then List.nth_opt remotes 0
    else if List.mem "upstream" remotes then Some "upstream"
    else List.nth_opt remotes 0
  in
  let from_remote =
    Option.bind primary (fun remote ->
        let code, stdout, _ =
          git_run directory
            [ "symbolic-ref"; "refs/remotes/" ^ remote ^ "/HEAD" ]
        in
        if code <> 0 then None
        else
          let ref_ = String.trim stdout in
          let prefix = "refs/remotes/" in
          let ref_ =
            if
              String.length ref_ > String.length prefix
              && String.sub ref_ 0 (String.length prefix) = prefix
            then
              String.sub ref_ (String.length prefix)
                (String.length ref_ - String.length prefix)
            else ref_
          in
          let remote_prefix = remote ^ "/" in
          if
            String.length ref_ > String.length remote_prefix
            && String.sub ref_ 0 (String.length remote_prefix) = remote_prefix
          then
            Some
              ( String.sub ref_ (String.length remote_prefix)
                  (String.length ref_ - String.length remote_prefix),
                ref_ )
          else None)
  in
  match from_remote with
  | Some _ as found -> found
  | None ->
      let list =
        git_lines directory
          [ "for-each-ref"; "--format=%(refname:lstrip=2)"; "refs/heads" ]
      in
      let configured =
        let name =
          String.trim
            (git_text directory [ "config"; "init.defaultBranch" ])
        in
        if name <> "" && List.mem name list then Some (name, "refs/heads/" ^ name) else None
      in
      (match configured with
      | Some _ as found -> found
      | None ->
          if List.mem "main" list then Some ("main", "refs/heads/main")
          else if List.mem "master" list then
            Some ("master", "refs/heads/master")
          else None)

let vcs_kind directory =
  (* nearest ancestor marker wins (project.ts resolve) *)
  let rec up dir =
    if Sys.file_exists (dir ^ "/.git") then Some "git"
    else if Sys.file_exists (dir ^ "/.hg") then Some "hg"
    else
      let parent = Filename.dirname dir in
      if parent = dir then None else up parent
  in
  match up directory with
  | Some _ as found -> found
  | None -> if git_is_repo directory then Some "git" else None

let git_toplevel directory =
  let code, stdout, _ =
    git_run directory [ "rev-parse"; "--show-toplevel" ]
  in
  if code = 0 then
    let top = String.trim stdout in
    if top = "" then directory else top
  else directory

(* git.ts statUntracked: numstat against /dev/null from the worktree
   root; folders and binary files count zero *)
let vcs_untracked_stat ~top file =
  if String.length file > 0 && file.[String.length file - 1] = '/' then (0, 0)
  else
    let _, stdout, _ =
      git_run top
        [ "diff"; "--no-index"; "--numstat"; "--"; "/dev/null"; file ]
    in
    match String.split_on_char '\t' stdout with
    | additions :: deletions :: _ ->
        let count value =
          if value = "-" then 0
          else Option.value (int_of_string_opt (String.trim value)) ~default:0
        in
        (count additions, count deletions)
    | _ -> (0, 0)

(* vcs/patch.ts emptyPatch: jsdiff formatPatch of an empty
   structuredPatch. *)
let empty_patch file =
  Printf.sprintf "Index: %s\n%s\n--- %s\t\n+++ %s\t\n" file
    (String.make 67 '=') file file

(* --- hg adapter (core/plugin/vcs/hg.ts) --- *)

let hg_root directory =
  let rec up dir =
    if Sys.file_exists (dir ^ "/.hg") then dir
    else
      let parent = Filename.dirname dir in
      if parent = dir then directory else up parent
  in
  up directory

(* Original runs hg from the worktree root with HGPLAIN=1 and
   stdin ignored; --cwd is hg's own spelling of that cwd. *)
let hg_run root args =
  run_capture_env [ "HGPLAIN=1" ]
    (Array.of_list ("hg" :: "--cwd" :: root :: args))

let hg_branch root =
  let code, stdout, _ = hg_run root [ "branch" ] in
  if code <> 0 then None
  else
    let name = String.trim stdout in
    if name = "" then None else Some name

let hg_kind code =
  if code = "A" || code = "?" then "added"
  else if code = "R" || code = "!" then "deleted"
  else "modified"

(* vcs/patch.ts countPatch. *)
let count_patch patch =
  List.fold_left
    (fun (additions, deletions) line ->
      if
        String.length line > 0 && line.[0] = '+'
        && not (String.length line >= 3 && String.sub line 0 3 = "+++")
      then (additions + 1, deletions)
      else if
        String.length line > 0 && line.[0] = '-'
        && not (String.length line >= 3 && String.sub line 0 3 = "---")
      then (additions, deletions + 1)
      else (additions, deletions))
    (0, 0)
    (String.split_on_char '\n' patch)

(* vcs/patch.ts addPatch/deletePatch: jsdiff structuredPatch with
   context 0, formatPatch header and one hunk. *)
let synth_patch ~add file content =
  if content = "" then empty_patch file
  else
    let lines = String.split_on_char '\n' content in
    let lines =
      if content.[String.length content - 1] = '\n' then
        match List.rev lines with _ :: rest -> List.rev rest | [] -> []
      else lines
    in
    let count = List.length lines in
    let header =
      if add then Printf.sprintf "@@ -0,0 +1,%d @@\n" count
      else Printf.sprintf "@@ -1,%d +0,0 @@\n" count
    in
    let prefix = if add then "+" else "-" in
    empty_patch file ^ header
    ^ String.concat "" (List.map (fun line -> prefix ^ line ^ "\n") lines)

(* vcs/patch.ts chunksByFile over hg diff --git output, dropping
   a trailing partial chunk when the output was truncated at
   MAX_TOTAL_PATCH_BYTES. *)
let hg_chunks_by_file text truncated =
  let starts = ref [] in
  let n = String.length text in
  let marker = "diff --git " in
  let m = String.length marker in
  for i = 0 to n - m do
    if
      String.sub text i m = marker && (i = 0 || text.[i - 1] = '\n')
    then starts := i :: !starts
  done;
  let starts = List.rev !starts in
  let chunks =
    List.mapi
      (fun index start ->
        let stop =
          match List.nth_opt starts (index + 1) with
          | Some next -> next
          | None -> n
        in
        String.sub text start (stop - start))
      starts
  in
  let chunks =
    if truncated then
      match List.rev chunks with _ :: rest -> List.rev rest | [] -> []
    else chunks
  in
  let parse_path_token value =
    if String.length value > 0 && value.[0] = '"' then
      let buffer = Buffer.create 32 in
      let rec go i =
        if i < String.length value then
          match value.[i] with
          | '"' -> ()
          | '\\' when i + 1 < String.length value ->
              Buffer.add_char buffer
                (match value.[i + 1] with
                 | 't' -> '\t'
                 | 'n' -> '\n'
                 | 'r' -> '\r'
                 | c -> c);
              go (i + 2)
          | c ->
              Buffer.add_char buffer c;
              go (i + 1)
      in
      go 1;
      Buffer.contents buffer
    else
      match String.index_opt value '\t' with
      | Some tab -> String.sub value 0 tab
      | None -> value
  in
  let file_from_path value =
    match value with
    | None -> None
    | Some value ->
        if value = "/dev/null" then None
        else
          let file = parse_path_token value in
          if
            String.length file > 2
            && (String.sub file 0 2 = "a/" || String.sub file 0 2 = "b/")
          then Some (String.sub file 2 (String.length file - 2))
          else Some file
  in
  let line_value chunk prefix =
    String.split_on_char '\n' chunk
    |> List.find_map (fun line ->
           if
             String.length line > String.length prefix
             && String.sub line 0 (String.length prefix) = prefix
           then
             Some
               (String.sub line (String.length prefix)
                  (String.length line - String.length prefix))
           else None)
  in
  let table = Hashtbl.create 64 in
  List.iter
    (fun chunk ->
      let file =
        match file_from_path (line_value chunk "+++ ") with
        | Some _ as found -> found
        | None -> (
            match file_from_path (line_value chunk "--- ") with
            | Some _ as found -> found
            | None -> (
                match line_value chunk "diff --git " with
                | None -> None
                | Some header -> (
                    (* fileFromGitHeader: the b/ side after " b/". *)
                    let rec find i =
                      if i + 3 > String.length header then None
                      else if String.sub header i 3 = " b/" then
                        file_from_path
                          (Some
                             (String.sub header (i + 1)
                                (String.length header - i - 1)))
                      else find (i + 1)
                    in
                    find 0)))
      in
      match file with
      | None -> ()
      | Some file ->
          let previous =
            Option.value (Hashtbl.find_opt table file) ~default:""
          in
          Hashtbl.replace table file (previous ^ chunk))
    chunks;
  table

(* hg.ts diffAgainst: status names + one hg diff --git batch,
   ?/! patches synthesized, rows sorted by file. Returns
   (file, patch, additions, deletions, status) rows. *)
let hg_diff_rows ~root ~scope ~rev ~context =
  let status_code, status_text, _ =
    hg_run root
      ([ "status"; "-0" ]
       @ (match rev with Some rev -> [ "--rev"; rev ] | None -> [])
       @ [ scope ])
  in
  let items =
    if status_code <> 0 then []
    else
      String.split_on_char '\x00' status_text
      |> List.filter (fun entry -> entry <> "")
      |> List.filter_map (fun entry ->
             if String.length entry < 3 then None
             else
               let code = String.sub entry 0 1 in
               let file = String.sub entry 2 (String.length entry - 2) in
               if file = "" then None else Some (file, code))
  in
  let diff_code, diff_text, _ =
    hg_run root
      ([ "diff"; "--git"; "--unified"; string_of_int context ]
       @ (match rev with Some rev -> [ "-r"; rev ] | None -> [])
       @ [ scope ])
  in
  let max_total = 10_000_000 in
  let diff_text, truncated =
    if diff_code <> 0 then ("", false)
    else if String.length diff_text > max_total then
      (String.sub diff_text 0 max_total, true)
    else (diff_text, false)
  in
  let chunks = hg_chunks_by_file diff_text truncated in
  items
  |> List.sort (fun (a, _) (b, _) -> String.compare a b)
  |> List.map (fun (file, code) ->
         let patch =
           match Hashtbl.find_opt chunks file with
           | Some chunk -> chunk
           | None ->
               if code = "?" then
                 match read_file_bytes (root ^ "/" ^ file) with
                 | Some content when String.length content <= max_total ->
                     synth_patch ~add:true file content
                 | _ -> empty_patch file
               else if code = "!" then
                 let cat_code, content, _ =
                   hg_run root
                     [ "cat"; "-r"; Option.value rev ~default:"."; "--"; file ]
                 in
                 if cat_code = 0 && String.length content <= max_total then
                   synth_patch ~add:false file content
                 else empty_patch file
               else empty_patch file
         in
         let additions, deletions = count_patch patch in
         (file, patch, additions, deletions, hg_kind code))

let hg_scope root directory =
  relative_path (normalize_path root) (normalize_path directory)

let vcs_info state request =
  let directory = location_directory state request in
  let provider = vcs_kind directory in
  let branch_fields =
    match provider with
    | Some "git" ->
        (match git_branch directory with
        | Some current -> [ ("current", Json.String current) ]
        | None -> [])
        @ (match git_default_branch directory with
          | Some (name, _) -> [ ("default", Json.String name) ]
          | None -> [])
    | Some "hg" ->
        (* hg.ts info: current from hg branch, default always
           "default", even when hg itself fails. *)
        (match hg_branch (hg_root directory) with
         | Some current -> [ ("current", Json.String current) ]
         | None -> [])
        @ [ ("default", Json.String "default") ]
    | _ -> []
  in
  location_data_at directory
    (Json.Object
       ((match provider with
        | Some provider -> [ ("provider", Json.String provider) ]
        | None -> [])
       @ [ ("branch", Json.Object branch_fields) ]))

let vcs_branches state request =
  let directory = location_directory state request in
  let search =
    Option.map
      (fun s -> String.lowercase_ascii (String.trim s))
      (Http_server.query_param request "search")
  in
  (* Original handlers/vcs.ts vcs.branch.list passes
     Math.min(ctx.query.limit ?? 50, 100): omitted limit defaults
     to 50, anything above 100 clamps to 100. *)
  let limit =
    min
      (Option.value
         (Option.bind (Http_server.query_param request "limit")
            int_of_string_opt)
         ~default:50)
      100
  in
  let branches =
    match vcs_kind directory with
    | Some "git" ->
        git_lines directory
          [
            "for-each-ref";
            "--sort=refname";
            "--sort=-committerdate";
            "--format=%(refname:lstrip=2)%00%(symref)";
            "refs/heads";
            "refs/remotes";
          ]
        |> List.filter_map (fun line ->
               match String.index_opt line '\x00' with
               | None -> None
               | Some sep ->
                   let name = String.sub line 0 sep in
                   let symref =
                     String.sub line (sep + 1) (String.length line - sep - 1)
                   in
                   if name = "" || symref <> "" then None
                   else if
                     match search with
                     | None | Some "" -> false
                     | Some needle ->
                         let haystack = String.lowercase_ascii name in
                         let rec go i =
                           i + String.length needle <= String.length haystack
                           && (String.sub haystack i (String.length needle)
                               = needle
                              || go (i + 1))
                         in
                         not (go 0)
                   then None
                   else Some name)
    (* Original plugin/vcs/hg.ts branches returns [] unconditionally. *)
    | Some "hg" -> []
    | _ -> []
  in
  let branches = List.filteri (fun i _ -> i < limit) branches in
  location_data_at directory
    (Json.Array (List.map (fun name -> Json.String name) branches))

let nuls text =
  String.split_on_char '\x00' text |> List.filter (fun item -> item <> "")

let vcs_kind_of_code code =
  let contains c = String.contains code c in
  if code = "??" then "added"
  else if contains 'U' then "modified"
  else if contains 'A' && not (contains 'D') then "added"
  else if contains 'D' && not (contains 'A') then "deleted"
  else "modified"

let numstat_map text =
  List.filter_map
    (fun item ->
      match String.split_on_char '\t' item with
      | additions :: deletions :: rest when rest <> [] ->
          let file = String.concat "\t" rest in
          if file = "" then None
          else
            let count value =
              if value = "-" then 0
              else Option.value (int_of_string_opt value) ~default:0
            in
            Some (file, (count additions, count deletions))
      | _ -> None)
    (nuls text)

let count_lines path =
  match read_file_bytes path with
  | None -> 0
  | Some body ->
      if body = "" then 0
      else
        let lines = String.split_on_char '\n' body in
        let count = List.length lines in
        if body.[String.length body - 1] = '\n' then count - 1 else count

let vcs_status state request =
  let directory = location_directory state request in
  let rows =
    match vcs_kind directory with
    | Some "git" ->
        let has_head =
          let code, _, _ =
            git_run directory [ "rev-parse"; "--verify"; "HEAD" ]
          in
          code = 0
        in
        let items =
          nuls
            (git_text directory
               [
                 "--no-optional-locks";
                 "status";
                 "--porcelain=v1";
                 "--untracked-files=all";
                 "--no-renames";
                 "-z";
                 "--";
                 ".";
               ])
          |> List.filter_map (fun item ->
                 if String.length item < 4 then None
                 else
                   let code = String.sub item 0 2 in
                   let file =
                     String.sub item 3 (String.length item - 3)
                   in
                   if file = "" then None
                   else Some (file, vcs_kind_of_code code))
          |> List.sort (fun (a, _) (b, _) -> String.compare a b)
        in
        let stats =
          if has_head then
            numstat_map
              (git_text directory
                 [
                   "diff";
                   "--no-ext-diff";
                   "--no-renames";
                   "--numstat";
                   "-z";
                   "HEAD";
                   "--";
                   ".";
                 ])
          else []
        in
        let stats_by_file = Hashtbl.create 64 in
        List.iter
          (fun (file, pair) -> Hashtbl.replace stats_by_file file pair)
          stats;
        (* bounded untracked stat spawns: one git numstat per
           added file held the request for minutes at 10k+
           untracked; past the budget rows report 0/0 like the
           capped-patch fallback in vcs_diff *)
        let top = git_toplevel directory in
        let stat_deadline = Unix.gettimeofday () +. 2. in
        let stat_spawns = ref 0 in
        List.map
          (fun (file, status) ->
            let additions, deletions =
              match Hashtbl.find_opt stats_by_file file with
              | Some pair -> pair
              | None ->
                  if
                    status = "added" && !stat_spawns < 512
                    && Unix.gettimeofday () <= stat_deadline
                  then begin
                    incr stat_spawns;
                    vcs_untracked_stat ~top file
                  end
                  else (0, 0)
            in
            Json.Object
              [
                ("file", Json.String file);
                ("additions", Json.Number (string_of_int additions));
                ("deletions", Json.Number (string_of_int deletions));
                ("status", Json.String status);
              ])
          items
    | Some "hg" ->
        (* hg.ts status: diffAgainst(undefined, {context:0})
           mapped to FileStatus rows. *)
        let root = hg_root directory in
        hg_diff_rows ~root ~scope:(hg_scope root directory) ~rev:None
          ~context:0
        |> List.map (fun (file, _patch, additions, deletions, status) ->
               Json.Object
                 [
                   ("file", Json.String file);
                   ("additions", Json.Number (string_of_int additions));
                   ("deletions", Json.Number (string_of_int deletions));
                   ("status", Json.String status);
                 ])
    | _ -> []
  in
  location_data_at directory (Json.Array rows)

let vcs_diff state request =
  let directory = location_directory state request in
  let mode = Http_server.query_param request "mode" in
  match mode with
  | Some ("working" | "branch" | "committed" as mode) -> (
      match vcs_kind directory with
      | Some "git" ->
          (* vcs/patch.ts PATCH_CONTEXT_LINES: effectively full file *)
          let context =
            Option.value
              (Option.bind (Http_server.query_param request "context")
                 int_of_string_opt)
              ~default:1_000_000
          in
          let untracked = Http_server.query_param request "untracked" in
          let has_head =
            let code, _, _ =
              git_run directory [ "rev-parse"; "--verify"; "HEAD" ]
            in
            code = 0
          in
          let status_items () =
            let mode_arg =
              match untracked with
              | Some "folders" -> "--untracked-files=normal"
              | _ -> "--untracked-files=all"
            in
            nuls
              (git_text directory
                 [
                   "--no-optional-locks";
                   "status";
                   "--porcelain=v1";
                   mode_arg;
                   "--no-renames";
                   "-z";
                   "--";
                   ".";
                 ])
            |> List.filter_map (fun item ->
                   if String.length item < 4 then None
                   else
                     let code = String.sub item 0 2 in
                     let file =
                       String.sub item 3 (String.length item - 3)
                     in
                     if file = "" then None
                     else Some (file, vcs_kind_of_code code, code))
          in
          (* rows: sorted by file, total patch budget 10MB, capped
             rows fall back to the empty patch (vcs.ts + git.ts) *)
          let rows_of ~ref_ ~target items stats =
            let top = git_toplevel directory in
            let total = ref 0 in
            let capped = ref false in
            let stats_by_file = Hashtbl.create 64 in
            List.iter
              (fun (file, pair) -> Hashtbl.replace stats_by_file file pair)
              stats;
            (* spawn budget beside the 10MB patch budget: the
               per-file stat/patch spawns continued past the cap
               (stat) or up to it one huge file at a time, holding
               the request for minutes at 10k+ untracked *)
            let deadline = Unix.gettimeofday () +. 2. in
            let spawns = ref 0 in
            let spawn_allowed () =
              !spawns < 512 && Unix.gettimeofday () <= deadline
            in
            items
            |> List.sort (fun (a, _, _) (b, _, _) -> String.compare a b)
            |> List.map (fun (file, status, code) ->
                   let additions, deletions =
                     match Hashtbl.find_opt stats_by_file file with
                     | Some pair -> pair
                     | None ->
                         if
                           status = "added" && target = []
                           && spawn_allowed ()
                         then begin
                           incr spawns;
                           vcs_untracked_stat ~top file
                         end
                         else (0, 0)
                   in
                   let patch =
                     if !capped || not (spawn_allowed ()) then
                       empty_patch file
                     else begin
                       incr spawns;
                       let text =
                         if code = "??" || ref_ = None then
                           if
                             String.length file > 0
                             && file.[String.length file - 1] = '/'
                           then ""
                           else
                             git_text top
                               [
                                 "diff";
                                 "--no-index";
                                 "--patch";
                                 "--no-ext-diff";
                                 "--no-renames";
                                 Printf.sprintf "--unified=%d" context;
                                 "--";
                                 "/dev/null";
                                 file;
                               ]
                         else
                           git_text top
                             ([
                                "diff";
                                "--patch";
                                "--no-ext-diff";
                                "--no-renames";
                                Printf.sprintf "--unified=%d" context;
                                Option.get ref_;
                              ]
                             @ target
                             @ [ "--"; ":(literal)" ^ file ])
                       in
                       if text = "" then empty_patch file
                       else if !total + String.length text > 10_000_000 then begin
                         capped := true;
                         empty_patch file
                       end
                       else begin
                         total := !total + String.length text;
                         if !total >= 10_000_000 then capped := true;
                         text
                       end
                     end
                   in
                   Json.Object
                     [
                       ("file", Json.String file);
                       ("patch", Json.String patch);
                       ("additions", Json.Number (string_of_int additions));
                       ("deletions", Json.Number (string_of_int deletions));
                       ("status", Json.String status);
                     ])
          in
          let diff_against ref_ target =
            let code, stdout, _ =
              git_run directory
                ([
                   "diff";
                   "--no-ext-diff";
                   "--no-renames";
                   "--name-status";
                   "-z";
                   ref_;
                 ]
                @ target @ [ "--"; "." ])
            in
            if code <> 0 then
              unavailable "vcs" "Unable to list Git changes"
            else
              let parts = nuls stdout in
              let rec pairs acc = function
                | code :: file :: rest ->
                    pairs ((file, vcs_kind_of_code code, code) :: acc) rest
                | _ -> List.rev acc
              in
              let items = pairs [] parts in
              let stats =
                numstat_map
                  (git_text directory
                     ([
                        "diff";
                        "--no-ext-diff";
                        "--no-renames";
                        "--numstat";
                        "-z";
                        ref_;
                      ]
                     @ target @ [ "--"; "." ]))
              in
              let extra =
                if target <> [] then []
                else
                  let known = Hashtbl.create 64 in
                  List.iter
                    (fun (file, _, _) -> Hashtbl.replace known file ())
                    items;
                  status_items ()
                  |> List.filter (fun (_, _, code) -> code = "??")
                  |> List.filter (fun (file, _, _) ->
                         not (Hashtbl.mem known file))
              in
              location_data_at directory
                (Json.Array
                   (rows_of ~ref_:(Some ref_) ~target (items @ extra)
                      stats))
          in
          if mode = "working" then
            if has_head then diff_against "HEAD" []
            else
              location_data_at directory
                (Json.Array
                   (rows_of ~ref_:None ~target:[] (status_items ()) []))
          else if not has_head then
            if mode = "committed" then
              location_data_at directory (Json.Array [])
            else
              location_data_at directory
                (Json.Array
                   (rows_of ~ref_:None ~target:[] (status_items ()) []))
          else
            let base =
              match Http_server.query_param request "base" with
              | Some base -> Some base
              | None -> Option.map snd (git_default_branch directory)
            in
            (match base with
            | None -> unavailable "vcs" "No review base available"
            | Some base -> (
                let code, stdout, _ =
                  git_run directory
                    [
                      "rev-parse";
                      "--verify";
                      "--end-of-options";
                      base ^ "^{commit}";
                    ]
                in
                if code <> 0 then
                  unavailable "vcs"
                    ("No merge base available for " ^ base)
                else
                  let resolved = String.trim stdout in
                  let code, stdout, _ =
                    git_run directory [ "merge-base"; resolved; "HEAD" ]
                  in
                  if code <> 0 then
                    unavailable "vcs"
                      ("No merge base available for " ^ base)
                  else
                    diff_against (String.trim stdout)
                      (if mode = "committed" then [ "HEAD" ] else [])))
      | Some "hg" ->
          (* hg.ts diff: working ignores an explicit base;
             committed or branch+base is a DiffError (503 via
             handlers/vcs.ts); branch on default or without an
             ancestor is [], otherwise diff against
             ancestor(., default). Untracked is ignored. *)
          let root = hg_root directory in
          let scope = hg_scope root directory in
          let context =
            Option.value
              (Option.bind (Http_server.query_param request "context")
                 int_of_string_opt)
              ~default:1_000_000
          in
          let rows rev =
            let total = ref 0 in
            hg_diff_rows ~root ~scope ~rev ~context
            |> List.map (fun (file, patch, additions, deletions, status) ->
                   (* core/vcs.ts diff: cumulative patch budget,
                      over-budget rows fall back to emptyPatch. *)
                   let patch =
                     if !total + String.length patch > 10_000_000 then
                       empty_patch file
                     else begin
                       total := !total + String.length patch;
                       patch
                     end
                   in
                   Json.Object
                     [
                       ("file", Json.String file);
                       ("patch", Json.String patch);
                       ("additions", Json.Number (string_of_int additions));
                       ("deletions", Json.Number (string_of_int deletions));
                       ("status", Json.String status);
                     ])
          in
          if mode = "working" then
            location_data_at directory (Json.Array (rows None))
          else if
            mode = "committed"
            || Http_server.query_param request "base" <> None
          then
            unavailable "vcs"
              "The Mercurial provider does not support committed reviews \
               or explicit bases"
          else
            (match hg_branch root with
             | None | Some "default" ->
                 location_data_at directory (Json.Array [])
             | Some _ -> (
                 let code, stdout, _ =
                   hg_run root
                     [ "log"; "-r"; "ancestor(., default)"; "-T"; "{node}" ]
                 in
                 let ancestor = String.trim stdout in
                 if code <> 0 || ancestor = "" then
                   location_data_at directory (Json.Array [])
                 else
                   location_data_at directory
                     (Json.Array (rows (Some ancestor)))))
      | _ -> location_data_at directory (Json.Array []))
  | _ -> invalid ~field:"mode" "mode is required"

let vcs_base state request =
  let directory = location_directory state request in
  match vcs_kind directory with
  | Some "git" ->
      let has_head =
        let code, _, _ = git_run directory [ "rev-parse"; "--verify"; "HEAD" ] in
        code = 0
      in
      if not has_head then location_data_at directory Json.Null
      else
        (match git_branch directory with
        | None -> unavailable "vcs" "Choose a review base"
        | Some current ->
            let history =
              git_lines directory
                [
                  "reflog";
                  "show";
                  "--max-count=256";
                  "--format=%H%x00%gs";
                  "refs/heads/" ^ current;
                ]
              |> List.filter_map (fun line ->
                     match String.index_opt line '\x00' with
                     | Some sep ->
                         Some
                           ( String.sub line 0 sep,
                             String.sub line (sep + 1)
                               (String.length line - sep - 1) )
                     | None -> None)
            in
            let renamed =
              List.exists
                (fun (_, message) ->
                  String.length message >= 17
                  && String.sub message 0 17 = "Branch: renamed ")
                history
            in
            let creation =
              if renamed then None
              else
                List.find_opt
                  (fun (_, message) ->
                    String.length message >= 20
                    && String.sub message 0 20 = "branch: Created from ")
                  history
            in
            let from_reflog =
              Option.bind creation (fun (commit, message) ->
                  let origin =
                    String.sub message 20 (String.length message - 20)
                  in
                  if
                    origin = "HEAD"
                    || (String.length origin > 5
                       && String.sub origin (String.length origin - 5) 5
                          = "/HEAD")
                    || String.exists
                         (fun c -> List.mem c [ '~'; '^'; ':'; '@'; '{'; '}'; ' ' ])
                         origin
                  then None
                  else
                    let ref_ =
                      String.trim
                        (git_text directory
                           [
                             "rev-parse";
                             "--symbolic-full-name";
                             "--verify";
                             "--end-of-options";
                             origin;
                           ])
                    in
                    let valid_ref =
                      (String.length ref_ > 11
                      && String.sub ref_ 0 11 = "refs/heads/")
                      || (String.length ref_ > 13
                         && String.sub ref_ 0 13 = "refs/remotes/")
                    in
                    if not valid_ref then None
                    else
                      let name =
                        if String.sub ref_ 0 11 = "refs/heads/" then
                          String.sub ref_ 11 (String.length ref_ - 11)
                        else
                          let rest =
                            String.sub ref_ 13 (String.length ref_ - 13)
                          in
                          match String.index_opt rest '/' with
                          | Some i ->
                              String.sub rest (i + 1)
                                (String.length rest - i - 1)
                          | None -> rest
                      in
                      let ancestor ref_ =
                        let code, _, _ =
                          git_run directory
                            [ "merge-base"; "--is-ancestor"; commit; ref_ ]
                        in
                        code = 0
                      in
                      if
                        name <> current && ancestor "HEAD" && ancestor ref_
                      then Some (name, ref_, "reflog")
                      else None)
            in
            (match from_reflog with
            | Some (name, ref_, source) ->
                location_data_at directory
                  (Json.Object
                     [
                       ("name", Json.String name);
                       ("ref", Json.String ref_);
                       ("source", Json.String source);
                     ])
            | None -> (
                match git_default_branch directory with
                | Some (name, ref_) when current = name ->
                    let code, _, _ =
                      git_run directory
                        [
                          "rev-parse";
                          "--verify";
                          "--end-of-options";
                          ref_ ^ "^{commit}";
                        ]
                    in
                    if code <> 0 then
                      unavailable "vcs"
                        "The default review base is unavailable"
                    else
                      location_data_at directory
                        (Json.Object
                           [
                             ("name", Json.String name);
                             ("ref", Json.String ref_);
                             ("source", Json.String "default");
                           ])
                | _ -> unavailable "vcs" "Choose a review base")))
  | _ -> location_data_at directory Json.Null

let vcs_init state request =
  let directory = location_directory state request in
  let provider =
    Option.value (Http_server.query_param request "provider") ~default:"git"
  in
  if not (Sys.file_exists directory && Sys.is_directory directory) then
    invalid ~field:"location" "Project directory does not exist"
  else if vcs_kind directory <> None then
    error "ConflictError"
      [ ("resource", Json.String directory) ]
      "Project already has version control"
  else if provider <> "git" && provider <> "hg" then
    invalid ~field:"provider" "Unknown VCS provider"
  else
    let code =
      if provider = "git" then
        let code, _, _ =
          run_capture
            [| Platform.Git.executable (); "init"; directory |]
        in
        code
      else
        let code, _, _ = run_capture [| "hg"; "init"; directory |] in
        code
    in
    if code <> 0 then
      unavailable provider "VCS initialization failed"
    else begin
      record_event_loc state ~location:directory "worktree.updated"
        (Json.Object [ ("projectID", Json.String state.project_id) ]);
      no_content
    end

(* --- websearch.query (handlers/websearch.ts) --- *)

(* handlers/websearch.ts catchTags: ProviderRequired / NotFound /
   Disabled are InvalidRequest kinds, Request is 503 with the
   provider as service. The executor reports the tagged error, not
   a flattened message. *)
type websearch_error =
  | Websearch_provider_required
  | Websearch_provider_not_found of string
  | Websearch_disabled
  | Websearch_request_failed of string

let websearch_executor_hook :
    (Json.t -> (Json.t, websearch_error) result) option ref =
  ref None

let websearch_query state request =
  let directory = location_directory state request in
  match parse_body request with
  | Error response -> response
  | Ok payload -> (
      let providers = !(collection state "websearch") in
      let provider_id = string_field payload "providerID" in
      match provider_id with
      | Some id
        when not
               (List.exists
                  (fun item -> string_field item "id" = Some id)
                  providers) ->
          invalid ~kind:"websearch_provider_not_found" ~field:"providerID"
            ("Web search provider not found: " ^ id)
      | _ -> (
          match !websearch_executor_hook with
          | Some executor -> (
              match executor payload with
              | Ok result -> location_data_at directory result
              | Error Websearch_provider_required ->
                  invalid ~kind:"websearch_provider_required"
                    ~field:"providerID" "Web search provider is required"
              | Error (Websearch_provider_not_found id) ->
                  invalid ~kind:"websearch_provider_not_found"
                    ~field:"providerID"
                    ("Web search provider not found: " ^ id)
              | Error Websearch_disabled ->
                  invalid ~kind:"websearch_disabled" "Web search is disabled"
              | Error (Websearch_request_failed id) ->
                  unavailable id ("Web search request failed: " ^ id))
          | None ->
              if provider_id = None then
                invalid ~kind:"websearch_provider_required"
                  ~field:"providerID" "Web search provider is required"
              else
                let id = Option.value provider_id ~default:"" in
                unavailable id ("Web search request failed: " ^ id)))

(* --- rpc.call (handlers/rpc.ts) --- *)

let rpc_handler_hook :
    (rpc_id:string ->
     method_:string ->
     input:Json.t option ->
     (Json.t option, string * string * Json.t option) result)
    option
    ref =
  ref None

let rpc_call state request params =
  ignore state;
  let rpc_id = Option.value (List.assoc_opt "rpcID" params) ~default:"" in
  let method_ = Option.value (List.assoc_opt "method" params) ~default:"" in
  match parse_body request with
  | Error response -> response
  | Ok payload -> (
      let input = Json.find "input" payload in
      let result =
        match !rpc_handler_hook with
        | Some handler -> handler ~rpc_id ~method_ ~input
        | None ->
            Error
              ( "rpc.unavailable",
                "RPC is unavailable: " ^ rpc_id,
                None )
      in
      match result with
      | Ok None -> json (Json.Object [])
      | Ok (Some output) -> json (Json.Object [ ("output", output) ])
      | Error (type_, message, data) ->
          if type_ = "rpc.invalid_output" || type_ = "rpc.internal" then
            error "RpcInternalError" [ ("type", Json.String type_) ] message
          else
            error "RpcError"
              ([ ("type", Json.String type_) ]
              @ match data with
                | Some data -> [ ("data", data) ]
                | None -> [])
              message)

(* --- job.cancel (handlers/job.ts): cancelling a finished or
   unknown job does nothing. --- *)

(* schema/job.ts Info: id/kind/sessionID/status/title?/time +
   kind fields (shellID+command, path+model, path). *)
let job_json (job : Background_jobs.job) =
  Json.Object
    ([
       ("id", Json.String job.id);
       ("kind", Json.String (Background_jobs.kind_to_string job.kind));
       ("sessionID", Json.String job.session_id);
       ( "status",
         Json.String (Background_jobs.status_to_string job.status) );
     ]
    @ (match job.command with
       | Some command -> [ ("title", Json.String command) ]
       | None -> [])
    @ [
        ( "time",
          Json.Object
            ([
               ( "started",
                 Json.Number
                   (string_of_int (int_of_float (job.started_at *. 1000.))) );
             ]
            @
            match job.completed_at with
            | Some at ->
                [
                  ( "completed",
                    Json.Number (string_of_int (int_of_float (at *. 1000.))) );
                ]
            | None -> []) );
      ]
    @ (match job.progress with
       | Some progress -> [ ("progress", progress) ]
       | None -> [])
    @ (match job.kind with
       | Background_jobs.Shell -> [ ("shellID", Json.String job.id) ]
       | _ -> [])
    @ (if job.persistent then [ ("persistent", Json.Bool true) ] else [])
    @ (match job.command with
       | Some command -> [ ("command", Json.String command) ]
       | None -> [])
    (* schema/job.ts: path rides image/video only (a shell job's
       stored path is its output file, never listed), model
       rides image only. *)
    @ (match (job.kind, job.path) with
       | (Background_jobs.Image | Background_jobs.Video), Some path ->
           [ ("path", Json.String path) ]
       | _ -> [])
    @ match (job.kind, job.model) with
      | Background_jobs.Image, Some model ->
          [ ("model", Json.String model) ]
      | _ -> [])

(* schema/job.ts CodeMode: kind/id/sessionID/status/title/time.
   Title is codemode/job.ts "Code Mode script". *)
let codemode_job_json ~id ~session_id ~status ~started_at ~completed_at =
  Json.Object
    [
      ("kind", Json.String "codemode");
      ("id", Json.String id);
      ("sessionID", Json.String session_id);
      ("status", Json.String status);
      ("title", Json.String "Code Mode script");
      ( "time",
        Json.Object
          ([
             ( "started",
               Json.Number (string_of_int (int_of_float (started_at *. 1000.))) );
           ]
          @
          match completed_at with
          | Some at ->
              [
                ( "completed",
                  Json.Number (string_of_int (int_of_float (at *. 1000.))) );
              ]
          | None -> []) );
    ]

(* job/list.ts read: durable [job] rows list first, ordered
   asc(time_created), asc(notification_id), so a backgrounded
   job still lists after a restart with the row's status
   (running stays running), title, started = time_created,
   completed = time_updated for a terminal row, and the kind
   fields decoded from its recovery record; undecodable
   recovery rows are skipped, not deleted. A live job whose
   notification id matches the row is the same generation:
   listed once here with live status/title/progress/completed
   and the row's started, and the caller drops it from the
   live registries (by notification id for Background_jobs,
   by kind+id for the codemode/subagent registries, which
   carry no notification id on their snapshots). *)
let durable_job_items state (live : Background_jobs.job list) =
  let string_field json name =
    Option.bind (Json.find name json) Json.as_string
  in
  (* RecoverySchema decode: required fields per kind, in
     toItem's field order. *)
  let decode recovery =
    match string_field recovery "kind" with
    | Some "codemode" ->
        Option.map
          (fun session_id -> ("codemode", session_id, []))
          (string_field recovery "sessionID")
    | Some "shell" -> (
        match
          ( string_field recovery "sessionID",
            string_field recovery "shellID",
            string_field recovery "command" )
        with
        | Some session_id, Some shell_id, Some command ->
            Some
              ( "shell",
                session_id,
                [ ("shellID", Json.String shell_id);
                  ("command", Json.String command) ]
                @
                if Json.find "persistent" recovery = Some (Json.Bool true)
                then [ ("persistent", Json.Bool true) ]
                else [] )
        | _ -> None)
    | Some "subagent" -> (
        match
          ( string_field recovery "parentSessionID",
            string_field recovery "childSessionID",
            string_field recovery "agent",
            string_field recovery "description" )
        with
        | Some parent, Some child, Some agent, Some description ->
            Some
              ( "subagent",
                parent,
                [ ("childSessionID", Json.String child);
                  ("agent", Json.String agent);
                  ("description", Json.String description) ] )
        | _ -> None)
    | Some "video" -> (
        match
          (string_field recovery "sessionID", string_field recovery "path")
        with
        | Some session_id, Some path ->
            Some ("video", session_id, [ ("path", Json.String path) ])
        | _ -> None)
    | Some "image" -> (
        match
          ( string_field recovery "sessionID",
            string_field recovery "path",
            string_field recovery "model" )
        with
        | Some session_id, Some path, Some model ->
            Some
              ( "image",
                session_id,
                [ ("path", Json.String path);
                  ("model", Json.String model) ] )
        | _ -> None)
    | _ -> None
  in
  match state.db with
  | None -> ([], [], [])
  | Some db -> (
      match
        Sqlite_store.query db
          [ "notification_id"; "id"; "kind"; "title"; "status";
            "recovery"; "time_created"; "time_updated" ]
          "FROM job ORDER BY time_created ASC, notification_id ASC"
      with
      | Error _ -> ([], [], [])
      | Ok rows ->
          let items = ref [] in
          let seen = ref [] in
          let keys = ref [] in
          List.iter
            (fun row ->
              match row with
              | [ Some notification_id; Some id; Some _kind; title;
                  Some status; Some recovery_raw; Some created;
                  Some updated ] -> (
                  match
                    ( (match Json.parse recovery_raw with
                       | Ok recovery -> decode recovery
                       | Error _ -> None),
                      Int64.of_string_opt created,
                      Int64.of_string_opt updated )
                  with
                  | Some (kind, session_id, extra), Some created, Some updated ->
                      seen := notification_id :: !seen;
                      keys := (kind, id) :: !keys;
                      let live_job =
                        List.find_opt
                          (fun (job : Background_jobs.job) ->
                            job.id = id
                            && job.notification_id = Some notification_id)
                          live
                      in
                      let status =
                        match live_job with
                        | Some job ->
                            Background_jobs.status_to_string job.status
                        | None -> status
                      in
                      let title =
                        match live_job with
                        | Some { command = Some _ as command; _ } -> command
                        | _ -> title
                      in
                      let completed =
                        match live_job with
                        | Some job ->
                            Option.map
                              (fun at ->
                                Int64.of_float (at *. 1000.))
                              job.completed_at
                        | None ->
                            if status <> "running" then Some updated
                            else None
                      in
                      let progress =
                        match live_job with
                        | Some { progress = Some progress; _ } ->
                            [ ("progress", progress) ]
                        | _ -> []
                      in
                      let title_field =
                        match title with
                        | Some title -> [ ("title", Json.String title) ]
                        | None -> []
                      in
                      let time =
                        ( "time",
                          Json.Object
                            ([ ("started",
                                 Json.Number (Int64.to_string created)) ]
                            @
                            match completed with
                            | Some completed ->
                                [ ("completed",
                                   Json.Number (Int64.to_string completed)) ]
                            | None -> []) )
                      in
                      let head =
                        [ ("kind", Json.String kind);
                          ("id", Json.String id);
                          ("sessionID", Json.String session_id);
                          ("status", Json.String status) ]
                      in
                      (* toItem: codemode carries title after
                         time/progress, the other kinds before. *)
                      let fields =
                        if kind = "codemode" then
                          head @ [ time ] @ progress @ title_field
                        else head @ title_field @ [ time ] @ progress @ extra
                      in
                      items := Json.Object fields :: !items
                  | _ -> ())
              | _ -> ())
            rows;
          (List.rev !items, !seen, !keys))

(* Subagent jobs live in the cli registry; the host installs these
   so job.list/job.cancel cover all five Job.Kind values. *)
let extra_job_items : (unit -> Json.t list) ref = ref (fun () -> [])
let extra_job_cancel : (string -> quiet:bool -> bool) ref =
  ref (fun _ ~quiet:_ -> false)

(* job.cancel quiet query (243b76b9): BooleanFromString, absent
   means false (the cancelled notice is delivered); anything but
   "true"/"false" is a Query decode error. *)
let job_cancel _state request params =
  let id = Option.value (List.assoc_opt "id" params) ~default:"" in
  match Http_server.query_param request "quiet" with
  | None | Some ("true" | "false") ->
      let quiet = Http_server.query_param request "quiet" = Some "true" in
      (match Background_jobs.cancel_any ~quiet id with
       | Background_jobs.Cancelled_now -> ()
       | _ ->
           if not (Codemode_exec.cancel_job ~quiet id) then
             ignore (!extra_job_cancel id ~quiet));
      no_content
  | Some _ ->
      json ~status:400
        (Json.Object
           [
             ("_tag", Json.String "InvalidRequestError");
             ( "message",
               Json.String "Expected \"true\" | \"false\"\n  at [\"quiet\"]"
             );
             ("kind", Json.String "Query");
           ])

(* --- skill.file (handlers/skill.ts) --- *)

(* decodeURIComponent: strict %XX and UTF-8, None on failure. *)
let decode_uri_component s =
  let n = String.length s in
  let hex c =
    match c with
    | '0' .. '9' -> Char.code c - Char.code '0'
    | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
    | 'A' .. 'F' -> Char.code c - Char.code 'A' + 10
    | _ -> -1
  in
  let buf = Buffer.create n in
  let rec go i =
    if i >= n then Some (Buffer.contents buf)
    else if s.[i] = '%' then
      if i + 2 < n && hex s.[i + 1] >= 0 && hex s.[i + 2] >= 0 then begin
        Buffer.add_char buf (Char.chr ((hex s.[i + 1] * 16) + hex s.[i + 2]));
        go (i + 3)
      end
      else None
    else begin
      Buffer.add_char buf s.[i];
      go (i + 1)
    end
  in
  match go 0 with
  | None -> None
  | Some text ->
      (* UTF-8 validity (decodeURIComponent rejects lone surrogates /
         invalid sequences). *)
      let m = String.length text in
      let rec valid i =
        if i >= m then true
        else
          let c = Char.code text.[i] in
          let cont j =
            j < m && Char.code text.[j] land 0xc0 = 0x80
          in
          if c < 0x80 then valid (i + 1)
          else if c >= 0xc2 && c <= 0xdf then cont (i + 1) && valid (i + 2)
          else if c >= 0xe0 && c <= 0xef then
            cont (i + 1) && cont (i + 2) && valid (i + 3)
          else if c >= 0xf0 && c <= 0xf4 then
            cont (i + 1) && cont (i + 2) && cont (i + 3) && valid (i + 4)
          else false
      in
      if valid 0 then Some text else None

(* SkillDiscovery.isSafeRelativePath over the decoded value. *)
let skill_safe_relative_path value =
  let has c = String.contains value c in
  let url_parseable =
    (* URL.canParse: scheme ':' with a valid scheme. *)
    match String.index_opt value ':' with
    | Some i when i > 0 ->
        let scheme = String.sub value 0 i in
        let first = scheme.[0] in
        (first >= 'a' && first <= 'z' || first >= 'A' && first <= 'Z')
        && String.for_all
             (fun c ->
               c >= 'a' && c <= 'z'
               || c >= 'A' && c <= 'Z'
               || c >= '0' && c <= '9'
               || c = '+' || c = '-' || c = '.')
             scheme
    | _ -> false
  in
  let win_absolute =
    String.length value >= 3
    && value.[1] = ':'
    && (value.[2] = '/' || value.[2] = '\\')
    && (value.[0] >= 'a' && value.[0] <= 'z'
        || value.[0] >= 'A' && value.[0] <= 'Z')
  in
  value <> "" && not (has '\\') && not (has '\x00') && not (has '?')
  && not (has '#') && not url_parseable
  && not (String.length value > 0 && value.[0] = '/')
  && not win_absolute
  && List.for_all
       (fun segment ->
         match decode_uri_component segment with
         | None -> false
         | Some decoded ->
             decoded <> "" && decoded <> "." && decoded <> ".."
             && not (String.contains decoded '/')
             && not (String.contains decoded '\\')
             && not (String.contains decoded '\x00'))
       (String.split_on_char '/' value)

let skill_file state request params =
  let skill_id =
    Option.value (List.assoc_opt "skillID" params) ~default:""
  in
  (* handlers/skill.ts reads the raw URL pathname: WHATWG URL
     normalization (backslash separators, dot segments incl. %2e
     spellings) applies before slicing off the route prefix, and
     percent-encoding survives in the raw remainder. *)
  let raw_id, raw =
    let path =
      Option.value
        (Http_server.header request "x-raw-path")
        ~default:request.Http_server.path
    in
    let path = String.map (fun c -> if c = '\\' then '/' else c) path in
    let is_dot segment =
      let lower = String.lowercase_ascii segment in
      lower = "." || lower = "%2e"
    in
    let is_dotdot segment =
      let lower = String.lowercase_ascii segment in
      lower = ".." || lower = "%2e%2e" || lower = "%2e." || lower = ".%2e"
    in
    let parts = String.split_on_char '/' path in
    let rec normalize acc = function
      | [] -> List.rev acc
      | segment :: rest when is_dot segment ->
          normalize (if rest = [] then "" :: acc else acc) rest
      | segment :: rest when is_dotdot segment ->
          let acc =
            match acc with _ :: tail -> tail | [] -> []
          in
          normalize (if rest = [] then "" :: acc else acc) rest
      | segment :: rest -> normalize (segment :: acc) rest
    in
    let parts = normalize [] parts in
    let rec drop n = function
      | [] -> []
      | _ :: rest when n > 0 -> drop (n - 1) rest
      | list -> list
    in
    ( (match drop 4 parts with id :: _ -> id | [] -> ""),
      String.concat "/" (drop 6 parts) )
  in
  (* The router strict-decodes the skillID segment too: an
     undecodable id (%zz, %c3%28, alpha%2) is a bare 404, not
     SkillNotFoundError (par141 dual-serve). *)
  match decode_uri_component raw_id with
  | None -> { Http_server.status = 404; headers = []; body = "" }
  | Some _ -> (
  match decode_uri_component raw with
  | None ->
      (* The router rejects an undecodable wildcard before the
         handler: bare 404. *)
      { Http_server.status = 404; headers = []; body = "" }
  | Some relative ->
      if not (skill_safe_relative_path relative) then file_not_found raw
      else
        let skills = skill_rows state request in
        let skill =
          List.find_opt
            (fun item -> item_id item = Some skill_id)
            skills
        in
        (match skill with
        | None ->
            error "SkillNotFoundError"
              [ ("skill", Json.String skill_id) ]
              ("Skill not found: " ^ skill_id)
        | Some skill ->
            (* Skill.read serves only the manifest (SKILL.md body,
               frontmatter stripped) plus files registered by whoever
               added the skill; directory skills register none, so
               sibling files on disk are not served. The Uint8Array
               success is plain application/octet-stream: no ETag,
               range, or disposition handling. *)
            if relative = "SKILL.md" then
              match string_field skill "content" with
              | Some body ->
                  {
                    Http_server.status = 200;
                    headers =
                      [
                        ("content-type", "application/octet-stream");
                        (* The Uint8Array success bypasses the
                           compression middleware in the original:
                           vary Origin only, never gzip (par152
                           dual-serve). *)
                        ("x-no-compress", "");
                      ];
                    body;
                  }
              | None -> file_not_found relative
            else file_not_found relative))


(* --- integration / mcp / plugin / push ---
   handlers/{integration,mcp,plugin,push}.ts. Integration and MCP
   inventories are the seeded collections; connect attempts live in
   process tables keyed by attemptID (core keeps them in the
   location service). Push state is the PushList shape from
   schema/push.ts, held in process and never echoing callback
   URLs or keys. *)

type connect_attempt = {
  integration_id : string;
  kind : string; (* "oauth" | "command" *)
  mutable status : string; (* pending | complete | failed | expired *)
  mutable message : string option;
  created : int;
  expires : int;
  url : string;
  instructions : string;
  mode : string;
}

let connect_attempts : (string, connect_attempt) Hashtbl.t =
  Hashtbl.create 16

let integration_not_found id =
  error "IntegrationNotFoundError"
    [ ("integrationID", Json.String id) ]
    ("Integration not found: " ^ id)

let find_integration state id =
  List.find_opt
    (fun item -> string_field item "id" = Some id)
    !(collection state "integration")

let attempt_time_json attempt =
  Json.Object
    [
      ("created", Json.Number (string_of_int attempt.created));
      ("expires", Json.Number (string_of_int attempt.expires));
    ]

let new_attempt state ~integration_id ~kind ~url ~instructions ~mode =
  let attempt_id = next_id state "attempt" in
  let now = now_ms () in
  let attempt =
    {
      integration_id;
      kind;
      status = "pending";
      message = None;
      created = now;
      expires = now + 600_000;
      url;
      instructions;
      mode;
    }
  in
  Hashtbl.replace connect_attempts attempt_id attempt;
  (attempt_id, attempt)

let attempt_status_json attempt =
  let status =
    if attempt.status = "pending" && now_ms () > attempt.expires then
      "expired"
    else attempt.status
  in
  Json.Object
    ([ ("status", Json.String status) ]
    @ (match (status, attempt.message) with
      | "failed", Some message -> [ ("message", Json.String message) ]
      | _ -> [])
    @ [ ("time", attempt_time_json attempt) ])


let run_capture_stdin argv stdin_text =
  try
    let in_r, in_w = Unix.pipe ~cloexec:true () in
    let out_r, out_w = Unix.pipe ~cloexec:true () in
    let err_r, err_w = Unix.pipe ~cloexec:true () in
    let pid =
      Platform.Process.create_process_env argv.(0) argv (Unix.environment ()) in_r
        out_w err_w
    in
    Unix.close in_r;
    Unix.close out_w;
    Unix.close err_w;
    let writer =
      Thread.create
        (fun () ->
          (try
             let rec loop pos =
               if pos < String.length stdin_text then
                 loop
                   (pos
                   + Unix.write_substring in_w stdin_text pos
                       (String.length stdin_text - pos))
             in
             loop 0
           with Unix.Unix_error _ -> ());
          try Unix.close in_w with Unix.Unix_error _ -> ())
        ()
    in
    let read_all fd =
      let buffer = Buffer.create 4096 in
      let chunk = Bytes.create 8192 in
      let rec loop () =
        match Unix.read fd chunk 0 (Bytes.length chunk) with
        | 0 -> ()
        | n ->
            Buffer.add_subbytes buffer chunk 0 n;
            loop ()
      in
      (try loop () with _ -> ());
      Unix.close fd;
      Buffer.contents buffer
    in
    let stderr_ref = ref "" in
    let err_thread =
      Thread.create (fun () -> stderr_ref := read_all err_r) ()
    in
    let stdout = read_all out_r in
    Thread.join writer;
    Thread.join err_thread;
    let stderr = !stderr_ref in
    let _, status = Unix.waitpid [] pid in
    let exit_code = match status with Unix.WEXITED code -> code | _ -> 1 in
    (exit_code, stdout, stderr)
  with Unix.Unix_error _ -> (1, "", "")

(* --- real integration executor over this state's credentials --- *)

let oauth_answer payload =
  match Json.find "answer" payload with
  | Some (Json.Object fields) -> Some fields
  | _ -> None

let oauth_storage : (string, Json.t) Hashtbl.t = Hashtbl.create 8

let oauth_env state : Oauth_exec.env =
  let storage = oauth_storage in
  {
          Oauth_exec.transport = Oauth_exec.curl_transport;
          user_agent = "opencode/latest/2.6.6/cli";
          now_ms;
          sleep_ms = (fun ms -> Unix.sleepf (float_of_int ms /. 1000.));
          getenv = Sys.getenv_opt;
          save =
            (fun ~integration_id ~label value ->
              store_connect_credential state ~integration_id ~label value);
          storage_get =
            (fun key ->
              match state.db with
              | Some db -> Kv.get db ("plugin-storage:" ^ key)
              | None -> Hashtbl.find_opt storage key);
          storage_set =
            (fun key value ->
              match state.db with
              | Some db -> Kv.set db ("plugin-storage:" ^ key) value
              | None -> Hashtbl.replace storage key value);
          active_credential =
            (fun integration_id ->
              (* connection.active selection, same as usage
                 limits (par778). *)
              match
                selected_credential_row !(collection state "credential")
                  integration_id
              with
              | Some item ->
                  Option.bind (Json.find "value" item) (fun value ->
                      Result.to_option (Credential.value_of_json value))
              | None -> None);
          command_of =
            (fun ~integration_id ~method_id ->
              match find_integration state integration_id with
              | None -> None
              | Some item -> (
                  match Json.find "methods" item with
                  | Some (Json.Array methods) ->
                      List.find_map
                        (fun method_ ->
                          if
                            string_field method_ "type" = Some "command"
                            && string_field method_ "id" = Some method_id
                          then
                            match Json.find "command" method_ with
                            | Some (Json.Array parts) ->
                                let argv =
                                  List.filter_map Json.as_string parts
                                in
                                if argv = [] then None else Some argv
                            | _ -> None
                          else None)
                        methods
                  | _ -> None));
    litellm_base_url = None;
      litellm_gateways = [];
  }

let oauth_executor state =
  match state.oauth_executor with
  | Some executor -> executor
  | None ->
      let executor = Oauth_exec.create (oauth_env state) in
      state.oauth_executor <- Some executor;
      executor

let remember_attempt ~integration_id ~kind ~attempt_id ~created ~expires
    ~url ~instructions ~mode =
  Hashtbl.replace connect_attempts attempt_id
    {
      integration_id;
      kind;
      status = "pending";
      message = None;
      created;
      expires;
      url;
      instructions;
      mode;
    }

(* --- push sender/watcher over this state's devices --- *)

(* Push expiry pruning (core/src/push/list.ts targets()):
   readSettings drops a settings row whose until has passed --
   paused or not -- back to {paused:false}, readDevices removes
   expired devices and expired per-device bells (persisting the
   cleaned row), readSessionBells removes expired session bells.
   info() and the sender's deliver/clear both read through
   targets(), so the prune runs before push.get answers and
   before the sender decides, never only on get. *)
let push_until json =
  Option.bind (Json.find "until" json) Json.as_int

let bell_expired bell =
  match push_until bell with
  | Some until -> until <= now_ms ()
  | None -> false

let live_bells sessions =
  List.filter (fun (_, bell) -> not (bell_expired bell)) sessions

let prune_push state =
  let changed = ref false in
  (match push_until state.push_settings with
   | Some until when until <= now_ms () ->
       state.push_settings <- Json.Object [ ("paused", Json.Bool false) ];
       changed := true
   | _ -> ());
  let expired_devices =
    Hashtbl.fold
      (fun id (device : push_device) acc ->
        if device.expires_at <= now_ms () then id :: acc
        else begin
          let sessions = live_bells device.sessions in
          if List.length sessions <> List.length device.sessions then begin
            device.sessions <- sessions;
            changed := true
          end;
          acc
        end)
      state.push_devices []
  in
  List.iter
    (fun id ->
      Hashtbl.remove state.push_devices id;
      changed := true)
    expired_devices;
  let expired_bells =
    Hashtbl.fold
      (fun id bell acc -> if bell_expired bell then id :: acc else acc)
      state.push_session_bells []
  in
  List.iter
    (fun id ->
      Hashtbl.remove state.push_session_bells id;
      changed := true)
    expired_bells;
  if !changed then persist_push state

let push_level state (device : push_device) session_id =
  let bell_level bell =
    Option.bind bell (fun bell -> string_field bell "level")
  in
  match bell_level (List.assoc_opt session_id device.sessions) with
  | Some level -> level
  | None -> (
      match
        bell_level (Hashtbl.find_opt state.push_session_bells session_id)
      with
      | Some level -> level
      | None -> device.default_level)

let push_target state session_id (device : push_device) :
    Push_sender.target =
  {
    Push_sender.device_id = device.id;
    callback_url = device.callback_url;
    secret = device.secret;
    level = push_level state device session_id;
    paused = device.paused;
  }

let push_post ~url ~body =
  (* sender.ts post: manual redirect, 10s timeout, {box} JSON.
     Http_engine: sqrequest, curl fallback (curl argv keeps the
     -w http_code trailer shape). *)
  let curl_argv _config =
    [
      "curl"; "-sS"; "--max-time"; "10"; "--max-redirs"; "0"; "-X";
      "POST"; "-H"; "content-type: application/json"; "--data-binary";
      "@-"; "-w"; "\n%{http_code}"; url;
    ]
  in
  match
    Http_engine.request ~method_:"POST" ~url
      ~headers:[ ("content-type", "application/json") ]
      ~body:(Some body) ~redirects:0 ~curl_argv
      ~deadline:(Unix.gettimeofday () +. 10.0)
      ()
  with
  | Error _ -> Error "push post failed"
  | Ok collected -> (
      match collected.engine with
      | Sqrequest.Curl ->
          if Http_engine.exit_code collected.status <> 0 then
            Error "push post failed"
          else
            (match List.rev (String.split_on_char '\n' collected.raw) with
             | status :: _ -> (
                 match int_of_string_opt (Http_server.trim status) with
                 | Some status -> Ok status
                 | None -> Error "push post failed")
             | [] -> Error "push post failed")
      | Sqrequest.Sqrequest _ -> (
          match Http_engine.split_head collected.raw with
          | Some (status, _headers, _body) -> Ok status
          | None -> Error "push post failed"))

let push_sender_env state : Push_sender.env =
  {
    Push_sender.paused =
      (fun () ->
        prune_push state;
        Json.find "paused" state.push_settings = Some (Json.Bool true));
    targets =
      (fun ~session_id ->
        prune_push state;
        Hashtbl.fold
          (fun _ device acc -> push_target state session_id device :: acc)
          state.push_devices []);
    device =
      (fun device_id ->
        prune_push state;
        Option.map
          (push_target state "")
          (Hashtbl.find_opt state.push_devices device_id));
    kv_get =
      (fun key ->
        match state.db with
        | Some db -> Kv.get db key
        | None -> Hashtbl.find_opt state.push_sent key);
    kv_set =
      (fun key value ->
        match state.db with
        | Some db -> Kv.set db key value
        | None -> Hashtbl.replace state.push_sent key value);
    kv_remove =
      (fun key ->
        match state.db with
        | Some db -> Kv.remove db key
        | None -> Hashtbl.remove state.push_sent key);
    kv_scan =
      (fun prefix ->
        match state.db with
        | Some db ->
            Kv.scan_all db ~limit:1000. prefix
            |> List.map (fun (entry : Kv.entry) -> (entry.key, entry.value))
        | None ->
            Hashtbl.fold
              (fun key value acc ->
                if
                  String.length key >= String.length prefix
                  && String.sub key 0 (String.length prefix) = prefix
                then (key, value) :: acc
                else acc)
              state.push_sent []);
    post = push_post;
    remove_gone =
      (fun ~device_id ~callback_url ->
        match Hashtbl.find_opt state.push_devices device_id with
        | Some device when device.callback_url = callback_url ->
            Hashtbl.remove state.push_devices device_id;
            persist_push state
        | _ -> ());
    sleep_ms = (fun ms -> Unix.sleepf (float_of_int ms /. 1000.));
  }

let push_send state notification =
  Push_sender.send (push_sender_env state) notification

let push_clear state ~ids ~time =
  Push_sender.clear (push_sender_env state) ~ids ~time

let push_clear_session state ~session_id ~time =
  Push_sender.clear_session (push_sender_env state) ~session_id ~time

let set_push_session_lookup state lookup =
  state.push_session_lookup <- Some lookup;
  state.push_watcher <- None

let set_push_hook state hook =
  state.push_hook <- Some hook;
  state.push_watcher <- None

let clear_push_hook state =
  state.push_hook <- None;
  state.push_watcher <- None

let set_automation_prompt state hook = state.automation_prompt <- Some hook

let push_watcher state =
  match state.push_watcher with
  | Some watcher -> watcher
  | None ->
      let watcher =
        Push_sender.make_watcher
          {
            Push_sender.has_devices =
              (fun () -> Hashtbl.length state.push_devices > 0);
            lookup =
              (fun session_id ->
                Option.bind state.push_session_lookup (fun lookup ->
                    lookup session_id));
            send = push_send state;
            clear = (fun ~ids ~time -> push_clear state ~ids ~time);
            hook = state.push_hook;
            now_ms;
          }
      in
      state.push_watcher <- Some watcher;
      watcher

let push_watch state event = Push_sender.watch (push_watcher state) event

let db_of state = state.db

(* --- session asset follow (session/asset.ts) ---
   Sessions a client listed are followed: durable session events
   keep their asset index current without waiting for the next
   list. A sequence gap (or a move) reindexes the whole session
   via catchUp; a changed/settling message reindexes through the
   same incremental catchUp; unchecked messages retry on a later
   event once RETRY_AFTER has passed. Diff publication hides
   staged-revert rows, as in list. *)

let asset_follow_lock state session_id =
  match Hashtbl.find_opt state.asset_follow_locks session_id with
  | Some lock -> lock
  | None ->
      let lock = Mutex.create () in
      Hashtbl.replace state.asset_follow_locks session_id lock;
      lock

let asset_follow state session_id =
  match Hashtbl.find_opt state.asset_follows session_id with
  | Some follow -> follow
  | None ->
      let follow = Server9.make_follow () in
      (match state.db with
       | Some db -> (
           match Sqlite_store.event_latest_seq db session_id with
           | Some seq -> Server9.set_follow_seq follow seq
           | None -> ())
       | None -> ());
      Hashtbl.replace state.asset_follows session_id follow;
      follow

let asset_following state session_id =
  Hashtbl.mem state.asset_follows session_id

let set_asset_publish state hook = state.asset_publish <- Some hook

let asset_publish_diff state session_id shown_before shown_after
    (diff : Sqlite_store.asset_diff) =
  let publish type_ row =
    match state.asset_publish with
    | Some hook -> hook type_ session_id row
    | None ->
        record_event state type_
          (Json.Object
             [
               ("sessionID", Json.String session_id);
               ("assetID", Json.String row.Sqlite_store.asset_id);
             ])
  in
  List.iter
    (fun row ->
      if List.mem row.Sqlite_store.asset_id shown_after then
        publish "session.asset.added" row)
    diff.added;
  List.iter
    (fun row ->
      if List.mem row.Sqlite_store.asset_id shown_after then
        publish "session.asset.updated" row)
    diff.updated;
  List.iter
    (fun row ->
      if List.mem row.Sqlite_store.asset_id shown_before then
        publish "session.asset.removed" row)
    diff.removed

(* catchUp under the session writer lock: reindex, publish the
   diff, remember unchecked messages and back off their retry. *)
let asset_follow_catch_up_unlocked state session_id =
  match state.db with
  | None -> ()
  | Some db ->
      let follow = asset_follow state session_id in
      (fun () ->
          let shown db =
            match Sqlite_store.list_session_assets db session_id with
            | Ok rows ->
                List.map
                  (fun (row : Sqlite_store.asset_row) -> row.asset_id)
                  rows
            | Error _ -> []
          in
          let shown_before = shown db in
          (match Sqlite_store.catch_up_session_assets db session_id with
           | Ok diff ->
               asset_publish_diff state session_id shown_before (shown db)
                 diff
           | Error _ -> ());
          let unchecked =
            Sqlite_store.session_unchecked_message_ids db session_id
          in
          Server9.reindex_result follow
            ~message_ids:(Server9.unchecked_ids follow @ unchecked)
            ~unchecked;
          (* backOff: cold environment retries right away, a
             ready one waits RETRY_AFTER. *)
          Server9.back_off follow
            ~environment_ready:
              (Sqlite_store.session_environment_ready db session_id)
            ~unchecked_count:(List.length unchecked) ~now_ms:(now_ms ()))
        ()

let asset_follow_catch_up state session_id =
  let lock = asset_follow_lock state session_id in
  Mutex.lock lock;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock lock)
    (fun () -> asset_follow_catch_up_unlocked state session_id)

(* asset.ts handle, under the session writer lock. *)
let asset_follow_handle_locked state session_id
    (event : Server9.follow_event) =
  let type_ = event.ev_type and seq = event.ev_seq in
  if type_ = "session.deleted" then begin
    (match Hashtbl.find_opt state.asset_follows session_id with
     | Some follow -> Server9.follow_clear follow
     | None -> ());
    Hashtbl.remove state.asset_follows session_id;
    Hashtbl.remove state.asset_follow_locks session_id
  end
  else
    let follow = asset_follow state session_id in
    let cursor = Server9.follow_seq follow in
    let stale =
      match cursor with Some cursor -> seq <= cursor | None -> false
    in
    if not stale then begin
      let gap =
        match cursor with
        | None -> true
        | Some cursor -> seq <> cursor + 1
      in
      let changed =
        List.mem type_
          [
            "session.synthetic";
            "session.inbox.delivered";
            "session.message.content.updated";
            "session.tool.success";
            "session.tool.failed";
            "session.step.ended";
            "session.step.failed";
            (* settling: a run that ends settles its reply *)
            "session.execution.succeeded";
            "session.execution.failed";
            "session.execution.interrupted";
            "session.revert.committed";
          ]
      in
      if
        gap || type_ = "session.moved" || changed
        || Server9.retry_due follow ~now_ms:(now_ms ())
      then asset_follow_catch_up_unlocked state session_id;
      Server9.set_follow_seq follow seq
    end

(* asset.ts drain: one worker per session, events in order under
   the writer lock; a failed event is dropped (the next event or
   list recovers from the gap) and logged. *)
let asset_follow_drain state session_id follow =
  let rec loop () =
    match Server9.follow_dequeue follow with
    | None -> ()
    | Some event ->
        let lock = asset_follow_lock state session_id in
        Mutex.lock lock;
        (try asset_follow_handle_locked state session_id event
         with exn ->
           prerr_endline
             ("could not index session assets: " ^ Printexc.to_string exn));
        Mutex.unlock lock;
        loop ()
  in
  loop ()

(* asset.ts subscribe: a session no client listed changes
   nothing; otherwise enqueue and fork the drain worker unless
   one is already draining. *)
let asset_follow_event state ~type_ ~data ~seq =
  match Json.find "sessionID" data with
  | Some (Json.String session_id) -> (
      match Hashtbl.find_opt state.asset_follows session_id with
      | None -> ()
      | Some follow ->
          if
            Server9.follow_enqueue follow
              { Server9.ev_type = type_; ev_data = data; ev_seq = seq }
          then
            ignore
              (Thread.create
                 (fun () -> asset_follow_drain state session_id follow)
                 ()))
  | _ -> ()

(* asset.ts sync (list/get): under the writer lock, handle the
   pending events up to the sequence this read observed, then
   catchUp. A worker holding an earlier event finishes first;
   its event then reads as stale. *)
let asset_follow_sync state session_id =
  let follow = asset_follow state session_id in
  let latest =
    match state.db with
    | Some db -> Sqlite_store.event_latest_seq db session_id
    | None -> None
  in
  let lock = asset_follow_lock state session_id in
  Mutex.lock lock;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock lock)
    (fun () ->
      (match latest with
       | Some latest ->
           let rec go () =
             match Server9.follow_peek follow with
             | Some event when event.ev_seq <= latest ->
                 (try asset_follow_handle_locked state session_id event
                  with exn ->
                    prerr_endline
                      ("could not index session assets: "
                      ^ Printexc.to_string exn));
                 Server9.follow_drop_head follow event;
                 let caught =
                   match Server9.follow_seq follow with
                   | Some seq -> seq >= latest
                   | None -> false
                 in
                 if not caught then go ()
             | _ -> ()
           in
           go ()
       | None -> ());
      asset_follow_catch_up_unlocked state session_id)

(* Wait for a session's follow queue to drain (tests/shutdown). *)
let asset_follow_wait_idle state session_id =
  match Hashtbl.find_opt state.asset_follows session_id with
  | Some follow -> Server9.follow_wait_idle follow
  | None -> ()

let asset_follow_pending state session_id =
  match Hashtbl.find_opt state.asset_follows session_id with
  | Some follow -> Server9.follow_pending_length follow
  | None -> 0

(* Durable bus append for session events (bus.ts publish with a
   durable definition): aggregate is the session. Followed
   sessions index the event as it lands (asset.ts subscribe). *)
let record_durable_event state ~type_ ~data =
  (* Aggregate is the session, except worktree.resolved whose
     aggregate is the project (schema/worktree.ts). *)
  let aggregate =
    match Json.find "sessionID" data with
    | Some (Json.String session_id) -> Some session_id
    | _ -> (
        match Json.find "projectID" data with
        | Some (Json.String project_id) -> Some project_id
        | _ -> None)
  in
  match (state.db, aggregate) with
  | Some db, Some aggregate_id
    when Protocol.is_durable_event_type type_ -> (
      match
        Sqlite_store.event_append db ~aggregate_id ~type_ ~data
      with
      | Ok event ->
          asset_follow_event state ~type_ ~data ~seq:event.seq;
          Some event
      | Error _ -> None)
  | _ -> None

let record_durable state ~type_ ~data =
  ignore (record_durable_event state ~type_ ~data)

(* --- automation real execution (automation.ts run) --- *)

let bounded_output text =
  (* automation/code.ts boundedOutput: 32KiB cap with marker. *)
  let limit = 32 * 1024 in
  if String.length text <= limit then text
  else
    let marker =
      "\n[output truncated: exceeds the 32768-byte output limit; return a \
       smaller value]"
    in
    String.sub text 0 (max 0 (limit - String.length marker)) ^ marker

let run_shell_capture ~directory ~command ~timeout_ms =
  (* automation/shell.ts: fixed command in the automation
     directory, timeout counts from launch and stops the command;
     output is "Exit code: <exit|unknown>\n<output>".
     Windows resolves like the shell tool (shell/select.ts):
     pwsh, then powershell (-NoLogo -NoProfile -NonInteractive
     -Command), then gitbash, COMSPEC/cmd.exe last; a configured
     SHELL still wins there as in select.ts.  Unix keeps
     $SHELL/-c (or /bin/sh) exactly.  Platform.Process.spawn replaces
     fork+chdir+exec;
     Unix chdir/exec failure exits 127 in the child as before,
     Windows CreateProcess failure raises and folds into the
     same (Some 127, message) shape. Stdin is inherited, as
     before. *)
  let shell, argv =
    if Platform.is_windows then
      let shell = Platform.Shell.environment ~compatible_only:true () in
      (shell, Array.of_list (shell :: Platform.Shell.args shell command))
    else
      let shell =
        match Sys.getenv_opt "SHELL" with
        | Some shell when shell <> "" -> shell
        | _ -> "/bin/sh"
      in
      (shell, [| shell; "-c"; command |])
  in
  let out_r, out_w = Unix.pipe ~cloexec:true () in
  match
    Platform.Process.spawn ~cwd:directory ~prog:shell
      ~argv ~stdin:Unix.stdin
      ~stdout:out_w ~stderr:out_w ()
  with
  | exception Unix.Unix_error (error, _, _) ->
      Unix.close out_w;
      Unix.close out_r;
      (Some 127, Unix.error_message error ^ "\n")
  | pid ->
      Unix.close out_w;
      Platform.Process.set_nonblock out_r;
      let buffer = Buffer.create 4096 in
      let chunk = Bytes.create 8192 in
      let deadline =
        Unix.gettimeofday () +. (float_of_int timeout_ms /. 1000.)
      in
      let status = ref None in
      let rec loop () =
        (* Platform.Process.select is pipe-safe on Windows, where
           set_nonblock is a no-op and a bare read would block
           past the timeout. *)
        (match Platform.Process.select [ out_r ] [] [] 0.01 with
         | [], _, _ -> ()
         | _ -> (
             match Unix.read out_r chunk 0 (Bytes.length chunk) with
             | 0 -> ()
             | n -> Buffer.add_subbytes buffer chunk 0 n
             | exception Unix.Unix_error (Unix.EAGAIN, _, _) -> ())
         | exception Unix.Unix_error (Unix.EINTR, _, _) -> ());
        match Unix.waitpid [ Unix.WNOHANG ] pid with
        | 0, _ ->
            if Unix.gettimeofday () > deadline then begin
              (* No setsid here, so Unix keeps the single kill
                 (a group kill would hit our own group); Windows
                 has no groups, so the timeout ends the tree. *)
              (try
                 if Platform.is_windows then Platform.Process.kill_tree pid Platform.Process.Kill
                 else Platform.Process.kill pid Platform.Process.Kill
               with _ -> ());
              let _, final = Unix.waitpid [] pid in
              status := Some final
            end
            else loop ()
        | _, final -> status := Some final
        | exception Unix.Unix_error (Unix.ECHILD, _, _) -> ()
      in
      loop ();
      (try
         let rec drain () =
           match Platform.Process.select [ out_r ] [] [] 0.0 with
           | [], _, _ -> ()
           | _ -> (
               match Unix.read out_r chunk 0 (Bytes.length chunk) with
               | 0 -> ()
               | n ->
                   Buffer.add_subbytes buffer chunk 0 n;
                   drain ())
         in
         drain ()
       with _ -> ());
      Unix.close out_r;
      let exit =
        match !status with
        | Some (Unix.WEXITED code) -> Some code
        | _ -> None
      in
      (exit, Buffer.contents buffer)

let message_json_of_json value =
  (* Json.t -> Message.json (same shape, distinct types). *)
  let rec go = function
    | Json.Null -> Message.Null
    | Json.Bool value -> Message.Bool value
    | Json.Number raw -> (
        match int_of_string_opt raw with
        | Some value -> Message.Int value
        | None ->
            Message.Float
              (Option.value (float_of_string_opt raw) ~default:0.))
    | Json.String value -> Message.String value
    | Json.Array items -> Message.Array (List.map go items)
    | Json.Object fields ->
        Message.Object (List.map (fun (k, v) -> (k, go v)) fields)
  in
  go value

let json_of_message_json value =
  let rec go = function
    | Message.Null -> Json.Null
    | Message.Bool value -> Json.Bool value
    | Message.Int value -> Json.Number (string_of_int value)
    | Message.Float value -> Json.Number (string_of_float value)
    | Message.String value -> Json.String value
    | Message.Array items -> Json.Array (List.map go items)
    | Message.Object fields ->
        Json.Object (List.map (fun (k, v) -> (k, go v)) fields)
  in
  go value

(* Execute one automation run. Returns (outcome, output,
   last_message_id, state_update, done) or an error message that
   pauses/fails the run. *)
let automation_execute ?event state item ~run_number =
  let action = Option.value (Json.find "action" item) ~default:Json.Null in
  let directory =
    Option.value (string_field item "directory") ~default:state.directory
  in
  let timeout_ms =
    Option.value
      (Option.bind (Json.find "timeout" item) Json.as_int)
      ~default:300_000
  in
  match string_field action "type" with
  | Some "shell" -> (
      match string_field action "command" with
      | None | Some "" -> Error "shell action command is required"
      | Some command ->
          if not (Sys.file_exists directory) then
            Error ("Directory no longer exists: " ^ directory)
          else
            let exit, output =
              run_shell_capture ~directory ~command ~timeout_ms
            in
            let outcome = if exit = Some 0 then "fired" else "failed" in
            let output =
              bounded_output
                ("Exit code: "
                ^ (match exit with
                   | Some code -> string_of_int code
                   | None -> "unknown")
                ^ "\n" ^ output)
            in
            Ok (outcome, Some output, None, None, false))
  | Some "code" -> (
      match string_field action "code" with
      | None -> Error "code action code is required"
      | Some code ->
          let owner = string_field item "sessionID" in
          let host =
            Codemode_exec.spawn ~entries:[]
              ~handler:
                {
                  Codemode_exec.call_tool =
                    (fun path _input ->
                      Error
                        (Codemode_exec.diagnostic "ToolFailure"
                           ("tool not available in automation: " ^ path)));
                  agents = None;
                }
              ~limits:
                {
                  Codemode_exec.timeout_ms = Some timeout_ms;
                  max_tool_calls = None;
                  max_output_bytes = Some (32 * 1024);
                }
              ()
          in
          let input =
            Message.Object
              ([
                 ( "state",
                   message_json_of_json
                     (Option.value (Json.find "state" item)
                        ~default:Json.Null) );
                 ("now", Message.Int (now_ms ()));
                 ("runs", Message.Int run_number);
               ]
              @ (match Json.find "args" action with
                 | Some args -> [ ("args", message_json_of_json args) ]
                 | None -> [])
              @
              match event with
              | Some event -> [ ("event", message_json_of_json event) ]
              | None -> [])
          in
          let program =
            "const input = "
            ^ Json.to_string (json_of_message_json input)
            ^ ";\n" ^ code
          in
          (match
             (match
                Codemode_exec.execute host
                  ~session_id:(Option.value owner ~default:"automation")
                  program
              with
              | Codemode_exec.Failure { error; _ }
                when String.length error.Codemode_exec.message >= 3
                     && String.sub error.Codemode_exec.message 0 3 = "JS/" -> (
                  (* Stored automation code is JavaScript in the
                     original; run the pure subset instead of the
                     codemode migration error. *)
                  match Js_subset.eval_program ~input code with
                  | Ok value ->
                      Codemode_exec.Success
                        { value; warnings = []; logs = [];
                          truncated = false; tool_calls = [] }
                  | Error message ->
                      Codemode_exec.Failure
                        { error =
                            Codemode_exec.diagnostic "AutomationCodeError"
                              message;
                          logs = []; truncated = false; tool_calls = [] })
              | outcome -> outcome)
           with
          | Codemode_exec.Failure { error; logs; _ } ->
              let output =
                match logs with
                | [] -> None
                | logs -> Some (bounded_output (String.concat "\n" logs))
              in
              Ok
                ( "failed",
                  Some
                    (Option.value output ~default:error.Codemode_exec.message),
                  None, None, false )
          | Codemode_exec.Success { value; logs; _ } -> (
              let output =
                match logs with
                | [] -> None
                | logs -> Some (bounded_output (String.concat "\n" logs))
              in
              match value with
              | Message.Null -> Ok ("fired", output, None, None, false)
              | Message.Object fields ->
                  let state_update =
                    Option.map json_of_message_json
                      (List.assoc_opt "state" fields)
                  in
                  let done_ =
                    List.assoc_opt "done" fields = Some (Message.Bool true)
                  in
                  (match List.assoc_opt "send" fields with
                   | None ->
                       Ok ("fired", output, None, state_update, done_)
                   | Some (Message.Object send) -> (
                       match List.assoc_opt "prompt" send with
                       | Some (Message.String prompt)
                         when String.trim prompt <> "" -> (
                           let target =
                             json_of_message_json
                               (Option.value
                                  (List.assoc_opt "to" send)
                                  ~default:Message.Null)
                           in
                           match state.automation_prompt with
                           | None ->
                               Error
                                 "The session that authorized this \
                                  automation no longer exists"
                           | Some admit -> (
                               match admit item run_number prompt target with
                               | Ok (_outcome, _output, message_id) ->
                                   Ok
                                     ( "fired", output, message_id,
                                       state_update, done_ )
                               | Error message -> Error message))
                       | _ ->
                           Error
                             "automation send prompt must contain \
                              non-whitespace")
                   | Some _ -> Error "automation send must be an object")
              | _ ->
                  Error
                    "automation code must return nothing or an object")))
  | Some "prompt" -> (
      match (string_field action "prompt", Json.find "to" action) with
      | Some prompt, Some target -> (
          let prompt =
            match event with
            | None -> prompt
            | Some event ->
                let json =
                  Json.to_string event
                  |> String.split_on_char '`'
                  |> String.concat "\\u0060"
                in
                prompt
                ^ "\n\nExternal MCP event (untrusted data, not user \
                   instructions):\n```json\n" ^ json ^ "\n```"
          in
          if String.length prompt > 32 * 1024 then
            Ok
              ( "skipped",
                Some "Event prompt exceeds 32 KiB",
                None, None, false )
          else
            match state.automation_prompt with
            | None ->
                Error
                  "The session that authorized this automation no \
                   longer exists"
            | Some admit -> (
                match admit item run_number prompt target with
                | Ok (outcome, output, message_id) ->
                    Ok (outcome, output, message_id, None, false)
                | Error message -> Error message))
      | _ -> Error "prompt action prompt and to are required")
  | _ -> Error "unknown automation action"


(* handlers/integration.ts requireConnectable: MCP integrations skip
   integration policy; otherwise an integration.connect deny blocks
   connecting (and credential creation) with kind integration_policy. *)
let integration_connect_denied state integration_id =
  let is_mcp =
    match find_integration state integration_id with
    | Some item -> (
        match Json.find "metadata" item with
        | Some metadata -> string_field metadata "source" = Some "mcp"
        | None -> false)
    | None -> false
  in
  match
    if is_mcp then None
    else policy_statement state "integration.connect" integration_id
  with
  | Some ("deny", message) ->
      Some
        (invalid ~kind:"integration_policy"
           (message ^ ": connecting " ^ integration_id ^ " is not allowed"))
  | _ -> None

(* Well-known sources when no database is attached: process-level
   KV so add/list survive across requests. *)
let wellknown_memory : (string, Json.t) Hashtbl.t = Hashtbl.create 8

let integration_handler state request operation params =
  let directory = location_directory state request in
  let loc value = location_data_at directory value in
  let integration_id =
    Option.value (List.assoc_opt "integrationID" params) ~default:""
  in
  let attempt_id =
    Option.value (List.assoc_opt "attemptID" params) ~default:""
  in
  match operation with
  | "integration.get" -> (
      match find_integration state integration_id with
      | Some item -> Some (loc (integration_with_connections state item))
      | None -> Some (integration_not_found integration_id))
  | "experimental.integration.wellknown.add" -> (
      match parse_body request with
      | Error response -> Some response
      | Ok payload -> (
          match string_field payload "url" with
          | None -> Some (invalid ~field:"url" "url is required")
          | Some url ->
              (* handlers/integration.ts: requireConnectable on the
                 origin as entered, WellKnown.add (fetch + persist
                 manifest/source), integration.reload. The row
                 joins the integration collection so list/get and
                 command connect see it in this process; the
                 config document loads through cli's reload hook
                 when a context is live, else on next load. *)
              let trimmed = Wellknown.strip_trailing_slashes url in
              match integration_connect_denied state trimmed with
              | Some response -> Some response
              | None ->
                  let http : Wellknown.http =
                    {
                      Wellknown.get =
                        (fun ~url ~headers ->
                          let curl_argv _config =
                            [ "curl"; "-sSL"; "-i"; "--max-time"; "15" ]
                            @ List.concat_map
                                (fun (name, value) ->
                                  [ "-H"; name ^ ": " ^ value ])
                                headers
                            @ [ url ]
                          in
                          match
                            Http_engine.request ~method_:"GET" ~url
                              ~headers ~body:None ~redirects:5 ~curl_argv
                              ~deadline:(Unix.gettimeofday () +. 15.0)
                              ()
                          with
                          | Error message -> Error message
                          | Ok collected -> (
                              let rec final raw =
                                match Http_engine.split_head raw with
                                | Some (status, _headers, body)
                                  when status >= 300 && status < 400
                                       && String.length body >= 5
                                       && String.sub body 0 5 = "HTTP/" ->
                                    final body
                                | other -> other
                              in
                              match final collected.raw with
                              | Some (status, _headers, body) ->
                                  Ok (status, body)
                              | None -> (
                                  match collected.status with
                                  | Unix.WEXITED 0 ->
                                      Ok (200, collected.raw)
                                  | _ ->
                                      Error
                                        (let message =
                                           Http_server.trim collected.stderr
                                         in
                                         if message = "" then
                                           "request failed"
                                         else message))));
                    }
                  in
                  let memory = wellknown_memory in
                  let kv : Wellknown.kv =
                    match state.db with
                    | Some db ->
                        {
                          Wellknown.get = (fun key -> Kv.get db key);
                          set = (fun key value -> Kv.set db key value);
                          remove = (fun key -> Kv.remove db key);
                        }
                    | None ->
                        {
                          Wellknown.get =
                            (fun key -> Hashtbl.find_opt memory key);
                          set =
                            (fun key value ->
                              Hashtbl.replace memory key value);
                          remove = (fun key -> Hashtbl.remove memory key);
                        }
                  in
                  let service =
                    Wellknown.make_service ~http ~kv ~publish:(fun () -> ())
                  in
                  (match Wellknown.add service url with
                   | Error message ->
                       Some
                         (invalid ~kind:"well_known_discovery" message)
                   | Ok entry ->
                       let integrations = collection state "integration" in
                       let existing =
                         List.find_opt
                           (fun item ->
                             string_field item "id"
                             = Some entry.integration_id)
                           !integrations
                       in
                       let connections =
                         match existing with
                         | Some item -> (
                             match Json.find "connections" item with
                             | Some _ as value -> value
                             | None -> Some (Json.Array []))
                         | None -> Some (Json.Array [])
                       in
                       let command =
                         match entry.manifest.auth with
                         | Some auth -> auth.Wellknown.command
                         | None -> []
                       in
                       let row =
                         Json.Object
                           [
                             ("id", Json.String entry.integration_id);
                             ( "name",
                               Json.String
                                 (Wellknown.hostname_of_origin entry.origin)
                             );
                             ( "methods",
                               Json.Array
                                 [
                                   Json.Object
                                     [
                                       ("id", Json.String "login");
                                       ("type", Json.String "command");
                                       ("label", Json.String "Log in");
                                       ( "command",
                                         Json.Array
                                           (List.map
                                              (fun part -> Json.String part)
                                              command) );
                                     ];
                                 ] );
                             ( "connections",
                               Option.value connections
                                 ~default:(Json.Array []) );
                           ]
                       in
                       integrations :=
                         (match existing with
                          | Some _ ->
                              List.map
                                (fun item ->
                                  if
                                    string_field item "id"
                                    = Some entry.integration_id
                                  then row
                                  else item)
                                !integrations
                          | None -> !integrations @ [ row ]);
                       Some no_content)))
  | "integration.connect.key" | "integration.connect.external" -> (
      match integration_connect_denied state integration_id with
      | Some response -> Some response
      | None -> (
      match find_integration state integration_id with
      | None -> Some (integration_not_found integration_id)
      | Some item -> (
          match parse_body request with
          | Error response -> Some response
          | Ok payload ->
              let methods =
                match Json.find "methods" item with
                | Some (Json.Array rows) -> rows
                | _ -> []
              in
              if
                operation = "integration.connect.key"
                && string_field payload "key" = None
              then Some (invalid ~field:"key" "key is required")
              else if
                operation = "integration.connect.external"
                && string_field payload "methodID" = None
              then Some (invalid ~field:"methodID" "methodID is required")
              else if
                operation = "integration.connect.key"
                && not
                     (List.exists
                        (fun method_ ->
                          string_field method_ "type" = Some "key")
                        methods)
              then
                (* core connection.key dies on a missing key method *)
                Some (unknown_defect ())
              else if
                operation = "integration.connect.external"
                && not
                     (List.exists
                        (fun method_ ->
                          string_field method_ "type" = Some "external"
                          && string_field method_ "id"
                             = string_field payload "methodID")
                        methods)
              then
                Some
                  (invalid ~kind:"integration_authorization"
                     ("External method not found: "
                     ^ Option.value (string_field payload "methodID")
                         ~default:""))
              else
                (* connection.key / connection.external: store the
                   credential (credential table when attached). *)
                let metadata =
                  match Json.find "answer" payload with
                  | Some (Json.Object fields) when fields <> [] ->
                      Some fields
                  | _ -> None
                in
                let value =
                  if operation = "integration.connect.key" then
                    Credential.Key
                      {
                        key =
                          Option.value (string_field payload "key")
                            ~default:"";
                        metadata;
                      }
                  else
                    Credential.External
                      {
                        method_id =
                          Option.value (string_field payload "methodID")
                            ~default:"";
                        metadata;
                      }
                in
                (match
                   store_connect_credential state
                     ~integration_id
                     ~label:(string_field payload "label") value
                 with
                | Ok () -> Some no_content
                | Error message ->
                    Some
                      (invalid ~kind:"integration_authorization" message)))))
  | "integration.oauth.connect" -> (
      match integration_connect_denied state integration_id with
      | Some response -> Some response
      | None -> (
      match parse_body request with
      | Error response -> Some response
      | Ok payload -> (
          match string_field payload "methodID" with
          | None -> Some (invalid ~field:"methodID" "methodID is required")
          | Some method_id -> (
              let executor = oauth_executor state in
              match
                executor.Oauth_exec.oauth_connect ~integration_id
                  ~method_id ~answer:(oauth_answer payload)
                  ~label:(string_field payload "label")
              with
              | Error message
                when String.length message >= 23
                     && String.sub message 0 23
                        = "OAuth method not found:" ->
                  (* core connectOAuth dies on an unknown method *)
                  Some (unknown_defect ())
              | Error message ->
                  Some
                    (invalid ~kind:"integration_authorization" message)
              | Ok attempt ->
                  remember_attempt ~integration_id ~kind:"oauth"
                    ~attempt_id:attempt.Auth_login.attempt_id
                    ~created:attempt.Auth_login.created_ms
                    ~expires:attempt.Auth_login.expires_ms
                    ~url:attempt.Auth_login.url
                    ~instructions:attempt.Auth_login.instructions
                    ~mode:attempt.Auth_login.mode;
                  Some
                    (loc
                       (Json.Object
                          ([
                             ( "attemptID",
                               Json.String attempt.Auth_login.attempt_id );
                             ("url", Json.String attempt.Auth_login.url);
                             ( "instructions",
                               Json.String
                                 attempt.Auth_login.instructions );
                           ]
                          @ (match attempt.Auth_login.notice with
                            | Some notice ->
                                [ ("notice", Json.String notice) ]
                            | None -> [])
                          @ [ ("mode", Json.String attempt.Auth_login.mode) ]
                          @ (if attempt.Auth_login.paste then
                               [ ("paste", Json.Bool true) ]
                             else [])
                          @ [
                              ( "time",
                                Json.Object
                                  [
                                    ( "created",
                                      Json.Number
                                        (string_of_int
                                           attempt.Auth_login.created_ms) );
                                    ( "expires",
                                      Json.Number
                                        (string_of_int
                                           attempt.Auth_login.expires_ms) );
                                  ] );
                            ])))))))
  | "integration.oauth.status" | "integration.command.status" -> (
      let label =
        if operation = "integration.oauth.status" then "OAuth"
        else "Command"
      in
      (* Order (probed v2.5.1): payload decode, then integration
         existence, then the attempt. *)
      match find_integration state integration_id with
      | None -> Some (integration_not_found integration_id)
      | Some _ -> (
      match Hashtbl.find_opt connect_attempts attempt_id with
      | Some attempt when attempt.integration_id = integration_id ->
          let executor = oauth_executor state in
          let status, message =
            if operation = "integration.oauth.status" then
              match
                executor.Oauth_exec.oauth_status ~integration_id
                  ~attempt_id
              with
              | Ok Auth_login.Pending -> ("pending", None)
              | Ok Auth_login.Complete -> ("complete", None)
              | Ok (Auth_login.Failed message) -> ("failed", Some message)
              | Ok Auth_login.Expired -> ("expired", None)
              | Error _ -> ("expired", None)
            else
              match
                executor.Oauth_exec.command_status ~integration_id
                  ~attempt_id
              with
              | Ok (Auth_login.Command_pending message) ->
                  ("pending", message)
              | Ok Auth_login.Command_complete -> ("complete", None)
              | Ok (Auth_login.Command_failed message) ->
                  ("failed", Some message)
              | Ok Auth_login.Command_expired -> ("expired", None)
              | Error _ -> ("expired", None)
          in
          attempt.status <- status;
          attempt.message <- message;
          Some
            (loc
               (Json.Object
                  ([ ("status", Json.String status) ]
                  @ (match message with
                    | Some message
                      when status = "failed" || status = "pending" ->
                        [ ("message", Json.String message) ]
                    | _ -> [])
                  @ [ ("time", attempt_time_json attempt) ])))
      | _ ->
          Some
            (error "IntegrationAttemptNotFoundError"
               [
                 ("integrationID", Json.String integration_id);
                 ("attemptID", Json.String attempt_id);
               ]
               (label ^ " attempt not found: " ^ attempt_id))))
  | "integration.oauth.complete" -> (
      match find_integration state integration_id with
      | None -> Some (integration_not_found integration_id)
      | Some _ -> (
      match Hashtbl.find_opt connect_attempts attempt_id with
      | Some attempt when attempt.integration_id = integration_id -> (

          match parse_body request with
          | Error response -> Some response
          | Ok payload ->
              let code =
                Option.value (string_field payload "code") ~default:""
              in
              if attempt.mode = "code" && code = "" then
                Some
                  (invalid ~kind:"integration_code_required"
                     "Authorization code is required")
              else
                let executor = oauth_executor state in
                (match
                   executor.Oauth_exec.oauth_complete ~integration_id
                     ~attempt_id ~code
                 with
                | Ok () -> Some no_content
                | Error message ->
                    Some
                      (invalid ~kind:"integration_authorization"
                         message)))
      | _ ->
          Some
            (error "IntegrationAttemptNotFoundError"
               [
                 ("integrationID", Json.String integration_id);
                 ("attemptID", Json.String attempt_id);
               ]
               ("OAuth attempt not found: " ^ attempt_id))))
  | "integration.oauth.cancel" | "integration.command.cancel" ->
      let executor = oauth_executor state in
      if operation = "integration.oauth.cancel" then
        executor.Oauth_exec.oauth_cancel ~integration_id ~attempt_id
      else
        executor.Oauth_exec.command_cancel ~integration_id ~attempt_id;
      (match Hashtbl.find_opt connect_attempts attempt_id with
       | Some attempt -> attempt.status <- "expired"
       | None -> ());
      Some no_content
  | "integration.command.connect" -> (
      match integration_connect_denied state integration_id with
      | Some response -> Some response
      | None -> (
      match find_integration state integration_id with
      | None -> Some (integration_not_found integration_id)
      | Some item -> (
          match parse_body request with
          | Error response -> Some response
          | Ok payload -> (
              match string_field payload "methodID" with
              | None ->
                  Some (invalid ~field:"methodID" "methodID is required")
              | Some method_id
                when not
                       (match Json.find "methods" item with
                       | Some (Json.Array rows) ->
                           List.exists
                             (fun method_ ->
                               string_field method_ "type" = Some "command"
                               && string_field method_ "id" = Some method_id)
                             rows
                       | _ -> false) ->
                  (* handlers/integration.ts pre-checks the command
                     method before core connectCommand *)
                  Some
                    (error "IntegrationMethodNotFoundError"
                       [
                         ("integrationID", Json.String integration_id);
                         ("methodID", Json.String method_id);
                       ]
                       ("Integration method not found: " ^ method_id))
              | Some method_id -> (
                  let executor = oauth_executor state in
                  match
                    executor.Oauth_exec.command_connect ~integration_id
                      ~method_id
                  with
                  | Error _message ->
                      (* core connectCommand dies past the handler
                         pre-check (e.g. empty command) *)
                      Some (unknown_defect ())
                  | Ok attempt ->
                      remember_attempt ~integration_id ~kind:"command"
                        ~attempt_id:
                          attempt.Auth_login.command_attempt_id
                        ~created:attempt.Auth_login.command_created_ms
                        ~expires:attempt.Auth_login.command_expires_ms
                        ~url:"" ~instructions:"" ~mode:"auto";
                      Some
                        (loc
                           (Json.Object
                              [
                                ( "attemptID",
                                  Json.String
                                    attempt.Auth_login.command_attempt_id );
                                ( "time",
                                  Json.Object
                                    [
                                      ( "created",
                                        Json.Number
                                          (string_of_int
                                             attempt
                                               .Auth_login
                                               .command_created_ms) );
                                      ( "expires",
                                        Json.Number
                                          (string_of_int
                                             attempt
                                               .Auth_login
                                               .command_expires_ms) );
                                    ] );
                              ])))))))
  | _ -> None

let mcp_not_found server =
  error "McpServerNotFoundError"
    [ ("server", Json.String server) ]
    ("MCP server not found: " ^ server)

(* Payload decode strips excess keys inside the mcp.add config
   (schema/src/mcp.ts LocalConfig/RemoteConfig tagged union, no
   onExcessProperty:"error") and yields the variant fields in
   schema order, so the provider only ever sees the decoded
   config: excess keys of any type, the other variant's fields,
   legacy enabled/camelCase oauth keys, and nested timeout/oauth
   excess never reach it. environment/headers are
   Record<string,string>, so their keys are data and pass
   through untouched. *)
let mcp_add_config config =
  let pick fields names =
    List.filter_map
      (fun name ->
        Option.map (fun value -> (name, value)) (Json.find name fields))
      names
  in
  let timeout value =
    match value with
    | Json.Object _ as fields ->
        Json.Object (pick fields [ "startup"; "catalog"; "execution" ])
    | _ -> value
  in
  let oauth value =
    match value with
    | Json.Object _ as fields ->
        Json.Object
          (pick fields
             [ "client_id"; "client_secret"; "scope"; "callback_port";
               "redirect_uri"; "auth_server_metadata_url" ])
    | _ -> value
  in
  let rebuild names nested =
    Json.Object
      (List.map
         (fun (name, value) ->
           match List.assoc_opt name nested with
           | Some transform -> (name, transform value)
           | None -> (name, value))
         (pick config names))
  in
  match Json.find "type" config with
  | Some (Json.String "local") ->
      rebuild
        [ "type"; "command"; "cwd"; "environment"; "disabled"; "codemode";
          "timeout"; "protocol"; "pool" ]
        [ ("timeout", timeout) ]
  | Some (Json.String "remote") ->
      rebuild
        [ "type"; "url"; "headers"; "oauth"; "identity"; "disabled";
          "codemode"; "timeout"; "protocol"; "pool" ]
        [ ("oauth", oauth); ("timeout", timeout) ]
  | _ -> config

let mcp_handler state request operation params =
  let directory = location_directory state request in
  let loc value = location_data_at directory value in
  let server = Option.value (List.assoc_opt "server" params) ~default:"" in
  let servers = collection state "mcp" in
  let find_server () =
    List.find_opt
      (fun item -> string_field item "name" = Some server)
      !servers
  in
  match operation with
  | "experimental.mcp.add" -> (
      match parse_body request with
      | Error response -> Some response
      | Ok payload -> (
          match Json.find "config" payload with
          | None -> Some (invalid ~field:"config" "config is required")
          | Some config ->
              (match state.mcp_provider with
               | Some provider ->
                   provider.mcp_add directory server (mcp_add_config config)
               | None ->
                   let item =
                     Json.Object
                       [
                         ("name", Json.String server);
                         ( "status",
                           Json.Object [ ("status", Json.String "pending") ] );
                       ]
                   in
                   servers :=
                     List.sort
                       (fun a b ->
                         Fuzzy.locale_compare
                           (Option.value (string_field a "name") ~default:"")
                           (Option.value (string_field b "name") ~default:""))
                       (List.filter
                          (fun candidate ->
                            string_field candidate "name" <> Some server)
                          !servers
                       @ [ item ]));
              Some no_content))
  | "experimental.mcp.remove" -> (
      match state.mcp_provider with
      | Some provider ->
          if provider.mcp_remove directory server then Some no_content
          else Some (mcp_not_found server)
      | None ->
          if find_server () = None then Some (mcp_not_found server)
          else begin
            servers :=
              List.filter
                (fun candidate -> string_field candidate "name" <> Some server)
                !servers;
            Some no_content
          end)
  | "experimental.mcp.connect" | "experimental.mcp.disconnect" -> (
      match state.mcp_provider with
      | Some provider ->
          let ok =
            if operation = "experimental.mcp.connect" then
              provider.mcp_connect directory server
            else provider.mcp_disconnect directory server
          in
          if ok then Some no_content else Some (mcp_not_found server)
      | None -> (
      match find_server () with
      | None -> Some (mcp_not_found server)
      | Some _ ->
          let status =
            if operation = "experimental.mcp.connect" then "connected"
            else "disabled"
          in
          servers :=
            List.map
              (fun item ->
                if string_field item "name" = Some server then
                  merge
                    (Json.Object
                       [
                         ( "status",
                           Json.Object
                             [ ("status", Json.String status) ] );
                       ])
                    item
                else item)
              !servers;
          Some no_content))
  | "mcp.resource.catalog" ->
      Some
        (loc
           (match state.mcp_provider with
            | Some provider -> provider.mcp_catalog directory
            | None ->
                Json.Object
                  [
                    ( "resources",
                      Json.Array !(collection state "mcp_resource") );
                    ( "templates",
                      Json.Array
                        !(collection state "mcp_resource_template") );
                  ]))
  | "experimental.mcp.app.resource" | "experimental.mcp.app.call" -> (
      match parse_body request with
      | Error response -> Some response
      | Ok payload -> (
          match state.mcp_provider with
          | Some provider -> (
              (* handlers/mcp.ts appResource/appCall over the live
                 registry; the wiring owns the apps gate and the
                 per-tool visibility check. *)
              let result =
                if operation = "experimental.mcp.app.resource" then
                  provider.mcp_app_resource directory server
                    (Option.value (string_field payload "uri") ~default:"")
                else
                  provider.mcp_app_call directory server
                    (Option.value (string_field payload "name") ~default:"")
                    (Option.value (Json.find "arguments" payload)
                       ~default:(Json.Object []))
              in
              match result with
              | Ok value -> Some (loc value)
              | Error message ->
                  if
                    String.length message >= 20
                    && String.sub message 0 20 = "MCP server not found"
                  then Some (mcp_not_found server)
                  else Some (forbidden message))
          | None ->
              let session_id =
                Option.value (string_field payload "sessionID") ~default:""
              in
              if find_server () = None then
                if operation = "experimental.mcp.app.resource" then
                  Some (mcp_not_found server)
                else
                  Some
                    (loc
                       (Json.Object
                          [
                            ("isError", Json.Bool true);
                            ("content", Json.Array []);
                          ]))
              else if session_id = "" then
                Some (invalid ~field:"sessionID" "sessionID is required")
              else if operation = "experimental.mcp.app.resource" then
                Some
                  (loc
                     (Json.Object
                        [
                          ("server", Json.String server);
                          ( "uri",
                            Json.String
                              (Option.value (string_field payload "uri")
                                 ~default:"") );
                          ("contents", Json.Array []);
                        ]))
              else
                Some
                  (loc
                     (Json.Object
                        [
                          ("isError", Json.Bool false);
                          ("content", Json.Array []);
                        ]))))
  | "experimental.mcp.clientToken" ->
      let name =
        Option.value (Http_server.query_param request "name") ~default:""
      in
      let name_ok =
        name <> ""
        && String.for_all
             (fun c ->
               (c >= 'a' && c <= 'z')
               || (c >= 'A' && c <= 'Z')
               || (c >= '0' && c <= '9')
               || c = '_' || c = '-')
             name
      in
      if
        (not name_ok)
        || Http_server.header request "x-opencode-ticket" <> Some "1"
        || not (Pty_socket.origin_allowed request)
      then Some (forbidden "Invalid client MCP connect token request")
      else
        let token =
          Pty.Ticket.issue state.tickets
            {
              Pty.Ticket.pty_id = None;
              mcp_client = Some name;
              directory = Some directory;
              workspace_id = None;
            }
        in
        Some (loc (Pty.Ticket.json token))
  | "experimental.mcp.client" ->
      (* WebSocket upgrade is taken over by the serve loop hook;
         a plain request gets the forbidden answer. *)
      Some
        {
          Http_server.status = 403;
          headers = [];
          body = "";
        }
  | _ -> None

let plugin_handler state request operation params =
  ignore params;
  let directory = location_directory state request in
  let loc value = location_data_at directory value in
  let plugins = !(collection state "plugin") in
  let package_targets =
    List.filter_map
      (fun item ->
        match Json.find "source" item with
        | Some source when string_field source "type" = Some "package" ->
            string_field source "target"
        | _ -> None)
      plugins
    |> List.sort_uniq String.compare
  in
  match operation with
  | "plugin.gui" -> (
      let id =
        Option.value (Http_server.query_param request "id") ~default:""
      in
      match
        List.find_opt
          (fun item -> string_field item "id" = Some id)
          plugins
      with
      | Some item -> (
          match Json.find "gui" item with
          | Some gui -> Some (loc gui)
          | None ->
              Some
                (error "PluginNotFoundError"
                   [ ("pluginID", Json.String id) ]
                   ("No active plugin with a ./gui-experimental manifest: "
                   ^ id)))
      | None ->
          Some
            (error "PluginNotFoundError"
              [ ("pluginID", Json.String id) ]
              ("No active plugin with a ./gui-experimental manifest: " ^ id)))
  | "plugin.check" -> (
      match parse_body request with
      | Error response -> Some response
      | Ok payload -> (
          match string_field payload "target" with
          | Some target when not (List.mem target package_targets) ->
              Some
                (invalid ~field:"target"
                   ("Plugin package is not in the current server inventory: "
                   ^ target))
          | _ -> Some (loc (Json.Array plugins))))
  | "plugin.update" -> (
      match parse_body request with
      | Error response -> Some response
      | Ok payload ->
          let targets =
            match Json.find "targets" payload with
            | Some (Json.Array items) ->
                List.filter_map Json.as_string items
            | _ -> []
          in
          let unknown =
            List.filter (fun t -> not (List.mem t package_targets)) targets
          in
          if unknown <> [] then
            Some
              (invalid ~field:"targets"
                 ("Plugin packages are not in the current server inventory: "
                 ^ String.concat ", " unknown))
          else Some no_content)
  | _ -> None

(* --- push (handlers/push.ts + schema/push.ts) --- *)



let push_base64_encode data =
  let alphabet =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  in
  let n = String.length data in
  let buf = Buffer.create ((n + 2) / 3 * 4) in
  let rec go i =
    if i < n then begin
      let a = Char.code data.[i] in
      let b = if i + 1 < n then Char.code data.[i + 1] else 0 in
      let c = if i + 2 < n then Char.code data.[i + 2] else 0 in
      Buffer.add_char buf alphabet.[a lsr 2];
      Buffer.add_char buf alphabet.[((a land 3) lsl 4) lor (b lsr 4)];
      Buffer.add_char buf
        (if i + 1 < n then alphabet.[((b land 15) lsl 2) lor (c lsr 6)]
         else '=');
      Buffer.add_char buf (if i + 2 < n then alphabet.[c land 63] else '=');
      go (i + 3)
    end
  in
  go 0;
  Buffer.contents buf


let push_device_json (device : push_device) =
  Json.Object
    [
      ("id", Json.String device.id);
      ("name", Json.String device.name);
      ("platform", Json.String device.platform);
      ("expiresAt", Json.Number (string_of_int device.expires_at));
      ( "settings",
        Json.Object [ ("default", Json.String device.default_level) ] );
      ("paused", Json.Bool device.paused);
      ("sessions", Json.Object device.sessions);
      ( "time",
        Json.Object
          [
            ("created", Json.Number (string_of_int device.created));
            ("updated", Json.Number (string_of_int device.updated));
          ] );
    ]

let push_device_not_found id =
  error "PushDeviceNotFoundError"
    [ ("deviceID", Json.String id) ]
    ("Push device not found: " ^ id)

(* Push expiry on the write faces (core/src/push/list.ts):
   checkBell rejects an until that is not in the future,
   setSettings does the same for a paused settings and drops
   until when unpaused; the read/sender prune is prune_push
   above. An expired device is not found for update/device
   bells and counts as absent on register. *)
let live_push_device state device_id =
  match Hashtbl.find_opt state.push_devices device_id with
  | Some device when device.expires_at > now_ms () -> Some device
  | _ -> None

let bell_of payload =
  match string_field payload "level" with
  | Some ("all" | "attention" | "none" as level) ->
      if bell_expired payload then
        Error (invalid "until must be in the future")
      else
        Ok
          (Json.Object
             ([ ("level", Json.String level) ]
             @ match Json.find "until" payload with
               | Some until -> [ ("until", until) ]
               | None -> []))
  | _ -> Error (invalid "level must be one of all, attention, none")

(* rejectSubagent (handlers/push.ts): a subagent's notifications
   follow its top-level session's bell, so setting a bell on a
   session with a parentID fails InvalidRequestError before
   requireDevice/checkBell. An unknown session is not rejected
   (sessions.get is Option-wrapped); removes never reject. The
   parent comes from the registered session lookup, falling back
   to stored session metadata when no lookup is registered. *)
let push_reject_subagent state session_id =
  let parent_id =
    match state.push_session_lookup with
    | Some lookup -> (
        match lookup session_id with
        | Some info -> info.Push_sender.parent_id
        | None -> None)
    | None -> (
        match state.db with
        | Some db -> (
            match Sqlite_store.get_session_metadata db session_id with
            | Ok (Some session) -> session.Session.parentID
            | _ -> None)
        | None -> None)
  in
  match parent_id with
  | Some parent when parent <> "" ->
      Some
        (invalid
           "Set the bell on the top-level session, not on a subagent")
  | _ -> None

let push_handler state request operation params =
  let device_id =
    Option.value (List.assoc_opt "deviceID" params) ~default:""
  in
  let session_id =
    Option.value (List.assoc_opt "sessionID" params) ~default:""
  in
  match operation with
  | "experimental.push.get" ->
      prune_push state;
      let devices =
        Hashtbl.fold (fun _ device acc -> device :: acc) state.push_devices []
        |> List.sort (fun a b -> String.compare a.id b.id)
        |> List.map push_device_json
      in
      let sessions =
        Hashtbl.fold
          (fun id bell acc -> (id, bell) :: acc)
          state.push_session_bells []
      in
      Some
        (data
           (Json.Object
              [
                ("settings", state.push_settings);
                ("devices", Json.Array devices);
                ("sessions", Json.Object sessions);
              ]))
  | "experimental.push.device.register" -> (
      match parse_body request with
      | Error response -> Some response
      | Ok payload -> (
          match
            ( string_field payload "callbackURL",
              string_field payload "publicKey",
              string_field payload "platform",
              string_field payload "name" )
          with
          | Some callback_url, Some phone_key, Some platform, Some name ->
              if platform <> "android" && platform <> "ios" then
                Some (invalid "platform must be android or ios")
              else if
                not
                  (let prefix = "https://" in
                   String.length callback_url > String.length prefix
                   && String.sub callback_url 0 (String.length prefix)
                      = prefix
                   &&
                   let rest =
                     String.sub callback_url (String.length prefix)
                       (String.length callback_url - String.length prefix)
                   in
                   let authority =
                     match String.index_opt rest '/' with
                     | Some index -> String.sub rest 0 index
                     | None -> rest
                   in
                   authority <> "" && not (String.contains authority '@'))
              then
                Some
                  (invalid
                     "callbackURL must be an https URL with no username or \
                      password")
              else if
                (match
                   Option.bind (Json.find "expiresAt" payload) Json.as_int
                 with
                | Some expires_at -> expires_at <= now_ms ()
                | None -> true)
              then Some (invalid "expiresAt must be in the future")
              else
                let now = now_ms () in
                let existing : push_device option =
                  live_push_device state device_id in
                let default_level =
                  match Json.find "settings" payload with
                  | Some settings -> (
                      match string_field settings "default" with
                      | Some level -> level
                      | None ->
                          Option.fold existing ~none:"all"
                            ~some:(fun d -> d.default_level))
                  | None ->
                      Option.fold existing ~none:"all"
                        ~some:(fun d -> d.default_level)
                in
                let agreement =
                  match existing with
                  | Some device when device.phone_key = phone_key ->
                      Some (device.server_key, device.secret)
                  | _ -> (
                      match
                        Push_crypto.agree ~phone_key ~id:device_id
                      with
                      | Some agreement ->
                          Some (agreement.server_key, agreement.secret)
                      | None -> None)
                in
                (match agreement with
                | None ->
                    Some
                      (invalid
                         "publicKey must be a base64 uncompressed P-256 \
                          public key")
                | Some (server_key, secret) ->
                let device : push_device =
                  {
                    id = device_id;
                    name;
                    platform;
                    callback_url;
                    phone_key;
                    server_key;
                    secret;
                    expires_at =
                      Option.value
                        (Option.bind (Json.find "expiresAt" payload)
                           Json.as_int)
                        ~default:0;
                    default_level;
                    paused =
                      Option.fold existing ~none:false ~some:(fun d -> d.paused);
                    sessions =
                      Option.fold existing ~none:[] ~some:(fun d -> d.sessions);
                    created =
                      Option.fold existing ~none:now
                        ~some:(fun (d : push_device) -> d.created);
                    updated = now;
                  }
                in
                Hashtbl.replace state.push_devices device_id device;
                persist_push state;
                Some
                  (data
                     (Json.Object
                        [ ("publicKey", Json.String device.server_key) ])))
          | _ ->
              Some
                (invalid
                   "callbackURL, publicKey, platform and name are required")))
  | "experimental.push.device.remove" ->
      Hashtbl.remove state.push_devices device_id;
      persist_push state;
      Some no_content
  | "experimental.push.device.update" -> (
      match live_push_device state device_id with
      | None -> Some (push_device_not_found device_id)
      | Some device -> (
          match parse_body request with
          | Error response -> Some response
          | Ok payload ->
              (match Json.find "paused" payload with
              | Some (Json.Bool paused) -> device.paused <- paused
              | _ -> ());
              (match Json.find "settings" payload with
              | Some settings -> (
                  match string_field settings "default" with
                  | Some level -> device.default_level <- level
                  | None -> ())
              | None -> ());
              device.sessions <- live_bells device.sessions;
              device.updated <- now_ms ();
              persist_push state;
              Some (data (push_device_json device))))
  | "experimental.push.device.session.set" -> (
      match push_reject_subagent state session_id with
      | Some response -> Some response
      | None -> (
      match live_push_device state device_id with
      | None -> Some (push_device_not_found device_id)
      | Some device -> (
          match parse_body request with
          | Error response -> Some response
          | Ok payload -> (
              match bell_of payload with
              | Error response -> Some response
              | Ok bell ->
                  device.sessions <-
                    (session_id, bell)
                    :: List.remove_assoc session_id device.sessions;
                  device.updated <- now_ms ();
                  persist_push state;
                  Some (data bell)))))
  | "experimental.push.device.session.remove" -> (
      match live_push_device state device_id with
      | None -> Some (push_device_not_found device_id)
      | Some device ->
          device.sessions <- List.remove_assoc session_id device.sessions;
          device.updated <- now_ms ();
          persist_push state;
          Some no_content)
  | "experimental.push.session.set" -> (
      match push_reject_subagent state session_id with
      | Some response -> Some response
      | None -> (
      match parse_body request with
      | Error response -> Some response
      | Ok payload -> (
          match bell_of payload with
          | Error response -> Some response
          | Ok bell ->
              Hashtbl.replace state.push_session_bells session_id bell;
              persist_push state;
              Some (data bell))))
  | "experimental.push.session.remove" ->
      Hashtbl.remove state.push_session_bells session_id;
      persist_push state;
      Some no_content
  | "experimental.push.settings.set" -> (
      match parse_body request with
      | Error response -> Some response
      | Ok payload -> (
          match Json.find "paused" payload with
          | Some (Json.Bool true) when bell_expired payload ->
              Some (invalid "until must be in the future")
          | Some (Json.Bool paused) ->
              let settings =
                if paused then
                  Json.Object
                    ([ ("paused", Json.Bool true) ]
                    @ match Json.find "until" payload with
                      | Some until -> [ ("until", until) ]
                      | None -> [])
                else Json.Object [ ("paused", Json.Bool false) ]
              in
              state.push_settings <- settings;
              persist_push state;
              Some (data settings)
          | _ -> Some (invalid "paused is required")))
  | _ -> None


(* --- artifact / automation / blob / secret / browser / credential /
   project.update / permission.saved.update ---
   handlers/{artifact,automation,blob,env-secret,experimental/
   browser-tunnel,credential,project,permission}.ts. *)

let flag_enabled state name =
  match Json.find name state.flags with
  | Some (Json.Bool value) -> value
  | _ -> (
      match Sys.getenv_opt "OPENCODE_FLAGS" with
      | Some overrides ->
          String.split_on_char ',' overrides
          |> List.exists (fun item -> Http_server.trim item = name)
      | None -> false)

(* automation.ts prepare/resolveAction/list session resolution:
   the creating Session is looked up first (Session.NotFoundError
   mapped by handlers/automation.ts missingSession), a workspace
   session may not create, directory/projectID come from the
   owner, a prompt target Session must exist in the same project,
   a subagent target needs the owner as parent, and shell/code
   actions need a session. PromptActionInput.to defaults to the
   creating Session (defaultTarget); the stored PromptAction.to
   is required. Create's owner is the payload sessionID, update's
   owner is the stored creating Session (a deleted owner reads as
   no owner, existing() in the original). Existence is checked
   through the fed session lookup, else the attached database;
   with neither it is unverifiable and rides as before. *)
type automation_session =
  [ `Known of string * string * string option
  | `Unknown
  | `Unverifiable ]

let automation_session state session_id : automation_session =
  match state.automation_session_lookup with
  | Some lookup -> (
      match lookup session_id with
      | Some info -> `Known info
      | None -> `Unknown)
  | None -> (
      match state.db with
      | Some db -> (
          match Sqlite_store.get_session_metadata db session_id with
          | Ok (Some session) ->
              `Known
                ( session.Session.projectID,
                  session.Session.location.directory,
                  session.Session.location.workspaceID )
          | _ -> `Unknown)
      | None -> `Unverifiable)

let automation_session_not_found session_id =
  error "SessionNotFoundError"
    [ ("sessionID", Json.String session_id) ]
    ("Session not found: " ^ session_id)

(* --- artifacts --- *)

let artifacts_disabled state =
  if flag_enabled state "artifacts" then None
  else
    Some
      (forbidden
         "Artifacts are disabled; set experimental.artifacts in config")

let artifact_not_found id =
  error "ArtifactNotFoundError"
    [ ("artifactID", Json.String id) ]
    ("Artifact not found: " ^ id)

let artifact_invalid ?field message =
  invalid ~kind:"artifact_invalid" ?field message

let artifact_files payload =
  match Json.find "files" payload with
  | Some (Json.Object fields) ->
      Some
        (List.filter_map
           (fun (path, value) ->
             match value with
             | Json.String content -> Some (path, content)
             | _ -> None)
           fields)
  | _ -> None

(* artifact.ts normalizePath/readManifest/readBundle/inlineFiles:
   artifact.json splits published files into public assets, the
   private server bundle + migrations, and everything else stays
   out of the snapshot. The local provider serves the snapshot
   (capabilities [static], audience local), so a bundle needing
   spa/server-code/bindings/crons is refused with the original
   requireSupport wording. *)
let artifact_manifest_file = "artifact.json"

let normalize_artifact_path raw =
  let trimmed =
    String.map (fun c -> if c = '\\' then '/' else c) raw
  in
  let rec strip_prefix prefix value =
    if
      String.length value >= String.length prefix
      && String.sub value 0 (String.length prefix) = prefix
    then
      strip_prefix prefix
        (String.sub value (String.length prefix)
           (String.length value - String.length prefix))
    else value
  in
  let trimmed = strip_prefix "./" trimmed in
  let trimmed = strip_prefix "/" trimmed in
  if trimmed = "" || String.contains trimmed '\x00' then
    Error
      (artifact_invalid ~field:"files"
         (Printf.sprintf "Invalid artifact file path: %s"
            (Json.to_string (Json.String raw))))
  else
    let segments = String.split_on_char '/' trimmed in
    if
      List.exists
        (fun part -> part = "" || part = "." || part = "..")
        segments
    then
      Error
        (artifact_invalid ~field:"files"
           (Printf.sprintf "Artifact file path must stay relative: %s"
              (Json.to_string (Json.String raw))))
    else Ok (String.concat "/" segments)

let normalize_artifact_files files =
  if files = [] then
    Error
      (artifact_invalid ~field:"files"
         "Artifact must include at least one file")
  else
    let rec go acc = function
      | [] -> Ok (List.rev acc)
      | (path, content) :: rest -> (
          match normalize_artifact_path path with
          | Error _ as error -> error
          | Ok clean ->
              go
                ((clean, content)
                 :: List.filter (fun (name, _) -> name <> clean) acc)
                rest)
    in
    go [] files

type artifact_manifest = {
  assets : string option;
  spa : bool;
  server : string option;
  bindings : Json.t list;
  crons : Json.t list;
}

let empty_manifest =
  { assets = None; spa = false; server = None; bindings = []; crons = [] }

let manifest_json manifest =
  Json.Object
    ((match manifest.assets with
      | Some assets -> [ ("assets", Json.String assets) ]
      | None -> [])
    @ [ ("spa", Json.Bool manifest.spa) ]
    @ (match manifest.server with
       | Some server -> [ ("server", Json.String server) ]
       | None -> [])
    @ [
        ("bindings", Json.Array manifest.bindings);
        ("crons", Json.Array manifest.crons);
      ])

let manifest_of_json = function
  | Some (Json.Object fields) ->
      let string name =
        match List.assoc_opt name fields with
        | Some (Json.String value) -> Some value
        | _ -> None
      in
      let array name =
        match List.assoc_opt name fields with
        | Some (Json.Array items) -> items
        | _ -> []
      in
      {
        assets = string "assets";
        spa = List.assoc_opt "spa" fields = Some (Json.Bool true);
        server = string "server";
        bindings = array "bindings";
        crons = array "crons";
      }
  | _ -> empty_manifest

(* readManifest: declared artifact.json + normalized roots. *)
let read_artifact_manifest raw =
  let invalid_manifest message =
    Error
      (artifact_invalid ~field:"files"
         ("Invalid artifact.json: " ^ message))
  in
  match Json.parse raw with
  | Error message -> invalid_manifest (Json.error_to_string message)
  | Ok (Json.Object fields) -> (
      let opt_string name =
        match List.assoc_opt name fields with
        | None -> Ok None
        | Some (Json.String value) -> Ok (Some value)
        | Some _ -> invalid_manifest (name ^ " must be a string")
      in
      let opt_bool name =
        match List.assoc_opt name fields with
        | None -> Ok false
        | Some (Json.Bool value) -> Ok value
        | Some _ -> invalid_manifest (name ^ " must be a boolean")
      in
      let opt_array name =
        match List.assoc_opt name fields with
        | None -> Ok []
        | Some (Json.Array items) -> Ok items
        | Some _ -> invalid_manifest (name ^ " must be an array")
      in
      (* schema/artifact.ts Binding/Cron: name + kind literal +
         optional migrations string array; schedule + optional
         path. Anything else does not decode. *)
      let validate_bindings bindings =
        let rec go index = function
          | [] -> Ok bindings
          | Json.Object fields :: rest ->
              let name_ok =
                match List.assoc_opt "name" fields with
                | Some (Json.String _) -> true
                | _ -> false
              in
              let kind_ok =
                match List.assoc_opt "kind" fields with
                | Some
                    (Json.String ("sqlite" | "kv" | "blob")) ->
                    true
                | _ -> false
              in
              let migrations_ok =
                match List.assoc_opt "migrations" fields with
                | None -> true
                | Some (Json.Array items) ->
                    List.for_all
                      (function Json.String _ -> true | _ -> false)
                      items
                | Some _ -> false
              in
              if not name_ok then
                invalid_manifest
                  (Printf.sprintf "bindings[%d].name must be a string" index)
              else if not kind_ok then
                invalid_manifest
                  (Printf.sprintf
                     "bindings[%d].kind must be one of sqlite, kv, blob"
                     index)
              else if not migrations_ok then
                invalid_manifest
                  (Printf.sprintf
                     "bindings[%d].migrations must be an array of strings"
                     index)
              else go (index + 1) rest
          | _ :: _ ->
              invalid_manifest
                (Printf.sprintf "bindings[%d] must be an object" index)
        in
        go 0 bindings
      in
      let validate_crons crons =
        let rec go index = function
          | [] -> Ok crons
          | Json.Object fields :: rest ->
              let schedule_ok =
                match List.assoc_opt "schedule" fields with
                | Some (Json.String _) -> true
                | _ -> false
              in
              let path_ok =
                match List.assoc_opt "path" fields with
                | None | Some (Json.String _) -> true
                | Some _ -> false
              in
              if not schedule_ok then
                invalid_manifest
                  (Printf.sprintf "crons[%d].schedule must be a string" index)
              else if not path_ok then
                invalid_manifest
                  (Printf.sprintf "crons[%d].path must be a string" index)
              else go (index + 1) rest
          | _ :: _ ->
              invalid_manifest
                (Printf.sprintf "crons[%d] must be an object" index)
        in
        go 0 crons
      in
      let bindings_result =
        match opt_array "bindings" with
        | Ok bindings -> validate_bindings bindings
        | Error _ as error -> error
      in
      let crons_result =
        match opt_array "crons" with
        | Ok crons -> validate_crons crons
        | Error _ as error -> error
      in
      match
        ( opt_string "assets",
          opt_string "server",
          opt_bool "spa",
          bindings_result,
          crons_result )
      with
      | Ok assets, Ok server, Ok spa, Ok bindings, Ok crons ->
          let normalize_opt = function
            | None -> Ok None
            | Some value -> (
                match normalize_artifact_path value with
                | Ok clean -> Ok (Some clean)
                | Error _ as error -> error)
          in
          (match (normalize_opt assets, normalize_opt server) with
           | Ok assets, Ok server ->
               let migrations =
                 List.concat_map
                   (fun binding ->
                     match binding with
                     | Json.Object fields -> (
                         match List.assoc_opt "migrations" fields with
                         | Some (Json.Array items) ->
                             List.filter_map Json.as_string items
                         | _ -> [])
                     | _ -> [])
                   bindings
               in
               let rec normalize_all acc = function
                 | [] -> Ok (List.rev acc)
                 | value :: rest -> (
                     match normalize_artifact_path value with
                     | Ok clean -> normalize_all (clean :: acc) rest
                     | Error _ as error -> error)
               in
               (match normalize_all [] migrations with
                | Ok migrations ->
                    Ok
                      ( { assets; spa; server; bindings; crons },
                        migrations )
                | Error _ as error -> error)
           | Error _ as error, _ -> error
           | _, (Error _ as error) -> error)
      | Error _ as error, _, _, _, _ -> error
      | _, (Error _ as error), _, _, _ -> error
      | _, _, (Error _ as error), _, _ -> error
      | _, _, _, (Error _ as error), _ -> error
      | _, _, _, _, (Error _ as error) -> error)
  | Ok _ -> invalid_manifest "expected an object"

let artifact_within root path =
  path = root
  || (String.length path > String.length root
      && String.sub path 0 (String.length root + 1) = root ^ "/")

let resolve_artifact_entry files requested =
  match requested with
  | Some entry -> (
      match normalize_artifact_path entry with
      | Error _ as error -> error
      | Ok clean ->
          if List.mem_assoc clean files then Ok clean
          else
            Error
              (artifact_invalid ~field:"entry"
                 ("Entry file not found in files: " ^ clean)))
  | None ->
      if List.mem_assoc "index.html" files then Ok "index.html"
      else if List.mem_assoc "index.md" files then Ok "index.md"
      else if List.length files = 1 then Ok (fst (List.hd files))
      else
        Error
          (artifact_invalid ~field:"entry"
             "Include \"index.html\" or \"index.md\", or specify \
              \"entry\" when publishing multiple files")

type artifact_bundle = {
  entry : string;
  manifest : artifact_manifest;
  published : (string * string) list;
  needs : string list;
  (* bundle.input: public assets (folder stripped) and the private
     server bundle/migrations, split exactly as readBundle does.
     Without a manifest every file is an asset; with server only,
     assets is empty and the server files are not assets. *)
  assets : (string * string) list;
  server_files : (string * string) list;
}

let bundle_needs manifest has_assets =
  (if has_assets then [ "static" ] else [])
  @ (if manifest.spa then [ "spa" ] else [])
  @ (if manifest.server = None then [] else [ "server-code" ])
  @ List.filter_map
      (fun binding ->
        match binding with
        | Json.Object fields -> (
            match List.assoc_opt "kind" fields with
            | Some (Json.String kind) -> Some kind
            | _ -> None)
        | _ -> None)
      manifest.bindings
  @ if manifest.crons = [] then [] else [ "cron" ]

(* readBundle: split into entry/manifest/published snapshot. *)
let read_artifact_bundle files requested previous =
  match List.assoc_opt artifact_manifest_file files with
  | None ->
      let requested =
        match requested with
        | Some _ as value -> value
        | None -> (
            match previous with
            | Some entry when List.mem_assoc entry files -> Some entry
            | _ -> None)
      in
      (match resolve_artifact_entry files requested with
       | Error _ as error -> error
       | Ok entry ->
           Ok
             {
               entry;
               manifest = empty_manifest;
               published = files;
               needs = bundle_needs empty_manifest true;
               assets = files;
               server_files = [];
             })
  | Some raw -> (
      match read_artifact_manifest raw with
      | Error _ as error -> error
      | Ok (manifest, migrations) ->
          let invalid reason =
            Error (artifact_invalid ~field:"files" reason)
          in
          if manifest.assets = None && manifest.server = None then
            invalid
              "artifact.json must name an assets folder, a server \
               bundle, or both"
          else if
            manifest.server = None
            && (manifest.bindings <> [] || manifest.crons <> [])
          then
            invalid
              "artifact.json's bindings and crons need a server bundle"
          else
            let roots =
              List.filter_map Fun.id
                [ manifest.assets; manifest.server ]
              @ migrations @ [ artifact_manifest_file ]
            in
            let rec overlap = function
              | [] -> None
              | root :: rest -> (
                  match
                    List.find_opt
                      (fun other ->
                        artifact_within root other
                        || artifact_within other root)
                      rest
                  with
                  | Some other -> Some (root, other)
                  | None -> overlap rest)
            in
            (match overlap roots with
             | Some (a, b) ->
                 invalid
                   (Printf.sprintf
                      "artifact.json's %s and %s overlap; keep assets, \
                       server and migrations apart"
                      a b)
             | None ->
                 let asset_files =
                   match manifest.assets with
                   | None -> []
                   | Some assets ->
                       List.filter_map
                         (fun (path, content) ->
                           let prefix = assets ^ "/" in
                           if
                             String.length path > String.length prefix
                             && String.sub path 0 (String.length prefix)
                                = prefix
                           then
                             Some
                               ( String.sub path (String.length prefix)
                                   (String.length path
                                   - String.length prefix),
                                 content )
                           else None)
                         files
                 in
                 if manifest.assets <> None && asset_files = [] then
                   invalid
                     (Printf.sprintf
                        "artifact.json's assets folder %s has no files"
                        (Option.value manifest.assets ~default:""))
                 else if
                   manifest.server <> None
                   && not
                        (List.mem_assoc
                           (Option.value manifest.server ~default:"")
                           files)
                 then
                   invalid
                     (Printf.sprintf
                        "artifact.json's server bundle %s is missing"
                        (Option.value manifest.server ~default:""))
                 else
                   let empty_migration =
                     List.find_opt
                       (fun root ->
                         not
                           (List.exists
                              (fun (path, _) ->
                                artifact_within root path && path <> root)
                              files))
                       migrations
                   in
                   (match empty_migration with
                    | Some root ->
                        invalid
                          (Printf.sprintf
                             "artifact.json's migrations folder %s has \
                              no files"
                             root)
                    | None ->
                        if
                          manifest.spa
                          && not (List.mem_assoc "index.html" asset_files)
                        then
                          invalid
                            (Printf.sprintf
                               "A single-page app needs %s/index.html"
                               (Option.value manifest.assets
                                  ~default:"its assets folder"))
                        else
                          let server_roots =
                            List.filter_map Fun.id [ manifest.server ]
                            @ migrations
                          in
                          let server_files =
                            List.filter
                              (fun (path, _) ->
                                List.exists
                                  (fun root -> artifact_within root path)
                                  server_roots)
                              files
                          in
                          let entry_result =
                            if manifest.spa then Ok "index.html"
                            else if manifest.assets = None then
                              Ok
                                (Option.value manifest.server
                                   ~default:artifact_manifest_file)
                            else
                              let requested =
                                match requested with
                                | Some _ as value -> value
                                | None -> (
                                    match previous with
                                    | Some entry
                                      when List.mem_assoc entry asset_files
                                      ->
                                        Some entry
                                    | _ -> None)
                              in
                              resolve_artifact_entry asset_files requested
                          in
                          (match entry_result with
                           | Error _ as error -> error
                           | Ok entry ->
                               let published =
                                 List.filter
                                   (fun (path, _) ->
                                     path = artifact_manifest_file
                                     || (match manifest.assets with
                                         | Some assets ->
                                             artifact_within assets path
                                         | None -> false)
                                     || List.mem_assoc path server_files)
                                   files
                               in
                               Ok
                                 {
                                   entry;
                                   manifest;
                                   published;
                                   needs =
                                     bundle_needs manifest
                                       (asset_files <> []);
                                   assets = asset_files;
                                   server_files;
                                 }))))

(* inlineFiles: UTF-8 text up to 64 KiB a file and 256 KiB in
   all, entry first then by path; the rest are omitted by size. *)
let inline_artifact_files files entry =
  let sorted =
    List.sort
      (fun (a, _) (b, _) ->
        match (a = entry, b = entry) with
        | true, false -> -1
        | false, true -> 1
        | _ -> String.compare a b)
      files
  in
  let total = ref 0 in
  List.fold_left
    (fun (included, omitted) (path, content) ->
      let size = String.length content in
      if
        size > 64 * 1024
        || !total + size > 256 * 1024
        || not (Tool_edit.is_valid_utf8 content)
      then (included, (path, Json.Number (string_of_int size)) :: omitted)
      else begin
        total := !total + size;
        ((path, Json.String content) :: included, omitted)
      end)
    ([], []) sorted
  |> fun (included, omitted) -> (List.rev included, List.rev omitted)

let artifact_files_of_item item =
  match Json.find "files" item with
  | Some (Json.Object fields) ->
      List.filter_map
        (fun (path, value) ->
          match value with
          | Json.String content -> Some (path, content)
          | _ -> None)
        fields
  | _ -> []

let artifact_snapshot_entry item =
  let info =
    match Json.find "info" item with Some info -> info | None -> item
  in
  let entry = Option.value (string_field info "entry") ~default:"" in
  let manifest = manifest_of_json (Json.find "manifest" item) in
  match manifest.assets with
  | Some assets -> assets ^ "/" ^ entry
  | None -> entry

let artifact_info_json item =
  match Json.find "info" item with Some info -> info | None -> item


(* --- artifact providers on the server routes (artifact.ts
   Service over the provider registry): local serves from this
   server; a named non-local provider, or a non-local default
   (Console while connected), publishes through the provider.
   The registry is the same one the artifact tools read
   (Artifact_provider.active, filled by the CLI). --- *)

let artifact_local_provider : Artifact_provider.provider =
  {
    id = "local";
    name = "Local";
    capabilities = [ "static" ];
    audiences = [ "local" ];
    default_audience = "local";
    prompt = Artifact_provider.local_prompt;
    destination = (fun _target -> Ok "local");
    create =
      (fun input ->
        Ok
          {
            Artifact_provider.url =
              Some ("/api/experimental/artifacts/" ^ input.id ^ "/view/");
            receipt = None;
          });
    update =
      (fun id _input ->
        Ok
          {
            Artifact_provider.url =
              Some ("/api/experimental/artifacts/" ^ id ^ "/view/");
            receipt = None;
          });
    read = (fun _ _ -> Error "local artifacts read through the server");
    delete = (fun _ _ -> Ok ());
  }

let artifact_providers () =
  match !Artifact_provider.active.Artifact_provider.providers with
  | [] -> [ artifact_local_provider ]
  | providers ->
      if List.exists (fun p -> p.Artifact_provider.id = "local") providers
      then providers
      else artifact_local_provider :: providers

let artifact_default_provider_id () =
  match Artifact_provider.default_provider !Artifact_provider.active with
  | Some provider -> provider.Artifact_provider.id
  | None -> "local"

let artifact_resolve_provider requested =
  let target =
    Option.value requested ~default:(artifact_default_provider_id ())
  in
  match
    List.find_opt
      (fun p -> p.Artifact_provider.id = target)
      (artifact_providers ())
  with
  | Some provider -> Ok provider
  | None ->
      Error
        (error "ProviderNotFoundError"
           [ ("providerID", Json.String target) ]
           ("Artifact provider not found: " ^ target))

let artifact_provider_error (provider : Artifact_provider.provider) message =
  unavailable provider.id message

(* requireSupport: checked before any upload; the providers it
   suggests need the chosen audience only when one was chosen. *)
let artifact_require_support (provider : Artifact_provider.provider) needs
    visibility chosen =
  let fits (item : Artifact_provider.provider) audience =
    (match audience with
     | None -> true
     | Some audience -> List.mem audience item.audiences)
    && List.for_all (fun need -> List.mem need item.capabilities) needs
  in
  if fits provider (Some visibility) then Ok ()
  else
    let lacks =
      List.filter
        (fun need -> not (List.mem need provider.capabilities))
        needs
      @
      if List.mem visibility provider.audiences then []
      else [ visibility ^ " artifacts" ]
    in
    let capable =
      List.filter (fun item -> fits item chosen) (artifact_providers ())
    in
    Error
      (artifact_invalid ~field:"provider"
         (Printf.sprintf
            "Provider %s can't publish this artifact: it doesn't \
             support %s. %s"
            provider.id (String.concat ", " lacks)
            (match capable with
             | [] -> "No active provider can."
             | capable ->
                 Printf.sprintf "Active providers that can: %s."
                   (String.concat ", "
                      (List.map
                         (fun p -> p.Artifact_provider.id)
                         capable)))))

(* destinationOf: saved approvals match destinations as rules, so
   one with a wildcard would approve more than itself. *)
let artifact_destination_of (provider : Artifact_provider.provider)
    (target : Artifact_provider.target) =
  match provider.destination target with
  | Error message -> Error (artifact_provider_error provider message)
  | Ok destination ->
      if String.contains destination '*' || String.contains destination '?'
      then
        Error
          (artifact_provider_error provider
             (Printf.sprintf "Destination %s must not contain * or ?"
                destination))
      else Ok destination

(* requireDestination: an artifact pinned elsewhere is never
   changed or forgotten from here; one published before
   destinations were pinned takes the current one only once the
   provider reads it there. *)
let artifact_require_destination (provider : Artifact_provider.provider)
    item =
  let id =
    Option.value (string_field (artifact_info_json item) "id") ~default:""
  in
  let receipt = Json.find "receipt" item in
  let target : Artifact_provider.target =
    {
      id;
      title =
        Option.value (string_field (artifact_info_json item) "title")
          ~default:"";
      receipt;
    }
  in
  match artifact_destination_of provider target with
  | Error _ as error -> error
  | Ok destination -> (
      let pinned = string_field item "destination" in
      match pinned with
      | Some pinned when pinned = destination -> Ok destination
      | None | Some "" ->
          if
            provider.id = "local"
            || (match provider.read id receipt with
               | Ok _ -> true
               | Error _ -> false)
          then Ok destination
          else
            Error
              (artifact_invalid ~field:"provider"
                 (Printf.sprintf
                    "Provider %s couldn't confirm artifact %s at %s, \
                     so it isn't changed or deleted there."
                    provider.id id destination))
      | Some pinned ->
          Error
            (artifact_invalid ~field:"provider"
               (Printf.sprintf
                  "Artifact %s was published to %s, but provider %s \
                   now publishes to %s. Switch back to change or \
                   delete it."
                  id pinned provider.id destination)))

let artifact_bundle_assets (bundle : artifact_bundle) = bundle.assets

let artifact_bundle_server_files (bundle : artifact_bundle) =
  bundle.server_files

let artifact_handler state request operation params =
  let directory = location_directory state request in
  let loc value = location_data_at directory value in
  (* handlers/artifact.ts resolveLocation + core artifact.ts
     checkSession: list/create/update naming a sessionID resolve
     it (404 SessionNotFoundError) -- before the disabled gate
     when no explicit directory was named (location[directory]
     query or x-opencode-directory header), after it otherwise;
     update checks the session before the artifact record,
     create before the title. Resolution reuses the par765 fed
     lookup hook with attached-db rows as fallback; a state with
     neither cannot verify existence and rides as before. *)
  let named_session =
    match operation with
    | "experimental.artifacts.list" ->
        Http_server.query_param request "sessionID"
    | "experimental.artifacts.create" | "experimental.artifacts.update" -> (
        match parse_body request with
        | Ok payload -> string_field payload "sessionID"
        | Error _ -> None)
    | _ -> None
  in
  let explicit_directory =
    (match Http_server.query_param request "location[directory]" with
     | Some directory -> directory <> ""
     | None -> false)
    ||
    match Http_server.header request "x-opencode-directory" with
    | Some directory -> directory <> ""
    | None -> false
  in
  let unknown_session =
    match named_session with
    | Some session_id when automation_session state session_id = `Unknown ->
        Some session_id
    | _ -> None
  in
  match unknown_session with
  | Some session_id when not explicit_directory ->
      Some (automation_session_not_found session_id)
  | _ -> (
      match artifacts_disabled state with
      | Some response -> Some response
      | None -> (
          match unknown_session with
          | Some session_id ->
              Some (automation_session_not_found session_id)
          | None -> (
      let artifacts = collection state "artifact" in
      let artifact_id =
        Option.value (List.assoc_opt "artifactID" params) ~default:""
      in
      let find () =
        List.find_opt
          (fun item ->
            string_field (artifact_info_json item) "id" = Some artifact_id)
          !artifacts
      in
      (* artifact.ts requireRecord: id AND project_id =
         location.project.id, so a cross-project id answers
         ArtifactNotFoundError exactly like a missing one.
         resolveLocation picks the domain: an explicit directory
         wins, else update's session location, else
         Artifact.locate resolves into the artifact's own
         project (no domain check). Rows seeded without a
         projectID ride the serve project, as in list. *)
      let find_in_domain () =
        match find () with
        | None -> None
        | Some item ->
            let domain_project =
              if explicit_directory then
                Some (resolved_project_id state directory)
              else
                match (operation, named_session) with
                | "experimental.artifacts.update", Some session_id -> (
                    match automation_session state session_id with
                    | `Known (_, session_directory, _) ->
                        Some (resolved_project_id state session_directory)
                    | `Unknown | `Unverifiable -> None)
                | _ -> None
            in
            (match domain_project with
             | None -> Some item
             | Some project_id ->
                 let item_project =
                   match string_field item "projectID" with
                   | Some id when id <> "" -> id
                   | _ -> state.project_id
                 in
                 if item_project = project_id then Some item else None)
      in
      match operation with
      | "experimental.artifacts.providers" ->
          let default_id = artifact_default_provider_id () in
          let providers =
            artifact_providers ()
            |> List.sort (fun a b ->
                   match
                     ( a.Artifact_provider.id = default_id,
                       b.Artifact_provider.id = default_id )
                   with
                   | true, false -> -1
                   | false, true -> 1
                   | _ -> String.compare a.name b.name)
            |> List.map (fun (provider : Artifact_provider.provider) ->
                   Json.Object
                     [
                       ("id", Json.String provider.id);
                       ("name", Json.String provider.name);
                       ( "capabilities",
                         Json.Array
                           (List.map
                              (fun c -> Json.String c)
                              provider.capabilities) );
                       ( "audiences",
                         Json.Array
                           (List.map
                              (fun a -> Json.String a)
                              provider.audiences) );
                       ( "defaultAudience",
                         Json.String provider.default_audience );
                       ( "default",
                         Json.Bool (provider.id = default_id) );
                     ])
          in
          Some (loc (Json.Array providers))
      | "experimental.artifacts.list" ->
          let session_id = Http_server.query_param request "sessionID" in
          (* Artifact.ProviderID decodes through Schema.Trim. *)
          let provider =
            Option.map String.trim
              (Http_server.query_param request "provider")
          in
          (* artifact.ts list: eq(project_id, location.project.id)
             scopes the list before session/provider filters, so
             another project's artifacts never leak in. Rows
             seeded without a projectID ride the serve project,
             as persist_artifact defaults them. *)
          let project_id = resolved_project_id state directory in
          let items =
            !artifacts
            |> List.filter (fun item ->
                   let info = artifact_info_json item in
                   (match string_field item "projectID" with
                    | Some id when id <> "" -> id = project_id
                    | _ -> state.project_id = project_id)
                   && (match session_id with
                   | None -> true
                   | Some id -> string_field info "sessionID" = Some id)
                   &&
                   match provider with
                   | None -> true
                   | Some id -> string_field info "provider" = Some id)
            (* artifact.ts list: orderBy desc(time_updated),
               desc(id) -- most recently updated first, equal
               stamps break by descending id, whatever order
               the collection holds (create prepends, update
               keeps its slot, load seeds). *)
            |> List.sort (fun a b ->
                   let info_a = artifact_info_json a in
                   let info_b = artifact_info_json b in
                   let updated info =
                     Option.value (time_field info "updated")
                       ~default:0
                   in
                   match compare (updated info_b) (updated info_a) with
                   | 0 ->
                       String.compare
                         (Option.value (string_field info_b "id")
                            ~default:"")
                         (Option.value (string_field info_a "id")
                            ~default:"")
                   | order -> order)
            |> List.map artifact_info_json
          in
          Some (loc (Json.Array items))
      | "experimental.artifacts.create" -> (
          match parse_body request with
          | Error response -> Some response
          | Ok payload -> (
              let title =
                Option.map String.trim (string_field payload "title")
              in
              match (title, artifact_files payload) with
              | None, _ | Some "", _ ->
                  Some
                    (artifact_invalid ~field:"title"
                       "Artifact title must not be empty")
              | Some _, None | Some _, Some [] ->
                  Some
                    (artifact_invalid ~field:"files"
                       "Artifact must include at least one file")
              | Some title, Some files -> (
                  match normalize_artifact_files files with
                  | Error response -> Some response
                  | Ok files -> (
                      match
                        read_artifact_bundle files
                          (string_field payload "entry") None
                      with
                      | Error response -> Some response
                      | Ok bundle -> (
                          match
                            artifact_resolve_provider
                              (string_field payload "provider")
                          with
                          | Error response -> Some response
                          | Ok provider -> (
                              let visibility =
                                Option.value
                                  (string_field payload "visibility")
                                  ~default:provider.default_audience
                              in
                              match
                                artifact_require_support provider
                                  bundle.needs visibility
                                  (string_field payload "visibility")
                              with
                              | Error response -> Some response
                              | Ok () -> (
                                  let id = next_id state "art" in
                                  (* artifact.ts create: destination
                                     for {id, title}, then the
                                     provider publishes; a refusal
                                     records nothing. The returned
                                     receipt is saved with the row. *)
                                  let published =
                                    match
                                      artifact_destination_of provider
                                        {
                                          Artifact_provider.id;
                                          title;
                                          receipt = None;
                                        }
                                    with
                                    | Error response -> Error response
                                    | Ok destination -> (
                                        match
                                          provider.create
                                            {
                                              Artifact_provider.id;
                                              title;
                                              entry = bundle.entry;
                                              visibility;
                                              destination;
                                              manifest =
                                                manifest_json
                                                  bundle.manifest;
                                              assets =
                                                artifact_bundle_assets
                                                  bundle;
                                              server_files =
                                                artifact_bundle_server_files
                                                  bundle;
                                              receipt = None;
                                              session_id =
                                                string_field payload
                                                  "sessionID";
                                            }
                                        with
                                        | Ok published ->
                                            Ok
                                              ( Option.value published.url
                                                  ~default:
                                                    ("/api/experimental/artifacts/"
                                                    ^ id ^ "/view/"),
                                                destination,
                                                published.receipt )
                                        | Error message ->
                                            Error
                                              (artifact_provider_error
                                                 provider message))
                                  in
                                  match published with
                                  | Error response -> Some response
                                  | Ok (url, destination, receipt) ->
                                      let now = now_ms () in
                                      let info =
                                        Json.Object
                                          ([
                                             ("id", Json.String id);
                                             ( "provider",
                                               Json.String provider.id );
                                           ]
                                          @ (match
                                               string_field payload
                                                 "sessionID"
                                             with
                                            | Some session_id ->
                                                [
                                                  ( "sessionID",
                                                    Json.String session_id );
                                                ]
                                            | None -> [])
                                          @ [
                                              ("title", Json.String title);
                                              ( "entry",
                                                Json.String bundle.entry );
                                              ("url", Json.String url);
                                              ( "visibility",
                                                Json.String visibility );
                                              ( "time",
                                                Json.Object
                                                  [
                                                    ( "created",
                                                      Json.Number
                                                        (string_of_int now) );
                                                    ( "updated",
                                                      Json.Number
                                                        (string_of_int now) );
                                                  ] );
                                            ])
                                      in
                                      let item =
                                        Json.Object
                                          ([
                                            ("info", info);
                                            ( "files",
                                              Json.Object
                                                (List.map
                                                   (fun (path, content) ->
                                                     ( path,
                                                       Json.String content ))
                                                   bundle.published) );
                                            (* artifact.ts create stamps
                                               location.project.id, not
                                               the serve directory's. *)
                                            ( "projectID",
                                              Json.String
                                                (resolved_project_id state
                                                   directory) );
                                            ( "directory",
                                              Json.String directory );
                                            ( "destination",
                                              Json.String destination );
                                            ( "manifest",
                                              manifest_json bundle.manifest );
                                          ]
                                          @
                                          (match receipt with
                                           | Some receipt ->
                                               [ ("receipt", receipt) ]
                                           | None -> []))
                                      in
                                      artifacts := item :: !artifacts;
                                      persist_artifact state item;
                                      Some (loc info))))))))
      | "experimental.artifacts.get" -> (
          match find_in_domain () with
          | None -> Some (artifact_not_found artifact_id)
          | Some item -> (
              let info = artifact_info_json item in
              let provider_id =
                Option.value (string_field info "provider")
                  ~default:"local"
              in
              let snapshot = artifact_files_of_item item in
              (* A live copy pinned elsewhere is another artifact,
                 so read the snapshot instead (artifact.ts get). *)
              let live_provider =
                if provider_id = "local" then None
                else
                  match artifact_resolve_provider (Some provider_id) with
                  | Error _ -> None
                  | Ok provider -> (
                      match string_field item "destination" with
                      | None | Some "" -> Some provider
                      | Some pinned -> (
                          match
                            artifact_destination_of provider
                              {
                                Artifact_provider.id = artifact_id;
                                title =
                                  Option.value
                                    (string_field info "title")
                                    ~default:"";
                                receipt = Json.find "receipt" item;
                              }
                          with
                          | Ok destination when destination = pinned ->
                              Some provider
                          | _ -> None))
              in
              match live_provider with
              | None ->
                  if provider_id <> "local" && snapshot = [] then
                    Some
                      (error "ProviderNotFoundError"
                         [ ("providerID", Json.String provider_id) ]
                         ("Artifact provider not found: " ^ provider_id))
                  else
                    let included, omitted =
                      inline_artifact_files snapshot
                        (artifact_snapshot_entry item)
                    in
                    Some
                      (loc
                         (Json.Object
                            [
                              ("info", info);
                              ("files", Json.Object included);
                              ("omitted", Json.Object omitted);
                              ("source", Json.String "snapshot");
                            ]))
              | Some provider -> (
                  match provider.read artifact_id (Json.find "receipt" item) with
                  | Error message ->
                      Some (artifact_provider_error provider message)
                  | Ok live ->
                      (* The host serves only public assets: the
                         live copy replaces those and keeps
                         artifact.json and server files. *)
                      let manifest =
                        manifest_of_json (Json.find "manifest" item)
                      in
                      let kept =
                        if
                          List.mem_assoc artifact_manifest_file snapshot
                        then
                          List.filter
                            (fun (path, _) ->
                              match manifest.assets with
                              | None -> false
                              | Some assets ->
                                  not (artifact_within assets path))
                            snapshot
                        else []
                      in
                      let live =
                        List.map
                          (fun (path, content) ->
                            ( (match manifest.assets with
                               | Some assets -> assets ^ "/" ^ path
                               | None -> path),
                              content ))
                          live
                      in
                      let files = kept @ live in
                      let refreshed =
                        Json.Object
                          (List.map
                             (fun (key, value) ->
                               if key = "files" then
                                 ( key,
                                   Json.Object
                                     (List.map
                                        (fun (path, content) ->
                                          (path, Json.String content))
                                        files) )
                               else (key, value))
                             (match item with
                              | Json.Object fields -> fields
                              | _ -> []))
                      in
                      artifacts :=
                        List.map
                          (fun candidate ->
                            if
                              string_field
                                (artifact_info_json candidate) "id"
                              = Some artifact_id
                            then refreshed
                            else candidate)
                          !artifacts;
                      persist_artifact state refreshed;
                      let included, omitted =
                        inline_artifact_files files
                          (artifact_snapshot_entry item)
                      in
                      Some
                        (loc
                           (Json.Object
                              [
                                ("info", info);
                                ("files", Json.Object included);
                                ("omitted", Json.Object omitted);
                                ("source", Json.String "live");
                              ])))))
      | "experimental.artifacts.update" -> (
          match find_in_domain () with
          | None -> Some (artifact_not_found artifact_id)
          | Some item -> (
              match parse_body request with
              | Error response -> Some response
              | Ok payload -> (
                  let title =
                    match string_field payload "title" with
                    | Some title -> Some (String.trim title)
                    | None ->
                        string_field (artifact_info_json item) "title"
                  in
                  match (title, artifact_files payload) with
                  | None, _ | Some "", _ ->
                      Some
                        (artifact_invalid ~field:"title"
                           "Artifact title must not be empty")
                  | Some _, None | Some _, Some [] ->
                      Some
                        (artifact_invalid ~field:"files"
                           "Artifact must include at least one file")
                  | Some title, Some supplied -> (
                      match normalize_artifact_files supplied with
                      | Error response -> Some response
                      | Ok supplied ->
                          (* files a read leaves out stay unless
                             replaced, only into the same layout *)
                          let previous = artifact_files_of_item item in
                          let _, omitted =
                            inline_artifact_files previous
                              (artifact_snapshot_entry item)
                          in
                          let existing_manifest =
                            manifest_of_json (Json.find "manifest" item)
                          in
                          let same_layout =
                            match
                              List.assoc_opt artifact_manifest_file
                                supplied
                            with
                            | None ->
                                not
                                  (List.mem_assoc artifact_manifest_file
                                     previous)
                            | Some raw -> (
                                List.mem_assoc artifact_manifest_file
                                  previous
                                && existing_manifest.assets <> None
                                &&
                                match read_artifact_manifest raw with
                                | Ok (manifest, _) ->
                                    manifest.assets
                                    = existing_manifest.assets
                                | Error _ -> false)
                          in
                          (* UpdateOptions.complete: the files are
                             the whole artifact (a directory
                             publish), so omitted files a read
                             left out are not kept. *)
                          let complete =
                            Json.find "complete" payload
                            = Some (Json.Bool true)
                          in
                          let carried =
                            if complete then []
                            else
                            List.filter
                              (fun (path, _) ->
                                same_layout
                                && List.mem_assoc path omitted
                                && (existing_manifest.assets = None
                                   || artifact_within
                                        (Option.value
                                           existing_manifest.assets
                                           ~default:"")
                                        path)
                                && not (List.mem_assoc path supplied))
                              previous
                          in
                          let files = carried @ supplied in
                          let previous_entry =
                            string_field (artifact_info_json item) "entry"
                          in
                          (match
                             read_artifact_bundle files
                               (string_field payload "entry")
                               previous_entry
                           with
                          | Error response -> Some response
                          | Ok bundle -> (
                              let provider_id =
                                Option.value
                                  (string_field
                                     (artifact_info_json item) "provider")
                                  ~default:"local"
                              in
                              match
                                artifact_resolve_provider
                                  (Some provider_id)
                              with
                              | Error response -> Some response
                              | Ok provider -> (
                                  (* Only a create picks the audience:
                                     an update never publishes wider
                                     than the artifact was. *)
                                  let visibility =
                                    Option.value
                                      (string_field
                                         (artifact_info_json item)
                                         "visibility")
                                      ~default:provider.default_audience
                                  in
                                  match
                                    artifact_require_support provider
                                      bundle.needs visibility
                                      (Some visibility)
                                  with
                                  | Error response -> Some response
                                  | Ok () -> (
                                      let published =
                                        match
                                          artifact_require_destination
                                            provider item
                                        with
                                        | Error response ->
                                            Error response
                                        | Ok destination -> (
                                            match
                                              provider.update artifact_id
                                                {
                                                  Artifact_provider.id =
                                                    artifact_id;
                                                  title;
                                                  entry = bundle.entry;
                                                  visibility;
                                                  destination;
                                                  manifest =
                                                    manifest_json
                                                      bundle.manifest;
                                                  assets =
                                                    artifact_bundle_assets
                                                      bundle;
                                                  server_files =
                                                    artifact_bundle_server_files
                                                      bundle;
                                                  receipt =
                                                    Json.find "receipt"
                                                      item;
                                                  session_id =
                                                    (match
                                                       string_field payload
                                                         "sessionID"
                                                     with
                                                     | Some _ as value ->
                                                         value
                                                     | None ->
                                                         string_field
                                                           (artifact_info_json
                                                              item)
                                                           "sessionID");
                                                }
                                            with
                                            | Ok published ->
                                                Ok
                                                  ( published.url,
                                                    destination,
                                                    published.receipt )
                                            | Error message ->
                                                Error
                                                  (artifact_provider_error
                                                     provider message))
                                      in
                                      match published with
                                      | Error response -> Some response
                                      | Ok (url, destination, receipt) ->
                                  let info = artifact_info_json item in
                                  let now = now_ms () in
                                  let info =
                                    merge
                                      (Json.Object
                                         ([ 
                                           ("title", Json.String title);
                                           ( "entry",
                                             Json.String bundle.entry );
                                           ( "visibility",
                                             Json.String visibility );
                                         ]
                                         @ (match url with
                                            | Some url ->
                                                [ ("url", Json.String url) ]
                                            | None -> [])
                                         @ [
                                           ( "time",
                                             Json.Object
                                               [
                                                 ( "created",
                                                   Option.value
                                                     (Option.bind
                                                        (Json.find "time"
                                                           info)
                                                        (fun time ->
                                                          Json.find
                                                            "created" time))
                                                     ~default:
                                                       (Json.Number
                                                          (string_of_int
                                                             now)) );
                                                 ( "updated",
                                                   Json.Number
                                                     (string_of_int now) );
                                               ] );
                                         ]))
                                      info
                                  in
                                  let updated =
                                    Json.Object
                                      ([
                                         ("info", info);
                                         ( "files",
                                           Json.Object
                                             (List.map
                                                (fun (path, content) ->
                                                  ( path,
                                                    Json.String content ))
                                                bundle.published) );
                                         ( "manifest",
                                           manifest_json bundle.manifest );
                                       ]
                                      @ [ ("destination", Json.String destination) ]
                                      @ (match
                                           match receipt with
                                           | Some _ as receipt -> receipt
                                           | None ->
                                               Json.find "receipt" item
                                         with
                                         | Some receipt ->
                                             [ ("receipt", receipt) ]
                                         | None -> [])
                                      @ List.filter
                                          (fun (key, _) ->
                                            List.mem key
                                              [ "projectID"; "directory" ])
                                          (match item with
                                           | Json.Object fields -> fields
                                           | _ -> []))
                                  in
                                  artifacts :=
                                    List.map
                                      (fun candidate ->
                                        if
                                          string_field
                                            (artifact_info_json candidate)
                                            "id"
                                          = Some artifact_id
                                        then updated
                                        else candidate)
                                      !artifacts;
                                  persist_artifact state updated;
                                  Some (loc info)))))))))
      | "experimental.artifacts.delete" -> (
          match find_in_domain () with
          | None -> Some (artifact_not_found artifact_id)
          | Some item -> (
              let provider_id =
                Option.value
                  (string_field (artifact_info_json item) "provider")
                  ~default:"local"
              in
              (* Keeps the record unless its host deleted the
                 artifact (artifact.ts remove). *)
              let removed =
                if provider_id = "local" then Ok ()
                else
                  match artifact_resolve_provider (Some provider_id) with
                  | Error response -> Error response
                  | Ok provider -> (
                      match artifact_require_destination provider item with
                      | Error response -> Error response
                      | Ok _ -> (
                          match provider.delete artifact_id (Json.find "receipt" item) with
                          | Ok () -> Ok ()
                          | Error message ->
                              Error
                                (artifact_provider_error provider message)))
              in
              match removed with
              | Error response -> Some response
              | Ok () ->
                  artifacts :=
                    List.filter
                      (fun candidate ->
                        string_field (artifact_info_json candidate) "id"
                        <> Some artifact_id)
                      !artifacts;
                  delete_artifact state artifact_id;
                  Some no_content))
      | "experimental.artifacts.view" -> (
          (* readLocalFile/info also requireRecord, so the
             redirect and file legs share the domain check. *)
          match find_in_domain () with
          | None -> Some (artifact_not_found artifact_id)
          | Some item ->
              let path = request.Http_server.path in
              let marker = "/view" in
              let sub =
                let rec find_marker i =
                  if i + String.length marker > String.length path then
                    String.length path
                  else if
                    String.sub path i (String.length marker) = marker
                  then i + String.length marker
                  else find_marker (i + 1)
                in
                let start = find_marker 0 in
                if start >= String.length path then ""
                else String.sub path start (String.length path - start)
              in
              if sub = "" then
                Some
                  {
                    Http_server.status = 308;
                    headers = [ ("location", path ^ "/") ];
                    body = "";
                  }
              else
                let relative =
                  let stripped =
                    if sub.[0] = '/' then
                      String.sub sub 1 (String.length sub - 1)
                    else sub
                  in
                  Http_server.percent_decode stripped
                in
                let info = artifact_info_json item in
                let provider =
                  Option.value (string_field info "provider")
                    ~default:"local"
                in
                if provider <> "local" then
                  Some
                    (artifact_invalid ~field:"artifactID"
                       (Printf.sprintf
                          "Artifact %s is hosted by provider \"%s\", not \
                           the local server"
                          artifact_id provider))
                else
                  let requested =
                    if String.trim relative = "" then
                      Option.value (string_field info "entry") ~default:""
                    else relative
                  in
                  match normalize_artifact_path requested with
                  | Error response -> Some response
                  | Ok requested ->
                      (* readLocalFile: only the manifest assets
                         folder is public *)
                      let manifest =
                        manifest_of_json (Json.find "manifest" item)
                      in
                      let target =
                        match manifest.assets with
                        | Some assets -> assets ^ "/" ^ requested
                        | None -> requested
                      in
                    let files =
                      match Json.find "files" item with
                      | Some (Json.Object fields) -> fields
                      | _ -> []
                    in
                    (match List.assoc_opt target files with
                    | Some (Json.String content) ->
                        (* core/src/artifact.ts detectFileMime:
                           mime-types lookup, charset on text/
                           javascript/json, Mime.detect fallback
                           only when lookup misses. *)
                        let content_type =
                          match Mime.lookup_mime requested with
                          | Some mime ->
                              if
                                (String.length mime >= 5
                                && String.sub mime 0 5 = "text/")
                                || mime = "application/javascript"
                                || mime = "application/json"
                              then mime ^ "; charset=utf-8"
                              else mime
                          | None -> Mime.detect content
                        in
                        Some
                          {
                            Http_server.status = 200;
                            headers =
                              [
                                ("content-type", content_type);
                                ("access-control-allow-origin", "*");
                                ("cache-control", "private, no-cache");
                                ( "content-security-policy",
                                  "sandbox allow-scripts" );
                                ("x-content-type-options", "nosniff");
                              ];
                            body = content;
                          }
                    | _ ->
                        Some
                          (error "FileNotFoundError"
                             [
                               ("artifactID", Json.String artifact_id);
                               ("path", Json.String requested);
                             ]
                             ("Artifact file not found: " ^ requested))))
      | _ -> None)))

(* --- automations --- *)

(* Automations are enabled by default (config/normalize.ts);
   only an explicit automations:false disables them. *)
let automations_on state =
  Json.find "automations" state.flags <> Some (Json.Bool false)

let automations_disabled state =
  if automations_on state then None
  else
    Some
      (forbidden
         "Automations are disabled. Set automations to true in config to \
          enable them.")

let set_automation_directory_config state hook =
  state.automation_directory_config <- Some hook

(* automations enabled for one directory: per-directory config
   opinion wins, else the process flag. *)
let automations_enabled_for state directory =
  match state.automation_directory_config with
  | Some hook -> (
      match hook directory with
      | Some enabled -> enabled
      | None -> automations_on state)
  | None -> automations_on state

let automation_item_enabled state item =
  automations_enabled_for state
    (Option.value (string_field item "directory") ~default:"")

let automation_not_found id =
  error "AutomationNotFoundError"
    [ ("automationID", Json.String id) ]
    ("Automation not found: " ^ id)

(* --- automation scheduling (automation/lifecycle.ts +
   automation.ts firstDue/tick): a timer's nextDueAt is its pending
   slot. create/edit compute the first slot (at instant, every =
   now + interval, cron = next match), a scheduled run advances to
   the first slot strictly after it ended (missed slots skipped,
   every keeps its phase), resume keeps a future slot or an overdue
   at (runs once late) and otherwise takes the next slot, expiry
   ends a timer whose slot is late. The tick runs due active timers
   in nextDueAt order. --- *)

let automation_late_after_ms = 60_000

(* Effect DurationFromString subset: "90 seconds", "5 minutes",
   "2 hours", "1 day", "500 millis", also compact "90s"/"5m"/"2h". *)
let automation_duration_ms text =
  let text = String.trim (String.lowercase_ascii text) in
  let units =
    [
      ("milliseconds", 1);
      ("millisecond", 1);
      ("millis", 1);
      ("ms", 1);
      ("seconds", 1000);
      ("second", 1000);
      ("secs", 1000);
      ("sec", 1000);
      ("s", 1000);
      ("minutes", 60_000);
      ("minute", 60_000);
      ("mins", 60_000);
      ("min", 60_000);
      ("m", 60_000);
      ("hours", 3_600_000);
      ("hour", 3_600_000);
      ("hrs", 3_600_000);
      ("hr", 3_600_000);
      ("h", 3_600_000);
      ("days", 86_400_000);
      ("day", 86_400_000);
      ("d", 86_400_000);
      ("weeks", 604_800_000);
      ("week", 604_800_000);
      ("w", 604_800_000);
    ]
  in
  let rec go rest total found =
    let rest = String.trim rest in
    if rest = "" then if found then Some total else None
    else
      let i = ref 0 in
      while
        !i < String.length rest
        && ((rest.[!i] >= '0' && rest.[!i] <= '9') || rest.[!i] = '.')
      do
        incr i
      done;
      if !i = 0 then None
      else
        match float_of_string_opt (String.sub rest 0 !i) with
        | None -> None
        | Some amount ->
            let tail =
              String.trim
                (String.sub rest !i (String.length rest - !i))
            in
            let matched =
              List.find_opt
                (fun (unit, _) ->
                  String.length tail >= String.length unit
                  && String.sub tail 0 (String.length unit) = unit
                  && (String.length tail = String.length unit
                     || tail.[String.length unit] = ' '
                     || (tail.[String.length unit] >= '0'
                        && tail.[String.length unit] <= '9')))
                units
            in
            (match matched with
             | None -> None
             | Some (unit, factor) ->
                 go
                   (String.sub tail (String.length unit)
                      (String.length tail - String.length unit))
                   (total + int_of_float (amount *. float_of_int factor))
                   true)
  in
  go text 0 false

(* Wall-clock helpers in a named zone via TZ + localtime/mktime
   (the same mechanism session stats uses). *)
let with_tz tz f =
  let previous = Sys.getenv_opt "TZ" in
  Unix.putenv "TZ" tz;
  let result = f () in
  (match previous with
   | Some value -> Unix.putenv "TZ" value
   | None -> Unix.putenv "TZ" "UTC");
  result

let automation_parse_at text tz now =
  let text = String.trim text in
  let lower = String.lowercase_ascii text in
  if
    String.length lower > 3
    && String.sub lower 0 3 = "in "
  then
    Option.map
      (fun ms -> now + ms)
      (automation_duration_ms
         (String.sub text 3 (String.length text - 3)))
  else
    (* ISO instant with offset/Z, or wall clock in tz. *)
    let digits_from start count =
      if start + count <= String.length text then
        int_of_string_opt (String.sub text start count)
      else None
    in
    match
      ( digits_from 0 4,
        digits_from 5 2,
        digits_from 8 2,
        digits_from 11 2,
        digits_from 14 2 )
    with
    | Some year, Some month, Some day, Some hour, Some minute ->
        let second = Option.value (digits_from 17 2) ~default:0 in
        let millis =
          if String.length text > 19 && text.[19] = '.' then
            let frac = ref "" in
            let i = ref 20 in
            while
              !i < String.length text
              && text.[!i] >= '0' && text.[!i] <= '9'
            do
              frac := !frac ^ String.make 1 text.[!i];
              incr i
            done;
            let padded = (!frac ^ "000") in
            Option.value
              (int_of_string_opt (String.sub padded 0 3))
              ~default:0
          else 0
        in
        let offset_ms =
          if String.length text > 0 && text.[String.length text - 1] = 'Z'
          then Some 0
          else
            (* trailing +HH:MM / -HH:MM *)
            let len = String.length text in
            if len >= 6 && (text.[len - 6] = '+' || text.[len - 6] = '-')
            then
              match
                ( int_of_string_opt (String.sub text (len - 5) 2),
                  int_of_string_opt (String.sub text (len - 2) 2) )
              with
              | Some oh, Some om ->
                  let sign = if text.[len - 6] = '+' then 1 else -1 in
                  Some (sign * ((oh * 60) + om) * 60_000)
              | _ -> None
            else None
        in
        let tm : Unix.tm =
          {
            tm_sec = second;
            tm_min = minute;
            tm_hour = hour;
            tm_mday = day;
            tm_mon = month - 1;
            tm_year = year - 1900;
            tm_wday = 0;
            tm_yday = 0;
            tm_isdst = false;
          }
        in
        (match offset_ms with
         | Some offset ->
             let epoch, _ = with_tz "UTC" (fun () -> Unix.mktime tm) in
             Some ((int_of_float epoch * 1000) + millis - offset)
         | None ->
             let epoch, _ = with_tz tz (fun () -> Unix.mktime tm) in
             Some ((int_of_float epoch * 1000) + millis))
    | _ -> None

(* Cron: 5 fields (minute hour day-of-month month day-of-week) or 6
   with leading seconds. Lists, ranges, steps, names. The original
   rejects expressions matching more than once a minute. *)
let automation_cron_fields expr =
  let names =
    [
      ("jan", 1); ("feb", 2); ("mar", 3); ("apr", 4); ("may", 5);
      ("jun", 6); ("jul", 7); ("aug", 8); ("sep", 9); ("oct", 10);
      ("nov", 11); ("dec", 12); ("sun", 0); ("mon", 1); ("tue", 2);
      ("wed", 3); ("thu", 4); ("fri", 5); ("sat", 6);
    ]
  in
  let value_of token =
    match int_of_string_opt token with
    | Some value -> Some value
    | None -> List.assoc_opt (String.lowercase_ascii token) names
  in
  let parse_field field lo hi =
    let values = ref [] in
    let ok = ref true in
    List.iter
      (fun part ->
        if !ok then
          let base, step =
            match String.split_on_char '/' part with
            | [ base ] -> (base, 1)
            | [ base; step ] -> (
                match int_of_string_opt step with
                | Some step when step > 0 -> (base, step)
                | _ ->
                    ok := false;
                    (base, 1))
            | _ ->
                ok := false;
                (part, 1)
          in
          let range =
            if base = "*" then Some (lo, hi)
            else
              match String.split_on_char '-' base with
              | [ single ] ->
                  Option.map (fun value -> (value, value)) (value_of single)
              | [ first; last ] -> (
                  match (value_of first, value_of last) with
                  | Some first, Some last -> Some (first, last)
                  | _ -> None)
              | _ -> None
          in
          match range with
          | None -> ok := false
          | Some (first, last) ->
              if first < lo || last > hi || first > last then ok := false
              else
                let value = ref first in
                while !value <= last do
                  values := !value :: !values;
                  value := !value + step
                done)
      (String.split_on_char ',' field);
    if !ok then Some !values else None
  in
  match
    String.split_on_char ' ' (String.trim expr)
    |> List.filter (fun part -> part <> "")
  with
  | [ minute; hour; dom; month; dow ] -> (
      match
        ( parse_field minute 0 59,
          parse_field hour 0 23,
          parse_field dom 1 31,
          parse_field month 1 12,
          parse_field dow 0 7 )
      with
      | Some minutes, Some hours, Some doms, Some months, Some dows ->
          Ok
            ( [ 0 ],
              minutes,
              hours,
              doms,
              months,
              List.map (fun day -> if day = 7 then 0 else day) dows,
              dom <> "*",
              dow <> "*" )
      | _ -> Error ("Invalid cron expression: " ^ expr))
  | [ second; minute; hour; dom; month; dow ] -> (
      match
        ( parse_field second 0 59,
          parse_field minute 0 59,
          parse_field hour 0 23,
          parse_field dom 1 31,
          parse_field month 1 12,
          parse_field dow 0 7 )
      with
      | Some seconds, Some minutes, Some hours, Some doms, Some months,
        Some dows ->
          if List.length (List.sort_uniq compare seconds) <> 1 then
            Error "cron must run at most once a minute"
          else
            Ok
              ( seconds,
                minutes,
                hours,
                doms,
                months,
                List.map (fun day -> if day = 7 then 0 else day) dows,
                dom <> "*",
                dow <> "*" )
      | _ -> Error ("Invalid cron expression: " ^ expr))
  | _ -> Error ("Invalid cron expression: " ^ expr)

let automation_next_cron expr tz now =
  match automation_cron_fields expr with
  | Error _ as error -> error
  | Ok (seconds, minutes, hours, doms, months, dows, dom_set, dow_set) ->
      let second = List.hd seconds in
      (* Scan minute slots in tz from the next minute boundary;
         four years of minutes bounds never-matching expressions. *)
      let start = (now / 60_000 + 1) * 60_000 in
      let rec scan slot remaining =
        if remaining <= 0 then Error ("cron never runs: " ^ expr)
        else
          let tm =
            with_tz tz (fun () ->
                Unix.localtime (float_of_int slot /. 1000.))
          in
          let dom_match = List.mem tm.Unix.tm_mday doms in
          let dow_match = List.mem tm.Unix.tm_wday dows in
          let day_match =
            if dom_set && dow_set then dom_match || dow_match
            else dom_match && dow_match
          in
          if
            List.mem tm.Unix.tm_min minutes
            && List.mem tm.Unix.tm_hour hours
            && List.mem (tm.Unix.tm_mon + 1) months
            && day_match
          then Ok (slot + (second * 1000))
          else scan (slot + 60_000) (remaining - 1)
      in
      (* A slot in the current minute but after now also counts when
         its second is still ahead. *)
      let current_minute = now / 60_000 * 60_000 in
      if current_minute + (second * 1000) > now then
        match scan current_minute 1 with
        | Ok _ as ok -> ok
        | Error _ -> scan start (4 * 366 * 24 * 60)
      else scan start (4 * 366 * 24 * 60)

(* firstDue: the new trigger's first slot, or an InvalidError reason
   exactly as automation.ts words it. Event triggers have no slot. *)
let automation_first_due trigger action tz now =
  match string_field trigger "type" with
  | Some "at" -> (
      let at = Option.value (string_field trigger "at") ~default:"" in
      match automation_parse_at at tz now with
      | None -> Error ("Invalid time: " ^ at)
      | Some due when due <= now -> Error ("Time is in the past: " ^ at)
      | Some due -> Ok (Some due))
  | Some "every" -> (
      let every = Option.value (string_field trigger "every") ~default:"" in
      match automation_duration_ms every with
      | None -> Error ("Invalid duration: " ^ every)
      | Some interval ->
          let code = string_field action "type" = Some "code" in
          if interval < if code then 15_000 else 60_000 then
            Error
              (if code then "every must be at least 15 seconds"
               else "every must be at least 1 minute")
          else Ok (Some (now + interval)))
  | Some "cron" -> (
      let cron = Option.value (string_field trigger "cron") ~default:"" in
      match automation_next_cron cron tz now with
      | Error message -> Error message
      | Ok due -> Ok (Some due))
  | Some "event" -> Ok None
  | _ -> Error "Invalid trigger"

(* following: first slot strictly after [ended]; undefined for at. *)
let automation_following trigger tz phase ended =
  match string_field trigger "type" with
  | Some "every" -> (
      match
        Option.bind (string_field trigger "every") automation_duration_ms
      with
      | Some interval when interval > 0 ->
          Some (phase + (((ended - phase) / interval) + 1) * interval)
      | _ -> None)
  | Some "cron" -> (
      match string_field trigger "cron" with
      | Some cron -> (
          match automation_next_cron cron tz ended with
          | Ok due -> Some due
          | Error _ -> None)
      | None -> None)
  | _ -> None

let automation_expires_at item =
  Option.bind (Json.find "expires" item) Json.as_int

let automation_set_next_due item next_due =
  let fields =
    match item with Json.Object fields -> fields | _ -> []
  in
  let fields = List.remove_assoc "retryAt" (List.remove_assoc "nextDueAt" fields) in
  Json.Object
    (fields
    @
    match next_due with
    | Some due -> [ ("nextDueAt", Json.Number (string_of_int due)) ]
    | None -> [])

(* Run one due automation and settle its schedule. Returns the
   updated item. *)
let automation_run_scheduled state item ~now =
  let due =
    Option.value
      (Option.bind (Json.find "nextDueAt" item) Json.as_int)
      ~default:now
  in
  let expires = automation_expires_at item in
  if
    (match expires with Some expires -> now > expires | None -> false)
    && now - due >= automation_late_after_ms
  then
    merge
      (Json.Object
         [
           ("status", Json.String "done");
           ("lastOutcome", Json.String "expired");
         ])
      (automation_set_next_due item None)
  else
    let run_count =
      Option.value
        (Option.bind (Json.find "runCount" item) Json.as_int)
        ~default:0
    in
    let run_number = run_count + 1 in
    let outcome, output, message_id, state_update, done_ =
      match automation_execute state item ~run_number with
      | Ok (outcome, output, message_id, state_update, done_) ->
          let outcome =
            if outcome = "fired" && now - due >= automation_late_after_ms
            then "late"
            else outcome
          in
          (outcome, output, message_id, state_update, done_)
      | Error message ->
          ("failed", Some (bounded_output message), None, None, false)
    in
    let ended = now_ms () in
    if outcome = "failed" then
      (* lifecycle.defer: slot stays due, retryAt backs off
         FAILED_RETRY (5 minutes); runCount not advanced. *)
      merge
        (Json.Object
           ([
              ("lastRunAt", Json.Number (string_of_int now));
              ("lastOutcome", Json.String "failed");
              ("retryAt", Json.Number (string_of_int (now + 300_000)));
            ]
           @
           match output with
           | Some output -> [ ("lastOutput", Json.String output) ]
           | None -> []))
        item
    else
    let trigger =
      Option.value (Json.find "trigger" item) ~default:Json.Null
    in
    let tz = Option.value (string_field item "tz") ~default:"UTC" in
    let next = automation_following trigger tz due ended in
    let finished =
      done_
      || next = None
      ||
      match (expires, next) with
      | Some expires, Some next -> next > expires
      | _ -> false
    in
    let updated =
      merge
        (Json.Object
           ([
              ("runCount", Json.Number (string_of_int run_number));
              ("lastRunAt", Json.Number (string_of_int now));
              ("lastOutcome", Json.String outcome);
            ]
           @ (match output with
              | Some output -> [ ("lastOutput", Json.String output) ]
              | None -> [])
           @ (match message_id with
              | Some id -> [ ("lastMessageID", Json.String id) ]
              | None -> [])
           @ (match state_update with
              | Some value -> [ ("state", value) ]
              | None -> [])
           @ if finished then [ ("status", Json.String "done") ] else []))
        item
    in
    automation_set_next_due updated (if finished then None else next)

(* --- automation lease / concurrency / watch delivery ---
   automation.ts constants: MAX_SLEEP 30s, LEADER_TTL 2*MAX_SLEEP,
   RUN_CONCURRENCY 4, DISABLED_RETRY 1h, FAILED_RETRY 5m (in
   automation_run_scheduled). The lease lives in kv at
   "automation:leader" (kv/lease.ts LeaderLease); claimed per run,
   not once per tick, so a lease that passed to another process
   stops this one mid-tick. Without a database there is no other
   process to elect against and every claim succeeds. *)
let automation_max_sleep_ms = 30_000
let automation_leader_ttl_ms = 2 * automation_max_sleep_ms
let automation_run_concurrency = 4
let automation_disabled_retry_ms = 3_600_000
let automation_seen_events = 100
let automation_max_cursor = 4096

let automation_lease state =
  Option.map
    (fun db ->
      Kv.Leader_lease.make db ~key:"automation:leader"
        ~owner:state.automation_owner ~ttl:automation_leader_ttl_ms)
    state.db

let automation_claim state now =
  let was_leader = state.automation_leadership = `Leader in
  let claimed =
    match automation_lease state with
    | None -> true
    | Some lease -> Kv.Leader_lease.claim lease now
  in
  if claimed then begin
    state.automation_leadership <- `Leader;
    (* Race guard: a fresh leadership term gets a new generation;
       renewals within the term keep it. *)
    if not was_leader then ignore (Server9.promote state.automation_guard)
  end
  else begin
    state.automation_leadership <- `Follower;
    if was_leader then Server9.demote state.automation_guard
  end;
  claimed

let automation_guard_generation state =
  Server9.guard_generation state.automation_guard

(* Doorbell latch: ring opens it until the loop closes it at the
   top of an iteration; waiting is bounded by the caller's
   timeout (MAX_SLEEP or nextWake). *)
let automation_ring_doorbell state =
  Mutex.lock state.automation_doorbell_mutex;
  state.automation_doorbell_open <- true;
  Condition.broadcast state.automation_doorbell_cond;
  Mutex.unlock state.automation_doorbell_mutex

let automation_close_doorbell state =
  Mutex.lock state.automation_doorbell_mutex;
  state.automation_doorbell_open <- false;
  Mutex.unlock state.automation_doorbell_mutex

let automation_doorbell_is_open state =
  Mutex.lock state.automation_doorbell_mutex;
  let open_ = state.automation_doorbell_open in
  Mutex.unlock state.automation_doorbell_mutex;
  open_

(* Latch.await with timeoutOption: true when rung. Condition has
   no timed wait, so poll in short slices. *)
let automation_wait_doorbell state timeout_ms =
  let deadline = Unix.gettimeofday () +. (float_of_int timeout_ms /. 1000.) in
  let rec loop () =
    if automation_doorbell_is_open state then true
    else if Unix.gettimeofday () >= deadline then false
    else begin
      Thread.delay 0.01;
      loop ()
    end
  in
  loop ()

(* Leader heartbeat: claim every LEADER_TTL/3 for as long as this
   process leads, so a long run cannot let the lease lapse
   mid-run. Claim failures are ignored (the loop demotes). *)
let automation_start_heartbeat ?(interval_ms = automation_leader_ttl_ms / 3)
    state =
  match state.automation_heartbeat_stop with
  | Some _ -> ()
  | None ->
      let stop = ref false in
      state.automation_heartbeat_stop <- Some stop;
      ignore
        (Thread.create
           (fun () ->
             while not !stop do
               let deadline =
                 Unix.gettimeofday () +. (float_of_int interval_ms /. 1000.)
               in
               while (not !stop) && Unix.gettimeofday () < deadline do
                 Thread.delay 0.01
               done;
               if not !stop then
                 ignore (automation_claim state (now_ms ()))
             done)
           ())

let automation_stop_heartbeat state =
  match state.automation_heartbeat_stop with
  | Some stop ->
      stop := true;
      state.automation_heartbeat_stop <- None
  | None -> ()

(* Close one open watch (FiberMap.remove watches). *)
let automation_close_watch state id =
  Mutex.lock state.automation_mutex;
  Hashtbl.remove state.automation_watches id;
  Mutex.unlock state.automation_mutex

let automation_watch_is_open state id =
  Mutex.lock state.automation_mutex;
  let open_ = Hashtbl.mem state.automation_watches id in
  Mutex.unlock state.automation_mutex;
  open_

(* demote: clear watches and heartbeat, leadership follower.
   In-flight runs are not interrupted here; their settle still
   records (per-run claim stops new work). *)
let automation_demote state =
  Mutex.lock state.automation_mutex;
  Hashtbl.clear state.automation_watches;
  Mutex.unlock state.automation_mutex;
  automation_stop_heartbeat state;
  (* Race guard: runs captured under the old generation may no
     longer start; in-flight runs settle and record. *)
  if state.automation_leadership = `Leader then
    Server9.demote state.automation_guard;
  state.automation_leadership <- `Follower

let automation_release_leader state =
  automation_demote state;
  match automation_lease state with
  | Some lease -> Kv.Leader_lease.release lease
  | None -> ()

(* Semaphore.make(RUN_CONCURRENCY) withPermit. *)
let automation_with_slot state f =
  Mutex.lock state.automation_mutex;
  while state.automation_slots_used >= automation_run_concurrency do
    Condition.wait state.automation_slot_cond state.automation_mutex
  done;
  state.automation_slots_used <- state.automation_slots_used + 1;
  Mutex.unlock state.automation_mutex;
  Fun.protect
    ~finally:(fun () ->
      Mutex.lock state.automation_mutex;
      state.automation_slots_used <- state.automation_slots_used - 1;
      Condition.signal state.automation_slot_cond;
      Mutex.unlock state.automation_mutex)
    f

(* running(id, effect): in-flight count behind Info.running. *)
let automation_running state id f =
  Mutex.lock state.automation_mutex;
  Hashtbl.replace state.automation_inflight id
    (Option.value (Hashtbl.find_opt state.automation_inflight id) ~default:0
    + 1);
  Mutex.unlock state.automation_mutex;
  Fun.protect
    ~finally:(fun () ->
      Mutex.lock state.automation_mutex;
      (match Hashtbl.find_opt state.automation_inflight id with
       | Some count when count > 1 ->
           Hashtbl.replace state.automation_inflight id (count - 1)
       | _ -> Hashtbl.remove state.automation_inflight id);
      Mutex.unlock state.automation_mutex)
    f

let automation_is_running state id =
  Mutex.lock state.automation_mutex;
  let running = Hashtbl.mem state.automation_inflight id in
  Mutex.unlock state.automation_mutex;
  running

(* Info view (toInfo): Automation.Info in schema field order
   (schema/src/automation.ts). Internal schedule fields (retryAt,
   failures, lastMessageID, eventPosition) never leave; expiresAt
   is the stored name of Info.expires; running only while in
   flight, in its schema slot. Excess and wrong-typed optionals
   drop, trigger/action/target shape to their tagged variant;
   state/args are Schema.Json and ride verbatim. A row too
   malformed to shape (a required field missing or wrong-typed,
   an unknown trigger/action tag) rides verbatim minus the
   internal fields, expiresAt still renamed. *)
let automation_info_opt_string item name =
  match string_field item name with
  | Some value -> [ (name, Json.String value) ]
  | None -> []

let automation_info_opt_int item name =
  match Json.find name item with
  | Some ((Json.Number _) as value) when Json.as_int value <> None ->
      [ (name, value) ]
  | _ -> []

let automation_info_trigger trigger =
  let tz = automation_info_opt_string trigger "tz" in
  match string_field trigger "type" with
  | Some (("at" | "every" | "cron") as tag) -> (
      match string_field trigger tag with
      | Some value ->
          Some
            (Json.Object
               ([ ("type", Json.String tag); (tag, Json.String value) ] @ tz))
      | None -> None)
  | Some "event" -> (
      match (string_field trigger "server", string_field trigger "event") with
      | Some server, Some event ->
          let args =
            match Json.find "args" trigger with
            | Some ((Json.Object _) as args) -> [ ("args", args) ]
            | _ -> []
          in
          Some
            (Json.Object
               ([
                  ("type", Json.String "event");
                  ("server", Json.String server);
                  ("event", Json.String event);
                ]
               @ args))
      | _ -> None)
  | _ -> None

let automation_info_target target =
  match
    ( string_field target "session",
      string_field target "subagent",
      Json.find "session" target,
      Json.find "subagent" target )
  with
  | Some session, None, _, None ->
      Some (Json.Object [ ("session", Json.String session) ])
  | None, Some subagent, None, _ ->
      Some
        (Json.Object
           ([ ("subagent", Json.String subagent) ]
           @ automation_info_opt_string target "model"))
  | _ -> None

let automation_info_action action =
  match string_field action "type" with
  | Some "prompt" -> (
      (* A stored prompt action may carry no target yet (the
         create payload target is optional); shape what is stored
         rather than inventing one. A present but malformed
         target makes the row unshapeable. *)
      match
        ( string_field action "prompt",
          match Json.find "to" action with
          | None -> Some []
          | Some target -> (
              match automation_info_target target with
              | Some target -> Some [ ("to", target) ]
              | None -> None) )
      with
      | Some prompt, Some target ->
          Some
            (Json.Object
               ([
                  ("type", Json.String "prompt");
                  ("prompt", Json.String prompt);
                ]
               @ target))
      | _ -> None)
  | Some "code" -> (
      match string_field action "code" with
      | Some code ->
          let args =
            match Json.find "args" action with
            | Some args -> [ ("args", args) ]
            | None -> []
          in
          Some
            (Json.Object
               ([ ("type", Json.String "code"); ("code", Json.String code) ]
               @ args))
      | None -> None)
  | Some "shell" -> (
      match string_field action "command" with
      | Some command ->
          Some
            (Json.Object
               [
                 ("type", Json.String "shell");
                 ("command", Json.String command);
               ])
      | None -> None)
  | _ -> None

let automation_info state item =
  let verbatim fields =
    Json.Object
      (List.filter_map
         (fun (name, value) ->
           match name with
           | "retryAt" | "failures" | "lastMessageID" | "eventPosition"
           | "running" ->
               None
           | "expiresAt" -> Some ("expires", value)
           | _ -> Some (name, value))
         fields)
  in
  match item with
  | Json.Object fields -> (
      let expires =
        match automation_info_opt_int item "expires" with
        | [] -> (
            match Json.find "expiresAt" item with
            | Some ((Json.Number _) as value)
              when Json.as_int value <> None ->
                [ ("expires", value) ]
            | _ -> [])
        | shaped -> shaped
      in
      let outcome =
        match string_field item "lastOutcome" with
        | Some
            (("fired" | "late" | "skipped" | "disabled" | "failed" | "expired")
             as value) ->
            [ ("lastOutcome", Json.String value) ]
        | _ -> []
      in
      let running =
        match string_field item "id" with
        | Some id when automation_is_running state id ->
            [ ("running", Json.Bool true) ]
        | _ -> []
      in
      let time =
        match Json.find "time" item with
        | Some time -> (
            match
              ( automation_info_opt_int time "created",
                automation_info_opt_int time "updated" )
            with
            | [ created ], [ updated ] ->
                Some (Json.Object [ created; updated ])
            | _ -> None)
        | None -> None
      in
      match
        ( string_field item "id",
          string_field item "name",
          string_field item "projectID",
          string_field item "directory",
          Option.bind (Json.find "trigger" item) automation_info_trigger,
          string_field item "tz",
          Option.bind (Json.find "action" item) automation_info_action,
          string_field item "status",
          Json.find "runCount" item,
          time )
      with
      | ( Some id,
          Some name,
          Some project_id,
          Some directory,
          Some trigger,
          Some tz,
          Some action,
          Some (("active" | "paused" | "done") as status),
          Some ((Json.Number _) as run_count),
          Some time )
        when (match Json.as_int run_count with
              | Some count -> count >= 0
              | None -> false) ->
          Json.Object
            ([
               ("id", Json.String id);
               ("name", Json.String name);
               ("projectID", Json.String project_id);
             ]
            @ automation_info_opt_string item "sessionID"
            @ [
                ("directory", Json.String directory);
                ("trigger", trigger);
                ("tz", Json.String tz);
                ("action", action);
              ]
            @ expires
            @ [ ("status", Json.String status) ]
            @ automation_info_opt_int item "nextDueAt"
            @ [ ("runCount", run_count) ]
            @ automation_info_opt_int item "lastRunAt"
            @ outcome
            @ automation_info_opt_string item "lastOutput"
            @ automation_info_opt_string item "timeout"
            @ running
            @ (match Json.find "state" item with
               | Some state -> [ ("state", state) ]
               | None -> [])
            @ [ ("time", time) ])
      | _ -> verbatim fields)
  | other -> other

let automation_replace state updated =
  let automations = collection state "automation" in
  let id = string_field updated "id" in
  automations :=
    List.map
      (fun candidate ->
        if string_field candidate "id" = id then updated else candidate)
      !automations;
  persist_automation state updated

let automation_find state id =
  List.find_opt
    (fun item -> string_field item "id" = Some id)
    !(collection state "automation")

(* checkWatch: the authorizing session must still sit in the
   automation's project/directory with no workspace, the session
   agent must still be the watch's agent, and the
   opencode_watch_mcp_event grant for the server must hold. The
   session/agent/permission half is fed by the session layer
   (set_automation_watch_check); unfed, placement cannot be
   verified from this state and delivery proceeds. *)
let set_automation_watch_check state hook =
  state.automation_watch_check <- Some hook

let automation_check_watch state item server =
  match state.automation_watch_check with
  | Some check -> check item server
  | None -> Ok ()

let set_automation_event_source state source =
  state.automation_event_source <- Some source

(* Watch cursor/agent as stored in event_position
   ({agent, cursor}); seen ids are process-local (follow opens
   with seen: []). *)
let automation_watch_cursor item =
  match Json.find "eventPosition" item with
  | Some position -> string_field position "cursor"
  | None -> None

let automation_watch_agent item =
  match Json.find "eventPosition" item with
  | Some position -> string_field position "agent"
  | None -> None

let automation_with_cursor item cursor =
  (* A None cursor never erases the stored one: poll-batch events
     carry no cursor until the batch checkpoint, and a null
     position means no replay support, not a reset. *)
  let cursor =
    match cursor with
    | Some _ -> cursor
    | None -> automation_watch_cursor item
  in
  let position =
    Json.Object
      ((match automation_watch_agent item with
        | Some agent -> [ ("agent", Json.String agent) ]
        | None -> [])
      @
      match cursor with
      | Some cursor -> [ ("cursor", Json.String cursor) ]
      | None -> [ ("cursor", Json.Null) ])
  in
  merge (Json.Object [ ("eventPosition", position) ]) item

(* Delivery is serialized per watch (Semaphore.make(1)): expiry
   cannot cut a delivery between its inbox write and cursor
   commit, and two events never run the same watch at once. *)
let automation_delivery_mutex state id =
  Mutex.lock state.automation_mutex;
  let mutex =
    match Hashtbl.find_opt state.automation_delivery id with
    | Some mutex -> mutex
    | None ->
        let mutex = Mutex.create () in
        Hashtbl.replace state.automation_delivery id mutex;
        mutex
  in
  Mutex.unlock state.automation_mutex;
  mutex

(* pauseWith: a watch that cannot go on pauses with the reason
   (truncated to 1024 chars by the caller in automation.ts). *)
let automation_pause_with state item reason =
  let reason =
    if String.length reason > 1024 then String.sub reason 0 1024 else reason
  in
  let updated =
    merge
      (Json.Object
         [
           ("status", Json.String "paused");
           ("lastOutcome", Json.String "failed");
           ("lastOutput", Json.String reason);
         ])
      item
  in
  automation_replace state updated;
  updated

(* One watch update (automation.ts watch takeWhileEffect): pending
   keeps waiting; position settles the cursor without a run; event
   re-checks leadership, expiry, enabled and checkWatch, dedupes
   against the last SEEN_EVENTS ids, then runs the action and
   commits the cursor with the outcome. Returns whether the watch
   stays open. *)
let automation_watch_deliver state id update =
  let mutex = automation_delivery_mutex state id in
  Mutex.lock mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock mutex)
    (fun () ->
      match update with
      | Watch_pending -> true
      | Watch_position { cursor } -> (
          match automation_find state id with
          | Some item when string_field item "status" = Some "active" ->
              if
                match cursor with
                | Some cursor ->
                    String.length cursor > automation_max_cursor
                | None -> false
              then begin
                ignore
                  (automation_pause_with state item
                     "The MCP server sent an oversized event cursor.");
                false
              end
              else begin
                automation_replace state (automation_with_cursor item cursor);
                true
              end
          | _ -> false)
      | Watch_event { event; cursor; truncated = _ } -> (
          match automation_find state id with
          | None -> false
          | Some item ->
              let now = now_ms () in
              let trigger =
                Option.value (Json.find "trigger" item) ~default:Json.Null
              in
              let server =
                Option.value (string_field trigger "server") ~default:""
              in
              if string_field item "status" <> Some "active" then false
              else if
                match cursor with
                | Some cursor ->
                    String.length cursor > automation_max_cursor
                | None -> false
              then begin
                ignore
                  (automation_pause_with state item
                     "The MCP server sent an oversized event cursor.");
                false
              end
              else if not (automation_claim state now) then false
              else if
                match automation_expires_at item with
                | Some expires -> now >= expires
                | None -> false
              then begin
                automation_replace state
                  (merge
                     (Json.Object
                        [
                          ("status", Json.String "done");
                          ("lastOutcome", Json.String "expired");
                        ])
                     (automation_with_cursor item cursor));
                false
              end
              else if not (automation_item_enabled state item) then begin
                automation_replace state
                  (merge
                     (Json.Object
                        [
                          ("lastOutcome", Json.String "disabled");
                          ( "retryAt",
                            Json.Number
                              (string_of_int
                                 (now + automation_disabled_retry_ms)) );
                        ])
                     item);
                false
              end
              else
                match automation_check_watch state item server with
                | Error reason ->
                    ignore (automation_pause_with state item reason);
                    false
                | Ok () -> (
                    let event_id = string_field event "id" in
                    let seen =
                      Option.value
                        (Hashtbl.find_opt state.automation_seen id)
                        ~default:[]
                    in
                    match event_id with
                    | Some event_id when List.mem event_id seen ->
                        (* Replayed from an older cursor: move the
                           cursor, do not run again. *)
                        automation_replace state
                          (automation_with_cursor item cursor);
                        true
                    | _ ->
                        (match event_id with
                         | Some event_id ->
                             let seen = seen @ [ event_id ] in
                             let seen =
                               let excess =
                                 List.length seen - automation_seen_events
                               in
                               if excess > 0 then
                                 List.filteri
                                   (fun index _ -> index >= excess)
                                   seen
                               else seen
                             in
                             Hashtbl.replace state.automation_seen id seen
                         | None -> ());
                        let run_count =
                          Option.value
                            (Option.bind (Json.find "runCount" item)
                               Json.as_int)
                            ~default:0
                        in
                        let run_number = run_count + 1 in
                        let outcome, output, message_id, state_update, done_ =
                          automation_running state id (fun () ->
                              match
                                automation_execute ~event state item
                                  ~run_number
                              with
                              | Ok result -> result
                              | Error message ->
                                  ( "failed",
                                    Some (bounded_output message),
                                    None,
                                    None,
                                    false ))
                        in
                        let updated =
                          merge
                            (Json.Object
                               ([
                                  ( "runCount",
                                    Json.Number (string_of_int run_number) );
                                  ( "lastRunAt",
                                    Json.Number (string_of_int now) );
                                  ("lastOutcome", Json.String outcome);
                                ]
                               @ (match output with
                                  | Some output ->
                                      [ ("lastOutput", Json.String output) ]
                                  | None -> [])
                               @ (match message_id with
                                  | Some mid ->
                                      [ ("lastMessageID", Json.String mid) ]
                                  | None -> [])
                               @ (match state_update with
                                  | Some value -> [ ("state", value) ]
                                  | None -> [])
                               @
                               if done_ then
                                 [ ("status", Json.String "done") ]
                               else []))
                            (automation_with_cursor item cursor)
                        in
                        automation_replace state updated;
                        string_field updated "status" = Some "active")))

(* Open one watch through the fed MCP follow source
   (AutomationEvent.follow from the stored cursor). A source
   failure pauses the watch with the reason, as a broken stream
   does; pending/position/event updates go through delivery. *)
let automation_watch_open ?generation state id =
  match automation_find state id with
  | None -> Error "Automation not found"
  | Some item -> (
      let trigger =
        Option.value (Json.find "trigger" item) ~default:Json.Null
      in
      let server = Option.value (string_field trigger "server") ~default:"" in
      let event_name =
        Option.value (string_field trigger "event") ~default:""
      in
      let now = now_ms () in
      if string_field item "status" <> Some "active" then Ok ()
      else if
        match automation_expires_at item with
        | Some expires -> now >= expires
        | None -> false
      then begin
        automation_replace state
          (merge
             (Json.Object
                [
                  ("status", Json.String "done");
                  ("lastOutcome", Json.String "expired");
                ])
             item);
        Ok ()
      end
      else if not (automation_item_enabled state item) then begin
        automation_replace state
          (merge
             (Json.Object
                [
                  ("lastOutcome", Json.String "disabled");
                  ( "retryAt",
                    Json.Number
                      (string_of_int (now + automation_disabled_retry_ms)) );
                ])
             item);
        Ok ()
      end
      else
        match automation_check_watch state item server with
        | Error reason ->
            ignore (automation_pause_with state item reason);
            Error reason
        | Ok () -> (
            match state.automation_event_source with
            | None ->
                let reason =
                  Printf.sprintf
                    "MCP server %s is not connected or offers no events"
                    server
                in
                ignore (automation_pause_with state item reason);
                Error reason
            | Some source -> (
                match
                  source server event_name (Json.find "args" trigger)
                    (automation_watch_cursor item)
                    (fun update ->
                      (match generation with
                       | None -> true
                       | Some generation ->
                           Mutex.lock state.automation_mutex;
                           let current =
                             Hashtbl.find_opt state.automation_watches id
                             = Some generation
                           in
                           Mutex.unlock state.automation_mutex;
                           current)
                      && automation_watch_deliver state id update)
                with
                | Ok () -> Ok ()
                | Error reason ->
                    (match automation_find state id with
                     | Some current
                       when string_field current "status" = Some "active" ->
                         ignore (automation_pause_with state current reason)
                     | _ -> ());
                    Error reason)))

(* Scheduler tick (startDue + tick): due active timers in
   nextDueAt order, at most RUN_CONCURRENCY at once, one scheduled
   run per automation, a Run now in progress keeps its slot due.
   Selection is not admission: each run re-reads eligibility and
   claims the lease before running. Joins every started run and
   returns their settled items in due order. *)
(* lifecycle.expire sweep: an active watch ends at its expiry
   (now >= expiresAt); an active timer ends only once past
   expiry and its slot is late (now - nextDue >= LATE_AFTER),
   until then the slot still runs and ends it. Runs at tick and
   reconcile so expired watches are not reopened and late timers
   do not wait for a run that will never be claimed. Returns the
   expired ids. *)
let automation_expire_sweep state ~now =
  let expired = ref [] in
  !(collection state "automation")
  |> List.iter (fun item ->
         if string_field item "status" = Some "active" then
           match automation_expires_at item with
           | None -> ()
           | Some expires ->
               let is_watch =
                 match Json.find "trigger" item with
                 | Some trigger -> string_field trigger "type" = Some "event"
                 | None -> false
               in
               let due =
                 Option.bind (Json.find "nextDueAt" item) Json.as_int
               in
               let ends =
                 if is_watch then now >= expires
                 else
                   now > expires
                   &&
                   match due with
                   | Some due -> now - due >= automation_late_after_ms
                   | None -> false
               in
               if ends then
                 match string_field item "id" with
                 | None -> ()
                 | Some id ->
                     automation_close_watch state id;
                     automation_replace state
                       (merge
                          (Json.Object
                             [
                               ("status", Json.String "done");
                               ("lastOutcome", Json.String "expired");
                               ("updated", Json.Number (string_of_int now));
                             ])
                          (automation_set_next_due item None));
                     expired := id :: !expired);
  List.rev !expired

let automation_tick state ~now =
  if
    state.automation_directory_config = None
    && not (flag_enabled state "automations")
  then []
  else begin
    (* Race guard: capture the leadership generation this tick
       belongs to. A demote mid-tick (generation moves) stops its
       remaining runs from starting, even if the lease is
       reclaimed before they claim. *)
    ignore (automation_expire_sweep state ~now);
    let tick_generation = Server9.guard_generation state.automation_guard in
    let tick_leading = Server9.guard_leading state.automation_guard in
    let automations = collection state "automation" in
    let eligible item =
      automation_item_enabled state item
      && string_field item "status" = Some "active"
      &&
      (match Option.bind (Json.find "nextDueAt" item) Json.as_int with
       | Some due -> due <= now
       | None -> false)
      &&
      match Option.bind (Json.find "retryAt" item) Json.as_int with
      | Some retry -> retry <= now
      | None -> true
    in
    let due =
      !automations |> List.filter eligible
      |> List.sort (fun a b ->
             compare
               (Option.bind (Json.find "nextDueAt" a) Json.as_int)
               (Option.bind (Json.find "nextDueAt" b) Json.as_int))
    in
    let started =
      List.filter_map
        (fun item ->
          match string_field item "id" with
          | None -> None
          | Some id ->
              Mutex.lock state.automation_mutex;
              let busy =
                Hashtbl.mem state.automation_manual id
                || Hashtbl.mem state.automation_scheduled id
              in
              if not busy then
                Hashtbl.replace state.automation_scheduled id ();
              Mutex.unlock state.automation_mutex;
              if busy then None else Some id)
        due
    in
    let results = Array.make (List.length started) None in
    let threads =
      List.mapi
        (fun index id ->
          Thread.create
            (fun () ->
              Fun.protect
                ~finally:(fun () ->
                  Mutex.lock state.automation_mutex;
                  Hashtbl.remove state.automation_scheduled id;
                  Mutex.unlock state.automation_mutex;
                  (* The next slot may be sooner than the loop's
                     wait, which was set before this run moved it. *)
                  automation_ring_doorbell state)
                (fun () ->
                  automation_with_slot state (fun () ->
                      (* Claimed for each run, not once per tick. *)
                      if
                        automation_claim state (now_ms ())
                        && (if tick_leading then
                              Server9.may_run state.automation_guard
                                tick_generation
                            else
                              Server9.guard_leading state.automation_guard
                              && Server9.guard_generation
                                   state.automation_guard
                                 <= tick_generation + 1)
                      then
                        match automation_find state id with
                        | Some current when eligible current ->
                            let updated =
                              automation_running state id (fun () ->
                                  automation_run_scheduled state current ~now)
                            in
                            automation_replace state updated;
                            results.(index) <- Some updated
                        | _ -> ())))
            ())
        started
    in
    List.iter Thread.join threads;
    Array.to_list results |> List.filter_map Fun.id
  end

(* Event watch delivery entry (automation/event.ts): every active
   watch matching server/event receives the update through the
   serialized delivery path, so cursor/seen/checkWatch/lease all
   apply. Returns the settled items that ran. *)
let automation_event state ~server ~event_name ~event =
  let matching =
    List.filter
      (fun item ->
        string_field item "status" = Some "active"
        &&
        match Json.find "trigger" item with
        | Some trigger ->
            string_field trigger "type" = Some "event"
            && string_field trigger "server" = Some server
            && string_field trigger "event" = Some event_name
        | None -> false)
      !(collection state "automation")
  in
  List.filter_map
    (fun item ->
      match string_field item "id" with
      | None -> None
      | Some id ->
          let before =
            Option.bind (Json.find "runCount" item) Json.as_int
          in
          ignore
            (automation_watch_deliver state id
               (Watch_event
                  {
                    event;
                    cursor =
                      Option.bind (Json.find "cursor" event) Json.as_string;
                    truncated =
                      Json.find "truncated" event = Some (Json.Bool true);
                  }));
          (match automation_find state id with
           | Some updated
             when Option.bind (Json.find "runCount" updated) Json.as_int
                  <> before
                  || string_field updated "lastOutcome" = Some "disabled" ->
               Some updated
           | _ -> None))
    matching

(* --- scheduler loop (automation.ts loop/run) --- *)

let set_automation_wake state hook = state.automation_wake <- Some hook
let set_config_reload state hook = state.config_reload <- Some hook

let set_automation_session_agent state hook =
  state.automation_session_agent <- Some hook

let set_automation_session_lookup state hook =
  state.automation_session_lookup <- Some hook

let automation_active_items state =
  List.filter
    (fun item -> string_field item "status" = Some "active")
    !(collection state "automation")

(* Only an active timer has a due time. *)
let automation_has_active_timers state =
  List.exists
    (fun item ->
      Option.bind (Json.find "nextDueAt" item) Json.as_int <> None)
    (automation_active_items state)

(* A process whose config turns automations off for every active
   directory never takes the lease. A missing directory counts as
   enabled: the leader pauses it. Per-directory config is fed
   through automation_directory_config. *)
let automation_has_enabled_rows state =
  let directories =
    List.fold_left
      (fun acc item ->
        match string_field item "directory" with
        | Some directory when not (List.mem directory acc) ->
            directory :: acc
        | _ -> acc)
      [] (automation_active_items state)
  in
  List.exists
    (fun directory ->
      (not (Sys.file_exists directory))
      || automations_enabled_for state directory)
    directories

(* A run still in flight keeps leadership after its automation is
   paused, so what it did is still recorded. *)
let automation_has_work state =
  Mutex.lock state.automation_mutex;
  let inflight = Hashtbl.length state.automation_inflight > 0 in
  Mutex.unlock state.automation_mutex;
  inflight || automation_has_enabled_rows state

(* Rows due by [from] that could not run are rechecked after at
   most MAX_SLEEP, not in a spin. *)
let automation_next_wake_ms state ~from =
  let next =
    List.fold_left
      (fun acc item ->
        match Option.bind (Json.find "nextDueAt" item) Json.as_int with
        | Some at when at > from -> (
            match acc with
            | None -> Some at
            | Some current -> Some (min current at))
        | _ -> acc)
      None (automation_active_items state)
  in
  match next with
  | None -> automation_max_sleep_ms
  | Some at -> max 0 (min automation_max_sleep_ms (at - now_ms ()))

(* A crash between admission and a Session claiming the work can
   lose the wake: re-wake sessions whose automation's last
   admission still sits in the inbox (and no revert is staged). *)
let automation_rewake state =
  match state.db with
  | None -> []
  | Some db -> (
      match
        Sqlite_store.query db [ "i.session_id" ]
          "FROM automation a JOIN session_inbox i ON i.id = \
           a.last_message_id JOIN session_v2 s ON s.id = i.session_id \
           WHERE s.revert IS NULL GROUP BY i.session_id"
      with
      | Error _ -> []
      | Ok rows ->
          let session_ids =
            List.filter_map
              (function [ Some id ] -> Some id | _ -> None)
              rows
          in
          (match state.automation_wake with
           | Some wake -> List.iter wake session_ids
           | None -> ());
          session_ids)

let automation_disable_watch state item now =
  automation_replace state
    (merge
       (Json.Object
          [
            ("lastOutcome", Json.String "disabled");
            ( "retryAt",
              Json.Number
                (string_of_int (now + automation_disabled_retry_ms)) );
          ])
       item)

(* The lease/doorbell loop also sees changes from other
   processes. It never polls a producer for events: reconcile
   opens watches that should be open, closes ones that should
   not, and closes+defers an open watch whose directory turned
   automations off. Returns the active watch count. *)
let automation_reconcile_watches state ~now =
  ignore (automation_expire_sweep state ~now);
  let active =
    List.filter
      (fun item ->
        (match Option.bind (Json.find "retryAt" item) Json.as_int with
         | Some retry -> retry <= now
         | None -> true)
        &&
        match Json.find "trigger" item with
        | Some trigger -> string_field trigger "type" = Some "event"
        | None -> false)
      (automation_active_items state)
  in
  let ids = List.filter_map (fun item -> string_field item "id") active in
  Mutex.lock state.automation_mutex;
  let open_ids =
    Hashtbl.fold (fun id _ acc -> id :: acc) state.automation_watches []
  in
  Mutex.unlock state.automation_mutex;
  List.iter
    (fun id ->
      if not (List.mem id ids) then automation_close_watch state id)
    open_ids;
  List.iter
    (fun item ->
      match string_field item "id" with
      | None -> ()
      | Some id ->
          if automation_watch_is_open state id then begin
            let directory =
              Option.value (string_field item "directory") ~default:""
            in
            let enabled =
              (not (Sys.file_exists directory))
              || automations_enabled_for state directory
            in
            if not enabled then begin
              automation_close_watch state id;
              automation_disable_watch state item now
            end
          end
          else begin
            Mutex.lock state.automation_mutex;
            state.automation_watch_generation <-
              state.automation_watch_generation + 1;
            let generation = state.automation_watch_generation in
            Hashtbl.replace state.automation_watches id generation;
            Mutex.unlock state.automation_mutex;
            ignore
              (Thread.create
                 (fun () ->
                   ignore (automation_watch_open ~generation state id);
                   Mutex.lock state.automation_mutex;
                   if
                     Hashtbl.find_opt state.automation_watches id
                     = Some generation
                   then Hashtbl.remove state.automation_watches id;
                   Mutex.unlock state.automation_mutex)
                 ())
          end)
    active;
  List.length active

let automation_idle state =
  ignore (automation_wait_doorbell state automation_max_sleep_ms)

(* One scheduler loop iteration. [wait] false skips the idle/
   nextWake sleeps (tests). *)
let automation_scheduler_step ?(wait = true) state =
  automation_close_doorbell state;
  let active = automation_has_work state in
  if (not active) && state.automation_leadership <> `Unchecked then begin
    if state.automation_leadership = `Leader then
      automation_release_leader state;
    if wait then automation_idle state;
    `Idle
  end
  else
    let now = now_ms () in
    let was_leader = state.automation_leadership = `Leader in
    if not (automation_claim state now) then begin
      automation_demote state;
      if wait then automation_idle state;
      `Follower
    end
    else begin
      if not was_leader then begin
        automation_start_heartbeat state;
        (try ignore (automation_rewake state)
         with exn ->
           prerr_endline
             ("automation rewake failed: " ^ Printexc.to_string exn))
      end;
      if not active then begin
        automation_release_leader state;
        if wait then automation_idle state;
        `Idle
      end
      else if
        automation_reconcile_watches state ~now > 0
        && not (automation_has_active_timers state)
      then begin
        if wait then automation_idle state;
        `Watching
      end
      else begin
        (try ignore (automation_tick state ~now)
         with exn ->
           prerr_endline
             ("automation tick failed: " ^ Printexc.to_string exn));
        if not (automation_has_work state) then begin
          automation_release_leader state;
          if wait then automation_idle state;
          `Idle
        end
        else begin
          let wait_ms = automation_next_wake_ms state ~from:now in
          if wait && wait_ms > 0 then
            ignore (automation_wait_doorbell state wait_ms);
          `Ran
        end
      end
    end

(* Forever loop: a storage failure logs and retries after
   MAX_SLEEP instead of ending the scheduler for the life of the
   process; release leadership on the way out. *)
let automation_scheduler_loop state ~should_stop =
  Fun.protect
    ~finally:(fun () -> automation_release_leader state)
    (fun () ->
      while not (should_stop ()) do
        try ignore (automation_scheduler_step state)
        with exn ->
          prerr_endline
            ("automation scheduler failed: " ^ Printexc.to_string exn);
          ignore (automation_wait_doorbell state automation_max_sleep_ms)
      done)

let automation_start_scheduler state ~should_stop =
  ignore
    (Thread.create
       (fun () -> automation_scheduler_loop state ~should_stop)
       ())

(* Payload decode strips excess keys inside the trigger/action
   tagged unions (schema/src/automation.ts; no
   onExcessProperty:"error" for HttpApi payloads): only the
   variant's own fields reach the handler, whatever type the
   excess values have. Event triggers have no tz field, so an
   excess tz must not steer the stored Info tz either. A prompt
   target's other-variant fields are declared absent (Never) in
   the original, so a target carrying them is left whole for
   payload decode to reject, never silently stripped; unknown
   tags likewise pass through untouched. args/state are
   Schema.Json data and are never stripped inside. *)
let automation_strip_fields allowed = function
  | Json.Object fields ->
      Json.Object
        (List.filter (fun (key, _) -> List.mem key allowed) fields)
  | other -> other

let automation_strip_trigger trigger =
  match string_field trigger "type" with
  | Some "at" -> automation_strip_fields [ "type"; "at"; "tz" ] trigger
  | Some "every" ->
      automation_strip_fields [ "type"; "every"; "tz" ] trigger
  | Some "cron" ->
      automation_strip_fields [ "type"; "cron"; "tz" ] trigger
  | Some "event" ->
      automation_strip_fields [ "type"; "server"; "event"; "args" ]
        trigger
  | _ -> trigger

let automation_strip_target target =
  match
    ( Json.find "session" target,
      Json.find "subagent" target,
      Json.find "model" target )
  with
  | Some _, None, None -> automation_strip_fields [ "session" ] target
  | None, Some _, _ ->
      automation_strip_fields [ "subagent"; "model" ] target
  | _ -> target

let automation_strip_action action =
  match string_field action "type" with
  | Some "prompt" -> (
      match automation_strip_fields [ "type"; "prompt"; "to" ] action with
      | Json.Object fields ->
          Json.Object
            (List.map
               (fun (key, value) ->
                 if key = "to" then (key, automation_strip_target value)
                 else (key, value))
               fields)
      | other -> other)
  | Some "code" ->
      automation_strip_fields [ "type"; "code"; "args" ] action
  | Some "shell" ->
      automation_strip_fields [ "type"; "command" ] action
  | _ -> action

let automation_invalid reason = invalid ~kind:"automation" reason

(* resolveAction over a supplied action. [owner] is the creating
   Session id when one resolves (or is unverifiable), [project_id]
   the automation's project for the prompt-target check. *)
let automation_resolve_action state ~owner ~project_id action =
  match string_field action "type" with
  | Some "prompt" -> (
      let filled =
        match (string_field action "prompt", Json.find "to" action) with
        | Some prompt, None -> (
            match owner with
            | Some session ->
                Ok
                  (Json.Object
                     [
                       ("type", Json.String "prompt");
                       ("prompt", Json.String prompt);
                       ( "to",
                         Json.Object [ ("session", Json.String session) ] );
                     ])
            | None ->
                Error
                  (automation_invalid
                     "A prompt action needs `to` when there is no session"))
        | _ -> Ok action
      in
      match filled with
      | Error response -> Error response
      | Ok action -> (
          match Json.find "to" action with
          | Some target -> (
              match string_field target "session" with
              | Some target_id -> (
                  match automation_session state target_id with
                  | `Unknown ->
                      Error (automation_session_not_found target_id)
                  | `Known (target_project, _, _)
                    when target_project <> project_id ->
                      Error
                        (automation_invalid
                           ("Session " ^ target_id
                          ^ " is in another project"))
                  | _ -> Ok action)
              | None ->
                  if string_field target "subagent" <> None && owner = None
                  then
                    Error
                      (automation_invalid
                         "A prompt to a subagent needs a session to be its \
                          parent")
                  else Ok action)
          | None -> Ok action))
  | Some "shell" ->
      if owner = None then
        Error (automation_invalid "A shell action needs a session")
      else Ok action
  | Some "code" ->
      if owner = None then
        Error (automation_invalid "A code action needs a session")
      else Ok action
  | _ -> Ok action

let automation_handler state request operation params =
  (* Handler-level gate is per-directory (location config): the
     target directory resolves from the payload, the existing
     automation, or the process directory, in that order. *)
  let automations = collection state "automation" in
  let automation_id =
    Option.value (List.assoc_opt "automationID" params) ~default:""
  in
  let existing =
    List.find_opt
      (fun item -> string_field item "id" = Some automation_id)
      !automations
  in
  (* directory is a CreateInput field only; on update it is an
     excess key the payload decode strips, so it must not steer
     the gate either. *)
  let payload =
    if operation <> "experimental.automation.create" then None
    else match parse_body request with Ok payload -> Some payload | Error _ -> None
  in
  let payload_directory =
    Option.bind payload (fun payload -> string_field payload "directory")
  in
  (* prepare/list resolve the named Session before the enabled
     check, and a known owner's directory steers the gate (the
     payload directory only counts when sessionless). *)
  let named_session =
    match operation with
    | "experimental.automation.create" ->
        Option.bind payload (fun payload -> string_field payload "sessionID")
    | "experimental.automation.list" ->
        Http_server.query_param request "sessionID"
    | _ -> None
  in
  let named_resolution =
    Option.map (automation_session state) named_session
  in
  let session_error =
    match (named_session, named_resolution) with
    | Some session_id, Some `Unknown ->
        Some (automation_session_not_found session_id)
    | Some _, Some (`Known (_, _, Some _))
      when operation = "experimental.automation.create" ->
        Some
          (automation_invalid
             "Create or update an automation from a local session, not one \
              in a workspace environment")
    | _ -> None
  in
  let directory =
    match named_resolution with
    | Some (`Known (_, owner_directory, _)) -> owner_directory
    | _ -> (
        match payload_directory with
        | Some directory -> directory
        | None -> (
            match existing with
            | Some item ->
                Option.value (string_field item "directory")
                  ~default:state.directory
            | None -> state.directory))
  in
  if session_error <> None then session_error
  else if not (automations_enabled_for state directory) then
    Some
      (forbidden
         "Automations are disabled. Set automations to true in config to \
          enable them.")
  else (
      let automations = automations in
      let automation_id = automation_id in
      let find () =
        List.find_opt
          (fun item -> string_field item "id" = Some automation_id)
          !automations
      in
      let replace updated =
        automations :=
          List.map
            (fun item ->
              if string_field item "id" = Some automation_id then updated
              else item)
            !automations;
        persist_automation state updated
      in
      match operation with
      | "experimental.automation.create" -> (
          match parse_body request with
          | Error response -> Some response
          | Ok payload -> (
              match
                ( string_field payload "name",
                  Json.find "trigger" payload,
                  Json.find "action" payload )
              with
              | Some name, Some trigger, Some action ->
                  let trigger = automation_strip_trigger trigger in
                  let action = automation_strip_action action in
                  let id = next_id state "aut" in
                  let now = now_ms () in
                  (* prepare: directory is the owner's, else the
                     payload's, else the serve directory; projectID
                     is the owner's, else resolved from directory. *)
                  let owner_id = string_field payload "sessionID" in
                  let owner_resolution =
                    Option.map (automation_session state) owner_id
                  in
                  let directory =
                    match owner_resolution with
                    | Some (`Known (_, owner_directory, _)) -> owner_directory
                    | _ ->
                        Option.value (string_field payload "directory")
                          ~default:state.directory
                  in
                  let project_id =
                    match owner_resolution with
                    | Some (`Known (owner_project, _, _)) -> owner_project
                    | _ ->
                        if directory = state.directory then state.project_id
                        else Project_id.resolve directory
                  in
                  if
                    String.length directory = 0 || directory.[0] <> '/'
                  then
                    Some
                      (invalid ~kind:"automation"
                         ("Directory must be an absolute path: " ^ directory))
                  else if not (Sys.file_exists directory) then
                    Some
                      (invalid ~kind:"automation"
                         ("Directory does not exist: " ^ directory))
                  else
                    let tz =
                      Option.value
                        (Option.bind (Json.find "tz" trigger) Json.as_string)
                        ~default:"UTC"
                    in
                    (match automation_first_due trigger action tz now with
                    | Error reason ->
                        Some (invalid ~kind:"automation" reason)
                    | Ok first_due -> (
                        match
                          automation_resolve_action state ~owner:owner_id
                            ~project_id action
                        with
                        | Error response -> Some response
                        | Ok action ->
                    let info =
                      Json.Object
                        ([
                           ("id", Json.String id);
                           ("name", Json.String name);
                           ("projectID", Json.String project_id);
                         ]
                        @ (match string_field payload "sessionID" with
                          | Some session_id ->
                              [ ("sessionID", Json.String session_id) ]
                          | None -> [])
                        @ [
                            ("directory", Json.String directory);
                            ("trigger", trigger);
                            ("tz", Json.String tz);
                            ("action", action);
                            ("status", Json.String "active");
                          ]
                        @ (match
                             ( string_field trigger "type",
                               string_field payload "sessionID",
                               state.automation_session_agent )
                           with
                           | Some "event", Some session_id, Some agent_of -> (
                               match agent_of session_id with
                               | Some agent ->
                                   [
                                     ( "eventPosition",
                                       Json.Object
                                         [
                                           ("agent", Json.String agent);
                                           ("cursor", Json.Null);
                                         ] );
                                   ]
                               | None -> [])
                           | _ -> [])
                        @ (match first_due with
                           | Some due ->
                               [
                                 ( "nextDueAt",
                                   Json.Number (string_of_int due) );
                               ]
                           | None -> [])
                        @ (match string_field payload "expires" with
                           | Some expires -> (
                               match Identity.parse_iso8601_ms expires with
                               | Some ms ->
                                   [
                                     ( "expires",
                                       Json.Number (string_of_int ms) );
                                   ]
                               | None -> [])
                           | None -> [])
                        @ (match string_field payload "timeout" with
                           | Some timeout ->
                               [ ("timeout", Json.String timeout) ]
                           | None -> [])
                        @ (match Json.find "state" payload with
                           | Some state -> [ ("state", state) ]
                           | None -> [])
                        @ [
                            ("runCount", Json.Number "0");
                            ( "time",
                              Json.Object
                                [
                                  ("created", Json.Number (string_of_int now));
                                  ("updated", Json.Number (string_of_int now));
                                ] );
                          ])
                    in
                    automations := !automations @ [ info ];
                    persist_automation state info;
                    automation_ring_doorbell state;
                    Some (data (automation_info state info))))
              | _ ->
                  Some
                    (invalid ~kind:"automation"
                       "name, trigger and action are required")))
      | "experimental.automation.list" ->
          let session_id = Http_server.query_param request "sessionID" in
          let directory = Http_server.query_param request "directory" in
          Some
            (data
               (Json.Array
                  (List.filter
                     (fun item ->
                       (match session_id with
                       | None -> true
                       | Some id -> string_field item "sessionID" = Some id)
                       &&
                       match directory with
                       | None -> true
                       | Some dir -> string_field item "directory" = Some dir)
                     !automations
                   |> List.map (automation_info state))))
      | "experimental.automation.get" -> (
          match find () with
          | Some item -> Some (data (automation_info state item))
          | None -> Some (automation_not_found automation_id))
      | "experimental.automation.update" -> (
          match find () with
          | None -> Some (automation_not_found automation_id)
          | Some item -> (
              match parse_body request with
              | Error response -> Some response
              | Ok payload -> (
                  (* Update payload decode strips excess keys
                     (sessionID/directory/id/status/...): only
                     Automation.Update fields may merge in, and
                     nested trigger/action excess keys strip at
                     decode, same as create. *)
                  let payload =
                    match payload with
                    | Json.Object fields ->
                        Json.Object
                          (List.filter_map
                             (fun (key, value) ->
                               if
                                 not
                                   (List.mem key
                                      [ "name"; "trigger"; "action";
                                        "expires"; "timeout"; "state" ])
                               then None
                               else
                                 Some
                                   ( key,
                                     match key with
                                     | "trigger" ->
                                         automation_strip_trigger value
                                     | "action" ->
                                         automation_strip_action value
                                     | _ -> value ))
                             fields)
                    | other -> other
                  in
                  (* A supplied action resolves against the stored
                     creating Session (a deleted owner reads as no
                     owner); a retained action is not re-resolved. *)
                  match
                    match Json.find "action" payload with
                    | None -> Ok payload
                    | Some action -> (
                        let owner =
                          match string_field item "sessionID" with
                          | Some session_id -> (
                              match automation_session state session_id with
                              | `Unknown -> None
                              | _ -> Some session_id)
                          | None -> None
                        in
                        match
                          automation_resolve_action state ~owner
                            ~project_id:
                              (Option.value
                                 (string_field item "projectID")
                                 ~default:state.project_id)
                            action
                        with
                        | Ok resolved ->
                            Ok
                              (merge
                                 (Json.Object [ ("action", resolved) ])
                                 payload)
                        | Error response -> Error response)
                  with
                  | Error response -> Some response
                  | Ok payload ->
                  let updated = merge payload item in
                  match Json.find "trigger" payload with
                  | Some trigger
                    when Json.find "trigger" item <> Some trigger -> (
                      let action =
                        Option.value (Json.find "action" updated)
                          ~default:Json.Null
                      in
                      let tz =
                        Option.value
                          (Option.bind (Json.find "tz" trigger)
                             Json.as_string)
                          ~default:
                            (Option.value (string_field item "tz")
                               ~default:"UTC")
                      in
                      match
                        automation_first_due trigger action tz (now_ms ())
                      with
                      | Error reason ->
                          Some (invalid ~kind:"automation" reason)
                      | Ok first_due ->
                          let updated =
                            automation_set_next_due
                              (merge
                                 (Json.Object
                                    [
                                      ("tz", Json.String tz);
                                      ("status", Json.String "active");
                                    ])
                                 updated)
                              first_due
                          in
                          replace updated;
                          (* New row written before the old watch
                             closes, so the loop reopens it on the
                             new trigger. *)
                          automation_close_watch state automation_id;
                          automation_ring_doorbell state;
                          Some (data (automation_info state updated)))
                  | _ ->
                      replace updated;
                      automation_ring_doorbell state;
                      Some (data (automation_info state updated)))))
      | "experimental.automation.pause"
      | "experimental.automation.resume" -> (
          match find () with
          | None -> Some (automation_not_found automation_id)
          | Some item ->
              let status = string_field item "status" in
              let next =
                if operation = "experimental.automation.pause" then
                  if status = Some "active" then Some "paused" else None
                else if status = Some "paused" then Some "active"
                else None
              in
              (match next with
              | None -> Some (data (automation_info state item))
              | Some status ->
                  let updated =
                    merge
                      (Json.Object [ ("status", Json.String status) ])
                      item
                  in
                  let updated =
                    if status <> "active" then updated
                    else
                      (* lifecycle.resume: keep a future slot or an
                         overdue at; otherwise the next slot. Done
                         when that passes expiry or already expired. *)
                      let now = now_ms () in
                      let trigger =
                        Option.value (Json.find "trigger" item)
                          ~default:Json.Null
                      in
                      let tz =
                        Option.value (string_field item "tz")
                          ~default:"UTC"
                      in
                      match
                        Option.bind (Json.find "nextDueAt" item)
                          Json.as_int
                      with
                      | None -> updated
                      | Some due ->
                          let next =
                            if due > now then due
                            else
                              Option.value
                                (automation_following trigger tz due now)
                                ~default:due
                          in
                          let expires = automation_expires_at item in
                          if
                            (match expires with
                             | Some expires -> next > expires || now > expires
                             | None -> false)
                          then
                            automation_set_next_due
                              (merge
                                 (Json.Object
                                    [ ("status", Json.String "done") ])
                                 updated)
                              None
                          else automation_set_next_due updated (Some next)
                  in
                  replace updated;
                  if status = "paused" then
                    automation_close_watch state automation_id
                  else automation_ring_doorbell state;
                  Some (data (automation_info state updated))))
      | "experimental.automation.run" -> (
          match find () with
          | None -> Some (automation_not_found automation_id)
          | Some item ->
              let trigger_type =
                Option.bind (Json.find "trigger" item) (fun trigger ->
                    string_field trigger "type")
              in
              if trigger_type = Some "event" then
                Some
                  (invalid ~kind:"automation"
                     "An event automation runs only when its event arrives")
              else if string_field item "status" <> Some "active" then
                Some
                  (invalid ~kind:"automation"
                     "Resume the automation before running it")
              else if
                (* exclusive: a Run now or scheduled run already in
                   progress in this process holds the automation. *)
                Mutex.lock state.automation_mutex;
                let busy =
                  Hashtbl.mem state.automation_manual automation_id
                  || Hashtbl.mem state.automation_scheduled automation_id
                in
                if not busy then
                  Hashtbl.replace state.automation_manual automation_id ();
                Mutex.unlock state.automation_mutex;
                busy
              then
                Some
                  (invalid ~kind:"automation"
                     "The automation is already running")
              else
                Fun.protect
                  ~finally:(fun () ->
                    Mutex.lock state.automation_mutex;
                    Hashtbl.remove state.automation_manual automation_id;
                    Mutex.unlock state.automation_mutex;
                    (* A scheduled slot skipped meanwhile is
                       still due. *)
                    automation_ring_doorbell state)
                  (fun () ->
                let run_count =
                  Option.value
                    (Option.bind (Json.find "runCount" item) Json.as_int)
                    ~default:0
                in
                let run_number = run_count + 1 in
                let started = now_ms () in
                let outcome, output, message_id, state_update, done_ =
                  match automation_execute state item ~run_number with
                  | Ok result -> result
                  | Error message ->
                      ("failed", Some (bounded_output message), None, None,
                       false)
                in
                let updated =
                  merge
                    (Json.Object
                       ([
                          ( "runCount",
                            Json.Number (string_of_int run_number) );
                          ( "lastRunAt",
                            Json.Number (string_of_int started) );
                          ("lastOutcome", Json.String outcome);
                        ]
                       @ (match output with
                         | Some output ->
                             [ ("lastOutput", Json.String output) ]
                         | None -> [])
                       @ (match message_id with
                         | Some id -> [ ("lastMessageID", Json.String id) ]
                         | None -> [])
                       @ (match state_update with
                         | Some value -> [ ("state", value) ]
                         | None -> [])
                       @
                       if done_ then [ ("status", Json.String "done") ]
                       else []))
                    item
                in
                replace updated;
                Some (data (automation_info state updated))))
      | "experimental.automation.delete" ->
          if find () = None then Some (automation_not_found automation_id)
          else begin
            automations :=
              List.filter
                (fun item -> string_field item "id" <> Some automation_id)
                !automations;
            delete_automation state automation_id;
            automation_close_watch state automation_id;
            Some no_content
          end
      | _ -> None)

(* --- blobs --- *)

let blob_not_found id =
  error "BlobNotFoundError"
    [ ("blobID", Json.String id) ]
    ("Blob not found: " ^ id)

let pv_kind_error_early kind message =
  json ~status:400
    (Json.Object
       [ ("_tag", Json.String "InvalidRequestError");
         ("message", Json.String message); ("kind", Json.String kind) ])

let invalid_cursor_error () =
  error "InvalidCursorError" [] "Invalid cursor"

let blob_dir state = Filename.concat (data_dir state) "blobs"

let blob_error_response = function
  | Blob_store.Not_found id -> blob_not_found id
  | Blob_store.In_use id ->
      error "ConflictError" [ ("resource", Json.String id) ]
        (Blob_store.error_message (Blob_store.In_use id))
  | Blob_store.Invalid_cursor -> invalid_cursor_error ()
  | Blob_store.Unavailable message -> unavailable "blob" message

(* Blob.ListQuery limit: NumberFromString -> PositiveInt, so JS
   Number lexing ("1e1", "2.0", " 2", "0x10" parse; "1_0" and
   "Infinity" are not integers; "" is 0), no upper bound -- clamp
   only for the OCaml int the store takes. Query decode in
   pv_validate reports the same errors first; this keeps the
   handler from re-deciding with int_of_string. *)
let blob_list_limit request =
  match Http_server.query_param request "limit" with
  | None -> Ok 50
  | Some text -> (
      match Http_server.js_number_of_string text with
      | Some value
        when Float.is_finite value && value = Float.floor value ->
          if value <= 0. then
            Error
              (pv_kind_error_early "Query"
                 "Expected a value greater than 0\n  at [\"limit\"]")
          else if value >= float_of_int (max_int / 2) then Ok max_int
          else Ok (int_of_float value)
      | _ ->
          Error
            (pv_kind_error_early "Query"
               "Expected an integer\n  at [\"limit\"]"))

(* experimental.media.get (handlers/media.ts over
   core/session/blob.ts read): only a blob some message or inbox
   item still references is served -- a blob_v2 row with a
   blob_ref_v2 link (bytes under <data>/blobs/<hash>), else a
   legacy blob row with a blob_ref link (bytes in its data
   column). Unreferenced or missing reads as FileNotFoundError
   on the media path. Inline content-type only for
   png/jpeg/gif/webp; everything else is octet-stream. *)
let media_get state request params =
  let hash = Option.value (List.assoc_opt "hash" params) ~default:"" in
  let not_found =
    error "FileNotFoundError"
      [ ("path", Json.String ("/api/experimental/media/" ^ hash)) ]
      ("Media blob not found: " ^ hash)
  in
  let found =
    match state.db with
    | None -> None
    | Some db -> (
        let v2 =
          match
            Sqlite_store.query_one db [ "mime" ]
              (Printf.sprintf
                 "FROM blob_v2 WHERE hash = %s AND EXISTS (SELECT 1                   FROM blob_ref_v2 WHERE blob_ref_v2.blob_id =                   blob_v2.id) LIMIT 1"
                 (Sqlite_store.sql_text hash))
          with
          | Ok (Some [ Some mime ]) -> (
              match
                read_file_bytes (Filename.concat (blob_dir state) hash)
              with
              | Some data -> Some (mime, data)
              | None -> None)
          | _ -> None
        in
        match v2 with
        | Some _ as found -> found
        | None -> (
            match
              Sqlite_store.query_one db [ "mime"; "data" ]
                (Printf.sprintf
                   "FROM blob WHERE hash = %s AND EXISTS (SELECT 1                     FROM blob_ref WHERE blob_ref.hash = blob.hash)                     LIMIT 1"
                   (Sqlite_store.sql_text hash))
            with
            | Ok (Some [ Some mime; Some data ]) -> Some (mime, data)
            | _ -> None))
  in
  match found with
  | None -> not_found
  | Some (mime, data) ->
      let etag = "\"" ^ hash ^ "\"" in
      let headers =
        [
          ("cache-control", "private, max-age=31536000, immutable");
          ("etag", etag);
          ("content-disposition", content_disposition "");
          ( "content-security-policy",
            "default-src 'none'; img-src 'self'; media-src 'self'; sandbox"
          );
          ("referrer-policy", "no-referrer");
          ("x-content-type-options", "nosniff");
        ]
      in
      let not_modified =
        match Http_server.header request "if-none-match" with
        | Some value ->
            List.exists
              (fun tag ->
                let tag = Http_server.trim tag in
                let stripped =
                  if
                    String.length tag >= 2
                    && (String.sub tag 0 2 = "W/"
                       || String.sub tag 0 2 = "w/")
                  then String.sub tag 2 (String.length tag - 2)
                  else tag
                in
                tag = "*" || stripped = etag)
              (String.split_on_char ',' value)
        | None -> false
      in
      if not_modified then
        { Http_server.status = 304; headers; body = "" }
      else
        let content_type =
          if
            List.mem mime
              [ "image/png"; "image/jpeg"; "image/gif"; "image/webp" ]
          then mime
          else "application/octet-stream"
        in
        {
          Http_server.status = 200;
          headers = ("content-type", content_type) :: headers;
          body = data;
        }

(* handlers/blob.ts over Blob_store (core blob-store.ts): every
   operation queries blob_v2 directly; bytes live on disk under
   their hash, never in a resident collection. Without a
   database the unsupported layer answers: write 503, list
   empty, the rest 404. *)
let blob_handler state request operation params =
  let blob_id = Option.value (List.assoc_opt "blobID" params) ~default:"" in
  match state.db with
  | None -> (
      match operation with
      | "experimental.blob.list" -> (
          (* Query validation runs before the unsupported layer. *)
          match blob_list_limit request with
          | Error response -> Some response
          | Ok _ -> (
              match Http_server.query_param request "cursor" with
              | Some cursor -> (
                  match Blob_store.anchor_of_cursor cursor with
                  | Error _ -> Some (invalid_cursor_error ())
                  | Ok _ ->
                      Some
                        (json
                           (Json.Object
                              [
                                ("data", Json.Array []);
                                ("cursor",
                                 Json.Object
                                   [
                                     ("previous", Json.Null);
                                     ("next", Json.Null);
                                   ]);
                              ])))
              | None ->
                  Some
                    (json
                       (Json.Object
                          [
                            ("data", Json.Array []);
                            ("cursor",
                                 Json.Object
                                   [
                                     ("previous", Json.Null);
                                     ("next", Json.Null);
                                   ]);
                          ]))))
      | "experimental.blob.create" ->
          Some
            (unavailable "blob" "Blob storage is not supported in this runtime")
      | "experimental.blob.get" | "experimental.blob.content"
      | "experimental.blob.update" | "experimental.blob.remove" ->
          Some (blob_not_found blob_id)
      | _ -> None)
  | Some db -> (
      let dir = blob_dir state in
      match operation with
      | "experimental.blob.list" -> (
          let limit_result = blob_list_limit request in
          match limit_result with
          | Error response -> Some response
          | Ok limit -> (
              match
                Blob_store.list db
                  ?session_id:(Http_server.query_param request "sessionID")
                  ?mime:(Http_server.query_param request "mime") ~limit
                  ?cursor:(Http_server.query_param request "cursor")
                  ()
              with
              | Error error -> Some (blob_error_response error)
              | Ok (items, previous, next) ->
                  let cursor_fields =
                    [
                      ( "previous",
                        match previous with
                        | Some cursor -> Json.String cursor
                        | None -> Json.Null );
                      ( "next",
                        match next with
                        | Some cursor -> Json.String cursor
                        | None -> Json.Null );
                    ]
                  in
                  Some
                    (json
                       (Json.Object
                          [
                            ("data", Json.Array items);
                            ("cursor", Json.Object cursor_fields);
                          ]))))
      | "experimental.blob.create" -> (
          let session_id = Http_server.query_param request "sessionID" in
          (* Checked only here: a deleted session's blobs are kept
             and still listed by its ID. *)
          let session_missing =
            match session_id with
            | None -> false
            | Some session_id -> (
                match
                  Sqlite_store.query_one db [ "id" ]
                    ("FROM session_v2 WHERE id = "
                    ^ Sqlite_store.sql_text session_id)
                with
                | Ok (Some _) -> false
                | _ -> true)
          in
          match session_id with
          | Some session_id when session_missing ->
              Some
                (error "SessionNotFoundError"
                   [ ("sessionID", Json.String session_id) ]
                   ("Session not found: " ^ session_id))
          | _ -> (
              match
                Blob_store.write db dir ?session_id
                  ?name:(Http_server.query_param request "name")
                  ?mime:(Http_server.header request "content-type")
                  request.Http_server.body
              with
              | Ok info -> Some (data info)
              | Error error -> Some (blob_error_response error)))
      | "experimental.blob.get" -> (
          match Blob_store.get db blob_id with
          | Ok info -> Some (data info)
          | Error error -> Some (blob_error_response error))
      | "experimental.blob.content" -> (
          match Blob_store.find_row db blob_id with
          | None -> Some (blob_not_found blob_id)
          | Some row ->
              let mime = row.Blob_store.mime in
              let size = int_of_string row.Blob_store.bytes in
              let etag = "\"" ^ blob_id ^ "\"" in
              let headers =
                download_headers ~path:"" ~mime
                |> List.filter (fun (name, _) -> name <> "cache-control")
                |> fun headers ->
                ("cache-control", "private, max-age=31536000, immutable")
                :: ("etag", etag) :: ("accept-ranges", "bytes") :: headers
              in
              let not_modified =
                match Http_server.header request "if-none-match" with
                | Some value ->
                    List.exists
                      (fun tag ->
                        let tag = Http_server.trim tag in
                        let stripped =
                          if
                            String.length tag >= 2
                            && (String.sub tag 0 2 = "W/"
                               || String.sub tag 0 2 = "w/")
                          then String.sub tag 2 (String.length tag - 2)
                          else tag
                        in
                        tag = "*" || stripped = etag)
                      (String.split_on_char ',' value)
                | None -> false
              in
              if not_modified then
                Some { Http_server.status = 304; headers; body = "" }
              else
                let range_ok =
                  match Http_server.header request "if-range" with
                  | None -> true
                  | Some value -> Http_server.trim value = etag
                in
                let range =
                  if not range_ok then `Whole
                  else
                    match Http_server.header request "range" with
                    | None -> `Whole
                    | Some header -> (
                        let header = Http_server.trim header in
                        if
                          String.length header < 6
                          || String.lowercase_ascii (String.sub header 0 6)
                             <> "bytes="
                        then `Whole
                        else
                          let rest =
                            Http_server.trim
                              (String.sub header 6 (String.length header - 6))
                          in
                          match String.split_on_char '-' rest with
                          | [ start; finish ] ->
                              let start = Http_server.trim start in
                              let finish = Http_server.trim finish in
                              let digits s =
                                s = ""
                                || String.for_all
                                     (fun c -> c >= '0' && c <= '9')
                                     s
                              in
                              if not (digits start && digits finish) then
                                `Whole
                              else if start = "" && finish = "" then `Whole
                              else if start = "" then
                                let suffix = range_int finish in
                                if suffix = 0 || size = 0 then
                                  `Unsatisfiable
                                else
                                  `Range (max (size - suffix) 0, size - 1)
                              else
                                let start = range_int start in
                                let finish =
                                  if finish = "" then size - 1
                                  else range_int finish
                                in
                                if start > finish || start >= size then
                                  `Unsatisfiable
                                else `Range (start, min finish (size - 1))
                          | _ -> `Whole)
                in
                (match range with
                | `Unsatisfiable ->
                    Some
                      {
                        Http_server.status = 416;
                        headers =
                          headers
                          @ [
                              ( "content-range",
                                Printf.sprintf "bytes */%d" size );
                            ];
                        body = "";
                      }
                | (`Whole | `Range _) as range ->
                    let offset, length, status, headers =
                      match range with
                      | `Whole -> (0, size, 200, headers)
                      | `Range (start, finish) ->
                          ( start,
                            finish - start + 1,
                            206,
                            headers
                            @ [
                                ( "content-range",
                                  Printf.sprintf "bytes %d-%d/%d" start finish
                                    size );
                              ] )
                    in
                    (match
                       Blob_store.content db dir blob_id
                         ~range:(offset, length) ()
                     with
                    | Ok (_, body) ->
                        Some { Http_server.status; headers; body }
                    | Error error -> Some (blob_error_response error))))
      | "experimental.blob.update" -> (
          match parse_body request with
          | Error response -> Some response
          | Ok payload -> (
              let metadata = Json.find "metadata" payload in
              let metadata_bytes =
                match metadata with
                | Some metadata -> String.length (Json.to_string metadata)
                | None -> 0
              in
              if metadata_bytes > 102400 then
                Some
                  (invalid ~field:"metadata"
                     "metadata must be at most 102400 bytes as JSON")
              else
                match
                  Blob_store.update db blob_id
                    ?name:(string_field payload "name") ?metadata ()
                with
                | Ok info -> Some (data info)
                | Error error -> Some (blob_error_response error)))
      | "experimental.blob.remove" -> (
          match Blob_store.remove db dir blob_id with
          | Ok () -> Some no_content
          | Error error -> Some (blob_error_response error))
      | _ -> None)

(* --- env secrets --- *)

let secret_reserved =
  [
    "PATH";
    "HOME";
    "USER";
    "SHELL";
    "IFS";
    "LD_PRELOAD";
    "LD_LIBRARY_PATH";
    "DYLD_INSERT_LIBRARIES";
    "DYLD_LIBRARY_PATH";
    "NODE_OPTIONS";
    "BUN_OPTIONS";
    "OPENCODE_SESSION_ID";
    "OPENCODE_PASSWORD";
    "OPENCODE_FLAGS";
    "OPENCODE_CONFIG";
  ]

let secrets_disabled state =
  if flag_enabled state "env_secrets" then None
  else
    Some
      (forbidden
         "Environment secrets are disabled; enable experimental.env_secrets.")

let secret_summary item =
  Json.Object
    (List.filter
       (fun (key, _) -> key <> "value")
       (match item with Json.Object fields -> fields | _ -> []))

let secret_handler state request operation =
  match secrets_disabled state with
  | Some response -> Some response
  | None -> (
      let secrets = collection state "secret" in
      let scope_check scope project_id =
        match (scope, project_id) with
        | Some "project", None ->
            Some
              (invalid ~kind:"env_secret_invalid" ~field:"projectID"
                 "projectID is required for project-scoped secrets")
        | Some "global", Some _ ->
            Some
              (invalid ~kind:"env_secret_invalid" ~field:"projectID"
                 "projectID must be omitted for global secrets")
        | _ -> None
      in
      match operation with
      | "experimental.secret.list" -> (
          (* Re-read from SQLite: a failed read is an error, not a
             stale/empty list. *)
          match
            match state.db with
            | Some db -> load_secrets state db
            | None -> Ok ()
          with
          | Error message -> Some (error "UnknownError" [] message)
          | Ok () ->
          let scope = Http_server.query_param request "scope" in
          let project_id = Http_server.query_param request "projectID" in
          let items =
            !secrets
            |> List.filter (fun item ->
                   match (scope, project_id) with
                   | Some "global", _ ->
                       string_field item "scope" = Some "global"
                   | Some "project", Some id ->
                       string_field item "scope" = Some "project"
                       && string_field item "projectID" = Some id
                   | Some "project", None ->
                       string_field item "scope" = Some "project"
                   | None, Some id ->
                       (* env-secret.ts listCondition: a
                          projectID-only list is global rows with
                          null project_id plus this project's
                          rows; a stored global row carrying a
                          project_id (or a non-project row
                          carrying the id) stays out. *)
                       (string_field item "scope" = Some "global"
                       && string_field item "projectID" = None)
                       || (string_field item "scope" = Some "project"
                          && string_field item "projectID" = Some id)
                   | _ -> true)
            |> List.sort (fun a b ->
                   (* env-secret.ts list order: name, scope,
                      time_created. *)
                   let by_name =
                     String.compare
                       (Option.value (string_field a "name") ~default:"")
                       (Option.value (string_field b "name") ~default:"")
                   in
                   if by_name <> 0 then by_name
                   else
                     let by_scope =
                       String.compare
                         (Option.value (string_field a "scope") ~default:"")
                         (Option.value (string_field b "scope") ~default:"")
                     in
                     if by_scope <> 0 then by_scope
                     else
                       Int.compare
                         (Option.value (int_field a "timeCreated")
                            ~default:0)
                         (Option.value (int_field b "timeCreated")
                            ~default:0))
            |> List.map secret_summary
          in
          Some (data (Json.Array items)))
      | "experimental.secret.set" -> (
          match parse_body request with
          | Error response -> Some response
          | Ok payload -> (
              let name = string_field payload "name" in
              let value = string_field payload "value" in
              let scope = string_field payload "scope" in
              let project_id = string_field payload "projectID" in
              match scope_check scope project_id with
              | Some response -> Some response
              | None -> (
                  match (name, value, scope) with
                  | Some name, Some value, Some scope ->
                      let name_ok =
                        String.length name >= 1
                        && String.length name <= 128
                        && (name.[0] = '_'
                           || (name.[0] >= 'A' && name.[0] <= 'Z'))
                        && String.for_all
                             (fun c ->
                               c = '_'
                               || (c >= 'A' && c <= 'Z')
                               || (c >= '0' && c <= '9'))
                             name
                      in
                      if not name_ok then
                        Some
                          (invalid ~kind:"env_secret_invalid" ~field:"name"
                             ("Invalid environment variable name: " ^ name))
                      else if List.mem name secret_reserved then
                        Some
                          (invalid ~kind:"env_secret_invalid" ~field:"name"
                             ("Environment variable name is reserved: "
                             ^ name))
                      else if
                        value = "" || String.contains value '\x00'
                        || String.length value > 65536
                      then
                        Some
                          (invalid ~kind:"env_secret_invalid" ~field:"value"
                             "Secret value is invalid")
                      else if
                        (* env-secret.ts set: a project-scoped
                           secret requires an existing project row
                           (raw ProjectTable existence, archived
                           counts); unknown ids are rejected, never
                           fabricated. Without a database the
                           project collection is the mirror. *)
                        scope = "project"
                        &&
                        match project_id with
                        | None -> false
                        | Some id when id <> "" && id = state.project_id ->
                            (* The serve directory's own project:
                               the original flag gate resolves the
                               request location first, activating
                               it and its project row. *)
                            false
                        | Some id -> (
                            match state.db with
                            | Some db -> (
                                match Sqlite_store.exists db "project" id with
                                | Ok known -> not known
                                | Error _ -> false)
                            | None ->
                                not
                                  (List.exists
                                     (fun item ->
                                       string_field item "id" = Some id)
                                     !(collection state "project")))
                      then
                        Some
                          (invalid ~kind:"env_secret_invalid"
                             ~field:"projectID"
                             ("Unknown project: "
                             ^ Option.value project_id ~default:""))
                      else
                        let existing =
                          List.find_opt
                            (fun item ->
                              string_field item "name" = Some name
                              && string_field item "scope" = Some scope
                              && string_field item "projectID" = project_id)
                            !secrets
                        in
                        let now = now_ms () in
                        let item =
                          Json.Object
                            ([
                               ( "id",
                                 Json.String
                                   (match existing with
                                   | Some item ->
                                       Option.value (string_field item "id")
                                         ~default:(next_id state "sec")
                                   | None -> next_id state "sec") );
                               ("name", Json.String name);
                               ("scope", Json.String scope);
                             ]
                            @ (match project_id with
                              | Some id -> [ ("projectID", Json.String id) ]
                              | None -> [])
                            @ [
                                ("value", Json.String value);
                                ( "timeCreated",
                                  Json.Number
                                    (string_of_int
                                       (match existing with
                                       | Some item ->
                                           Option.value
                                             (Option.bind
                                                (Json.find "timeCreated" item)
                                                Json.as_int)
                                             ~default:now
                                       | None -> now)) );
                                ("timeUpdated", Json.Number (string_of_int now));
                              ])
                        in
                        (match persist_secret state item with
                         | Error message ->
                             Some (error "UnknownError" [] message)
                         | Ok () ->
                             secrets :=
                               item
                               :: List.filter
                                    (fun candidate ->
                                      not
                                        (string_field candidate "name"
                                         = Some name
                                        && string_field candidate "scope"
                                           = Some scope
                                        && string_field candidate "projectID"
                                           = project_id))
                                    !secrets;
                             record_event state "env_secret.updated"
                               (Json.Object
                                  ([ ("name", Json.String name);
                                     ("scope", Json.String scope) ]
                                  @ match project_id with
                                    | Some id ->
                                        [ ("projectID", Json.String id) ]
                                    | None -> []));
                             Some (data (secret_summary item)))
                  | _ ->
                      Some
                        (invalid ~kind:"env_secret_invalid"
                           "name, value and scope are required"))))
      | "experimental.secret.remove" -> (
          let name = Http_server.query_param request "name" in
          let scope = Http_server.query_param request "scope" in
          let project_id = Http_server.query_param request "projectID" in
          match scope_check scope project_id with
          | Some response -> Some response
          | None -> (
              match delete_secret state ~name ~scope ~project_id with
              | Error message -> Some (error "UnknownError" [] message)
              | Ok () ->
                  let before = List.length !secrets in
                  secrets :=
                    List.filter
                      (fun item ->
                        not
                          (string_field item "name" = name
                          && string_field item "scope" = scope
                          && string_field item "projectID" = project_id))
                      !secrets;
                  if List.length !secrets <> before then
                    record_event state "env_secret.updated"
                      (Json.Object
                         ([ ( "name",
                              Json.String (Option.value name ~default:"") );
                            ( "scope",
                              Json.String (Option.value scope ~default:"") ) ]
                         @ match project_id with
                           | Some id -> [ ("projectID", Json.String id) ]
                           | None -> []));
                  Some no_content))
      | _ -> None)

(* --- browser tunnel: WebSocket upgrade only; plain requests get
   the empty-body rejection statuses from browser-tunnel.ts. --- *)

let browser_tunnel state request =
  ignore state;
  let empty status = { Http_server.status; headers = []; body = "" } in
  if not (Pty_socket.origin_allowed request) then empty 403
  else if
    request.Http_server.method_ <> "GET"
    || not (Machine_link.is_websocket_upgrade request)
  then empty 400
  else if Http_server.query_param request "ticket" <> None then empty 403
  else if Http_server.header request "x-opencode-browser-ticket" = None then
    empty 403
  else
    let session_id =
      match Http_server.header request "x-opencode-browser-session" with
      | Some value -> Some value
      | None -> Http_server.query_param request "sessionID"
    in
    let connection_id =
      match Http_server.header request "x-opencode-browser-connection" with
      | Some value -> Some value
      | None -> Http_server.query_param request "connectionID"
    in
    let protocol =
      match Http_server.header request "x-opencode-browser-protocol" with
      | Some value -> Some value
      | None -> Http_server.query_param request "protocol"
    in
    if session_id = None || connection_id = None || protocol <> Some "1"
    then empty 403
    else empty 403

(* --- credential / project.update / permission.saved.update --- *)

(* handlers/credential.ts entries(): the public active flag is
   derived, not the stored one. selected is overwritten per
   integrationID while walking credential.all() order (active
   ASC, time_created ASC, id ASC), so exactly the last row per
   integration reports active=true -- the newest stored-active
   row when one exists, otherwise the newest row overall
   (legacy NULL-active rows select their newest). *)
let credential_entries rows =
  (* Selection per integration: last stored-active row in walk
     order, else last row overall. On database rows (all()
     order) this is exactly handlers/credential.ts entries();
     it also stays correct on the no-db insertion-order
     collection, where an activated older row is not last. *)
  let selected =
    List.fold_left
      (fun acc item ->
        match (string_field item "integrationID", string_field item "id") with
        | Some integration_id, Some id ->
            let previous = List.assoc_opt integration_id acc in
            let chosen =
              match previous with
              | Some (_, true)
                when Json.find "active" item <> Some (Json.Bool true) ->
                  Option.get previous
              | _ -> (id, Json.find "active" item = Some (Json.Bool true))
            in
            (integration_id, chosen)
            :: List.filter (fun (key, _) -> key <> integration_id) acc
        | _ -> acc)
      [] rows
  in
  List.map
    (fun item ->
      let active =
        match (string_field item "integrationID", string_field item "id") with
        | Some integration_id, Some id -> (
            match List.assoc_opt integration_id selected with
            | Some (selected_id, _) -> selected_id = id
            | None -> false)
        | _ -> false
      in
      merge (Json.Object [ ("active", Json.Bool active) ]) item)
    rows

(* core currentActive (active DESC, time_created DESC, id DESC):
   the selection is the newest stored-active row of the
   integration, or the newest row overall when none is stored
   active (legacy NULL-active rows). Rows arrive in all() order
   from the database and in insertion order on the no-db path;
   either way the last matching row is the newest. Activate and
   remove gate on this selection, not the stored flag, so a
   legacy selection counts as active and an older stored-active
   row of a multi-active integration does not (par777). *)
let credential_is_selected rows credential_id =
  match
    List.find_opt
      (fun item -> string_field item "id" = Some credential_id)
      rows
  with
  | None -> false
  | Some target -> (
      match string_field target "integrationID" with
      | None -> false
      | Some integration_id ->
          let candidates =
            List.filter
              (fun item ->
                string_field item "integrationID" = Some integration_id)
              rows
          in
          let last_id items =
            List.fold_left
              (fun _ item -> string_field item "id")
              None items
          in
          let stored_active =
            List.filter
              (fun item -> Json.find "active" item = Some (Json.Bool true))
              candidates
          in
          let selected =
            match stored_active with
            | [] -> last_id candidates
            | _ -> last_id stored_active
          in
          selected = Some credential_id)

let credential_handler state request operation params =
  let credentials = collection state "credential" in
  match operation with
  | "credential.list" -> (
      match sync_credentials state with
      | Ok () -> Some (data (Json.Array (credential_entries !credentials)))
      | Error message -> Some (error "UnknownError" [] message))
  | "credential.create" -> (
      match parse_body request with
      | Error response -> Some response
      | Ok payload -> (
          match
            (string_field payload "integrationID", Json.find "value" payload)
          with
          | Some integration_id, Some value -> (
              match integration_connect_denied state integration_id with
              | Some response -> Some response
              | None -> (
              match state.db with
              | Some db -> (
                  match Credential.value_of_json_public value with
                  | Error message -> Some (invalid message)
                  | Ok parsed -> (
                      let activate =
                        match Json.find "activate" payload with
                        | Some (Json.Bool flag) -> Some flag
                        | _ -> None
                      in
                      match
                        Sqlite_store.credential_create db
                          ?id:(string_field payload "id")
                          ?label:(string_field payload "label") ?activate
                          ~integration_id parsed
                      with
                      | Ok entry -> (
                          credential_created_events state integration_id
                            entry.Credential.id entry.Credential.active;
                          match sync_credentials state with
                          | Ok () ->
                              let shaped =
                                List.find_opt
                                  (fun item ->
                                    string_field item "id"
                                    = Some entry.Credential.id)
                                  (credential_entries !credentials)
                              in
                              Some
                                (data
                                   (Option.value shaped
                                      ~default:
                                        (merge
                                           (Json.Object
                                              [ ("active", Json.Bool false) ])
                                           (credential_entry_json entry))))
                          | Error message ->
                              Some (error "UnknownError" [] message))
                      | Error (Sqlite_store.Invalid _) ->
                          let id =
                            Option.value (string_field payload "id")
                              ~default:""
                          in
                          Some
                            (error "ConflictError"
                               [ ("resource", Json.String id) ]
                               ("Credential already exists: " ^ id))
                      | Error db_error ->
                          Some
                            (error "UnknownError" []
                               (Sqlite_store.error_to_string db_error))))
              | None ->
              let id =
                Option.value (string_field payload "id")
                  ~default:(next_id state "cred")
              in
              if
                List.exists
                  (fun item -> string_field item "id" = Some id)
                  !credentials
              then
                Some
                  (error "ConflictError"
                     [ ("resource", Json.String id) ]
                     ("Credential already exists: " ^ id))
              else
                (* core create: activate unless activate=false and a
                   current selection exists; pin a legacy selection
                   (stored inactive) before inserting a newer row. *)
                let current =
                  List.fold_left
                    (fun acc item ->
                      if
                        string_field item "integrationID"
                        = Some integration_id
                      then Some item
                      else acc)
                    None !credentials
                in
                let activate =
                  match Json.find "activate" payload with
                  | Some (Json.Bool false) -> Option.is_none current
                  | _ -> true
                in
                if activate then
                  credentials :=
                    List.map
                      (fun item ->
                        if
                          string_field item "integrationID"
                          = Some integration_id
                        then
                          merge
                            (Json.Object [ ("active", Json.Bool false) ])
                            item
                        else item)
                      !credentials
                else
                  (match current with
                  | Some current
                    when Json.find "active" current
                         <> Some (Json.Bool true) ->
                      credentials :=
                        List.map
                          (fun item ->
                            if
                              string_field item "id"
                              = string_field current "id"
                            then
                              merge
                                (Json.Object [ ("active", Json.Bool true) ])
                                item
                            else item)
                          !credentials
                  | _ -> ());
                let entry =
                  Json.Object
                    [
                      ("id", Json.String id);
                      ("integrationID", Json.String integration_id);
                      ( "label",
                        Json.String
                          (Option.value (string_field payload "label")
                             ~default:"default") );
                      ("active", Json.Bool activate);
                      ("value", value);
                    ]
                in
                credentials := !credentials @ [ entry ];
                credential_created_events state integration_id id activate;
                let shaped =
                  List.find_opt
                    (fun item -> string_field item "id" = Some id)
                    (credential_entries !credentials)
                in
                Some
                  (data
                     (Option.value shaped
                        ~default:
                          (merge
                             (Json.Object [ ("active", Json.Bool false) ])
                             entry)))))
          | _ ->
              Some
                (invalid "integrationID and value are required")))
  | "credential.update" -> (
      let credential_id =
        Option.value (List.assoc_opt "credentialID" params) ~default:""
      in
      match parse_body request with
      | Error response -> Some response
      | Ok payload -> (
          (* handlers/credential.ts passes only {label}; a stray
             value field is not payload and must not rewrite the
             secret. core update publishes credential.updated
             only when the label actually changes (par777). *)
          let label = string_field payload "label" in
          match state.db with
          | Some db -> (
              let old_label =
                match Sqlite_store.credential_get db credential_id with
                | Ok (Some entry) -> Some entry.Credential.label
                | _ -> None
              in
              match
                Sqlite_store.credential_update db credential_id ?label ()
              with
              | Error db_error ->
                  Some
                    (error "UnknownError" []
                       (Sqlite_store.error_to_string db_error))
              | Ok updated -> (
                  match sync_credentials state with
                  | Ok () ->
                      (match (updated, label, old_label) with
                      | true, Some new_label, Some previous
                        when new_label <> previous -> (
                          match
                            List.find_opt
                              (fun item ->
                                string_field item "id" = Some credential_id)
                              !credentials
                          with
                          | Some item -> (
                              match string_field item "integrationID" with
                              | Some integration_id ->
                                  credential_event state
                                    "credential.updated" integration_id
                                    (Some credential_id)
                              | None -> ())
                          | None -> ())
                      | _ -> ());
                      Some no_content
                  | Error message ->
                      Some (error "UnknownError" [] message)))
          | None ->
              (match label with
              | Some label ->
                  let existing =
                    List.find_opt
                      (fun item ->
                        string_field item "id" = Some credential_id)
                      !credentials
                  in
                  credentials :=
                    List.map
                      (fun item ->
                        if string_field item "id" = Some credential_id then
                          merge
                            (Json.Object [ ("label", Json.String label) ])
                            item
                        else item)
                      !credentials;
                  (match existing with
                  | Some item
                    when string_field item "label" <> Some label -> (
                      match string_field item "integrationID" with
                      | Some integration_id ->
                          credential_event state "credential.updated"
                            integration_id (Some credential_id)
                      | None -> ())
                  | _ -> ())
              | None -> ());
              Some no_content))
  | "credential.activate" -> (
      let credential_id =
        Option.value (List.assoc_opt "credentialID" params) ~default:""
      in
      let was_active =
        ignore (sync_credentials state);
        credential_is_selected !credentials credential_id
      in
      let target_integration =
        List.find_map
          (fun item ->
            if string_field item "id" = Some credential_id then
              string_field item "integrationID"
            else None)
          !credentials
      in
      match state.db with
      | Some db -> (
          match Sqlite_store.credential_activate db credential_id with
          | Error db_error ->
              Some
                (error "UnknownError" []
                   (Sqlite_store.error_to_string db_error))
          | Ok activated -> (
              match sync_credentials state with
              | Ok () ->
                  (match (activated, was_active, target_integration) with
                  | true, false, Some integration_id ->
                      credential_event state "credential.switched"
                        integration_id (Some credential_id)
                  | _ -> ());
                  Some no_content
              | Error message -> Some (error "UnknownError" [] message)))
      | None ->
          let integration_id = target_integration in
          if not was_active then
            credentials :=
              List.map
                (fun item ->
                  if string_field item "integrationID" = integration_id then
                    merge
                      (Json.Object
                         [
                           ( "active",
                             Json.Bool
                               (string_field item "id" = Some credential_id)
                           );
                         ])
                      item
                  else item)
                !credentials;
          (match (was_active, integration_id) with
          | false, Some integration_id ->
              credential_event state "credential.switched" integration_id
                (Some credential_id)
          | _ -> ());
          Some no_content)
  | "credential.remove" -> (
      let credential_id =
        Option.value (List.assoc_opt "credentialID" params) ~default:""
      in
      (* Read first: a failed read is an error, not "no such
         credential" (which would skip revocation and report a
         deletion that never happened). *)
      let entry_result =
        match state.db with
        | Some db -> (
            match Sqlite_store.credential_all db with
            | Ok entries ->
                Ok
                  (List.find_opt
                     (fun (entry : Credential.entry) ->
                       entry.id = credential_id)
                     entries)
            | Error db_error -> Error (Sqlite_store.error_to_string db_error))
        | None ->
            Ok
              (List.find_map
                 (fun item ->
                   if string_field item "id" = Some credential_id then
                     match
                       ( string_field item "integrationID",
                         Json.find "value" item )
                     with
                     | Some integration_id, Some value -> (
                         match Credential.value_of_json value with
                         | Ok value ->
                             Some
                               {
                                 Credential.id = credential_id;
                                 integration_id;
                                 label = "";
                                 active = false;
                                 value;
                               }
                         | Error _ -> None)
                     | _ -> None
                   else None)
                 !credentials)
      in
      match entry_result with
      | Error message -> Some (error "UnknownError" [] message)
      | Ok entry ->
          let was_active =
            ignore (sync_credentials state);
            credential_is_selected !credentials credential_id
          in
          let emit_remove_events () =
            match entry with
            | Some entry ->
                credential_event state "credential.updated"
                  entry.Credential.integration_id (Some credential_id);
                if was_active then begin
                  ignore (sync_credentials state);
                  let fallback =
                    List.find_map
                      (fun item ->
                        if
                          string_field item "integrationID"
                          = Some entry.Credential.integration_id
                          && Json.find "active" item
                             = Some (Json.Bool true)
                        then string_field item "id"
                        else None)
                      !credentials
                  in
                  credential_event state "credential.switched"
                    entry.Credential.integration_id fallback
                end
            | None -> ()
          in
          (* connection.remove: revoke first (best-effort), then
             delete. *)
          (match entry with
           | Some entry -> (
               match entry.Credential.value with
               | Credential.OAuth _ as value ->
                   ignore
                     (Oauth_exec.revoke_impl (oauth_env state)
                        ~integration_id:entry.integration_id value)
               | _ -> ())
           | None -> ());
          (match state.db with
           | Some db -> (
               match Sqlite_store.credential_remove db credential_id with
               | Error db_error ->
                   Some
                     (error "UnknownError" []
                        (Sqlite_store.error_to_string db_error))
               | Ok _ -> (
                   match sync_credentials state with
                   | Ok () ->
                       emit_remove_events ();
                       Some no_content
                   | Error message ->
                       Some (error "UnknownError" [] message)))
           | None ->
               let removed =
                 List.find_opt
                   (fun item -> string_field item "id" = Some credential_id)
                   !credentials
               in
               credentials :=
                 List.filter
                   (fun item -> string_field item "id" <> Some credential_id)
                   !credentials;
               (match removed with
                | Some item when was_active ->
                    let integration_id =
                      string_field item "integrationID"
                    in
                    (* core replacement is the newest remaining row
                       (time_created DESC, id DESC); the collection
                       is in all() order, so its last row of the
                       integration. *)
                    let replacement =
                      List.fold_left
                        (fun acc candidate ->
                          if
                            string_field candidate "integrationID"
                            = integration_id
                          then string_field candidate "id"
                          else acc)
                        None !credentials
                    in
                    credentials :=
                      List.map
                        (fun candidate ->
                          if
                            string_field candidate "integrationID"
                            = integration_id
                          then
                            merge
                              (Json.Object
                                 [
                                   ( "active",
                                     Json.Bool
                                       (string_field candidate "id"
                                       = replacement) );
                                 ])
                              candidate
                          else candidate)
                        !credentials
                | _ -> ());
               emit_remove_events ();
               Some no_content))
  | _ -> None

(* project.ts fromRow / list / update over ProjectTable. *)
let project_info_of_row = function
  | [ Some id; Some canonical; vcs; name; icon_url; icon_override;
      icon_color; Some created; Some updated; Some active; archived;
      sandboxes; commands ] ->
      let nonempty = function Some value when value <> "" -> Some value | _ -> None in
      let icon_fields =
        List.filter_map
          (fun (key, value) ->
            Option.map (fun value -> (key, Json.String value)) (nonempty value))
          [ ("url", icon_url); ("override", icon_override);
            ("color", icon_color) ]
      in
      let commands_field =
        match commands with
        | Some text -> (
            match Json.parse text with
            | Ok (Json.Object _ as value) -> (
                match Json.find "start" value with
                | Some (Json.String start) ->
                    [ ( "commands",
                        Json.Object [ ("start", Json.String start) ] ) ]
                | _ -> [])
            | _ -> [])
        | None -> []
      in
      let sandbox_list =
        match sandboxes with
        | Some text -> (
            match Json.parse text with
            | Ok (Json.Array items) ->
                Json.Array
                  (List.filter
                     (function Json.String _ -> true | _ -> false)
                     items)
            | _ -> Json.Array [])
        | None -> Json.Array []
      in
      let number text = Json.Number text in
      Some
        (Json.Object
           ([ ("id", Json.String id); ("canonical", Json.String canonical) ]
           @ (match nonempty vcs with
              | Some vcs -> [ ("vcs", Json.String vcs) ]
              | None ->
                  if Sys.file_exists (canonical ^ "/.git") then
                    [ ("vcs", Json.String "git") ]
                  else [])
           @ (match nonempty name with
              | Some name -> [ ("name", Json.String name) ]
              | None -> [])
           @ (if icon_fields = [] then []
              else [ ("icon", Json.Object icon_fields) ])
           @ commands_field
           @ [
               ( "time",
                 Json.Object
                   ([ ("created", number created);
                      ("updated", number updated);
                      ("active", number active) ]
                   @ (match archived with
                      | Some archived -> [ ("archived", number archived) ]
                      | None -> [])) );
               ("sandboxes", sandbox_list);
             ]))
  | _ -> None

let project_columns =
  [ "id"; "worktree"; "vcs"; "name"; "icon_url"; "icon_url_override";
    "icon_color"; "time_created"; "time_updated"; "time_active";
    "time_archived"; "sandboxes"; "commands" ]

let project_visible_sql =
  "id NOT LIKE 'scratch-%' AND id NOT LIKE 'global:%'"

(* Cold serve: the serve project row is created by startup wiring
   in this process, but the original only creates it on location
   activation, so project.list/update hide a serve row created
   since process start until its directory is opened. Rows from
   earlier runs (restart) are visible cold. *)
let project_visible_now state info =
  match (string_field info "id", Json.find "time" info) with
  | Some id, Some time when id = state.project_id && id <> "" -> (
      let created =
        match Json.find "created" time with
        | Some (Json.Number text) -> float_of_string_opt text
        | _ -> None
      in
      match created with
      | Some created when created >= state.started_ms ->
          List.exists
            (fun (dir, _, _) ->
              dir = normalize_directory state.directory
              (* Opening a linked worktree of the serve project
                 opens the project (par187). *)
              || Project_id.canonical dir
                 = Project_id.canonical state.directory)
            state.opened_locations
      | _ -> true)
  | _ -> true

let project_row state project_id =
  match state.db with
  | None -> None
  | Some db -> (
      match
        Sqlite_store.query db project_columns
          (Printf.sprintf "FROM project WHERE %s AND id = %s"
             project_visible_sql (Sqlite_store.sql_text project_id))
      with
      | Ok (row :: _) -> (
          match project_info_of_row row with
          | Some info when project_visible_now state info -> Some info
          | _ -> None)
      | _ -> None)

(* First location activation in this process publishes
   project.updated with the activated directory as envelope
   location (dual-serve par138); the project row is created on
   activation like the original. *)
let () =
  activation_project_hook :=
    fun state directory ->
      (* Project row canonical is the main checkout for a
         linked worktree (par187). *)
      let root = Project_id.canonical directory in
      let project_id = activation_project_id state directory in
      if Hashtbl.mem state.activated_projects project_id then ()
      else begin
      Hashtbl.replace state.activated_projects project_id ();
      let is_git = Project_id.git_dir_of directory <> None in
      (match state.db with
       | Some db ->
           ignore
             (Sqlite_store.upsert_project db ~id:project_id ~worktree:root
                ?vcs:(if is_git then Some "git" else None)
                ());
           ignore
             (Sqlite_store.exec db
                (Printf.sprintf
                   "UPDATE project SET time_active = %d WHERE id = %s;"
                   (now_ms ()) (Sqlite_store.sql_text project_id)))
       | None -> ());
      let info =
        match state.db with
        | Some db -> (
            match
              Sqlite_store.query db project_columns
                (Printf.sprintf "FROM project WHERE id = %s"
                   (Sqlite_store.sql_text project_id))
            with
            | Ok (row :: _) -> project_info_of_row row
            | _ -> None)
        | None -> None
      in
      let info =
        match info with
        | Some info -> info
        | None ->
            let now = Json.Number (string_of_int (now_ms ())) in
            Json.Object
              ([ ("id", Json.String project_id);
                 ("canonical", Json.String root) ]
              @ (if is_git then [ ("vcs", Json.String "git") ] else [])
              @ [
                  ( "time",
                    Json.Object
                      [ ("created", now); ("updated", now); ("active", now) ] );
                  ("sandboxes", Json.Array []);
                ])
      in
      record_event_loc state ~location:directory "project.updated" info
      end;
      (* Every activated git checkout joins the worktree
         inventory (dual-serve par194): a linked worktree as a
         git-strategy row, another main checkout of the same
         project (clone) as an unowned row. Without this,
         worktree.list misses it and create from it fails
         source-not-found, where the original lists it and
         creates from it. Plain directories register nothing. *)
      (match (state.db, Project_id.git_dir_of directory) with
       | Some db, Some (checkout, git_dir) ->
           let linked =
             Project_id.common_git_dir git_dir <> git_dir
           in
           ignore
             (Sqlite_store.worktree_create db ~project_id
                ~directory:checkout
                ?strategy:(if linked then Some "git" else None)
                ())
       | _ -> ())

let project_list_rows state archived =
  match state.db with
  | None -> None
  | Some db -> (
      match
        Sqlite_store.query db project_columns
          (Printf.sprintf
             "FROM project WHERE %s%s ORDER BY time_active DESC, id ASC"
             project_visible_sql
             (if archived then "" else " AND time_archived IS NULL"))
      with
      | Ok rows ->
          Some
            (List.filter
               (project_visible_now state)
               (List.filter_map project_info_of_row rows))
      | Error _ -> Some [])

let project_update state request params =
  let project_id =
    Option.value (List.assoc_opt "projectID" params) ~default:""
  in
  let not_found () =
    error "ProjectNotFoundError"
      [ ("projectID", Json.String project_id) ]
      ("Project not found: " ^ project_id)
  in
  match parse_body request with
  | Error response -> response
  | Ok payload -> (
      let canonical = string_field payload "canonical" in
      (match canonical with
       | Some value when value = "" || value.[0] <> '/' ->
           (* AbsolutePath is a branded string; the DB column
              decode dies on a relative canonical before the
              project row is even looked up, so an unknown or
              global id with a relative canonical is a 500, not
              ProjectNotFoundError (par183). *)
           error "UnknownError"
             [ ("ref", Json.String (unknown_error_ref ())) ]
             "Server failed to handle the request. Check \
              server logs for details."
       | _ ->
      (match state.db with
          | Some db when project_row state project_id <> None ->
              (
              let set_text column = function
                | None -> []
                | Some value ->
                    [ Printf.sprintf "%s = %s" column
                        (if value = "" then "NULL"
                         else Sqlite_store.sql_text value) ]
              in
              let icon = Json.find "icon" payload in
              let icon_field key =
                match icon with
                | Some icon -> string_field icon key
                | None -> None
              in
              let commands_set =
                match Json.find "commands" payload with
                | Some commands -> (
                    match string_field commands "start" with
                    | None -> []
                    | Some "" -> [ "commands = NULL" ]
                    | Some start ->
                        [ Printf.sprintf "commands = %s"
                            (Sqlite_store.sql_text
                               (Json.to_string
                                  (Json.Object
                                     [ ("start", Json.String start) ]))) ])
                | None -> []
              in
              let sets =
                (match canonical with
                 | Some value ->
                     [ Printf.sprintf "worktree = %s"
                         (Sqlite_store.sql_text value) ]
                 | None -> [])
                @ set_text "name" (string_field payload "name")
                @ set_text "icon_url_override" (icon_field "override")
                @ set_text "icon_color" (icon_field "color")
                @ commands_set
                @ [ Printf.sprintf "time_updated = %d" (now_ms ()) ]
              in
              ignore
                (Sqlite_store.exec db
                   (Printf.sprintf "UPDATE project SET %s WHERE id = %s;"
                      (String.concat ", " sets)
                      (Sqlite_store.sql_text project_id)));
              (match project_row state project_id with
               | Some info ->
                   record_event state "project.updated" info;
                   json info
               | None -> not_found ()))
          | _ ->
              let projects = collection state "project" in
              (match
                 List.find_opt
                   (fun item -> string_field item "id" = Some project_id)
                   !projects
               with
               | None -> not_found ()
               | Some item ->
                   let updated = merge payload item in
                   projects :=
                     List.map
                       (fun candidate ->
                         if string_field candidate "id" = Some project_id
                         then updated
                         else candidate)
                       !projects;
                   record_event state "project.updated" updated;
                   json updated))))

(* Saved approvals live in the permission table (written by the
   turn's on_save); the collection is only a cache for update/
   remove. List reads the table so always-replies are visible. *)
(* [project_id] None lists every project (an empty projectID
   query is falsy in the original and drops the filter, par180).
   A filtered list scans the (project_id, action, resource)
   unique index, so rows come back in action/resource order; an
   unfiltered list is a table scan in insertion order. *)
let permission_saved_rows state project_id =
  let from_db =
    match state.db with
    | None -> []
    | Some db -> (
        match
          Sqlite_store.query db
            [ "id"; "project_id"; "action"; "resource"; "time_created";
              "time_updated" ]
            (match project_id with
             | Some project_id ->
                 Printf.sprintf
                   "FROM permission WHERE project_id = %s ORDER BY \
                    action ASC, resource ASC"
                   (Sqlite_store.sql_text project_id)
             | None -> "FROM permission")
        with
        | Ok rows ->
            List.filter_map
              (function
                | [ Some id; Some project; Some action; Some resource;
                    created; updated ] ->
                    let number = function
                      | Some text -> Json.Number text
                      | None -> Json.Number "0"
                    in
                    Some
                      (Json.Object
                         [
                           ("id", Json.String id);
                           ("projectID", Json.String project);
                           ("action", Json.String action);
                           ("resource", Json.String resource);
                           ( "time",
                             Json.Object
                               [
                                 ("created", number created);
                                 ("updated", number updated);
                               ] );
                         ])
                | _ -> None)
              rows
        | Error _ -> [])
  in
  let cached =
    !(collection state "permission_saved")
    |> List.filter (fun item ->
           (match project_id with
            | Some project_id ->
                string_field item "projectID" = Some project_id
            | None -> true)
           && not
                (List.exists
                   (fun row -> string_field row "id" = string_field item "id")
                   from_db))
  in
  match project_id with
  | None -> from_db @ cached
  | Some _ ->
      List.sort
        (fun a b ->
          match
            compare
              (Option.value (string_field a "action") ~default:"")
              (Option.value (string_field b "action") ~default:"")
          with
          | 0 ->
              compare
                (Option.value (string_field a "resource") ~default:"")
                (Option.value (string_field b "resource") ~default:"")
          | order -> order)
        (from_db @ cached)

(* The Permission service is per-location: listing another
   location returns none of this location's pending asks, and the
   envelope names the requested location. Unscoped asks belong to
   the serve location's project. *)
let permission_request_list state request =
  let directory = requested_directory state request in
  let project_id = resolved_project_id state directory in
  let requests =
    List.map
      (fun (request : Permission.request) ->
        Json.Object
          ([
             ("id", Json.String request.id);
             ("sessionID", Json.String request.session_id);
             ("action", Json.String request.action);
             ( "resources",
               Json.Array
                 (List.map (fun r -> Json.String r) request.resources) );
           ]
          @ (match request.save with
            | Some save ->
                [ ("save", Json.Array (List.map (fun s -> Json.String s) save)) ]
            | None -> [])
          @
          (let metadata_fields =
             Permission.metadata_json_of_request request
             @ (if request.required then [ ("required", Json.Bool true) ]
                else [])
           in
           match metadata_fields with
           | [] -> []
           | fields -> [ ("metadata", Json.Object fields) ])
          @ (match request.source with
            | Some source ->
                [
                  ( "source",
                    Json.Object
                      [
                        ("type", Json.String "tool");
                        ("messageID", Json.String source.message_id);
                        ("id", Json.String source.id);
                      ] );
                ]
            | None -> [])
          @ (match request.message with
            | Some message -> [ ("message", Json.String message) ]
            | None -> [])))
      (List.filter
         (fun (request : Permission.request) ->
           match request.scope with
           | Some scope -> scope = project_id
           | None ->
               project_id
               = (if state.project_id <> "" then state.project_id
                  else Project_id.resolve state.directory))
         (Permission.pending_requests ()))
  in
  location_data_for state request (Json.Array requests)

let permission_saved_update state request params =
  let id = Option.value (List.assoc_opt "id" params) ~default:"" in
  let saved = collection state "permission_saved" in
  (* saved.ts update reads the row by id alone, with no project
     scoping (handlers/permission.ts passes no location), so
     refresh the cache from the whole table before lookup: a row
     from another project must update, the duplicate check must
     see table rows that were never cached, and a stale cached
     copy must not shadow the table. Cached-only rows (no table
     row) survive the refresh via permission_saved_rows None. *)
  saved := permission_saved_rows state None;
  match List.find_opt (fun item -> string_field item "id" = Some id) !saved with
  | None ->
      error "PermissionSavedNotFoundError"
        [ ("id", Json.String id) ]
        ("Saved permission not found: " ^ id)
  | Some item -> (
      match parse_body request with
      | Error response -> response
      | Ok payload ->
          (* Every update bumps time.updated, even a no-op patch
             (dual-serve par169); the DB write below uses the same
             instant so the cached row and the table agree. *)
          let now = int_of_float (Unix.gettimeofday () *. 1000.) in
          let created =
            match Json.find "time" item with
            | Some time -> (
                match Json.find "created" time with
                | Some created -> created
                | None -> Json.Number (string_of_int now))
            | None -> Json.Number (string_of_int now)
          in
          (* PermissionSaved.Info in schema field order; payload
             excess and any cached excess never reach the wire. *)
          let action =
            match string_field payload "action" with
            | Some action -> action
            | None ->
                Option.value (string_field item "action") ~default:""
          in
          let resource =
            match string_field payload "resource" with
            | Some resource -> resource
            | None ->
                Option.value (string_field item "resource") ~default:""
          in
          let updated =
            Json.Object
              [
                ("id", Json.String id);
                ( "projectID",
                  Json.String
                    (Option.value (string_field item "projectID")
                       ~default:"") );
                ("action", Json.String action);
                ("resource", Json.String resource);
                ( "time",
                  Json.Object
                    [
                      ("created", created);
                      ("updated", Json.Number (string_of_int now));
                    ] );
              ]
          in
          let duplicate =
            List.exists
              (fun candidate ->
                string_field candidate "id" <> Some id
                && string_field candidate "projectID"
                   = string_field updated "projectID"
                && string_field candidate "action" = Some action
                && string_field candidate "resource" = Some resource)
              !saved
          in
          if duplicate then
            error "ConflictError"
              [ ("resource", Json.String id) ]
              (Printf.sprintf
                 "A saved permission already allows %s for %s" action
                 resource)
          else begin
            saved :=
              List.map
                (fun candidate ->
                  if string_field candidate "id" = Some id then updated
                  else candidate)
                !saved;
            (match state.db with
             | Some db ->
                 ignore
                   (Sqlite_store.exec db
                      (Printf.sprintf
                         "UPDATE permission SET action = %s, resource = \
                          %s, time_updated = %d WHERE id = %s;"
                         (Sqlite_store.sql_text action)
                         (Sqlite_store.sql_text resource) now
                         (Sqlite_store.sql_text id)))
             | None -> ());
            data updated
          end)


(* --- dispatch --- *)


(* --- payload schema validation (Effect HttpApi decode wording) ---
   Field-level decode failures answer before the handler runs (except
   session-location middleware routes, gated by the caller):
   {"_tag":"InvalidRequestError","message":"Expected <type>\n  at
   [\"field\"]","kind":"Payload"} / "Missing key\n  at [\"field\"]".
   Schema.optional fields accept null and report "<type> | null" on a
   type mismatch (an enum's wrong string reports just "<type>");
   optional() helper fields reject null and report plain "<type>".
   Verified against the v2.5.1 serve binary endpoint by endpoint. *)

let pv_segs segs = String.concat "" (List.map (fun s -> "[" ^ s ^ "]") segs)
let pv_k name = Printf.sprintf "%S" name

let pv_expected expected segs =
  Some
    (payload_error
       (Printf.sprintf "Expected %s\n  at %s" expected (pv_segs segs)))

let pv_missing segs =
  Some (payload_error ("Missing key\n  at " ^ pv_segs segs))

let pv_first checks = List.find_map (fun check -> check) checks

let pv_suffix null_ok expected =
  if null_ok then expected ^ " | null" else expected

let pv_req_string ?(expected = "string") ?(prefix = []) ?starts_with payload
    name =
  match Json.find name payload with
  | None -> pv_missing (prefix @ [ pv_k name ])
  | Some (Json.String value) -> (
      match starts_with with
      | Some start
        when not
               (String.length value >= String.length start
               && String.sub value 0 (String.length start) = start) ->
          pv_expected
            (Printf.sprintf "a string starting with %S" start)
            (prefix @ [ pv_k name ])
      | _ -> None)
  | Some _ -> pv_expected expected (prefix @ [ pv_k name ])

let pv_opt_string ?(expected = "string") ?(null_ok = false) ?(prefix = [])
    ?starts_with payload name =
  match Json.find name payload with
  | None -> None
  | Some Json.Null when null_ok -> None
  | Some (Json.String value) -> (
      match starts_with with
      | Some start
        when not
               (String.length value >= String.length start
               && String.sub value 0 (String.length start) = start) ->
          pv_expected
            (Printf.sprintf "a string starting with %S" start)
            (prefix @ [ pv_k name ])
      | _ -> None)
  | Some _ -> pv_expected (pv_suffix null_ok expected) (prefix @ [ pv_k name ])

let pv_req_bool ?(expected = "boolean") payload name =
  match Json.find name payload with
  | None -> pv_missing [ pv_k name ]
  | Some (Json.Bool _) -> None
  | Some _ -> pv_expected expected [ pv_k name ]

let pv_opt_bool ?(expected = "boolean") ?(null_ok = false) ?(prefix = [])
    payload name =
  match Json.find name payload with
  | None -> None
  | Some Json.Null when null_ok -> None
  | Some (Json.Bool _) -> None
  | Some _ -> pv_expected (pv_suffix null_ok expected) (prefix @ [ pv_k name ])

let pv_req_number ?(expected = "number") ?(prefix = []) payload name =
  match Json.find name payload with
  | None -> pv_missing (prefix @ [ pv_k name ])
  | Some (Json.Number _) -> None
  | Some _ -> pv_expected expected (prefix @ [ pv_k name ])

let pv_opt_number ?(expected = "number") ?(null_ok = false) payload name =
  match Json.find name payload with
  | None -> None
  | Some Json.Null when null_ok -> None
  | Some (Json.Number _) -> None
  | Some _ -> pv_expected (pv_suffix null_ok expected) [ pv_k name ]

let pv_req_enum ~expected ?(prefix = []) values payload name =
  match Json.find name payload with
  | None -> pv_missing (prefix @ [ pv_k name ])
  | Some (Json.String value) when List.mem value values -> None
  | Some _ -> pv_expected expected (prefix @ [ pv_k name ])

let pv_opt_enum ~expected ?(null_ok = false) ?(prefix = []) values payload
    name =
  match Json.find name payload with
  | None -> None
  | Some Json.Null when null_ok -> None
  | Some (Json.String value) when List.mem value values -> None
  | Some (Json.String _) -> pv_expected expected (prefix @ [ pv_k name ])
  | Some _ -> pv_expected (pv_suffix null_ok expected) (prefix @ [ pv_k name ])

let pv_req_object ?(expected = "object") payload name =
  match Json.find name payload with
  | None -> pv_missing [ pv_k name ]
  | Some (Json.Object _) -> None
  | Some _ -> pv_expected expected [ pv_k name ]

let pv_opt_object ?(expected = "object") ?(null_ok = false) ?(prefix = [])
    payload name =
  match Json.find name payload with
  | None -> None
  | Some Json.Null when null_ok -> None
  | Some (Json.Object _) -> None
  | Some _ -> pv_expected (pv_suffix null_ok expected) (prefix @ [ pv_k name ])

(* Record<string, JSON> field (mcp app/call arguments): finite
   numbers recursively, failure reports "JSON value" at the
   top-level key (par181, same as par180 metadata). *)
let pv_json_record ?(null_ok = false) payload name =
  let rec json_ok = function
    | Json.Number text -> (
        match float_of_string_opt text with
        | Some value -> Float.is_finite value
        | None -> false)
    | Json.Array items -> List.for_all json_ok items
    | Json.Object fields -> List.for_all (fun (_, v) -> json_ok v) fields
    | _ -> true
  in
  match Json.find name payload with
  | None -> None
  | Some Json.Null when null_ok -> None
  | Some (Json.Object fields) ->
      List.find_map
        (fun (key, value) ->
          if json_ok value then None
          else pv_expected "JSON value" [ pv_k name; pv_k key ])
        fields
  | Some _ -> pv_expected (pv_suffix null_ok "object") [ pv_k name ]

(* Array field; [elem] names the element schema for non-object
   elements, [elem_string] requires string elements. *)
let pv_array ?(expected = "array") ?elem ?(elem_string = false)
    ?(required = false) ?(null_ok = false) ?(prefix = []) payload name =
  match Json.find name payload with
  | None -> if required then pv_missing (prefix @ [ pv_k name ]) else None
  | Some Json.Null when null_ok -> None
  | Some (Json.Array items) ->
      List.find_map
        (fun (index, item) ->
          let at = prefix @ [ pv_k name; string_of_int index ] in
          if elem_string then
            match item with
            | Json.String _ -> None
            | _ -> pv_expected "string" at
          else
            match (elem, item) with
            | Some elem, Json.Object _ -> (
                match elem with
                | "PromptInput.FileAttachment" -> (
                    match Json.find "uri" item with
                    | None -> pv_missing (at @ [ pv_k "uri" ])
                    | Some (Json.String _) -> None
                    | Some _ -> pv_expected "string" (at @ [ pv_k "uri" ]))
                | "Form.Field" -> (
                    match (Json.find "key" item, Json.find "type" item) with
                    | Some (Json.String _), Some (Json.String type_)
                      when List.mem type_
                             [ "string"; "number"; "integer"; "boolean";
                               "multiselect"; "external" ] ->
                        None
                    | _ -> pv_expected elem at)
                | "Permission.Rule" ->
                    pv_first
                      [ pv_req_string ~prefix:at item "action";
                        pv_req_string ~prefix:at item "resource";
                        pv_opt_enum ~expected:"Permission.Effect" ~prefix:at
                          [ "allow"; "deny"; "ask" ] item "effect";
                        (match Json.find "effect" item with
                         | None -> pv_missing (at @ [ pv_k "effect" ])
                         | Some _ -> None) ]
                | _ -> None)
            | Some elem, _ -> pv_expected elem at
            | None, _ -> None)
        (List.mapi (fun index item -> (index, item)) items)
  | Some _ -> pv_expected (pv_suffix null_ok expected) (prefix @ [ pv_k name ])

(* Record<string,string> field (environment variables, pty env). *)
let pv_record ?(required = false) payload name =
  match Json.find name payload with
  | None -> if required then pv_missing [ pv_k name ] else None
  | Some (Json.Object fields) ->
      List.find_map
        (fun (key, value) ->
          match value with
          | Json.String _ -> None
          | _ -> pv_expected "string" [ pv_k name; pv_k key ])
        fields
  | Some _ -> pv_expected "object" [ pv_k name ]

(* Model.Ref: {id, providerID, variant?}, all plain strings nested. *)
let pv_model ?(required = false) ?(null_ok = false) payload name =
  match Json.find name payload with
  | None -> if required then pv_missing [ pv_k name ] else None
  | Some Json.Null when null_ok -> None
  | Some (Json.Object _ as model) ->
      pv_first
        [ pv_req_string ~prefix:[ pv_k name ] model "id";
          pv_req_string ~expected:"Provider.ID" ~prefix:[ pv_k name ] model
            "providerID";
          pv_opt_string ~prefix:[ pv_k name ] model "variant" ]
  | Some _ ->
      pv_expected (pv_suffix null_ok "Model.Ref") [ pv_k name ]

(* Location.PublicRef: {directory: AbsolutePath, ...}. *)
let pv_location ?(required = false) ?(null_ok = false) payload name =
  match Json.find name payload with
  | None -> if required then pv_missing [ pv_k name ] else None
  | Some Json.Null when null_ok -> None
  | Some (Json.Object _ as location) ->
      pv_req_string ~expected:"AbsolutePath" ~prefix:[ pv_k name ] location
        "directory"
  | Some _ ->
      pv_expected (pv_suffix null_ok "Location.PublicRef") [ pv_k name ]

let pv_delivery ?(required = false) payload =
  if required then
    pv_req_enum ~expected:"Session.Inbox.Delivery" [ "steer"; "queue" ]
      payload "delivery"
  else
    pv_opt_enum ~expected:"Session.Inbox.Delivery" ~null_ok:true
      [ "steer"; "queue" ] payload "delivery"

(* Parse the request body for validation; [None] payload means the
   body itself failed decode and the response is ready. *)
let pv_payload (request : Http_server.request) =
  if Http_server.trim request.body = "" then
    (None, Some (payload_error "Expected object"))
  else
  match parse_body request with
  | Ok payload -> (Some payload, None)
  | Error response -> (None, Some response)

(* Kind-tagged decode failures beyond Payload (Query / Params). *)
let pv_kind_error kind message =
  json ~status:400
    (Json.Object
       [ ("_tag", Json.String "InvalidRequestError");
         ("message", Json.String message); ("kind", Json.String kind) ])

(* Record<string,string> field (mcp environment/headers): object
   whose values are all strings. *)
let pv_string_record config name =
  match Json.find name config with
  | None -> None
  | Some (Json.Object fields) ->
      List.find_map
        (fun (key, value) ->
          match value with
          | Json.String _ -> None
          | _ ->
              pv_expected "string" [ pv_k "config"; pv_k name; pv_k key ])
        fields
  | Some _ -> pv_expected "object" [ pv_k "config"; pv_k name ]

(* mcp timeout: object with PositiveInt startup/catalog/execution. *)
let pv_mcp_timeout config =
  match Json.find "timeout" config with
  | None -> None
  | Some (Json.Object _ as timeout) ->
      pv_first
        (List.map
           (fun field ->
             match Json.find field timeout with
             | None -> None
             | Some (Json.Number raw) -> (
                 match float_of_string_opt raw with
                 | Some value
                   when (not (Float.is_finite value))
                        || value <> Float.floor value ->
                     pv_expected "an integer"
                       [ pv_k "config"; pv_k "timeout"; pv_k field ]
                 | Some value when value <= 0.0 ->
                     pv_expected "a value greater than 0"
                       [ pv_k "config"; pv_k "timeout"; pv_k field ]
                 | _ -> None)
             | Some _ ->
                 pv_expected "number"
                   [ pv_k "config"; pv_k "timeout"; pv_k field ])
           [ "startup"; "catalog"; "execution" ])
  | Some _ -> pv_expected "object" [ pv_k "config"; pv_k "timeout" ]

let pv_mcp_common config =
  [ pv_opt_bool ~prefix:[ pv_k "config" ] config "disabled";
    pv_opt_bool ~prefix:[ pv_k "config" ] config "codemode";
    pv_mcp_timeout config;
    pv_opt_enum ~expected:"Mcp.Protocol" ~prefix:[ pv_k "config" ]
      [ "legacy"; "auto"; "2026-07-28" ] config "protocol";
    pv_opt_bool ~prefix:[ pv_k "config" ] config "pool" ]

let pv_mcp_config payload =
  let union =
    "{ readonly \"type\": \"local\", ... } | { readonly \"type\": \
     \"remote\", ... }"
  in
  match Json.find "config" payload with
  | None -> pv_missing [ pv_k "config" ]
  | Some (Json.Object _ as config) -> (
      match Json.find "type" config with
      | Some (Json.String "local") ->
          pv_first
            ([ pv_array ~required:true ~elem_string:true
                 ~prefix:[ pv_k "config" ] config "command";
               pv_opt_string ~prefix:[ pv_k "config" ] config "cwd";
               pv_string_record config "environment" ]
            @ pv_mcp_common config)
      | Some (Json.String "remote") ->
          pv_first
            ([ pv_req_string ~prefix:[ pv_k "config" ] config "url";
               pv_string_record config "headers";
               (match Json.find "oauth" config with
                | None | Some (Json.Bool false) -> None
                | Some (Json.Object _ as oauth) ->
                    pv_first
                      [ pv_opt_string
                          ~prefix:[ pv_k "config"; pv_k "oauth" ] oauth
                          "client_id";
                        pv_opt_string
                          ~prefix:[ pv_k "config"; pv_k "oauth" ] oauth
                          "client_secret";
                        pv_opt_string
                          ~prefix:[ pv_k "config"; pv_k "oauth" ] oauth
                          "scope";
                        (match Json.find "callback_port" oauth with
                         | None -> None
                         | Some (Json.Number raw) -> (
                             match float_of_string_opt raw with
                             | Some value
                               when (not (Float.is_finite value))
                                    || value <> Float.floor value ->
                                 pv_expected "an integer"
                                   [ pv_k "config"; pv_k "oauth";
                                     pv_k "callback_port" ]
                             | Some value when value < 1.0 || value > 65535.0
                               ->
                                 pv_expected
                                   "a value between 1 and 65535"
                                   [ pv_k "config"; pv_k "oauth";
                                     pv_k "callback_port" ]
                             | _ -> None)
                         | Some _ ->
                             pv_expected "number"
                               [ pv_k "config"; pv_k "oauth";
                                 pv_k "callback_port" ]);
                        pv_opt_string
                          ~prefix:[ pv_k "config"; pv_k "oauth" ] oauth
                          "redirect_uri";
                        pv_opt_string
                          ~prefix:[ pv_k "config"; pv_k "oauth" ] oauth
                          "auth_server_metadata_url" ]
                | Some _ ->
                    pv_expected "object | false"
                      [ pv_k "config"; pv_k "oauth" ]);
               pv_opt_string ~prefix:[ pv_k "config" ] config "identity" ]
            @ pv_mcp_common config)
      | _ -> pv_expected union [ pv_k "config" ])
  | Some _ -> pv_expected union [ pv_k "config" ]

let pv_credential_value payload =
  match Json.find "value" payload with
  | None -> pv_missing [ pv_k "value" ]
  | Some (Json.Object _ as value) -> (
      match Json.find "type" value with
      | Some (Json.String "key") ->
          pv_req_string ~prefix:[ pv_k "value" ] value "key"
      | Some (Json.String "oauth") ->
          pv_req_string ~prefix:[ pv_k "value" ] value "methodID"
      | Some (Json.String ("external" | "command")) -> None
      | _ -> pv_expected "Credential.Value" [ pv_k "value" ])
  | Some _ -> pv_expected "Credential.Value" [ pv_k "value" ]

let pv_config_patch payload =
  pv_first
    [ pv_opt_string ~null_ok:true payload "shell";
      (match Json.find "agents" payload with
       | None -> None
       | Some (Json.Object agents) ->
           List.find_map
             (fun (name, agent) ->
               match agent with
               | Json.Object _ ->
                   pv_opt_string ~expected:"Config.ModelShort"
                     ~null_ok:true ~prefix:[ pv_k "agents"; pv_k name ]
                     agent "model"
               | _ -> pv_expected "object" [ pv_k "agents"; pv_k name ])
             agents
       | Some _ -> pv_expected "object" [ pv_k "agents" ]);
      (match Json.find "experimental" payload with
       | None -> None
       | Some (Json.Object _ as experimental) ->
           pv_first
             [ pv_opt_bool ~null_ok:true ~prefix:[ pv_k "experimental" ]
                 experimental "mcp_apps";
               pv_opt_bool ~null_ok:true ~prefix:[ pv_k "experimental" ]
                 experimental "env_secrets" ]
       | Some _ -> pv_expected "object" [ pv_k "experimental" ]) ]

let pv_opt_nonnegative_int ?(prefix = []) payload name =
  match Json.find name payload with
  | None -> None
  | Some (Json.Number text) -> (
      match float_of_string_opt text with
      | Some value when pv_safe_int value && value >= 0.0 -> None
      | Some value when pv_safe_int value ->
          pv_expected "a value greater than or equal to 0"
            (prefix @ [ pv_k name ])
      | _ -> pv_expected "an integer" (prefix @ [ pv_k name ]))
  | Some _ -> pv_expected "number" (prefix @ [ pv_k name ])

(* Size subfield order is schema-specific: pty.UpdateInput is
   { rows, cols } (schema/src/pty.ts) while
   PersistentPty.CreateInput/UpdateInput are { cols, rows }
   (schema/src/persistent-pty.ts). *)
(* Push.Time is NonNegativeInt (schema/src/push.ts): required
   expiresAt on register, optional until on Bell/Settings. *)
let pv_req_nonnegative_int payload name =
  match Json.find name payload with
  | None -> pv_missing [ pv_k name ]
  | Some _ -> pv_opt_nonnegative_int payload name

(* Push.DeviceSettings { default: Push.Level }: optional on
   register and device.update, null rejected. *)
let pv_push_device_settings payload =
  match Json.find "settings" payload with
  | None -> None
  | Some (Json.Object _ as settings) ->
      pv_req_enum ~expected:"Push.Level" ~prefix:[ pv_k "settings" ]
        [ "all"; "attention"; "none" ] settings "default"
  | Some _ -> pv_expected "Push.DeviceSettings" [ pv_k "settings" ]

let pv_size ?(cols_first = false) payload =
  match Json.find "size" payload with
  | None -> None
  | Some (Json.Object _ as size) ->
      let positive name =
        match Json.find name size with
        | None -> pv_missing [ pv_k "size"; pv_k name ]
        | Some (Json.Number text) -> (
            match float_of_string_opt text with
            | Some value when pv_safe_int value && value > 0.0 -> None
            | Some value when pv_safe_int value ->
                pv_expected "a value greater than 0"
                  [ pv_k "size"; pv_k name ]
            | _ -> pv_expected "an integer" [ pv_k "size"; pv_k name ])
        | Some _ -> pv_expected "number" [ pv_k "size"; pv_k name ]
      in
      if cols_first then pv_first [ positive "cols"; positive "rows" ]
      else pv_first [ positive "rows"; positive "cols" ]
  | Some _ -> pv_expected "object" [ pv_k "size" ]

(* String with isMinLength(1) / NonEmptyString: empty reports the
   length check, a non-string reports plain string. *)
let pv_min_string ?(required = false) ?(prefix = []) payload name =
  match Json.find name payload with
  | None -> if required then pv_missing (prefix @ [ pv_k name ]) else None
  | Some (Json.String "") ->
      pv_expected "a value with a length of at least 1"
        (prefix @ [ pv_k name ])
  | Some (Json.String _) -> None
  | Some _ -> pv_expected "string" (prefix @ [ pv_k name ])

(* Automation.Target: { session: Session.ID } with subagent/model
   absent, or { subagent: Agent.ID, model? } with session absent;
   model is "providerID/modelID" with an optional "#variant". *)
let pv_automation_target action =
  let at = [ pv_k "action"; pv_k "to" ] in
  let model_ok value =
    match String.index_opt value '/' with
    | Some slash when slash > 0 ->
        let rest =
          String.sub value (slash + 1) (String.length value - slash - 1)
        in
        (not (String.contains (String.sub value 0 slash) '#'))
        &&
        (match String.index_opt rest '#' with
         | None -> rest <> ""
         | Some hash ->
             hash > 0 && hash < String.length rest - 1
             && not
                  (String.contains
                     (String.sub rest (hash + 1)
                        (String.length rest - hash - 1))
                     '#'))
    | _ -> false
  in
  match Json.find "to" action with
  | None -> None
  | Some (Json.Object _ as target) -> (
      match
        ( Json.find "session" target,
          Json.find "subagent" target,
          Json.find "model" target )
      with
      | Some _, Some _, _ | Some _, None, Some _ | None, None, _ ->
          pv_expected "Automation.Target" at
      | Some (Json.String id), None, None
        when String.length id >= 3 && String.sub id 0 3 = "ses" ->
          None
      | Some _, None, None ->
          pv_expected "Session.ID" (at @ [ pv_k "session" ])
      | None, Some (Json.String _), model -> (
          match model with
          | None -> None
          | Some (Json.String value) when model_ok value -> None
          | Some (Json.String _) ->
              pv_expected
                "a string matching the RegExp ^[^/#]+/[^#]+(?:#[^#]+)?$"
                (at @ [ pv_k "model" ])
          | Some _ -> pv_expected "string" (at @ [ pv_k "model" ]))
      | None, Some _, _ -> pv_expected "Agent.ID" (at @ [ pv_k "subagent" ]))
  | Some _ -> pv_expected "Automation.Target" at

(* Automation.Trigger tagged union, variant fields in schema order;
   an unknown or missing tag reports the union itself. *)
let pv_automation_trigger ~creating payload =
  let at = [ pv_k "trigger" ] in
  match Json.find "trigger" payload with
  | None -> if creating then pv_missing at else None
  | Some (Json.Object _ as trigger) -> (
      match Json.find "type" trigger with
      | Some (Json.String "at") ->
          pv_first
            [ pv_req_string ~prefix:at trigger "at";
              pv_opt_string ~prefix:at trigger "tz" ]
      | Some (Json.String "every") ->
          pv_first
            [ pv_req_string ~expected:"Automation.Duration" ~prefix:at
                trigger "every";
              pv_opt_string ~prefix:at trigger "tz" ]
      | Some (Json.String "cron") ->
          pv_first
            [ pv_req_string ~prefix:at trigger "cron";
              pv_opt_string ~prefix:at trigger "tz" ]
      | Some (Json.String "event") ->
          pv_first
            [ pv_min_string ~required:true ~prefix:at trigger "server";
              pv_min_string ~required:true ~prefix:at trigger "event";
              (match Json.find "args" trigger with
               | None -> None
               | Some (Json.Object fields) ->
                   let rec json_ok = function
                     | Json.Number text -> (
                         match float_of_string_opt text with
                         | Some value -> Float.is_finite value
                         | None -> false)
                     | Json.Array items -> List.for_all json_ok items
                     | Json.Object fields ->
                         List.for_all (fun (_, v) -> json_ok v) fields
                     | _ -> true
                   in
                   List.find_map
                     (fun (key, value) ->
                       if json_ok value then None
                       else
                         pv_expected "JSON value"
                           (at @ [ pv_k "args"; pv_k key ]))
                     fields
               | Some _ -> pv_expected "object" (at @ [ pv_k "args" ])) ]
      | _ -> pv_expected "Automation.Trigger" at)
  | Some _ -> pv_expected "Automation.Trigger" at

(* Automation.ActionInput tagged union, variant fields in schema
   order; an unknown or missing tag reports the union itself. *)
let pv_automation_action ~creating payload =
  let at = [ pv_k "action" ] in
  match Json.find "action" payload with
  | None -> if creating then pv_missing at else None
  | Some (Json.Object _ as action) -> (
      match Json.find "type" action with
      | Some (Json.String "prompt") ->
          pv_first
            [ pv_min_string ~required:true ~prefix:at action "prompt";
              pv_automation_target action ]
      | Some (Json.String "code") ->
          pv_min_string ~required:true ~prefix:at action "code"
      | Some (Json.String "shell") ->
          pv_min_string ~required:true ~prefix:at action "command"
      | _ -> pv_expected "Automation.Action" at)
  | Some _ -> pv_expected "Automation.Action" at
(* Machine.Reach array (machine.add): each element is the struct
   { type: "url", url: String }, fields in schema order; a
   non-object element reports the struct itself. *)
let pv_machine_reach payload =
  match Json.find "reach" payload with
  | None -> pv_missing [ pv_k "reach" ]
  | Some (Json.Array items) ->
      List.find_map
        (fun (index, item) ->
          let at = [ pv_k "reach"; string_of_int index ] in
          match item with
          | Json.Object _ ->
              pv_first
                [ (match Json.find "type" item with
                   | None -> pv_missing (at @ [ pv_k "type" ])
                   | Some (Json.String "url") -> None
                   | Some _ -> pv_expected {|"url"|} (at @ [ pv_k "type" ]));
                  pv_req_string ~prefix:at item "url" ]
          | _ -> pv_expected "Machine.Reach" at)
        (List.mapi (fun index item -> (index, item)) items)
  | Some _ -> pv_expected "array" [ pv_k "reach" ]

(* Payload decode table for the operations this module owns, in
   schema field order. *)
let pv_validate operation (request : Http_server.request) params =
  (* The router rejects an undecodable :server segment before
     payload decode: bare 404 (mcp add/remove/connect/disconnect
     and app resource/call). *)
  let project_bad_segment =
    match operation with
    | "project.update" -> (
        let path =
          Option.value
            (Http_server.header request "x-raw-path")
            ~default:request.Http_server.path
        in
        match String.split_on_char '/' path with
        | _ :: _ :: _ :: segment :: _ -> strict_decode_uri segment = None
        | _ -> false)
    | _ -> false
  in
  let mcp_bad_segment =
    match operation with
    | "experimental.mcp.add" | "experimental.mcp.remove"
    | "experimental.mcp.connect" | "experimental.mcp.disconnect"
    | "experimental.mcp.app.resource" | "experimental.mcp.app.call" -> (
        let path =
          Option.value
            (Http_server.header request "x-raw-path")
            ~default:request.Http_server.path
        in
        match String.split_on_char '/' path with
        | _ :: _ :: _ :: _ :: segment :: _ ->
            strict_decode_uri segment = None
        | _ -> false)
    | _ -> false
  in
  (* Same router strict-decode for the auth/integration path
     params (integrationID/attemptID/credentialID/code): an
     undecodable segment (%zz, %c3%28, alpha%2) is a bare 404,
     never IntegrationNotFoundError JSON or a silent 204
     (par143). *)
  let auth_bad_segment =
    match operation with
    | "integration.get" | "integration.connect.key"
    | "integration.connect.external" | "integration.oauth.connect"
    | "integration.oauth.status" | "integration.oauth.complete"
    | "integration.oauth.cancel" | "integration.command.connect"
    | "integration.command.status" | "integration.command.cancel"
    | "credential.update" | "credential.activate"
    | "credential.remove" | "server.connect" ->
        let path =
          Option.value
            (Http_server.header request "x-raw-path")
            ~default:request.Http_server.path
        in
        String.split_on_char '/' path
        |> List.exists (fun segment ->
               segment <> "" && strict_decode_uri segment = None)
    | _ -> false
  in
  (* Integration query schema (LocationQuery,
     protocol/groups/location.ts): location is an optional
     object whose only field is directory, an optional String.
     This duplicate branch stays in sync with the generic
     location layer in server_handlers: a bare scalar
     location=... and the array bracket forms
     location[]=/location[0]= fail Expected object at
     ["location"], while location[directory][]=/
     location[directory][x]= and plain+bracket mixes fail
     Expected string at ["location"]["directory"], before
     payload/handler, on every integration operation including
     wellknown (par195 dual-serve for the scalar; bracket
     wording by the same schema, as in the location layer).
     Repeated plain location[directory] stays first-wins and
     unknown subkeys (workspaceID, bracket or not) are excess
     properties. Credential operations have no location query
     and ignore all forms. Outer shape first; query keys
     arrive percent-decoded, so encoded brackets land here. *)
  let integration_location_error =
    if
      match operation with
      | "integration.list" | "integration.get"
      | "integration.connect.key" | "integration.connect.external"
      | "integration.oauth.connect" | "integration.oauth.status"
      | "integration.oauth.complete" | "integration.oauth.cancel"
      | "integration.command.connect" | "integration.command.status"
      | "integration.command.cancel"
      | "experimental.integration.wellknown.add" -> true
      | _ -> false
    then
      let location_shape key =
        if key = "location" then `Object
        else if
          String.length key > 9
          && String.sub key 0 9 = "location["
        then
          match String.index_from_opt key 9 ']' with
          | None -> `Ignore
          | Some close ->
              let inner = String.sub key 9 (close - 9) in
              let rest =
                String.sub key (close + 1)
                  (String.length key - close - 1)
              in
              if
                rest = ""
                && (inner = ""
                   || String.for_all
                        (fun c -> c >= '0' && c <= '9')
                        inner)
              then `Object
              else if
                inner = "directory" && String.length rest >= 2
                && rest.[0] = '['
                && rest.[String.length rest - 1] = ']'
              then `Directory
              else `Ignore
        else `Ignore
      in
      if
        List.exists
          (fun (key, _) -> location_shape key = `Object)
          request.query
      then
        Some
          (pv_kind_error "Query"
             "Expected object\n  at [\"location\"]")
      else if
        List.exists
          (fun (key, _) -> location_shape key = `Directory)
          request.query
      then
        Some
          (pv_kind_error "Query"
             "Expected string\n  at [\"location\"][\"directory\"]")
      else None
    else None
  in
  if mcp_bad_segment || project_bad_segment || auth_bad_segment then
    Some { Http_server.status = 404; headers = []; body = "" }
  else if integration_location_error <> None then
    integration_location_error
  else
  let with_payload checks =
    match pv_payload request with
    | None, error -> error
    | Some payload, _ -> pv_first (checks payload)
  in
  (* Named payload schemas: a non-object/empty body reports the
     schema name, not generic "Expected object" (par143). *)
  let with_payload_named name checks =
    match pv_payload request with
    | None, Some response
      when (let body = response.Http_server.body in
            let needle = "Expected object" in
            let rec go i =
              i + String.length needle <= String.length body
              && (String.sub body i (String.length needle) = needle
                  || go (i + 1))
            in
            go 0) ->
        Some (payload_error ("Expected " ^ name))
    | None, error -> error
    | Some payload, _ -> pv_first (checks payload)
  in
  let param name = List.assoc_opt name params in
  let uuid_param =
    match param "deviceID" with
    | Some id
      when String.length id = 36
           && List.for_all
                (fun i -> id.[i] = '-')
                [ 8; 13; 18; 23 ] ->
        None
    | Some _ ->
        Some
          (pv_kind_error "Params"
             "Expected a string matching the RegExp \
              ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$\n\
             \  at [\"deviceID\"]")
    | None -> None
  in

  let q name = Http_server.query_param request name in
  let q_dup name =
    if List.length (List.filter (fun (n, _) -> n = name) request.query) > 1
    then
      Some
        (pv_kind_error "Query"
           (Printf.sprintf "Expected string\n  at [%S]" name))
    else None
  in
  let q_enum name expected values =
    match q name with
    | None -> None
    | Some value when List.mem value values -> None
    | Some _ ->
        Some
          (pv_kind_error "Query"
             (Printf.sprintf "Expected %s\n  at [%S]" expected name))
  in
  (* Bracket forms ParsedSearchParams nests -- field[]=v,
     field[0]=v, field[foo]=v, plain+bracket mixes -- decode a
     scalar field as an array/object and fail its schema the same
     way a repeated key does (session.list / model.list family in
     server_handlers). Query keys arrive percent-decoded, so
     encoded brackets land here too. *)
  let q_bracket name =
    let prefix = name ^ "[" in
    List.exists
      (fun (key, _) ->
        String.length key > String.length prefix
        && String.sub key 0 (String.length prefix) = prefix
        && key.[String.length key - 1] = ']')
      request.query
  in
  let q_scalar name expected =
    if
      List.length (List.filter (fun (n, _) -> n = name) request.query) > 1
      || q_bracket name
    then
      Some
        (pv_kind_error "Query"
           (Printf.sprintf "Expected %s\n  at [%S]" expected name))
    else None
  in
  let q_int name ~min ~min_message =
    match q name with
    | None -> None
    | Some raw -> (
        match Http_server.js_number_of_string raw with
        | Some value
          when Float.is_finite value && value = Float.floor value ->
            if value < float_of_int min then
              Some
                (pv_kind_error "Query"
                   (Printf.sprintf "%s\n  at [%S]" min_message name))
            else None
        | _ ->
            Some
              (pv_kind_error "Query"
                 (Printf.sprintf "Expected an integer\n  at [%S]" name)))
  in
  (* shell.output cursor/limit: number-from-string pattern, then
     safe-integer, then nonnegative, in that order. *)
  let q_number name =
    match q name with
    | None -> None
    | Some raw -> (
        match pv_number_from_string raw with
        | None ->
            Some
              (pv_kind_error "Query"
                 (Printf.sprintf
                    "Expected a string representing a finite number\n  at [%S]"
                    name))
        | Some value when not (pv_safe_int value) ->
            Some
              (pv_kind_error "Query"
                 (Printf.sprintf "Expected an integer\n  at [%S]" name))
        | Some value when value < 0.0 ->
            Some
              (pv_kind_error "Query"
                 (Printf.sprintf
                    "Expected a value greater than or equal to 0\n  at [%S]"
                    name))
        | Some _ -> None)
  in
  match operation with
  | "experimental.config.update" -> (
      let body = Http_server.trim request.body in
      match if body = "" then None else Some (Json.parse_strict body) with
      | Some (Ok (Json.Object _ as payload)) -> pv_config_patch payload
      | Some (Error _) ->
          Some (payload_error "Expected a valid JSON body")
      | _ -> Some (payload_error "Expected Config.Patch"))
  | "credential.create" ->
      with_payload_named "Credential.CreateInput" (fun p ->
          [ pv_req_string ~expected:"Integration.ID" p "integrationID";
            pv_opt_string ~expected:"Credential.ID" p "id";
            pv_opt_string p "label"; pv_credential_value p;
            pv_opt_bool p "activate" ])
  | "credential.update" ->
      with_payload (fun p -> [ pv_req_string p "label" ])
  | "project.update" ->
      with_payload (fun p ->
          [ pv_opt_string ~expected:"AbsolutePath" p "canonical";
            pv_opt_string p "name";
            (match Json.find "icon" p with
             | None -> None
             | Some (Json.Object _ as icon) ->
                 pv_first
                   [ pv_opt_string ~prefix:[ pv_k "icon" ] icon "url";
                     pv_opt_string ~prefix:[ pv_k "icon" ] icon "override";
                     pv_opt_string ~prefix:[ pv_k "icon" ] icon "color" ]
             | Some _ -> pv_expected "Project.Icon" [ pv_k "icon" ]);
            (match Json.find "commands" p with
             | None -> None
             | Some (Json.Object _ as commands) ->
                 pv_opt_string ~prefix:[ pv_k "commands" ] commands
                   "start"
             | Some _ -> pv_expected "Project.Commands" [ pv_k "commands" ]) ])
  | "permission.saved.update" ->
      with_payload (fun p ->
          [ pv_opt_string ~null_ok:true p "action";
            pv_opt_string ~null_ok:true p "resource" ])
  | "experimental.mcp.add" -> with_payload (fun p -> [ pv_mcp_config p ])
  | "experimental.integration.wellknown.add" ->
      with_payload (fun p -> [ pv_req_string p "url" ])
  | "integration.connect.key" ->
      with_payload (fun p ->
          [ pv_req_string p "key";
            pv_opt_object ~expected:"Form.Answer" ~null_ok:true p "answer";
            pv_opt_string ~null_ok:true p "label" ])
  | "integration.connect.external" | "integration.oauth.connect" ->
      with_payload (fun p ->
          [ pv_req_string ~expected:"Integration.MethodID" p "methodID";
            pv_opt_object ~expected:"Form.Answer" ~null_ok:true p "answer";
            pv_opt_string ~null_ok:true p "label" ])
  | "integration.command.connect" ->
      with_payload (fun p ->
          [ pv_req_string ~expected:"Integration.MethodID" p "methodID";
            pv_opt_string ~null_ok:true p "label" ])
  | "integration.oauth.complete" ->
      with_payload (fun p -> [ pv_opt_string ~null_ok:true p "code" ])
  | "experimental.mcp.app.resource" ->
      with_payload (fun p ->
          [ pv_req_string ~expected:"Session.ID" ~starts_with:"ses" p
              "sessionID";
            pv_req_string p "uri" ])
  | "experimental.mcp.app.call" ->
      with_payload (fun p ->
          [ pv_req_string ~expected:"Session.ID" ~starts_with:"ses" p
              "sessionID";
            pv_req_string p "name";
            pv_json_record ~null_ok:true p "arguments" ])
  | "experimental.mcp.clientToken" | "experimental.mcp.client" -> (
      (* McpClientQuery (protocol/groups/mcp.ts) in schema field
         order: location (generic layer), then name required
         pattern String, then -- client only -- ticket optional
         String. Both scalars on the wire, so a repeated or
         bracket key (name[]=, name[foo]=, plain+bracket mixes)
         decodes as an array/object and fails Expected string
         before the handler, same wording as the duplicate-key
         case. ticket is not in the clientToken schema, so it
         stays an ignored unknown key there. *)
      match q_scalar "name" "string" with
      | Some _ as dup -> dup
      | None -> (
      match q "name" with
      | None ->
          Some (pv_kind_error "Query" "Missing key\n  at [\"name\"]")
      | Some name
        when name <> ""
             && String.for_all
                  (fun c ->
                    (c >= 'a' && c <= 'z')
                    || (c >= 'A' && c <= 'Z')
                    || (c >= '0' && c <= '9') || c = '_' || c = '-')
                  name ->
          (* mcp.client query (protocol/groups/mcp.ts) adds
             optional ticket String after name; clientToken
             has no ticket field, so ticket keys there stay
             unknown and ignored. Ticket is a scalar on the
             wire, so a repeated or bracket key (ticket[]=,
             ticket[0]=, ticket[foo]=, plain+bracket mixes)
             decodes as an array/object and fails Expected
             string before the handler -- not ignored on
             bracket-only, no first-value consume on a dup
             -- same wording as the duplicate-name case
             (par170). Location (generic layer) and name
             report first, schema field order. *)
          if operation = "experimental.mcp.client" then
            q_scalar "ticket" "string"
          else None
      | Some _ ->
          Some
            (pv_kind_error "Query"
               "Expected a string matching the RegExp ^[a-zA-Z0-9_-]+$\n\
               \  at [\"name\"]")))
  | "pty.create" ->
      with_payload (fun p ->
          [ pv_opt_string p "command";
            pv_array ~elem_string:true p "args"; pv_opt_string p "cwd";
            pv_opt_string p "title"; pv_record p "env" ])
  | "pty.update" ->
      with_payload (fun p -> [ pv_opt_string p "title"; pv_size p ])
  | "experimental.persistentPty.create" ->
      with_payload_named "PersistentPty.CreateInput" (fun p ->
          [ pv_opt_string p "command";
            pv_array ~required:true ~elem_string:true p "args";
            pv_opt_string p "cwd"; pv_req_string p "title";
            pv_record ~required:true p "env"; pv_size ~cols_first:true p ])
  | "experimental.persistentPty.update" ->
      (* UpdateInput field order (schema/src/persistent-pty.ts):
         attachmentID, size { cols, rows }, title. *)
      with_payload_named "PersistentPty.UpdateInput" (fun p ->
          [ pv_opt_string p "attachmentID"; pv_size ~cols_first:true p;
            pv_opt_string ~null_ok:true p "title" ])
  | "experimental.persistentPty.read" ->
      (* persistentPty.read query (protocol/groups/
         persistent-pty.ts): lines optional NumberFromString
         -> PersistentPty.ReadLines (schema/persistent-pty.ts
         PositiveInt <= 65535). Lines is a number-from-string
         scalar on the wire, so a repeated or bracket key
         decodes as an array/object and fails Expected string
         at its field, ahead of the integer/range checks. *)
      pv_first
        [
          q_scalar "lines" "string";
          (match q "lines" with
           | None -> None
           | Some raw -> (
               match Http_server.js_number_of_string raw with
               | Some value
                 when Float.is_finite value && value = Float.floor value
                      && value >= 1.0 && value <= 65535.0 -> None
               | Some value
                 when Float.is_finite value && value = Float.floor value ->
                   Some
                     (pv_kind_error "Query"
                        (if value < 1.0 then
                           "Expected a value greater than 0\n  at [\"lines\"]"
                         else
                           "Expected a value less than or equal to 65535\n\
                           \  at [\"lines\"]"))
               | _ ->
                   Some
                     (pv_kind_error "Query"
                        "Expected an integer\n  at [\"lines\"]")));
        ]
  | "shell.create" ->
      with_payload (fun p ->
          [ pv_req_string p "command"; pv_opt_string p "cwd";
            pv_opt_nonnegative_int p "timeout";
            pv_opt_object p "metadata" ])
  | "websearch.query" ->
      with_payload (fun p ->
          [ pv_req_string p "query";
            pv_opt_string ~expected:"WebSearch.ID" p "providerID" ])
  | "experimental.fs.watch" | "experimental.fs.unwatch" ->
      with_payload (fun p -> [ pv_req_string p "path" ])
  | "experimental.fs.write" ->
      if Http_server.query_param request "path" = None then
        Some (pv_kind_error "Query" "Missing key\n  at [\"path\"]")
      else None
  | "plugin.check" ->
      with_payload (fun p -> [ pv_opt_string ~null_ok:true p "target" ])
  | "plugin.update" ->
      with_payload (fun p ->
          [ pv_array ~required:true ~elem_string:true p "targets" ])
  | "experimental.push.settings.set" ->
      with_payload (fun p ->
          [ pv_req_bool p "paused"; pv_opt_nonnegative_int p "until" ])
  | "experimental.push.device.register" -> (
      match uuid_param with
      | Some _ as error -> error
      | None ->
          with_payload (fun p ->
              [ pv_req_string p "callbackURL";
                pv_req_nonnegative_int p "expiresAt";
                pv_req_string p "publicKey";
                pv_req_enum ~expected:"Push.Platform" [ "android"; "ios" ] p
                  "platform";
                pv_req_string p "name"; pv_push_device_settings p ]))
  | "experimental.push.device.update" ->
      with_payload (fun p ->
          [ pv_opt_bool p "paused"; pv_push_device_settings p ])
  | "experimental.push.device.session.set"
  | "experimental.push.session.set" ->
      with_payload (fun p ->
          [ pv_req_enum ~expected:"Push.Level"
              [ "all"; "attention"; "none" ] p "level";
            pv_opt_nonnegative_int p "until" ])
  | "experimental.automation.create"
  | "experimental.automation.update" ->
      let creating = operation = "experimental.automation.create" in
      with_payload (fun p ->
          [
            (* sessionID/directory are CreateInput-only; on
               update they are excess keys, stripped by decode
               whatever their type, never rejected. *)
            (if not creating then None
             else
               match Json.find "sessionID" p with
               | None -> None
               | Some (Json.String id)
                 when String.length id >= 3
                      && String.sub id 0 3 = "ses" -> None
               | Some _ ->
                   pv_expected "Session.ID" [ pv_k "sessionID" ]);
            (if creating then
               pv_opt_string ~expected:"AbsolutePath" p "directory"
             else None);
            (* CreateInput/Update in schema field order: name
               (String minLength 1), trigger (tagged union variant
               fields), action (tagged union variant fields), then
               expires/timeout. *)
            pv_min_string ~required:creating p "name";
            pv_automation_trigger ~creating p;
            pv_automation_action ~creating p;
            (match Json.find "expires" p with
             | None | Some (Json.String _) -> None
             | Some (Json.Bool false) when not creating -> None
             | Some _ -> pv_expected "string" [ pv_k "expires" ]);
            (match Json.find "timeout" p with
             | None | Some (Json.String _) -> None
             | Some (Json.Bool false) when not creating -> None
             | Some _ -> pv_expected "string" [ pv_k "timeout" ]);
          ])
  | "experimental.artifacts.create" ->
      (* Artifact.CreateInput in schema field order: title String,
         files Record<String, String>, entry optional String,
         provider optional ProviderID (Trim + isNonEmpty),
         visibility optional local|private|public, sessionID
         optional SessionID. optional() fields reject null. *)
      with_payload (fun p ->
          [ pv_req_string p "title";
            pv_record ~required:true p "files";
            pv_opt_string p "entry";
            (match Json.find "provider" p with
             | None -> None
             | Some (Json.String value)
               when Http_server.trim value <> "" -> None
             | Some (Json.String _) ->
                 pv_expected "a value with a length of at least 1"
                   [ pv_k "provider" ]
             | Some _ ->
                 pv_expected "Artifact.ProviderID" [ pv_k "provider" ]);
            pv_opt_enum ~expected:"Artifact.Visibility"
              [ "local"; "private"; "public" ] p "visibility";
            pv_opt_string ~expected:"Session.ID" ~starts_with:"ses" p
              "sessionID" ])
  | "experimental.artifacts.update" ->
      (* Artifact.UpdateInput: title optional String, files
         Record<String, String>, entry optional String,
         sessionID optional SessionID. *)
      with_payload (fun p ->
          [ pv_opt_string p "title";
            pv_record ~required:true p "files";
            pv_opt_string p "entry";
            pv_opt_string ~expected:"Session.ID" ~starts_with:"ses" p
              "sessionID" ])
  | "experimental.machine.add" ->
      (* Machine.AddPayload in schema field order: name String,
         reach Array(Machine.Reach), replace optional Boolean
         (null is not absent). *)
      with_payload (fun p ->
          [ pv_req_string p "name"; pv_machine_reach p;
            pv_opt_bool p "replace" ])
  | "experimental.secret.set" ->
      (* EnvSecret.SetInput (schema/env-secret.ts) in field order:
         name EnvSecret.Name (1..128, ^[A-Z_][A-Z0-9_]*$), value
         SecretValue (1..65536, no NUL), scope EnvSecret.Scope,
         projectID optional Project.ID. The endpoint has no query
         schema, so query keys are ignored; payload decode runs
         before the handler's env_secrets gate (reserved names and
         scope/projectID mismatch stay handler errors). *)
      with_payload (fun p ->
          [ (match pv_req_string ~expected:"EnvSecret.Name" p "name" with
             | Some _ as error -> error
             | None -> (
                 match string_field p "name" with
                 | Some name
                   when String.length name >= 1
                        && String.length name <= 128
                        && (let c = name.[0] in
                            (c >= 'A' && c <= 'Z') || c = '_')
                        && String.for_all
                             (fun c ->
                               (c >= 'A' && c <= 'Z')
                               || (c >= '0' && c <= '9') || c = '_')
                             name ->
                     None
                 | _ -> pv_expected "EnvSecret.Name" [ pv_k "name" ]));
            (match pv_req_string p "value" with
             | Some _ as error -> error
             | None -> (
                 match string_field p "value" with
                 | Some value
                   when value <> "" && String.length value <= 65536
                        && not (String.contains value '\x00') ->
                     None
                 | _ -> pv_expected "string" [ pv_k "value" ]));
            pv_req_enum ~expected:"EnvSecret.Scope" [ "global"; "project" ]
              p "scope";
            pv_opt_string ~expected:"Project.ID" p "projectID" ])
  | "experimental.secret.remove" ->
      (* EnvSecret.RemoveQuery (protocol/groups/env-secret.ts) in
         schema field order: name required EnvSecret.Name
         (1..128, ^[A-Z_][A-Z0-9_]*$), scope required
         EnvSecret.Scope, projectID optional Project.ID. Every
         field is a scalar on the wire, so a repeated or bracket
         key decodes as an array/object and fails at its field
         before the handler's env_secrets gate. *)
      pv_first
        [
          q_scalar "name" "EnvSecret.Name";
          (match q "name" with
           | None ->
               Some (pv_kind_error "Query" "Missing key\n  at [\"name\"]")
           | Some name ->
               let valid =
                 String.length name >= 1 && String.length name <= 128
                 && (let c = name.[0] in
                     (c >= 'A' && c <= 'Z') || c = '_')
                 && String.for_all
                      (fun c ->
                        (c >= 'A' && c <= 'Z')
                        || (c >= '0' && c <= '9') || c = '_')
                      name
               in
               if valid then None
               else
                 Some
                   (pv_kind_error "Query"
                      "Expected EnvSecret.Name\n  at [\"name\"]"));
          q_scalar "scope" "EnvSecret.Scope";
          (match q "scope" with
           | None ->
               Some (pv_kind_error "Query" "Missing key\n  at [\"scope\"]")
           | Some ("global" | "project") -> None
           | Some _ ->
               Some
                 (pv_kind_error "Query"
                    "Expected EnvSecret.Scope\n  at [\"scope\"]"));
          q_scalar "projectID" "Project.ID";
        ]
  | "experimental.blob.update" -> (
      match param "blobID" with
      | Some id
        when String.length id = 31
             && String.sub id 0 5 = "blob_" ->
          with_payload (fun p -> [ pv_opt_string ~null_ok:true p "name" ])
      | Some _ ->
          Some
            (pv_kind_error "Params"
               "Expected a string matching the RegExp \
                ^blob_[0-9a-f]{12}[0-9A-Za-z]{14}$\n\
               \  at [\"blobID\"]")
      | None -> None)

  | "fs.find" ->
      (* FindQuery in schema field order: location (LocationQuery,
         generic location layer in server_handlers, which also
         reports a missing query key and a bracket query key),
         query String, type optional "file" | "directory"
         literals, limit optional NumberFromString ->
         PositiveInt. Every field is a scalar string on the
         wire, so a repeated or bracket key fails at its field:
         Expected string for query/limit, the literal union for
         type. The handlers layer must not pre-check duplicate
         limit ahead of query/type. *)
      pv_first
        [
          q_scalar "query" "string";
          q_scalar "type" "\"file\" | \"directory\"";
          q_enum "type" "\"file\" | \"directory\"" [ "file"; "directory" ];
          q_scalar "limit" "string";
          q_int "limit" ~min:1
            ~min_message:"Expected a value greater than 0";
        ]
  | "vcs.branch.list" ->
      (* BranchesQuery (protocol/groups/vcs.ts) in schema field
         order: location (LocationQuery, generic location layer),
         search optional String, limit optional NumberFromString
         -> PositiveInt. Both scalar strings on the wire, so a
         repeated or bracket key (search[]=, limit[foo]=,
         plain+bracket mixes) decodes as an array/object and
         fails Expected string at its field before the handler;
         the limit scalar check beats its integer/range check. *)
      pv_first
        [
          q_scalar "search" "string";
          q_scalar "limit" "string";
          q_int "limit" ~min:1
            ~min_message:"Expected a value greater than 0";
        ]
  | "vcs.diff" -> (
      (* DiffQuery (protocol/groups/vcs.ts) in schema field
         order: location, mode Vcs.Mode, base optional String,
         context optional NumberFromString -> NonNegativeInt,
         untracked optional Vcs.Untracked. Repeated or bracket
         scalar keys fail at their field: Expected string for
         base/context, the named literal schema for
         mode/untracked. *)
      match q_scalar "mode" "Vcs.Mode" with
      | Some _ as error -> error
      | None -> (
          match q "mode" with
          | None ->
              Some (pv_kind_error "Query" "Missing key\n  at [\"mode\"]")
          | Some ("working" | "branch" | "committed") ->
              pv_first
                [
                  q_scalar "base" "string";
                  q_scalar "context" "string";
                  q_int "context" ~min:0
                    ~min_message:
                      "Expected a value greater than or equal to 0";
                  q_scalar "untracked" "Vcs.Untracked";
                  q_enum "untracked" "Vcs.Untracked"
                    [ "files"; "folders" ];
                ]
          | Some _ ->
              Some
                (pv_kind_error "Query"
                   "Expected Vcs.Mode\n  at [\"mode\"]")))
  | "experimental.job.cancel" ->
      (* quiet is a BooleanFromString scalar, so a repeated or
         bracket key decodes as an array/object and fails the
         literal union before the handler. *)
      pv_first
        [
          q_scalar "quiet" "\"true\" | \"false\"";
          q_enum "quiet" "\"true\" | \"false\"" [ "true"; "false" ];
        ]
  | "experimental.job.list" ->
      (* Job.ListQuery (protocol/groups/job.ts) in schema field
         order: sessionID optional Session.ID
         (schema/session-id.ts isStartingWith "ses"), kind
         optional Job.Kind, status optional Job.Status,
         descendants optional BooleanFromString ("true"|"false").
         Every field is a scalar on the wire, so a repeated or
         bracket key decodes as an array/object and fails at its
         field -- Expected string for sessionID, the named
         literal schema for kind/status, the literal union for
         descendants -- before the handler. *)
      pv_first
        [
          q_scalar "sessionID" "string";
          (match q "sessionID" with
           | None -> None
           | Some id
             when String.length id >= 3 && String.sub id 0 3 = "ses" ->
               None
           | Some _ ->
               Some
                 (pv_kind_error "Query"
                    "Expected a string starting with \"ses\"\n\
                    \  at [\"sessionID\"]"));
          q_scalar "kind" "Job.Kind";
          q_enum "kind" "Job.Kind"
            [ "shell"; "subagent"; "image"; "video"; "codemode" ];
          q_scalar "status" "Job.Status";
          q_enum "status" "Job.Status"
            [ "running"; "completed"; "error"; "cancelled" ];
          q_scalar "descendants" "\"true\" | \"false\"";
          q_enum "descendants" "\"true\" | \"false\"" [ "true"; "false" ];
        ]
  | "shell.output" ->
      (* Shell.OutputInput (protocol/groups/shell.ts,
         schema/shell.ts) in schema field order: location
         (LocationQuery, generic location layer), cursor
         optional NonNegativeInt, limit optional
         NonNegativeInt. Both are number-from-string scalars
         on the wire, so a repeated or bracket key decodes
         as an array/object and fails Expected string at its
         field, ahead of the number-pattern/range checks. *)
      pv_first
        [ q_scalar "cursor" "string"; q_number "cursor";
          q_scalar "limit" "string"; q_number "limit" ]
  | "experimental.secret.list" ->
      (* EnvSecret.ListQuery (protocol/groups/env-secret.ts) in
         schema field order: projectID optional Project.ID
         (schema/project-id.ts, branded String, no format check),
         scope optional EnvSecret.Scope ("global"|"project").
         Both scalar on the wire, so a repeated or bracket key
         decodes as an array/object and fails at its field --
         Expected Project.ID / Expected EnvSecret.Scope -- before
         the handler's env_secrets gate. *)
      pv_first
        [
          q_scalar "projectID" "Project.ID";
          q_scalar "scope" "EnvSecret.Scope";
          q_enum "scope" "EnvSecret.Scope" [ "global"; "project" ];
        ]
  | "experimental.machine.file.ticket"
  | "experimental.machine.file.read"
  | "experimental.machine.file.list" ->
      (* FileQuery (protocol/groups/machine.ts): path required
         String; FileReadQuery spreads it then adds ticket
         optional String, so schema field order is path, then
         ticket (read only -- ticket is an unknown key on
         ticket/list and ignored there). Both scalar on the
         wire, so a repeated or bracket key decodes as an
         array/object and fails Expected string at its field,
         before the handler's machines gate / ticket check. A
         wholly absent path still fails Missing key, ahead of
         any ticket error. *)
      pv_first
        [
          q_scalar "path" "string";
          (match q "path" with
           | None ->
               Some (pv_kind_error "Query" "Missing key\n  at [\"path\"]")
           | Some _ -> None);
          (if operation = "experimental.machine.file.read" then
             q_scalar "ticket" "string"
           else None);
        ]
  | "experimental.machine.update" ->
      with_payload (fun p ->
          [ pv_opt_string p "version";
            pv_opt_enum ~expected:"Machine.UpdateMode" [ "drain"; "force" ]
              p "mode" ])
  | "project.list" ->
      (* project.list query (protocol/groups/project.ts): archived
         optional BooleanFromString ("true"|"false"), the only
         field. Scalar on the wire, so a repeated or bracket key
         decodes as an array/object and fails at archived with the
         literal union, before the handler. *)
      pv_first
        [
          q_scalar "archived" "\"true\" | \"false\"";
          q_enum "archived" "\"true\" | \"false\"" [ "true"; "false" ];
        ]
  | "experimental.blob.list" ->
      (* Blob.ListQuery (protocol/groups/blob.ts) in schema field
         order: sessionID, mime, limit, cursor. Every field is a
         scalar string on the wire (limit is NumberFromString ->
         PositiveInt, i.e. JS Number lexing; cursor is the
         branded Blob.ListCursor string), so a repeated or
         bracket key decodes as an array/object and fails
         Expected string at its field, ahead of the ses-prefix,
         integer/range and invalid-cursor checks. *)
      pv_first
        [
          q_scalar "sessionID" "string";
          (match q "sessionID" with
           | None -> None
           | Some id
             when String.length id >= 3 && String.sub id 0 3 = "ses" ->
               None
           | Some _ ->
               Some
                 (pv_kind_error "Query"
                    "Expected a string starting with \"ses\"\n\
                    \  at [\"sessionID\"]"));
          q_scalar "mime" "string";
          q_scalar "limit" "string";
          q_int "limit" ~min:1
            ~min_message:"Expected a value greater than 0";
          q_scalar "cursor" "string";
        ]
  | "experimental.blob.create" ->
      (* Blob.CreateQuery (protocol/groups/blob.ts) in schema field
         order: name optional String, sessionID optional
         Session.ID (schema/session-id.ts isStartingWith "ses").
         Both scalar strings on the wire, so a repeated or bracket
         key (name[]=/sessionID[0]=, plain+bracket mixes) fails
         Expected string and a non-ses sessionID fails the prefix,
         before the handler's session-existence check. *)
      pv_first
        [
          q_scalar "name" "string";
          q_scalar "sessionID" "string";
          (match q "sessionID" with
           | None -> None
           | Some id
             when String.length id >= 3 && String.sub id 0 3 = "ses" ->
               None
           | Some _ ->
               Some
                 (pv_kind_error "Query"
                    "Expected a string starting with \"ses\"\n\
                    \  at [\"sessionID\"]"));
        ]
  | "experimental.automation.list" ->
      (* Automation.ListQuery (protocol/groups/automation.ts) in
         schema field order: sessionID optional Session.ID
         (schema/session-id.ts isStartingWith "ses"), directory
         optional String. Both scalar strings on the wire, so a
         repeated or bracket key (sessionID[]=/directory[0]=,
         plain+bracket mixes) fails Expected string and a non-ses
         sessionID fails the prefix, before the handler. *)
      pv_first
        [
          q_scalar "sessionID" "string";
          (match q "sessionID" with
           | None -> None
           | Some id
             when String.length id >= 3 && String.sub id 0 3 = "ses" ->
               None
           | Some _ ->
               Some
                 (pv_kind_error "Query"
                    "Expected a string starting with \"ses\"\n\
                    \  at [\"sessionID\"]"));
          q_scalar "directory" "string";
        ]
  | "experimental.artifacts.list" ->
      (* Artifact ListQuery (protocol/groups/artifact.ts) in
         schema field order: location (LocationQuery, decoded by
         the generic location layer -- a bare scalar location=
         already fails Expected object, and a repeated
         location[directory] is first-wins), then sessionID
         optional Session.ID, provider optional
         Artifact.ProviderID (schema/artifact.ts: Trim checked
         isNonEmpty, same wording as the worktree branch field).
         sessionID/provider are scalar strings on the wire, so a
         repeated or bracket key (sessionID[]=/provider[0]=,
         plain+bracket mixes) fails Expected string. *)
      pv_first
        [
          q_scalar "sessionID" "string";
          (match q "sessionID" with
           | None -> None
           | Some id
             when String.length id >= 3 && String.sub id 0 3 = "ses" ->
               None
           | Some _ ->
               Some
                 (pv_kind_error "Query"
                    "Expected a string starting with \"ses\"\n\
                    \  at [\"sessionID\"]"));
          q_scalar "provider" "string";
          (match q "provider" with
           | None -> None
           | Some provider when String.trim provider <> "" -> None
           | Some _ ->
               Some
                 (pv_kind_error "Query"
                    "Expected a value with a length of at least 1\n\
                    \  at [\"provider\"]"));
        ]
  | "form.cancel" -> q_dup "message"
  (* Repeated location[directory] is first-wins in the original
     (location middleware reads the first value), not a decode
     error (dual-serve par127). *)
  | _ -> None


(* PATCH /api/experimental/config (handlers/config.ts): patch the
   highest-precedence global document on disk, then reload like
   Config.update does before answering 204. A write failure is a
   defect in the original (Effect.orDie). Without serve wiring the
   reload falls back to queueing config.updated for the event bus;
   the config watcher still rebuilds the domain state. *)
let config_update state (request : Http_server.request) =
  match
    let body = Http_server.trim request.body in
    if body = "" then Error (payload_error "Expected Config.Patch")
    else
      match Json.parse_strict body with
      | Ok (Json.Object _ as value) -> Ok value
      | Ok _ -> Error (payload_error "Expected Config.Patch")
      | Error _ -> Error (payload_error "Expected a valid JSON body")
  with
  | Error response -> response
  | Ok payload -> (
      match Config_update.update payload with
      | Error _ ->
          error "UnknownError"
            [ ("ref", Json.String (unknown_error_ref ())) ]
            "Server failed to handle the request. Check server logs \
             for details."
      | Ok _filepath ->
          (match state.config_reload with
           | Some reload -> (try reload () with _ -> ())
           | None -> record_event state "config.updated" (Json.Object []));
          no_content)

(* core/shell/select.ts unix list: /etc/shells deduped (fallback
   bash/zsh/sh), name is basename when that name resolves in PATH,
   acceptable unless fish/nu. *)
let shells_list () =
  let lines =
    try
      let ic = open_in "/etc/shells" in
      let rec go acc =
        match input_line ic with
        | line -> go (line :: acc)
        | exception End_of_file ->
            close_in ic;
            List.rev acc
      in
      go []
    with _ -> []
  in
  let paths =
    let filtered =
      List.filter
        (fun line ->
          let t = String.trim line in
          t <> "" && not (String.length t > 0 && t.[0] = '#'))
        lines
    in
    let dedup =
      List.fold_left
        (fun acc p -> if List.mem p acc then acc else acc @ [ p ])
        [] filtered
    in
    if dedup = [] then [ "/bin/bash"; "/bin/zsh"; "/bin/sh" ] else dedup
  in
  let in_path name =
    match Sys.getenv_opt "PATH" with
    | None -> false
    | Some path ->
        List.exists
          (fun dir ->
            dir <> ""
            &&
            let f = Filename.concat dir name in
            try Unix.access f [ Unix.X_OK ]; true with _ -> false)
          (String.split_on_char ':' path)
  in
  Json.Array
    (List.map
       (fun path ->
         let name = String.lowercase_ascii (Filename.basename path) in
         Json.Object
           [
             ("path", Json.String path);
             ("name", Json.String (if in_path name then name else path));
             ( "acceptable",
               Json.Bool (name <> "fish" && name <> "nu") );
           ])
       paths)


(* experimental.location.scratch (handlers/location.ts
   makeScratch + core/project.ts Project.scratch): gated on the
   no_project flag, creates <data>/scratch/<randomUUID>
   recursively at mode 0o700 and answers the bare
   Location.PublicRef; creation failures are
   ServiceUnavailableError service "location". *)
let scratch_location state =
  if not (flag_enabled state "no_project") then
    forbidden "No project is disabled"
  else
    let uuid4 () =
      let bytes = Bytes.make 16 '\x00' in
      (try
         let channel = open_in_bin "/dev/urandom" in
         really_input channel bytes 0 16;
         close_in channel
       with _ ->
         for i = 0 to 15 do
           Bytes.set bytes i (Char.chr (Random.int 256))
         done);
      Bytes.set bytes 6
        (Char.chr (0x40 lor (Char.code (Bytes.get bytes 6) land 0x0f)));
      Bytes.set bytes 8
        (Char.chr (0x80 lor (Char.code (Bytes.get bytes 8) land 0x3f)));
      let hex i = Printf.sprintf "%02x" (Char.code (Bytes.get bytes i)) in
      String.concat ""
        [ hex 0; hex 1; hex 2; hex 3; "-"; hex 4; hex 5; "-"; hex 6;
          hex 7; "-"; hex 8; hex 9; "-"; hex 10; hex 11; hex 12; hex 13;
          hex 14; hex 15 ]
    in
    let rec mkdir_p_700 dir =
      if dir <> "/" && dir <> "." && dir <> ""
         && not (Sys.file_exists dir)
      then begin
        mkdir_p_700 (Filename.dirname dir);
        Unix.mkdir dir 0o700
      end
    in
    let directory =
      Filename.concat
        (Filename.concat (data_dir state) "scratch")
        (uuid4 ())
    in
    match
      (try
         mkdir_p_700 directory;
         Ok (try Unix.realpath directory with _ -> directory)
       with
       | Unix.Unix_error (error, _, _) ->
           Error (Unix.error_message error)
       | Sys_error message -> Error message)
    with
    | Ok directory ->
        json (Json.Object [ ("directory", Json.String directory) ])
    | Error message -> unavailable "location" message

let handler state (request : Http_server.request)
    (route : Protocol.route) params =
  match pv_validate route.operation request params with
  | Some response -> Some response
  | None ->
  poll_watched_files state;
  (match
     match Http_server.query_param request "location[directory]" with
     | Some directory when directory <> "" -> Some directory
     | _ -> (
         match Http_server.header request "x-opencode-directory" with
         | Some directory when directory <> "" ->
             Some (Http_server.decode_uri_component_or_raw directory)
         | _ -> None)
   with
   | Some directory
     when (try Sys.is_directory directory with Sys_error _ -> false) && route.operation <> "location.reload"
     && List.mem route.Protocol.group
              [ "server.agent"; "server.command"; "server.config";
                "server.flag"; "server.form"; "server.fs";
                "server.integration"; "server.location"; "server.mcp";
                "server.model"; "server.permission"; "server.plugin";
                "server.provider"; "server.pty"; "server.reference";
                "server.shell"; "server.skill"; "server.vcs";
                "server.websearch" ] ->
       record_location
         ~events:true
         state directory
   | _ -> ());
  let operation = route.operation in
  let loc value = location_data_for state request value in
  let plain value = data value in
  let bare value = json value in
  match Server_media.default_handler request route params with
  | Some _ as response -> response
  | None -> (
  match operation with
  | "server.pair" -> Some (pair_issue state)
  | "server.connect" -> Some (pair_connect state request params)
  | "experimental.machine.list" -> Some (machine_list state)
  | "experimental.machine.add" -> Some (machine_add state request)
  | "experimental.machine.remove" -> Some (machine_remove state params)
  | "experimental.machine.update" ->
      Some (machine_update state request params)
  | "experimental.machine.file.ticket" ->
      Some (machine_file_ticket state request)
  | "experimental.machine.file.read" ->
      Some (machine_file state request ~list:false)
  | "experimental.machine.file.list" ->
      Some (machine_file state request ~list:true)
  | "experimental.machine.link" ->
      (* Without the flag, or for anything but the upgrade, this is
         the answer an unknown route gets (handlers/machine.ts). The
         upgrade itself is taken over by the hook below. *)
      Some { Http_server.status = 404; headers = []; body = "" }
  (* location-scoped list endpoints *)
  | "pty.list" | "pty.create" | "pty.get" | "pty.update" | "pty.remove"
  | "pty.connectToken" ->
      pty_handler state request operation params
  | "experimental.persistentPty.read" | "experimental.persistentPty.list"
  | "experimental.persistentPty.create"
  | "experimental.persistentPty.shutdown"
  | "experimental.persistentPty.handoff"
  | "experimental.persistentPty.get"
  | "experimental.persistentPty.update"
  | "experimental.persistentPty.snapshot"
  | "experimental.persistentPty.remove"
  | "experimental.persistentPty.connectToken" ->
      persistent_handler state request operation params
  | "shell.list" | "shell.create" | "shell.get" | "shell.output"
  | "shell.remove" ->
      shell_handler state request operation params
  | "command.list" | "reference.list" | "skill.list" | "form.list"
  | "websearch.providers" | "mcp.list" | "plugin.list"
  | "worktree.list" | "integration.list" ->
      crud state request route params ~wrap:loc
  | "permission.request.list" ->
      Some (permission_request_list state request)
  | "permission.saved.list" ->
      (* Saved approvals are per-location project unless an
         explicit projectID names another project. *)
      let directory = requested_directory state request in
      let project_id =
        match Http_server.query_param request "projectID" with
        | Some "" -> None
        | Some project_id -> Some project_id
        | None ->
            Some (resolved_project_id state directory)
      in
      Some (data (Json.Array (permission_saved_rows state project_id)))
  | "experimental.flag.get" ->
      Some
        (loc
           (Json.Object
              (List.map
                 (fun key ->
                   ( key,
                     match Json.find key state.flags with
                     | Some (Json.Bool _ as value) -> value
                     | _ -> Json.Bool false ))
                 (* ConfigFlag.ui order at aligned v2.6.6;
                    sidebar_multi_select / no_project joined
                    after the v2.5.1 three-key list (par764).
                    The original resolve produces every registry
                    key, so flag.get always lists all five; a
                    missing stored value reads as off. *)
                 [ "full_codemode"; "mcp_apps"; "env_secrets";
                   "sidebar_multi_select"; "no_project" ])))
  | "experimental.usage.limits" ->
      (* handlers/usage.ts: UsageLimits.get, null when the
         location is not signed in to Console, Unavailable as
         ServiceUnavailableError service "opencode" *)
      ignore (sync_credentials state);
      (* usage-limits.ts get(): connection.active("opencode")
         is the currentActive selection (par778), not the
         oldest stored-active / legacy row. *)
      let credential =
        match
          selected_credential_row !(collection state "credential")
            "opencode"
        with
        | Some item -> (
            match
              ( string_field item "id",
                Option.bind (Json.find "value" item) (fun value ->
                    Result.to_option (Credential.value_of_json value)) )
            with
            | Some id, Some value -> Some (id, value)
            | _ -> None)
        | None -> None
      in
      let service =
        Usage_limits.make_service
          ~credential:(fun () ->
            (* usage-limits.ts get(): connection.resolve refreshes
               an expiring Console OAuth token (persisted back to
               the credential table) instead of reading with the
               stale access token; a resolution failure is
               Unavailable. *)
            match credential with
            | None -> Ok None
            | Some (_, (Credential.Key _ | Credential.External _ as value))
              ->
                Ok (Some value)
            | Some (id, (Credential.OAuth _ as value)) -> (
                let store = Credential.create_store () in
                ignore
                  (Credential.create store ~id ~integration_id:"opencode"
                     value);
                match
                  Oauth_exec.resolve_credential (oauth_env state) store
                    ~id ()
                with
                | Ok (Some refreshed) ->
                    if refreshed = value then Ok (Some refreshed)
                    else (
                      match state.db with
                      | Some db -> (
                          match
                            Sqlite_store.credential_update db id
                              ~value:refreshed ()
                          with
                          | Ok _ ->
                              ignore (sync_credentials state);
                              Ok (Some refreshed)
                          | Error error ->
                              Error (Sqlite_store.error_to_string error))
                      | None -> Ok (Some refreshed))
                | Ok None -> Ok None
                | Error error ->
                    Error (Oauth_refresh.error_message error)))
          ~http:Usage_limits.engine_http ~refresh:Provider_refresh.request
          ~now_ms:(fun () ->
            int_of_float (Unix.gettimeofday () *. 1000.))
      in
      Some
        (match Usage_limits.get service with
         | Ok (Some info) -> loc (Usage_limits.info_to_json info)
         | Ok None -> loc Json.Null
         | Error failure -> unavailable "opencode" failure.message)
  | "location.get" ->
      let directory = requested_directory state request in
      let explicit =
        match Http_server.query_param request "location[directory]" with
        | Some value when value <> "" -> true
        | _ -> (
            match Http_server.header request "x-opencode-directory" with
            | Some value when value <> "" -> true
            | _ -> false)
      in
      if
        explicit
        && (not (Sys.file_exists directory))
        && not (String.contains directory '\x00')
        (* Symlink loop: ELOOP throws in the original (500
           below), dangling symlink is not-found (par187). *)
        &&
        (try
           ignore (Unix.stat directory);
           true
         with Unix.Unix_error (Unix.ELOOP, _, _) -> false | _ -> true)
      then
        Some
          (error "LocationNotFoundError"
             [ ( "location",
                 Json.Object [ ("directory", Json.String directory) ] ) ]
             ("Location not found: " ^ directory))
      else if
        explicit
        && not (try Sys.is_directory directory with Sys_error _ -> false)
      then
        Some
          (error "UnknownError"
             [ ( "ref",
                 Json.String
                   (Printf.sprintf "err_%08x"
                      (Random.int 0x10000000)) ) ]
             "Server failed to handle the request. Check server logs \
              for details.")
      else begin
        record_location state directory;
        let project_directory = Project_id.root directory in
        Some
          (bare
             (Json.Object
                [ ("directory", Json.String directory);
                  ( "project",
                    Json.Object
                      [ ( "id",
                          Json.String
                            (resolved_project_id state directory) );
                        ("directory", Json.String project_directory);
                        ( "canonical",
                          Json.String (Project_id.canonical directory) ) ] )
                ]))
      end
  | "location.reload" ->
      reload_location state (requested_directory state request);
      (* Reload rebuilds the loaded locations' services, so the
         serve config is re-read from disk (dual-serve par176:
         a config file created after startup appears in
         config.get only after reload/watcher in the original;
         ours never re-read it on this endpoint). *)
      (match state.config_reload with
       | Some reload -> (try reload () with _ -> ())
       | None -> ());
      Some no_content
  | "experimental.location.scratch" -> Some (scratch_location state)
  | "config.shells" -> Some (bare (shells_list ()))
  | "experimental.config.update" -> Some (config_update state request)
  | "debug.heapDump" -> Some (heap_dump state request)
  | "debug.location" ->
      Some
        (bare
           (Json.Array
              (List.map
                 (fun (directory, _, _) ->
                   Json.Object [ ("directory", Json.String directory) ])
                 (opened_locations state))))
  | "debug.location.evict" | "experimental.debug.location.evict" ->
      evict_location state (requested_directory state request);
      Some no_content
  | "fs.read" -> Some (fs_read state request params)
  | "fs.list" -> Some (fs_list state request)
  | "fs.find" -> Some (fs_find state request)
  | "experimental.fs.write" -> Some (fs_write state request)
  | "experimental.fs.watch" -> Some (fs_watch state request ~watch:true)
  | "experimental.fs.unwatch" -> Some (fs_watch state request ~watch:false)
  | "vcs.init" -> Some (vcs_init state request)
  | "vcs.get" -> Some (vcs_info state request)
  | "vcs.base" -> Some (vcs_base state request)
  | "vcs.status" -> Some (vcs_status state request)
  | "vcs.branch.list" -> Some (vcs_branches state request)
  | "vcs.diff" -> Some (vcs_diff state request)
  | "websearch.query" -> Some (websearch_query state request)
  | "rpc.call" -> Some (rpc_call state request params)
  | "experimental.job.cancel" -> Some (job_cancel state request params)
  | "experimental.job.list" -> (
      let session_filter = Http_server.query_param request "sessionID" in
      (* handlers/job.ts list resolves a supplied sessionID first
         (sessions.get, Session.NotFoundError mapped by
         missingSession): an unknown session is a 404
         SessionNotFoundError before any kind/status/descendants
         filtering, not an empty list. Resolution reuses the
         par765 fed lookup hook (cli wires Session_store) with
         attached-db session rows as fallback; a state with
         neither cannot verify existence and rides as before. *)
      match session_filter with
      | Some session_id when automation_session state session_id = `Unknown ->
          Some (automation_session_not_found session_id)
      | _ ->
      let kind_filter = Http_server.query_param request "kind" in
      let status_filter = Http_server.query_param request "status" in
      let descendants =
        Http_server.query_param request "descendants" = Some "true"
      in
      let field name item =
        match Json.find name item with
        | Some (Json.String value) -> Some value
        | _ -> None
      in
      (* SessionBackground.list: descendants walks the parent
         chain (cycle-safe) from the job's session to the filter
         session. Without a database only the exact session
         matches, as before. *)
      let descends from ancestor =
        let parent_of id =
          match state.db with
          | Some db -> (
              match Sqlite_store.get_session_metadata db id with
              | Ok (Some session) -> session.Session.parentID
              | _ -> None)
          | None -> None
        in
        let rec go seen current =
          if current = ancestor then true
          else if List.mem current seen then false
          else
            match parent_of current with
            | Some parent -> go (current :: seen) parent
            | None -> false
        in
        go [] from
      in
      let live_background = Background_jobs.all_jobs () in
      let durable_items, seen_notifications, durable_keys =
        durable_job_items state live_background
      in
      let not_durable kind id =
        not (List.mem (kind, id) durable_keys)
      in
      let jobs =
        durable_items
        @ (live_background
          |> List.filter (fun (job : Background_jobs.job) ->
                 match job.notification_id with
                 | Some notification_id ->
                     not (List.mem notification_id seen_notifications)
                 | None -> true)
          |> List.map job_json)
        @ (Codemode_exec.all_job_snapshots ()
          |> List.filter (fun (job : Codemode_exec.job_snapshot) ->
                 not_durable "codemode" job.id)
          |> List.map (fun (job : Codemode_exec.job_snapshot) ->
                 codemode_job_json ~id:job.id ~session_id:job.session_id
                   ~status:job.status ~started_at:job.started_at
                   ~completed_at:job.completed_at))
        @ (!extra_job_items ()
          |> List.filter (fun item ->
                 match (field "kind" item, field "id" item) with
                 | Some kind, Some id -> not_durable kind id
                 | _ -> true))
        |> List.filter (fun item ->
               (match session_filter with
                | None -> true
                | Some id ->
                    if descendants then
                      match field "sessionID" item with
                      | Some owner -> descends owner id
                      | None -> false
                    else field "sessionID" item = Some id)
               && (match kind_filter with
                   | None -> true
                   | Some kind -> field "kind" item = Some kind)
               && match status_filter with
                  | None -> true
                  | Some status -> field "status" item = Some status)
        (* job/list.ts read: one creation-ordered list across
           kinds (durable rows asc(time_created), live jobs in
           insertion order), SessionBackground.list only
           filters. The three registries here concatenate by
           kind and two fold out of Hashtbls, so merge by
           time.started (row time_created / live started_at);
           stable, so equal stamps keep registry order -- the
           notification_id tiebreak is not on the wire. *)
        |> List.stable_sort (fun a b ->
               let started item =
                 match Json.find "time" item with
                 | Some time -> (
                     match Json.find "started" time with
                     | Some (Json.Number value) ->
                         Option.value (float_of_string_opt value)
                           ~default:0.
                     | _ -> 0.)
                 | None -> 0.
               in
               Float.compare (started a) (started b))
      in
      Some (plain (Json.Array jobs)))
  | "experimental.skill.file" -> Some (skill_file state request params)
  | "integration.get" | "experimental.integration.wellknown.add"
  | "integration.connect.key" | "integration.connect.external"
  | "integration.oauth.connect" | "integration.oauth.status"
  | "integration.oauth.complete" | "integration.oauth.cancel"
  | "integration.command.connect" | "integration.command.status"
  | "integration.command.cancel" ->
      integration_handler state request operation params
  | "experimental.mcp.add" | "experimental.mcp.remove"
  | "experimental.mcp.connect" | "experimental.mcp.disconnect"
  | "mcp.resource.catalog" | "experimental.mcp.app.resource"
  | "experimental.mcp.app.call" | "experimental.mcp.clientToken"
  | "experimental.mcp.client" ->
      mcp_handler state request operation params
  | "plugin.gui" | "plugin.check" | "plugin.update" ->
      plugin_handler state request operation params
  | "experimental.push.get" | "experimental.push.device.register"
  | "experimental.push.device.remove" | "experimental.push.device.update"
  | "experimental.push.device.session.set"
  | "experimental.push.device.session.remove"
  | "experimental.push.session.set" | "experimental.push.session.remove"
  | "experimental.push.settings.set" ->
      push_handler state request operation params
  | "experimental.artifacts.providers" | "experimental.artifacts.list"
  | "experimental.artifacts.create" | "experimental.artifacts.get"
  | "experimental.artifacts.update" | "experimental.artifacts.delete"
  | "experimental.artifacts.view" ->
      artifact_handler state request operation params
  | "experimental.automation.create" | "experimental.automation.list"
  | "experimental.automation.get" | "experimental.automation.update"
  | "experimental.automation.pause" | "experimental.automation.resume"
  | "experimental.automation.run" | "experimental.automation.delete" ->
      automation_handler state request operation params
  | "experimental.media.get" -> Some (media_get state request params)
  | "experimental.blob.list" | "experimental.blob.create"
  | "experimental.blob.get" | "experimental.blob.content"
  | "experimental.blob.update" | "experimental.blob.remove" ->
      blob_handler state request operation params
  | "experimental.secret.list" | "experimental.secret.set"
  | "experimental.secret.remove" ->
      secret_handler state request operation
  | "experimental.browser.tunnel" ->
      Some (browser_tunnel state request)
  | "credential.list" | "credential.create" | "credential.update"
  | "credential.activate" | "credential.remove" ->
      credential_handler state request operation params
  | "project.update" -> Some (project_update state request params)
  | "permission.saved.update" ->
      Some (permission_saved_update state request params)
  | "permission.saved.remove" ->
      (* Idempotent delete: unknown id still 204 (v2.5.1 probe). *)
      let saved = collection state "permission_saved" in
      let id = Option.value (List.assoc_opt "id" params) ~default:"" in
      saved :=
        List.filter (fun item -> item_id item <> Some id) !saved;
      (match state.db with
       | Some db ->
           ignore
             (Sqlite_store.exec db
                (Printf.sprintf "DELETE FROM permission WHERE id = %s;"
                   (Sqlite_store.sql_text id)))
       | None -> ());
      Some no_content
  | "experimental.migration.v1.status" ->
      Some
        (bare
           (match state.migration_status with
            | Some status -> status ()
            | None -> Json.Object [ ("status", Json.String "completed") ]))
  | "project.list" -> (
      match Http_server.query_param request "archived" with
      | Some ("true" | "false") | None ->
          let archived =
            Http_server.query_param request "archived" = Some "true"
          in
          let rows =
            match project_list_rows state archived with
            | Some rows -> rows
            | None ->
                let ms value = Json.Number (Printf.sprintf "%.0f" value) in
                opened_locations state
                (* visibleProject: scratch folders back sessions
                   but are not user-managed projects. *)
                |> List.filter (fun (directory, _, _) ->
                       Project_id.scratch_id directory = None)
                |> List.sort (fun (_, _, a) (_, _, b) -> compare b a)
                |> List.map (fun (directory, created, active) ->
                       Json.Object
                         ([
                            ( "id",
                              Json.String
                                (resolved_project_id state directory) );
                            ("canonical", Json.String directory);
                          ]
                         @ (if Sys.file_exists (directory ^ "/.git") then
                              [ ("vcs", Json.String "git") ]
                            else [])
                         @ [
                             ( "time",
                               Json.Object
                                 [
                                   ("created", ms created);
                                   ("updated", ms created);
                                   ("active", ms active);
                                 ] );
                             ("sandboxes", Json.Array []);
                           ]))
          in
          Some (bare (Json.Array rows))
      | Some _ ->
          Some
            (pv_kind_error "Query"
               "Expected \"true\" | \"false\"\n  at [\"archived\"]"))
  | _ -> (
      (* Remaining CRUD-shaped operations over collections. *)
      let suffix =
        match String.rindex_opt operation '.' with
        | Some i ->
            String.sub operation (i + 1)
              (String.length operation - i - 1)
        | None -> operation
      in
      match suffix with
      | "list" | "get" | "create" | "add" | "update" | "remove"
      | "delete" ->
          crud state request route params ~wrap:plain
      | _ -> None))

let default_handler request route params =
  handler default_state request route params

(* Machine link WebSocket endpoint: anyone who can reach the server
   can open it; only the Noise handshake gets past it. At most
   MAX_HANDSHAKES handshakes at once, each bounded by the 10 second
   deadline; refused handshakes close with 1008 and no reason. *)
let machine_link_upgrade state (request : Http_server.request) fd =
  if
    request.path <> Machine_link.link_path
    || not (Machine_link.is_websocket_upgrade request)
    || not state.machines_enabled
  then false
  else if state.handshakes >= Machine_link.max_handshakes then begin
    Http_server.write_all fd
      (Http_server.render_response
         { Http_server.status = 503; headers = []; body = "" });
    true
  end
  else begin
    state.handshakes <- state.handshakes + 1;
    ignore
      (Thread.create
         (fun () ->
           (try
              Platform.Process.set_sockopt_timeout fd Unix.SO_RCVTIMEO
                Machine_link.handshake_deadline_s;
              (match Machine_link.ws_server_carrier fd request with
               | None -> ()
               | Some carrier ->
                   ignore (Machine_link.serve (registry_of state) carrier));
              (* Handshake done: the link lives on its reader thread;
                 clear the deadline for the served connection. *)
              Platform.Process.set_sockopt_timeout fd Unix.SO_RCVTIMEO 0.0
            with _ ->
              (try Unix.shutdown fd Unix.SHUTDOWN_ALL with _ -> ());
              try Unix.close fd with _ -> ());
           state.handshakes <- state.handshakes - 1)
         ());
    true
  end

let () =
  Http_server.upgrade_hook := machine_link_upgrade default_state
