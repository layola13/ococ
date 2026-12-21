(* Oracle slice for server_gap Stages A+B+C+D+E+F: verbatim Stage A/B
   definitions from lib/server_gap.ml (state skeleton, event
   log, lazy registries, home identity, pair/machine family,
   make_state/configure/attach_db, envelopes/errors,
   parse_body/string_field, policy helpers) with three
   documented seams replacing nondeterministic sources:
   - /dev/urandom reads draw from scripted_urandom (a byte
     stream the driver sets; scripted_urandom_fail makes the
     open fail, driving random_uuid's fallback; short reads
     zero-pad, as /dev/urandom never short-reads to 0);
   - Unix.gettimeofday reads scripted_now (float seconds)
     and Unix.getpid reads scripted_pid;
   - Random.int pops scripted_rand_ints;
   - the home-key file is scripted refs (see load_home_identity).
   Everything else is byte-for-byte the lib text. *)

let scripted_urandom = ref "\x00\x01\x02\x03\x04\x05\x06\x07\x08\x09\x0a\x0b\x0c\x0d\x0e\x0f"
let scripted_urandom_pos = ref 0
let scripted_urandom_fail = ref false
let scripted_now = ref 1700000000.5
let scripted_pid = ref 4242
let scripted_rand_ints : int list ref = ref []

let now_seconds () = !scripted_now

let random_int bound =
  match !scripted_rand_ints with
  | [] -> failwith "random_int: scripted stream exhausted"
  | value :: rest ->
      scripted_rand_ints := rest;
      if value < 0 || value >= bound then
        (* Random.int would never produce this; surface it the
           way hex.[value] does in unknown_error_ref. *)
        raise (Invalid_argument "index out of bounds")
      else value

let read_urandom count =
  if !scripted_urandom_fail then
    raise (Unix.Unix_error (Unix.ENOENT, "open", "/dev/urandom"));
  let avail = String.length !scripted_urandom - !scripted_urandom_pos in
  let n = min count (max avail 0) in
  let text = String.sub !scripted_urandom !scripted_urandom_pos n in
  scripted_urandom_pos := !scripted_urandom_pos + n;
  text

(* randomUUID (automation ownerID): version-4 shape from urandom. *)
let random_uuid () =
  let bytes = Bytes.make 16 '\000' in
  (try
     let text = read_urandom 16 in
     Bytes.blit_string text 0 bytes 0 (String.length text)
   with _ ->
     let seed =
       int_of_float (now_seconds () *. 1_000_000.) lxor !scripted_pid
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

type machine = {
  name : string;
  mutable paired : bool;
  mutable online : bool;
}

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
   returns its inbound message handler. *)
type browser_socket = {
  send_binary : string -> unit;
  close : int -> string -> unit;
  ping : unit -> unit;
}

type browser_binding = {
  session_id : string;
  connection_id : string;
  generation : int;
  directory : string;
  workspace_id : string option;
  protocol : int;
  on_upgrade : browser_socket -> (string -> unit);
  expires_at : int;
}

type state = {
  mutable auth : Server_auth.config;
  mutable machines_enabled : bool;
  mutable pair_denied : string option;
  mutable directory : string;
  mutable project_id : string;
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
  mutable events : (string * Json.t * string option) list;
  mutable pty : Pty.registry option;
  mutable persistent_pty : Pty.Persistent.registry option;
  mutable shell : Shell_registry.registry option;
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
  state.events <- state.events @ [ (type_, data, None) ]

(* Bus publish with a caller-chosen event id (session.ts shell:
   the started event id is the shell message id with msg_ swapped
   to evt_, so the projector fold and clients agree on the
   message identity). *)
let record_event_id state ~id type_ data =
  state.events <- state.events @ [ (type_, data, Some id) ]

let drain_events state =
  let events = state.events in
  state.events <- [];
  List.map (fun (type_, data, _) -> (type_, data)) events

let drain_events_with_id state =
  let events = state.events in
  state.events <- [];
  events

let pty_registry state =
  match state.pty with
  | Some registry -> registry
  | None ->
      let registry =
        Pty.make_registry ~on_event:(record_event state)
          ~directory:state.directory ()
      in
      state.pty <- Some registry;
      registry

let persistent_registry state =
  match state.persistent_pty with
  | Some registry -> registry
  | None ->
      let registry =
        Pty.Persistent.make ~on_event:(record_event state)
          ~root:
            (Filename.concat (Global_paths.current ()).Global_paths.state
               "pty")
          ?handoff:state.pty_handoff ()
      in
      state.persistent_pty <- Some registry;
      registry

let shell_registry state =
  match state.shell with
  | Some registry -> registry
  | None ->
      let output_dir =
        Filename.concat
          (Filename.concat (Global_paths.current ()).data
             Shell_registry.directory_name)
          (if state.project_id = "" then "global" else state.project_id)
      in
      let registry =
        Shell_registry.make ~on_event:(record_event state) ~output_dir
          ~directory:state.directory ()
      in
      state.shell <- Some registry;
      registry

let poll_registries state =
  (match state.pty with Some registry -> Pty.poll registry | None -> ());
  (match state.persistent_pty with
   | Some registry -> Pty.Persistent.poll registry
   | None -> ());
  match state.shell with
  | Some registry -> Shell_registry.poll registry
  | None -> ()


let make_state ?(password = None) ?(machines_enabled = false)
    ?pair_denied ?(directory = Sys.getcwd ()) ?(project_id = "") () =
  {
    auth = { Server_auth.password; username = "opencode" };
    machines_enabled;
    pair_denied;
    directory;
    project_id;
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
    pty = None;
    persistent_pty = None;
    shell = None;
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
    automation_directory_config = None;
    automation_guard = Server9.make_guard ();
    asset_follows = Hashtbl.create 8;
    asset_follow_locks = Hashtbl.create 8;
    asset_publish = None;
    config_reload = None;
    skill_provider = None;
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
       default_state.directory <- directory;
       if
         not
           (List.exists
              (fun (dir, _, _) -> dir = directory)
              default_state.opened_locations)
       then
         let now = now_seconds () *. 1000. in
         default_state.opened_locations <-
           default_state.opened_locations @ [ (directory, now, now) ]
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
let requested_directory state request =
  match Http_server.query_param request "location[directory]" with
  | Some directory when directory <> "" -> directory
  | _ -> (
      match Http_server.header request "x-opencode-directory" with
      | Some directory when directory <> "" ->
          Http_server.percent_decode directory
      | _ -> state.directory)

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
  "err_" ^ String.init 8 (fun _ -> hex.[random_int 16])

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
    match Json.parse body with
    | Ok (Json.Object _ as value) -> Ok value
    | Ok _ -> Error (payload_error "Expected object")
    | Error _ -> Error (payload_error "Expected a valid JSON body")

let string_field payload name =
  match Json.find name payload with
  | Some (Json.String value) -> Some value
  | _ -> None

let now_ms () = int_of_float (now_seconds () *. 1000.)

let random_bytes count =
  if !scripted_urandom_fail then
    raise (Sys_error "/dev/urandom: No such file or directory");
  let bytes = Bytes.create count in
  let avail = String.length !scripted_urandom - !scripted_urandom_pos in
  if avail < count then raise End_of_file;
  Bytes.blit_string !scripted_urandom !scripted_urandom_pos bytes 0 count;
  scripted_urandom_pos := !scripted_urandom_pos + count;
  Bytes.to_string bytes

(* Home identity (machine/identity.ts): raw 32-byte seed at
   <data>/machine/home-key, created owner-only, never replaced.
   Stage B seam: the home-key file is scripted refs
   (home_key_exists/home_key_contents; creation records
   home_key_written, home_key_create_fail raises the O_EXCL
   Unix_error). Everything else mirrors the lib text. *)

let home_key_exists = ref false
let home_key_contents = ref ""
let home_key_written : string option ref = ref None
let home_key_create_fail = ref false

let load_home_identity () =
  let paths = Global_paths.current () in
  let dir = Filename.concat paths.Global_paths.data "machine" in
  let file = Filename.concat dir "home-key" in
  let invalid reason =
    failwith
      (Printf.sprintf
         "Cannot use the home key at %s: %s. Every paired machine trusts \
          this key, so it is never replaced."
         file reason)
  in
  let seed =
    if !home_key_exists then begin
      let contents = !home_key_contents in
      if String.length contents <> 32 then
        invalid
          (Printf.sprintf "expected 32 bytes, found %d"
             (String.length contents));
      contents
    end
    else begin
      Global_paths.mkdir_p dir;
      let seed = random_bytes 32 in
      if !home_key_create_fail then
        raise (Unix.Unix_error (Unix.EEXIST, "open", file));
      home_key_written := Some seed;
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


let policy_statement state action resource =
  List.find_map
    (fun policy ->
      match
        ( string_field policy "action",
          string_field policy "resource",
          string_field policy "effect" )
      with
      | (Some a, Some r, Some effect_)
        when a = action && Permission.wildcard_match resource r ->
          Some
            ( effect_,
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
            if expires > now_seconds () then Some expires else None)
          state.pair_codes;
      let code =
        Server_auth.base64url_encode (random_bytes 16)
      in
      Hashtbl.replace state.pair_codes code
        (now_seconds () +. float_of_int pair_ttl_seconds);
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
        {
          Http_server.status = 302;
          headers =
            [
              ("location", "/#pair=" ^ code);
              ("cache-control", "no-store");
            ];
          body = "";
        }
      else
        let valid =
          match Hashtbl.find_opt state.pair_codes code with
          | Some expires ->
              Hashtbl.remove state.pair_codes code;
              expires > now_seconds ()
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
          let reach =
            match Json.find "reach" payload with
            | Some (Json.Array items) -> items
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
                  | Ok (_info, bytes) ->
                      let name = Filename.basename absolute in
                      {
                        Http_server.status = 200;
                        headers =
                          [
                            ("content-type", "application/octet-stream");
                            ( "content-disposition",
                              Printf.sprintf "attachment; filename=%s"
                                (Json.to_string (Json.String name)) );
                          ];
                        body = bytes;
                      })

(* --- generic collections (artifact/automation/blob/secret/push/
   credential/project/worktree/shell/pty/form/permission saved) --- *)


(* --- Stage D filesystem seam: a scripted virtual filesystem.
   Entries live in creation order; path resolution is lexical
   (empty and "." components drop, ".." pops the previous
   component, a leading ".." is kept for relative paths and
   dropped at the root; "/" and "." always exist as
   directories; the empty path names nothing). The operations
   mirror the Sys/Unix shapes the lib text relies on:
   file_exists is total, is_directory/readdir/remove/read
   raise Sys_error, mkdir/rmdir raise Unix_error, write
   raises Sys_error on a directory or a missing/file parent.
   Sys_error messages are "<path>: <strerror>" with the path
   as passed, as open_out_bin/Sys.remove produce. The SLA
   port mirrors this seam function for function. *)

type vfs_entry = { vpath : string; vis_dir : bool; mutable vcontents : string }

let vfs_entries : vfs_entry list ref = ref []

let vfs_normalize path =
  let rooted = String.length path > 0 && path.[0] = '/' in
  let stack = ref [] in
  List.iter
    (fun comp ->
      if comp = "" || comp = "." then ()
      else if comp = ".." then begin
        match !stack with
        | top :: rest when top <> ".." -> stack := rest
        | _ -> if not rooted then stack := ".." :: !stack
      end
      else stack := comp :: !stack)
    (String.split_on_char '/' path);
  let parts = List.rev !stack in
  if rooted then "/" ^ String.concat "/" parts
  else if parts = [] then "."
  else String.concat "/" parts

let vfs_find_norm norm = List.find_opt (fun e -> e.vpath = norm) !vfs_entries

let vfs_is_root norm = norm = "/" || norm = "."

let vfs_exists path =
  if path = "" then false
  else
    let norm = vfs_normalize path in
    vfs_is_root norm || vfs_find_norm norm <> None

(* `Dir when the parent is a directory, `File when the nearest
   existing ancestor is a file, `Missing when an intermediate
   directory is absent. *)
let vfs_parent_state norm =
  let parent = Filename.dirname norm in
  if vfs_is_root parent then `Dir
  else
    match vfs_find_norm parent with
    | Some e -> if e.vis_dir then `Dir else `File
    | None ->
        let rec up p =
          let par = Filename.dirname p in
          if vfs_is_root par then `Missing
          else
            match vfs_find_norm par with
            | Some e -> if e.vis_dir then `Missing else `File
            | None -> up par
        in
        up parent

let vfs_is_directory path =
  if path = "" then raise (Sys_error ": No such file or directory");
  let norm = vfs_normalize path in
  if vfs_is_root norm then true
  else
    match vfs_find_norm norm with
    | Some e -> e.vis_dir
    | None -> raise (Sys_error (path ^ ": No such file or directory"))

let vfs_stat_is_dir path =
  try vfs_is_directory path with Sys_error _ -> false

let vfs_mkdir path =
  if path = "" then raise (Unix.Unix_error (Unix.ENOENT, "mkdir", path));
  let norm = vfs_normalize path in
  if vfs_is_root norm || vfs_find_norm norm <> None then
    raise (Unix.Unix_error (Unix.EEXIST, "mkdir", path));
  match vfs_parent_state norm with
  | `Dir ->
      vfs_entries :=
        !vfs_entries @ [ { vpath = norm; vis_dir = true; vcontents = "" } ]
  | `File -> raise (Unix.Unix_error (Unix.ENOTDIR, "mkdir", path))
  | `Missing -> raise (Unix.Unix_error (Unix.ENOENT, "mkdir", path))

let vfs_write path contents =
  if path = "" then raise (Sys_error ": No such file or directory");
  let norm = vfs_normalize path in
  if vfs_is_root norm then raise (Sys_error (path ^ ": Is a directory"));
  match vfs_find_norm norm with
  | Some e ->
      if e.vis_dir then raise (Sys_error (path ^ ": Is a directory"))
      else e.vcontents <- contents
  | None -> (
      match vfs_parent_state norm with
      | `Dir ->
          vfs_entries :=
            !vfs_entries
            @ [ { vpath = norm; vis_dir = false; vcontents = contents } ]
      | `File -> raise (Sys_error (path ^ ": Not a directory"))
      | `Missing -> raise (Sys_error (path ^ ": No such file or directory")))

let vfs_read path =
  if path = "" then raise (Sys_error ": No such file or directory");
  let norm = vfs_normalize path in
  if vfs_is_root norm then raise (Sys_error (path ^ ": Is a directory"));
  match vfs_find_norm norm with
  | Some e ->
      if e.vis_dir then raise (Sys_error (path ^ ": Is a directory"))
      else e.vcontents
  | None -> raise (Sys_error (path ^ ": No such file or directory"))

let vfs_readdir path =
  if path = "" then raise (Sys_error ": No such file or directory");
  let norm = vfs_normalize path in
  let found = vfs_find_norm norm in
  let is_dir =
    vfs_is_root norm
    || match found with Some e -> e.vis_dir | None -> false
  in
  if not is_dir then begin
    match found with
    | Some _ -> raise (Sys_error (path ^ ": Not a directory"))
    | None -> raise (Sys_error (path ^ ": No such file or directory"))
  end;
  Array.of_list
    (List.filter_map
       (fun e ->
         if Filename.dirname e.vpath = norm then
           Some (Filename.basename e.vpath)
         else None)
       !vfs_entries)

let vfs_remove path =
  if path = "" then raise (Sys_error ": No such file or directory");
  let norm = vfs_normalize path in
  match vfs_find_norm norm with
  | Some e ->
      if e.vis_dir then raise (Sys_error (path ^ ": Is a directory"))
      else
        vfs_entries := List.filter (fun x -> x.vpath <> norm) !vfs_entries
  | None -> raise (Sys_error (path ^ ": No such file or directory"))

let vfs_rmdir path =
  if path = "" then raise (Unix.Unix_error (Unix.ENOENT, "rmdir", path));
  let norm = vfs_normalize path in
  match vfs_find_norm norm with
  | Some e ->
      if not e.vis_dir then
        raise (Unix.Unix_error (Unix.ENOTDIR, "rmdir", path));
      if
        List.exists
          (fun x -> Filename.dirname x.vpath = norm)
          !vfs_entries
      then raise (Unix.Unix_error (Unix.ENOTEMPTY, "rmdir", path));
      vfs_entries := List.filter (fun x -> x.vpath <> norm) !vfs_entries
  | None -> raise (Unix.Unix_error (Unix.ENOENT, "rmdir", path))

(* --- Stage D slice: lib/server_gap.ml lines 1103-1455
   (collection/item/sql/fs helpers + artifact family) and
   1908-2095 (strip_experimental/not_found/collection_name/
   id_param/crud), verbatim except the filesystem calls above
   (Sys.file_exists/Sys.is_directory/Sys.readdir/Sys.remove/
   Unix.mkdir/Unix.rmdir/Unix.stat and the open_out_bin/
   open_in_bin bodies map to the vfs_* seam) and the
   Sqlite_store face surface. Filename.dirname/concat are the
   real (pure) Filename functions. --- *)

let collection state name =
  match Hashtbl.find_opt state.collections name with
  | Some items -> items
  | None ->
      let items = ref [] in
      Hashtbl.replace state.collections name items;
      items

let seed state name items = (collection state name) := items

(* Skill.Info rows for a location: the fed per-location registry
   when the requested directory is not the seeded serve directory,
   the static seed otherwise. *)
let skill_rows state request =
  let directory = requested_directory state request in
  match state.skill_provider with
  | Some provider when directory <> state.directory -> provider directory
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
  | _ -> (Global_paths.current ()).Global_paths.data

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
  if dir <> "/" && dir <> "." && dir <> "" && not (vfs_exists dir)
  then begin
    mkdir_p (Filename.dirname dir);
    try vfs_mkdir dir with Unix.Unix_error _ -> ()
  end

let write_file path contents =
  mkdir_p (Filename.dirname path);
  vfs_write path contents

let read_file_opt path =
  try Some (vfs_read path) with Sys_error _ | End_of_file -> None

let rec remove_tree path =
  if vfs_exists path then
    if vfs_is_directory path then begin
      Array.iter
        (fun entry -> remove_tree (Filename.concat path entry))
        (vfs_readdir path);
      try vfs_rmdir path with Unix.Unix_error _ -> ()
    end
    else try vfs_remove path with Sys_error _ -> ()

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
      "FROM artifact ORDER BY time_updated DESC, id ASC"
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
                        try Array.to_list (vfs_readdir dir)
                        with Sys_error _ -> []
                      in
                      List.fold_left
                        (fun acc entry ->
                          let path = Filename.concat dir entry in
                          let relative =
                            if relative = "" then entry
                            else relative ^ "/" ^ entry
                          in
                          if vfs_stat_is_dir path then walk path relative acc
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
            List.filter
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
              !items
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

(* --- Stage E: automation / secret / credential / push
   persist+load and load_persisted (lib 1458-1907), verbatim.
   Credential/Kv/Sqlite_store credential faces are scripted
   (see credential.ml, kv.ml, sqlite_store.ml). *)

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
          let project_result =
            match project_id with
            | Some project_id when project_id <> "" ->
                exec_db_result state
                  ("INSERT OR IGNORE INTO project (id, worktree, sandboxes, \
                    time_created, time_updated) VALUES ("
                  ^ String.concat ", "
                      [
                        Sqlite_store.sql_text project_id;
                        Sqlite_store.sql_text state.directory;
                        Sqlite_store.sql_text "[]";
                        string_of_int (now_ms ());
                        string_of_int (now_ms ());
                      ]
                  ^ ");")
            | _ -> Ok ()
          in
          (match project_result with
           | Error _ as error -> error
           | Ok () ->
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
               excluded.time_updated;"))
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
      "FROM env_secret ORDER BY name ASC, scope ASC"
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

(* Integration connect stores a credential (integration.ts
   connection.key / connection.external): key value with form
   answers as metadata, or an external reference by methodID. *)
let store_connect_credential state ~integration_id ~label value =
  match state.db with
  | Some db -> (
      match
        Sqlite_store.credential_create db ?label ~integration_id value
      with
      | Ok _entry -> sync_credentials state
      | Error error -> Error (Sqlite_store.error_to_string error))
  | None ->
      let credentials = collection state "credential" in
      let entry =
        Json.Object
          [
            ("id", Json.String (Credential.create_id ()));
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

let load_push state db =
  (match Kv.get db "push:settings" with
  | Some settings -> state.push_settings <- settings
  | None -> ());
  Hashtbl.clear state.push_devices;
  List.iter
    (fun (entry : Kv.entry) ->
      let value = entry.value in
      match
        ( string_field value "id", string_field value "name",
          string_field value "platform" )
      with
      | Some id, Some name, Some platform ->
          let sessions =
            match Json.find "sessions" value with
            | Some (Json.Object fields) -> fields
            | _ -> []
          in
          Hashtbl.replace state.push_devices id
            {
              id;
              name;
              platform;
              callback_url =
                Option.value (string_field value "callbackURL") ~default:"";
              phone_key =
                Option.value (string_field value "phoneKey") ~default:"";
              server_key =
                Option.value (string_field value "serverKey") ~default:"";
              secret =
                Option.value (string_field value "secret") ~default:"";
              expires_at =
                Option.value (int_field value "expiresAt") ~default:0;
              default_level =
                (match Json.find "settings" value with
                | Some settings ->
                    Option.value (string_field settings "default")
                      ~default:"all"
                | None -> "all");
              paused =
                (match Json.find "paused" value with
                | Some (Json.Bool paused) -> paused
                | _ -> false);
              sessions;
              created =
                Option.value (int_field value "createdAt") ~default:0;
              updated =
                Option.value (int_field value "updatedAt") ~default:0;
            }
      | _ -> ())
    (Kv.scan_all db "push:device:");
  Hashtbl.clear state.push_session_bells;
  List.iter
    (fun (entry : Kv.entry) ->
      let session_id =
        String.sub entry.key 13 (String.length entry.key - 13)
      in
      Hashtbl.replace state.push_session_bells session_id entry.value)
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

(* --- Stage F seams: heap_dump's clock/pid/Gc/proc-status and
   filesystem sources are scripted. Unix.time reads
   now_seconds, Unix.getpid reads scripted_pid, Gc.quick_stat
   reads scripted_gc_heap_words/scripted_gc_live_words,
   Credential_chain.read_file answers from the face's scripted
   map, and the snapshot write runs over the Stage D vfs:
   vfs_open_excl mirrors Unix.openfile O_CREAT|O_EXCL|O_WRONLY
   (EEXIST on any existing entry, ENOTDIR/ENOENT by parent),
   vfs_write_fd appends to the entry, fchmod/close are logged.
   browser_random_ticket draws 32 bytes from read_urandom
   (short reads zero-pad, as in Stage A). The Mcp attach thread
   is gated by the Mcp face (thread-scheduling seam). --- *)

let scripted_gc_heap_words = ref 1000
let scripted_gc_live_words = ref 400
let heap_log : string list ref = ref []
let vfs_next_fd = ref 100
let vfs_fds : (int * string) list ref = ref []

let vfs_open_excl path =
  if path = "" then raise (Unix.Unix_error (Unix.ENOENT, "open", path));
  let norm = vfs_normalize path in
  if vfs_is_root norm || vfs_find_norm norm <> None then
    raise (Unix.Unix_error (Unix.EEXIST, "open", path));
  (match vfs_parent_state norm with
   | `Dir -> ()
   | `File -> raise (Unix.Unix_error (Unix.ENOTDIR, "open", path))
   | `Missing -> raise (Unix.Unix_error (Unix.ENOENT, "open", path)));
  vfs_entries :=
    !vfs_entries @ [ { vpath = norm; vis_dir = false; vcontents = "" } ];
  let fd = !vfs_next_fd in
  incr vfs_next_fd;
  vfs_fds := (fd, norm) :: !vfs_fds;
  heap_log := !heap_log @ [ "open " ^ path ];
  fd

let vfs_fchmod fd mode =
  heap_log := !heap_log @ [ Printf.sprintf "fchmod %d %d" fd mode ]

let vfs_write_fd fd contents =
  (match List.assoc_opt fd !vfs_fds with
   | Some norm -> (
       match vfs_find_norm norm with
       | Some entry -> entry.vcontents <- entry.vcontents ^ contents
       | None -> ())
   | None -> ());
  heap_log :=
    !heap_log @ [ Printf.sprintf "write %d %d" fd (String.length contents) ]

let vfs_close fd =
  vfs_fds := List.filter (fun (other, _) -> other <> fd) !vfs_fds;
  heap_log := !heap_log @ [ Printf.sprintf "close %d" fd ]

(* --- Stage F slice: lib/server_gap.ml lines 2102-2804
   (heap_dump, pty/persistent/shell handlers, browser tickets,
   browser tunnel + MCP client connect, socket_connect),
   verbatim except the seams above. --- *)

let heap_dump state request =
  let directory = Http_server.query_param request "directory" in
  match directory with
  | Some dir when dir = "" || dir.[0] <> '/' ->
      invalid ~field:"directory" "directory must be an absolute path"
  | _ ->
      let directory =
        Option.value directory ~default:(Global_paths.current ()).log
      in
      let now = now_seconds () in
      let tm = Unix.gmtime now in
      let ms = int_of_float ((now -. floor now) *. 1000.) in
      let stamp =
        Printf.sprintf "%04d-%02d-%02dT%02d%02d%02d%03dZ" (tm.tm_year + 1900)
          (tm.tm_mon + 1) tm.tm_mday tm.tm_hour tm.tm_min tm.tm_sec ms
      in
      let pid = !scripted_pid in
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
      let word = Sys.word_size / 8 in
      let heap_total = !scripted_gc_heap_words * word in
      let heap_used = !scripted_gc_live_words * word in
      (try
         let rec mkdir_p dir =
           if dir <> "/" && dir <> "." && not (vfs_exists dir) then begin
             mkdir_p (Filename.dirname dir);
             vfs_mkdir dir
           end
         in
         mkdir_p directory;
         let fd = vfs_open_excl path in
         vfs_fchmod fd 0o600;
         vfs_write_fd fd
           (Printf.sprintf
              "{\"pid\":%d,\"rss\":%d,\"heapTotal\":%d,\"heapUsed\":%d}\n" pid
              (Option.value rss ~default:heap_total)
              heap_total heap_used);
         vfs_close fd;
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
    location_data state (Pty.Ticket.json token)

let pty_handler state request operation params =
  let registry = pty_registry state in
  let pty_id = Option.value (List.assoc_opt "ptyID" params) ~default:"" in
  match operation with
  | "pty.list" ->
      Some
        (location_data state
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
          | Ok info -> Some (location_data state (Pty.info_json info))
          | Error message -> Some (unavailable "pty" message)))
  | "pty.get" -> (
      match Pty.get registry pty_id with
      | Some info -> Some (location_data state (Pty.info_json info))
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
          | Some info -> Some (location_data state (Pty.info_json info))
          | None -> Some (pty_not_found pty_id)))
  | "pty.remove" ->
      if Pty.remove registry pty_id then Some no_content
      else Some (pty_not_found pty_id)
  | "pty.connectToken" ->
      Some
        (connect_token state request ~pty_id
           ~scope:(Pty.Ticket.scope ~directory:state.directory pty_id)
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
          match
            Pty.Persistent.create registry ~session_id
              {
                Pty.Persistent.command = string_field payload "command";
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
  let registry = shell_registry state in
  let id = Option.value (List.assoc_opt "id" params) ~default:"" in
  match operation with
  | "shell.list" ->
      Some
        (location_data state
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
                  Some (location_data state (Shell_registry.info_json info))
              | Error message -> Some (unavailable "shell" message))))
  | "shell.get" -> (
      match Shell_registry.get registry id with
      | Some info -> Some (location_data state (Shell_registry.info_json info))
      | None -> Some (shell_not_found id))
  | "shell.output" -> (
      let int_param name =
        Option.bind (Http_server.query_param request name) int_of_string_opt
      in
      match
        Shell_registry.output registry id ~cursor:(int_param "cursor")
          ~limit:(int_param "limit")
      with
      | Some output -> Some (location_data state output)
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
          Http_server.percent_decode directory
      | _ -> state.directory)

let browser_ticket_ttl_ms = 30_000
let browser_max_pending_tickets = 2_048

let browser_random_ticket () =
  let bytes = Bytes.make 32 '\000' in
  let raw = read_urandom 32 in
  Bytes.blit_string raw 0 bytes 0 (String.length raw);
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
                let enqueue frame =
                  match !conn_ref with
                  | Some conn -> Pty_socket.queue conn frame
                  | None -> pending := !pending @ [ frame ]
                in
                let socket =
                  {
                    send_binary =
                      (fun data ->
                        enqueue (Websocket.binary_frame data));
                    close =
                      (fun code reason ->
                        match !conn_ref with
                        | Some conn ->
                            Pty_socket.queue_close conn code reason
                        | None ->
                            enqueue
                              (Websocket.close_frame ~reason code));
                    ping =
                      (fun () ->
                        enqueue (Websocket.encode_frame Websocket.Ping ""));
                  }
                in
                let on_message = binding.on_upgrade socket in
                let conn =
                  Pty_socket.make ~fd ~detach:(fun () -> ())
                    ~on_message ~tick:(fun () -> ()) ~keepalive:None
                in
                conn_ref := Some conn;
                List.iter (Pty_socket.queue conn) !pending;
                Ok conn))
    | _ -> Error (ws_empty 403)

(* mcp.client: origin check, ticket consume when present, server
   auth otherwise, then attach the client-hosted MCP server. The
   handshake runs on its own thread (the serve loop keeps reading
   frames, buffered until the transport starts); a failed attach
   closes 1011 "attach failed" unless the client already left. *)
let connect_mcp_client state ~password request fd =
  if not (Pty_socket.origin_allowed request) then Error (ws_empty 403)
  else
    let name =
      Option.value (Http_server.query_param request "name") ~default:""
    in
    let directory = ws_directory state request in
    let ticket = Http_server.query_param request "ticket" in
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
    else if
      ticket = None
      && password <> None
      && not (Http_server.authorized ?password request)
    then Error (Http_server.unauthorized request)
    else if Http_server.query_param request "name" = None then
      Error
        (Http_server.json_response ~status:400
           (Json.Object
              [
                ("_tag", Json.String "InvalidRequestError");
                ( "message",
                  Json.String "Missing key\n  at [\"name\"]" );
                ("kind", Json.String "Query");
              ]))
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
  match route.Protocol.operation with
  | "pty.connect" ->
      Some
        (Pty_socket.connect_pty ~registry:(pty_registry state)
           ~tickets:state.tickets ~password ~directory:state.directory
           request pty_id fd)
  | "experimental.persistentPty.connect" ->
      Some
        (Pty_socket.connect_persistent
           ~registry:(persistent_registry state) ~tickets:state.tickets
           ~password request pty_id fd)
  | "experimental.browser.tunnel" ->
      Some (connect_browser_tunnel state ~password request fd)
  | "experimental.mcp.client" ->
      Some (connect_mcp_client state ~password request fd)
  | _ -> None

(* --- fs / vcs / websearch / rpc / job / skill.file ---
   handlers/{fs,vcs,websearch,rpc,job,skill}.ts over the location
   directory. Location resolution mirrors server/src/location.ts:
   location[directory] query, then x-opencode-directory header, then
   the server default directory. *)

