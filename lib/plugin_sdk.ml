(* OCaml plugin SDK: write a plugin as a compiled OCaml
   executable speaking the NDJSON plugin protocol on
   stdin/stdout -- the original plugin API surface (hooks,
   tools, commands, transforms, rpc, artifact/vcs/worktree
   providers). See docs/PLUGIN-OCAML.md.

   A plugin author compiles [json.ml] + this file + their main:
     ocamlopt -thread -o server unix.cmxa threads.cmxa json.ml plugin_sdk.ml main.ml
   and ships the executable as [server] (and/or [tui]) in the
   plugin directory. No Bun/Node, no JS. *)

type hook = {
  domain : string;
  name : string;
  provider_id : string option;
  (* Mutate/return the shared event; [Error] rejects only for
     tool execute.before, other hook failures are swallowed by
     the host wiring, matching the original. *)
  run : Json.t -> (Json.t, string) result;
}

type tool = {
  name : string;
  description : string;
  input : Json.t option;
  (* Tool.Options: [codemode = Some false] registers a direct
     model tool; [None]/[Some true] joins the Code Mode catalog
     (the original default). [permission] names the whole-tool
     permission action, defaulting to the tool name. *)
  codemode : bool option;
  permission : string option;
  run : input:Json.t -> context:Json.t -> (Json.t, string) result;
}

type command = {
  name : string;
  description : string option;
  run : Json.t -> (unit, string) result;
}

(* Typed RPC failure (core/src/rpc.ts): declared error types
   carry [data]; system failures use the reserved rpc.* types
   (rpc.unavailable / rpc.method_not_found / rpc.invalid_input /
   rpc.invalid_output / rpc.internal). *)
type rpc_error = { type_ : string; message : string; data : Json.t option }

let rpc_error ?data type_ message = { type_; message; data }

type rpc = { id : string; methods : string list }

(* experimental.artifact provider: [run] receives the op
   (destination/create/update/read/delete) and its JSON input;
   file bytes travel base64 (assets.<path>.bytesBase64,
   serverFiles.<path>, read replies {files:{path:base64}}).
   Use [base64_encode]/[base64_decode] below. *)
type artifact_provider = {
  id : string;
  name : string;
  capabilities : string list;
  audiences : string list;
  default_audience : string;
  prompt : string;
  has_read : bool;
  run : op:string -> input:Json.t -> (Json.t, string) result;
}

(* vcs/worktree provider: [run] receives the op (init/info/
   branches/status/diff/base for vcs; create/remove/list for
   worktree), its JSON input, and the abort deadline in ms when
   the caller set a timeout (observe it like an AbortSignal:
   a callback still running past it should fail). *)
type callback_provider = {
  id : string;
  name : string option;
  has_init : bool;
  has_base : bool;
  run :
    op:string ->
    input:Json.t ->
    abort_after_ms:int option ->
    (Json.t, string) result;
}

type server_plugin = {
  id : string;
  hooks : hook list;
  tools : tool list;
  commands : command list;
  rpcs : rpc list;
  (* Transform snapshot (agent/command/skill/provider/model domains,
     shape as in Plugin_transform.apply_snapshot). A thunk,
     evaluated after [on_load], so it can depend on the seeded
     registry state [on_load] received. *)
  transforms : unit -> Json.t;
  artifact_providers : artifact_provider list;
  artifact_default : string option;
  vcs_providers : callback_provider list;
  vcs_default : string option;
  worktree_providers : callback_provider list;
  worktree_default : string option;
  (* Setup, run when the host sends [load] with params
     {path, options, location, state}; may issue reverse
     requests ([call_host]) and emit rpc events. [Error]
     fails the load with that message. *)
  on_load : Json.t -> (unit, string) result;
  on_rpc :
    rpc_id:string ->
    method_name:string ->
    Json.t ->
    (Json.t, rpc_error) result;
  on_event : Json.t -> unit;
  on_dispose : unit -> unit;
  (* Whether [on_load]/[transforms] read the seeded registry
     [state]. The seed is the whole catalog JSON; plugins that
     never read it set this false and the host skips sending it
     (describe negotiation), which is most of server-plugin load
     time with several plugins installed. Default true keeps
     existing plugins receiving the full seed. *)
  needs_state : bool;
}

let default_server ~id =
  {
    id;
    hooks = [];
    tools = [];
    commands = [];
    rpcs = [];
    transforms = (fun () -> Json.Object []);
    artifact_providers = [];
    artifact_default = None;
    vcs_providers = [];
    vcs_default = None;
    worktree_providers = [];
    worktree_default = None;
    on_load = (fun _ -> Ok ());
    on_rpc =
      (fun ~rpc_id:_ ~method_name:_ _ ->
        Error (rpc_error "rpc.internal" "RPC call failed"));
    on_event = (fun _ -> ());
    on_dispose = (fun () -> ());
    needs_state = true;
  }

let string_field name json =
  match Json.find name json with Some (Json.String s) -> Some s | _ -> None

(* Dialog round-trips, toasts and the dispatch heartbeat
   emit from other threads; one lock keeps NDJSON lines
   whole. *)
let emit_mutex = Mutex.create ()

let emit json =
  Mutex.lock emit_mutex;
  (try
     output_string stdout (Json.to_string json ^ "\n");
     flush stdout
   with exn ->
     Mutex.unlock emit_mutex;
     raise exn);
  Mutex.unlock emit_mutex

let reply id result =
  emit (Json.Object [ ("id", id); ("result", result) ])

let reply_error id message =
  emit (Json.Object [ ("id", id); ("error", Json.String message) ])

(* Unsolicited rpc event for subscribers (core/src/rpc.ts). *)
let emit_rpc_event ~rpc_id ~name data =
  emit
    (Json.Object
       [
         ("event", Json.String "rpc.event");
         ("rpcID", Json.String rpc_id);
         ("name", Json.String name);
         ("type", Json.String ("rpc." ^ rpc_id ^ "." ^ name));
         ("data", data);
       ])

(* ---- base64 (artifact file bytes on the wire) ---- *)

let base64_alphabet =
  "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

let base64_encode text =
  let buffer = Buffer.create ((String.length text + 2) / 3 * 4) in
  let rec go index =
    if index < String.length text then begin
      let byte offset =
        if index + offset < String.length text then
          Char.code text.[index + offset]
        else 0
      in
      let triple = (byte 0 lsl 16) lor (byte 1 lsl 8) lor byte 2 in
      let remaining = String.length text - index in
      Buffer.add_char buffer base64_alphabet.[triple lsr 18 land 63];
      Buffer.add_char buffer base64_alphabet.[triple lsr 12 land 63];
      Buffer.add_char buffer
        (if remaining > 1 then base64_alphabet.[triple lsr 6 land 63]
         else '=');
      Buffer.add_char buffer
        (if remaining > 2 then base64_alphabet.[triple land 63] else '=');
      go (index + 3)
    end
  in
  go 0;
  Buffer.contents buffer

let base64_decode text =
  let value char =
    match String.index_opt base64_alphabet char with
    | Some index -> index
    | None -> 0
  in
  let buffer = Buffer.create (String.length text / 4 * 3) in
  let rec go index =
    if index + 3 < String.length text then begin
      let triple =
        (value text.[index] lsl 18)
        lor (value text.[index + 1] lsl 12)
        lor (value text.[index + 2] lsl 6)
        lor value text.[index + 3]
      in
      Buffer.add_char buffer (Char.chr (triple lsr 16 land 255));
      if text.[index + 2] <> '=' then
        Buffer.add_char buffer (Char.chr (triple lsr 8 land 255));
      if text.[index + 3] <> '=' then
        Buffer.add_char buffer (Char.chr (triple land 255));
      go (index + 4)
    end
  in
  go 0;
  Buffer.contents buffer

(* Reverse RPC into the host (storage.*, *.list, reloads...).
   Requests arriving while awaiting the reply are stashed and
   served after the current request completes. *)
let stashed : Json.t Queue.t = Queue.create ()
let next_reverse_id = ref 1

(* ---- host cancel propagation (external audit item 2) ----
   When a host request times out the host settles it as
   terminated and sends a {"method":"cancel","params":
   {"requestID":n}} notification. A sequential stdin loop
   would only read that after the timed-out tool finished --
   i.e. never in time to stop it. So [serve_server] runs a
   reader thread that owns stdin: cancel frames are recorded
   immediately (poll [cancelled] from long-running tool /
   hook code and stop cooperatively), everything else lands
   in [pending] for [take_matching] consumers (the serve
   loop and [call_host] awaits). [serve_tui] starts it too:
   a panel command runs [dialog_loading] work on a thread
   while the main thread awaits [dialog_result], and that
   work may issue reverse RPCs ([call_host], e.g. swarm
   pool.add -> board.subscribe / session.spawn). Without
   one reader demultiplexing by frame kind the two awaits
   race on stdin, each discarding the other's reply, and
   the loading dialog sticks on Working forever. Frontend
   serve modes keep the legacy direct reads. *)
let inbox_mutex = Mutex.create ()
let inbox_cond = Condition.create ()
let pending : Json.t list ref = ref []
let stdin_closed = ref false
let reader_started = ref false
let cancelled_ids : int list ref = ref []
let current_request_id : int option ref = ref None

let with_inbox_lock run =
  Mutex.lock inbox_mutex;
  Fun.protect ~finally:(fun () -> Mutex.unlock inbox_mutex) run

(* True when the host has cancelled (timed out) the request
   currently being handled. Long-running handlers should
   poll this and abort their work -- including telling any
   downstream host session to stop -- instead of running to
   completion behind a UI that already shows terminated. *)
let cancelled () =
  with_inbox_lock (fun () ->
      match !current_request_id with
      | Some id -> List.mem id !cancelled_ids
      | None -> false)

let start_reader () =
  let start =
    with_inbox_lock (fun () ->
        if !reader_started then false
        else begin
          reader_started := true;
          (* Requests stashed by a pre-serve [call_host] join
             the pending queue instead of being stranded. *)
          while not (Queue.is_empty stashed) do
            pending := !pending @ [ Queue.pop stashed ]
          done;
          true
        end)
  in
  if start then
    ignore
      (Thread.create
         (fun () ->
           let rec loop () =
             match input_line stdin with
             | exception End_of_file ->
                 with_inbox_lock (fun () ->
                     stdin_closed := true;
                     Condition.broadcast inbox_cond)
             | line ->
                 (match Json.parse line with
                  | Ok json
                    when string_field "method" json = Some "cancel" ->
                      let request_id =
                        match Json.find "params" json with
                        | Some params -> (
                            match Json.find "requestID" params with
                            | Some (Json.Number text) ->
                                int_of_string_opt text
                            | _ -> None)
                        | None -> None
                      in
                      (match request_id with
                       | Some id ->
                           with_inbox_lock (fun () ->
                               if not (List.mem id !cancelled_ids) then
                                 cancelled_ids := id :: !cancelled_ids)
                       | None -> ())
                  | Ok json ->
                      with_inbox_lock (fun () ->
                          pending := !pending @ [ json ];
                          Condition.broadcast inbox_cond)
                  | Error _ -> ());
                 loop ()
           in
           loop ())
         ())

(* Blocking take of the first pending message matching
   [pred]; non-matching messages stay queued for their own
   consumer. [None] when stdin closed and nothing matches. *)
let take_matching pred =
  with_inbox_lock (fun () ->
      let rec loop () =
        let rec scan before = function
          | [] -> None
          | json :: rest ->
              if pred json then begin
                pending := List.rev_append before rest;
                Some json
              end
              else scan (json :: before) rest
        in
        match scan [] !pending with
        | Some _ as found -> found
        | None ->
            if !stdin_closed then None
            else begin
              Condition.wait inbox_cond inbox_mutex;
              loop ()
            end
      in
      loop ())

let call_host method_name params =
  let id =
    with_inbox_lock (fun () ->
        let id = !next_reverse_id in
        incr next_reverse_id;
        id)
  in
  emit
    (Json.Object
       [
         ("reverse_id", Json.Number (string_of_int id));
         ("method", Json.String method_name);
         ("params", params);
       ]);
  let result_of json =
    match Json.find "error" json with
    | Some (Json.String message) -> Error message
    | _ ->
        Ok
          (match Json.find "result" json with
           | Some value -> value
           | None -> Json.Null)
  in
  if !reader_started then
    (* Reader thread owns stdin; host requests arriving while
       we wait stay in [pending] for the serve loop, and a
       cancel for the current request is recorded by the
       reader without disturbing this await -- cleanup code
       (e.g. session.abort) can still call the host. *)
    match
      take_matching (fun json ->
          Json.find "reverse_id" json
          = Some (Json.Number (string_of_int id)))
    with
    | Some json -> result_of json
    | None -> Error "host closed"
  else
    let rec await () =
      match input_line stdin with
      | exception End_of_file -> Error "host closed"
      | line -> (
          match Json.parse line with
          | Ok json
            when Json.find "reverse_id" json
                 = Some (Json.Number (string_of_int id)) ->
              result_of json
          | Ok json ->
              Queue.push json stashed;
              await ()
          | Error _ -> await ())
    in
    await ()

(* Publish a tui.* bus event (schema/tui-event.ts) to the
   host: tui.prompt.append {text}, tui.command.execute
   {command}, tui.toast.show {title?, message, variant,
   duration?}, tui.session.select {sessionID}. [directory] is
   the location the event targets; the TUI drops events for
   another location. *)
let publish_tui_event ?directory ~type_ data =
  let fields =
    [ ("type", Json.String type_); ("data", data) ]
    @
    match directory with
    | Some directory ->
        [
          ( "location",
            Json.Object [ ("directory", Json.String directory) ] );
        ]
    | None -> []
  in
  call_host "event.publish" (Json.Object fields)

(* Generic host hooks (docs/SWARM-HOOKS.md): thin wrappers over
   the reverse RPCs the host wiring dispatches. Board/wakeup
   events arrive through [on_event] as {type:"board.message",
   channel, kind, text, seq, atEpochMs, meta?} and
   {type:"wakeup", id, event, atEpochMs}; seq is monotonic per
   channel; dedupe by seq and treat gaps as re-read hints.
   [quota_query] without a host data source answers one
   source:"unknown" entry with null numbers. [session_*]
   errors explicitly until the host registers a session
   handler; a spawn result carries {sessionID}. *)
let board_post ~channel ~kind ~text ?meta () =
  call_host "board.post"
    (Json.Object
       ([
          ("channel", Json.String channel);
          ("kind", Json.String kind);
          ("text", Json.String text);
        ]
       @ match meta with Some meta -> [ ("meta", meta) ] | None -> []))

let board_subscribe ~channel =
  call_host "board.subscribe"
    (Json.Object [ ("channel", Json.String channel) ])

let wakeup_schedule ~id ~at_epoch_ms ~event =
  call_host "wakeup.schedule"
    (Json.Object
       [
         ("id", Json.String id);
         ("atEpochMs", Json.Number (Printf.sprintf "%.0f" at_epoch_ms));
         ("event", event);
       ])

let wakeup_cancel ~id =
  call_host "wakeup.cancel" (Json.Object [ ("id", Json.String id) ])

let quota_query ?provider_id () =
  call_host "quota.query"
    (Json.Object
       (match provider_id with
        | Some provider_id -> [ ("providerID", Json.String provider_id) ]
        | None -> []))

(* provider.exists {providerID} -> {exists, source}: whether
   the host can route that provider (catalog/config). For
   validating a user-typed provider/model; model names are
   never whitelist-checked. *)
let provider_exists ~provider_id () =
  call_host "provider.exists"
    (Json.Object [ ("providerID", Json.String provider_id) ])

(* model.list {} -> {models:[{providerID, providerName,
   modelID, name, source}]}: the host's available enabled
   models, same caliber as /model (available catalog,
   enabled only). Plugins offering a model picker list these
   first and keep a custom provider/model entry beside them;
   model names are never whitelist-checked. *)
let model_list () = call_host "model.list" (Json.Object [])

(* model.probe {providerID, modelID, sessionID?} ->
   {ok, latencyMs, error?, errorType?, status?}: one minimal
   real call through host routing (credentials/relay gateway
   are host-side). Error text is the upstream error verbatim. *)
let model_probe ~provider_id ~model_id ?session_id () =
  call_host "model.probe"
    (Json.Object
       ([
          ("providerID", Json.String provider_id);
          ("modelID", Json.String model_id);
        ]
       @
       match session_id with
       | Some id when id <> "" -> [ ("sessionID", Json.String id) ]
       | _ -> []))

(* save.status {sessionID} -> {count, limit, rotate,
   saveModel, model}: host truth for the cxu save call limit
   (per-session per-model count, limit switch/value, rotate
   switch, cheap summary model). The plugin mirrors it for
   the indicator/panel; the host registry is authoritative. *)
let save_status ~session_id () =
  call_host "save.status"
    (Json.Object [ ("sessionID", Json.String session_id) ])

(* priten.status {sessionID} -> {enabled, model, interval,
   count, maxConsecutive, consecutive, note}: host truth for
   priten auto-follow-up （自动追问） of one session. The
   plugin mirrors it for the blue P indicator/panel; the
   host registry is authoritative. Memory only. *)
let priten_status ~session_id () =
  call_host "priten.status"
    (Json.Object [ ("sessionID", Json.String session_id) ])

(* Upstream session id override hook: replace the session
   id sent upstream (identity headers, affinity,
   prompt_cache_key) while the UI session/conversation stay
   the same. Memory only, never persisted; clearing (or
   closing/deleting the session) restores the real id.
   [set_upstream_session_id] installs a caller-chosen id,
   [rotate_upstream_session_id] mints a fresh one (same
   shape as a real session id) and returns it,
   [clear_upstream_session_id] removes the override. *)
let set_upstream_session_id ~session_id ~upstream_id () =
  call_host "session.upstream_id"
    (Json.Object
       [
         ("sessionID", Json.String session_id);
         ("action", Json.String "set");
         ("upstreamID", Json.String upstream_id);
       ])

let clear_upstream_session_id ~session_id () =
  call_host "session.upstream_id"
    (Json.Object
       [
         ("sessionID", Json.String session_id);
         ("action", Json.String "clear");
       ])

let rotate_upstream_session_id ~session_id () =
  call_host "session.upstream_id"
    (Json.Object
       [
         ("sessionID", Json.String session_id);
         ("action", Json.String "rotate");
       ])

let session_spawn ~directory ~prompt ?agent ?model ?title ?background () =
  let optional name = function
    | Some value -> [ (name, Json.String value) ]
    | None -> []
  in
  call_host "session.spawn"
    (Json.Object
       ([
          ("directory", Json.String directory);
          ("prompt", Json.String prompt);
        ]
       @ optional "agent" agent @ optional "model" model
       @ optional "title" title
       @
       match background with
       | Some background -> [ ("background", Json.Bool background) ]
       | None -> []))

let session_status ~session_id =
  call_host "session.status"
    (Json.Object [ ("sessionID", Json.String session_id) ])

let session_abort ~session_id =
  call_host "session.abort"
    (Json.Object [ ("sessionID", Json.String session_id) ])

let session_usage ~session_id =
  call_host "session.usage"
    (Json.Object [ ("sessionID", Json.String session_id) ])

let session_list ?directory () =
  call_host "session.list"
    (Json.Object
       (match directory with
        | Some directory -> [ ("directory", Json.String directory) ]
        | None -> []))

(* Canonical transform snapshot for a seeded registry state
   (the [state] load param): agent {agents:[...], default},
   command [{name, description}], provider [{provider,
   models:[...], sourceConnection}], model {models:{providerID:
   [...]}, defaultModel}. The snapshot is the full seeded state
   with the plugin's edits applied, not a delta: start from
   [snapshot_of_seed state] in [on_load], edit it, and return it
   from [transforms]. *)
let snapshot_of_seed state =
  let values = function
    | Json.Object fields -> List.map snd fields
    | Json.Array items -> items
    | _ -> []
  in
  let field name json =
    match Json.find name json with Some value -> value | None -> Json.Object []
  in
  let agent = field "agent" state in
  let model = field "model" state in
  Json.Object
    [
      ( "agent",
        Json.Object
          (("agents", Json.Array (values (field "agents" agent)))
          ::
          (match Json.find "default" agent with
           | Some default -> [ ("default", default) ]
           | None -> [])) );
      ( "command",
        Json.Array
          (List.map
             (fun command ->
               Json.Object
                 (("name", field "name" command)
                 ::
                 (match Json.find "description" command with
                  | Some description -> [ ("description", description) ]
                  | None -> [])))
             (values (field "command" state))) );
      ( "provider",
        Json.Array
          (List.map
             (fun record ->
               Json.Object
                 ([
                    ("provider", field "provider" record);
                    ("models", Json.Array (values (field "models" record)));
                  ]
                 @
                 match Json.find "sourceConnection" record with
                 | Some connection -> [ ("sourceConnection", connection) ]
                 | None -> []))
             (values (field "provider" state))) );
      ( "model",
        Json.Object
          (("models",
            Json.Object
              (match field "models" model with
               | Json.Object fields ->
                   List.map
                     (fun (provider_id, models) ->
                       (provider_id, Json.Array (values models)))
                     fields
               | _ -> []))
          ::
          (match Json.find "defaultModel" model with
           | Some default -> [ ("defaultModel", default) ]
           | None -> [])) );
    ]

let strings_json values =
  Json.Array (List.map (fun value -> Json.String value) values)

let load_result (plugin : server_plugin) =
  let callback_providers providers =
    Json.Array
      (List.map
         (fun (provider : callback_provider) ->
           Json.Object
             ([
                ("id", Json.String provider.id);
                ("hasInit", Json.Bool provider.has_init);
                ("hasBase", Json.Bool provider.has_base);
              ]
             @
             match provider.name with
             | Some name -> [ ("name", Json.String name) ]
             | None -> []))
         providers)
  in
  let default_field name = function
    | Some value -> [ (name, Json.String value) ]
    | None -> []
  in
  Json.Object
    ([
       ("id", Json.String plugin.id);
       ( "hooks",
         Json.Array
           (List.map
              (fun (hook : hook) ->
                Json.Object
                  ([
                     ("domain", Json.String hook.domain);
                     ("name", Json.String hook.name);
                   ]
                  @
                  match hook.provider_id with
                  | Some provider_id ->
                      [ ("providerID", Json.String provider_id) ]
                  | None -> []))
              plugin.hooks) );
       ( "tools",
         Json.Array
           (List.map
              (fun (tool : tool) ->
                Json.Object
                  ([
                     ("name", Json.String tool.name);
                     ("description", Json.String tool.description);
                   ]
                  @ (match tool.input with
                     | Some input -> [ ("input", input) ]
                     | None -> [])
                  @
                  let options =
                    (match tool.codemode with
                     | Some value -> [ ("codemode", Json.Bool value) ]
                     | None -> [])
                    @
                    match tool.permission with
                    | Some value -> [ ("permission", Json.String value) ]
                    | None -> []
                  in
                  match options with
                  | [] -> []
                  | _ -> [ ("options", Json.Object options) ]))
              plugin.tools) );
       ( "commands",
         Json.Array
           (List.map
              (fun (command : command) ->
                Json.Object
                  (("name", Json.String command.name)
                  ::
                  (match command.description with
                   | Some description ->
                       [ ("description", Json.String description) ]
                   | None -> [])))
              plugin.commands) );
       ( "rpcs",
         Json.Array
           (List.map (fun (rpc : rpc) -> Json.String rpc.id) plugin.rpcs) );
       ("transforms", plugin.transforms ());
       ( "artifactProviders",
         Json.Array
           (List.map
              (fun (provider : artifact_provider) ->
                Json.Object
                  [
                    ("id", Json.String provider.id);
                    ("name", Json.String provider.name);
                    ("capabilities", strings_json provider.capabilities);
                    ("audiences", strings_json provider.audiences);
                    ( "defaultAudience",
                      Json.String provider.default_audience );
                    ("prompt", Json.String provider.prompt);
                    ("hasRead", Json.Bool provider.has_read);
                  ])
              plugin.artifact_providers) );
       ("vcsProviders", callback_providers plugin.vcs_providers);
       ( "worktreeProviders",
         callback_providers plugin.worktree_providers );
     ]
    @ default_field "artifactDefault" plugin.artifact_default
    @ default_field "vcsDefault" plugin.vcs_default
    @ default_field "worktreeDefault" plugin.worktree_default)

let serve_server (plugin : server_plugin) =
  let disposed = ref false in
  let handle json =
    let id =
      match Json.find "id" json with Some value -> value | None -> Json.Null
    in
    let params =
      match Json.find "params" json with
      | Some value -> value
      | None -> Json.Object []
    in
    let input_field =
      match Json.find "input" params with
      | Some value -> value
      | None -> Json.Null
    in
    match string_field "method" json with
    | Some "describe" ->
        reply id
          (Json.Object
             [
               ("id", Json.String plugin.id);
               ("needsState", Json.Bool plugin.needs_state);
             ])
    | Some "load" -> (
        match plugin.on_load params with
        | Ok () -> reply id (load_result plugin)
        | Error message -> reply_error id message)
    | Some "ping" -> reply id Json.Null
    | Some "hook" -> (
        let domain = Option.value (string_field "domain" params) ~default:"" in
        let name = Option.value (string_field "name" params) ~default:"" in
        let provider_id = string_field "providerID" params in
        let event =
          match Json.find "event" params with
          | Some value -> value
          | None -> Json.Object []
        in
        let rec go event = function
          | [] -> Ok event
          | (hook : hook) :: rest ->
              if
                hook.domain = domain && hook.name = name
                && (hook.provider_id = None || hook.provider_id = provider_id)
              then
                match hook.run event with
                | Ok mutated -> go mutated rest
                | Error _ as error -> error
              else go event rest
        in
        match go event plugin.hooks with
        | Ok mutated -> reply id mutated
        | Error message -> reply_error id message)
    | Some "tool" -> (
        let name = Option.value (string_field "name" params) ~default:"" in
        match List.find_opt (fun (tool : tool) -> tool.name = name) plugin.tools with
        | None -> reply_error id ("Plugin tool not found: " ^ name)
        | Some tool -> (
            let context =
              match Json.find "context" params with
              | Some value -> value
              | None -> Json.Object []
            in
            match tool.run ~input:input_field ~context with
            | Ok result -> reply id result
            | Error message -> reply_error id message))
    | Some "command_execute" -> (
        let name = Option.value (string_field "name" params) ~default:"" in
        match
          List.find_opt (fun (c : command) -> c.name = name) plugin.commands
        with
        | None -> reply_error id ("Command not found: " ^ name)
        | Some command -> (
            let invocation =
              match Json.find "invocation" params with
              | Some value -> value
              | None -> Json.Object []
            in
            match command.run invocation with
            | Ok () -> reply id Json.Null
            | Error message -> reply_error id message))
    | Some "artifact_call" -> (
        let provider_id =
          Option.value (string_field "providerID" params) ~default:""
        in
        let op = Option.value (string_field "op" params) ~default:"" in
        match
          List.find_opt
            (fun (provider : artifact_provider) -> provider.id = provider_id)
            plugin.artifact_providers
        with
        | None ->
            reply_error id ("Artifact provider not found: " ^ provider_id)
        | Some provider -> (
            match provider.run ~op ~input:input_field with
            | Ok result -> reply id result
            | Error message -> reply_error id message))
    | Some ("vcs_call" | "worktree_call" as method_name) -> (
        let provider_id =
          Option.value (string_field "providerID" params) ~default:""
        in
        let op = Option.value (string_field "op" params) ~default:"" in
        let abort_after_ms =
          match Json.find "abortAfterMs" params with
          | Some (Json.Number text) -> int_of_string_opt text
          | _ -> None
        in
        let providers =
          if method_name = "vcs_call" then plugin.vcs_providers
          else plugin.worktree_providers
        in
        match
          List.find_opt
            (fun (provider : callback_provider) -> provider.id = provider_id)
            providers
        with
        | None -> reply_error id ("Provider not found: " ^ provider_id)
        | Some provider -> (
            match provider.run ~op ~input:input_field ~abort_after_ms with
            | Ok result -> reply id result
            | Error message -> reply_error id message))
    | Some "rpc_call" ->
        let rpc_id =
          Option.value (string_field "rpcID" params) ~default:""
        in
        let method_name =
          Option.value (string_field "method" params) ~default:""
        in
        let failure error =
          reply id
            (Json.Object
               [
                 ("ok", Json.Bool false);
                 ( "failure",
                   Json.Object
                     ([
                        ("type", Json.String error.type_);
                        ("message", Json.String error.message);
                      ]
                     @
                     match error.data with
                     | Some data -> [ ("data", data) ]
                     | None -> []) );
               ])
        in
        (match
           List.find_opt (fun (rpc : rpc) -> rpc.id = rpc_id) plugin.rpcs
         with
         | _ when !disposed ->
             failure
               (rpc_error "rpc.unavailable" ("RPC is unavailable: " ^ rpc_id))
         | None ->
             failure
               (rpc_error "rpc.unavailable" ("RPC is unavailable: " ^ rpc_id))
         | Some rpc when not (List.mem method_name rpc.methods) ->
             failure
               (rpc_error "rpc.method_not_found"
                  ("Unknown RPC method: " ^ rpc_id ^ "." ^ method_name))
         | Some _ -> (
             (* Handler defects recover through rpc.internal,
                as in the original rpc dispatch. *)
             match
               try plugin.on_rpc ~rpc_id ~method_name input_field
               with _ -> Error (rpc_error "rpc.internal" "RPC call failed")
             with
             | Ok result ->
                 reply id
                   (Json.Object
                      [ ("ok", Json.Bool true); ("result", result) ])
             | Error error -> failure error))
    | Some "emit_event" ->
        (match Json.find "event" params with
         | Some event -> plugin.on_event event
         | None -> ());
        reply id Json.Null
    | Some "dispose" ->
        disposed := true;
        plugin.on_dispose ();
        reply id Json.Null
    (* Cancel notification for a timed-out request: normally
       intercepted by the reader thread and recorded for
       [cancelled]; never reply to it. *)
    | Some "cancel" -> ()
    | Some other -> reply_error id ("Unknown plugin method: " ^ other)
    | None -> ()
  in
  start_reader ();
  let rec loop () =
    match take_matching (fun json -> Json.find "method" json <> None) with
    | None -> ()
    | Some json ->
        let request_id =
          match Json.find "id" json with
          | Some (Json.Number text) -> int_of_string_opt text
          | _ -> None
        in
        with_inbox_lock (fun () -> current_request_id := request_id);
        (try handle json
         with exn ->
           let id =
             match Json.find "id" json with
             | Some value -> value
             | None -> Json.Null
           in
           reply_error id (Printexc.to_string exn));
        with_inbox_lock (fun () ->
            current_request_id := None;
            match request_id with
            | Some id ->
                cancelled_ids :=
                  List.filter (fun other -> other <> id) !cancelled_ids
            | None -> ());
        loop ()
  in
  loop ()

(* ---------- TUI plugin ---------- *)

type tui_command = {
  key : string;
  id : string option;
  title : string option;
  description : string option;
  slash_name : string option;
  slash_arguments : bool;
  (* generic prompt-prefix intercept: a composer paste/submit
     whose trimmed text starts with this prefix dispatches
     this command with the text instead of sending it to the
     model (e.g. cxu share strings) *)
  prompt_prefix : string option;
  run : string option -> (string list, string) result;
  (* returns toast messages *)
  run_theme : string option -> Json.t option;
  run_mode : string option -> string option;
  (* optional frontend mode request for dispatch_result:
     "mini" | "muse" | "opencode" -- host switches frontend
     on the same session, context preserved *)
  (* optional theme request for dispatch_result: either
     {"name": <theme name>, "document": <v1 theme JSON>} to
     register+apply, or {"restore": true} to return to the
     theme active before the plugin applied one *)
  context_menu : string option;
  (* optional tab context-menu entry title: the host appends it
     to the session tab right-click menu and dispatches this
     command with the tab session id as input *)
  run_permission : string option -> string option;
  run_model : string option -> string option;
  run_compaction_model : string option -> string option;
  run_call_limit : string option -> string option;
  (* optional per-session call-limit request for
     dispatch_result: "<n>" enables the cxu save dialogue
     call limit at n for the dispatching session, "off"
     disables it. Host memory only, never persisted. *)
  run_rotate_upstream : string option -> string option;
  run_priten_auto : string option -> string option;
  (* optional priten auto-follow-up request for
     dispatch_result: a JSON string {"action":"on",
     "provider":..,"model":..,"interval":n,
     "maxConsecutive":n} | {"action":"off"} |
     {"action":"config","interval":n,"maxConsecutive":n}
     for the dispatching session. Host memory only, default
     off, never persisted. *)
  (* optional rotate switch for dispatch_result: "on"
     rotates the upstream session id after a limit
     compaction (UI session unchanged), "off" compacts in
     place under the same upstream id. Default off. *)
  (* optional per-session compaction-model override request
     for dispatch_result: "providerID/modelID" sets the cheap
     summary model for the dispatching session only (cxu save
     mode), "off" clears it. Host keeps it in memory keyed by
     session id -- never persisted, chat model untouched. *)
  (* optional model-switch request for dispatch_result:
     "providerID/modelID" -- host switches the live session
     model immediately (same selection path as the model
     dialog), so a plugin panel that sets the config model
     does not leave the running TUI on the old model *)
  (* optional permission-mode request for dispatch_result:
     "prompt" (ask per action) | "autoaccept" (full access:
     non-required asks auto-approved once; explicit denies
     and required requests still prompt) -- host applies it
     to the live session immediately *)
  run_layout : string option -> Json.t option;
  (* optional layout request for dispatch_result:
     {"split": "left"|"right"|"up"|"down"} opens a second
     session pane, {"split": "close"} closes it,
     {"split": "focus"} swaps pane focus;
     {"frontend": {...}} is a layout descriptor carried with
     a run_mode frontend switch (header/prefixes/composer/
     footer templates rendered by the host) *)
}

(* Coordinator session of the dispatch currently running
   (host sends sessionID in the dispatch frame; "" when the
   host did not). Session-scoped plugins bind/filter by it. *)
let dispatch_session_id = ref ""

let current_session_id () = !dispatch_session_id

(* dispatch_result openSession: host switches to that session
   (main TUI waterfall) after the command returns *)
let open_session_request : string option ref = ref None
let open_session session_id = open_session_request := Some session_id

let default_tui_command ~key =
  {
    key;
    id = None;
    title = None;
    description = None;
    slash_name = None;
    slash_arguments = false;
    prompt_prefix = None;
    run = (fun _ -> Ok []);
    run_theme = (fun _ -> None);
    run_permission = (fun _ -> None);
    run_model = (fun _ -> None);
    run_compaction_model = (fun _ -> None);
    run_call_limit = (fun _ -> None);
    run_rotate_upstream = (fun _ -> None);
    run_priten_auto = (fun _ -> None);
    context_menu = None;
    run_layout = (fun _ -> None);
    run_mode = (fun _ -> None);
  }

(* ---------- TUI dialog helpers (ui.dialog) ----------
   A native TUI plugin command may open real in-TUI dialogs
   while it runs: emit a {"type":"dialog",...} line, the host
   presents select/prompt/confirm/alert over the session and
   answers {"type":"dialog_result","seq":n,"value":...}.
   Esc/cancel answers null. This is the panel surface: one
   slash command drives a whole form/menu flow inside the TUI,
   no exit/re-enter, no help-text-only commands. *)
let dialog_seq = ref 0

(* dialog_emit runs on the panel thread and on
   dialog_loading work threads: an unguarded incr+read let
   two dialogs share one seq, and each answer then matched
   both awaits *)
let dialog_seq_mutex = Mutex.create ()

let dialog_emit fields =
  Mutex.lock dialog_seq_mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock dialog_seq_mutex)
    (fun () ->
      incr dialog_seq;
      let seq = !dialog_seq in
      emit
        (Json.Object
           (("type", Json.String "dialog")
            :: ("seq", Json.Number (string_of_int seq))
            :: fields));
      seq)

(* Await the answer to exactly this dialog: a stale
   dialog_result (a queued ui.dialog.show answered after
   the panel moved on, a setup dialog answered while a
   panel dispatch started) carries another seq and must
   never answer the dialog now open. *)
let dialog_await seq =
  let is_answer json =
    string_field "type" json = Some "dialog_result"
    &&
    match Json.find "seq" json with
    | Some (Json.Number n) -> int_of_string_opt n = Some seq
    | _ -> false
  in
  if !reader_started then
    (* Reader thread owns stdin: reverse-RPC replies and
       host requests stay queued for their own consumers
       instead of being read and discarded here. *)
    match take_matching is_answer with
    | Some json ->
        Option.value (Json.find "value" json) ~default:Json.Null
    | None -> Json.Null
  else
    let rec await () =
      match input_line stdin with
      | exception End_of_file -> Json.Null
      | line -> (
          match Json.parse line with
          | Ok json when is_answer json ->
              Option.value (Json.find "value" json) ~default:Json.Null
          | Ok json
            when string_field "type" json = Some "dialog_result" ->
              (* stale answer for another dialog: drop it *)
              await ()
          | Ok json ->
              Queue.push json stashed;
              await ()
          | Error _ -> await ())
    in
    await ()

let dialog_request fields =
  let seq = dialog_emit fields in
  dialog_await seq

(* Async panel work (user order 2026-12-25: every panel
   async): run [work] on a background thread while a loading
   dialog is presented, so the host TUI keeps drawing and
   answering keys instead of freezing on the plugin pipe for
   the whole slow operation (git/fetch/scan). Completion
   emits dialog_clear with this dialog's seq (the host only
   clears that seq, a late clear never closes a later
   dialog); Esc/Enter on the loading dialog cancels the
   wait and returns None -- the work thread may still finish
   in the background, its result is discarded. Work that
   settles inside the grace window never flashes a dialog,
   so fast local operations keep their old instant feel.
   Exceptions from [work] re-raise here, in-panel. *)
let dialog_loading ~title ?message ?(grace_ms = 80) work =
  let outcome = ref None in
  let cancelled = ref false in
  let _thread =
    Thread.create
      (fun () ->
        let result =
          try Ok (work ()) with exn -> Error exn
        in
        outcome := Some result)
      ()
  in
  (* grace window: poll briefly before presenting *)
  let deadline = Unix.gettimeofday () +. (float_of_int grace_ms /. 1000.0) in
  let rec grace () =
    match !outcome with
    | Some _ -> ()
    | None ->
        if Unix.gettimeofday () < deadline then begin
          Thread.delay 0.005;
          grace ()
        end
  in
  grace ();
  match !outcome with
  | Some (Ok value) -> Some value
  | Some (Error exn) -> raise exn
  | None ->
      let seq =
        dialog_emit
          [
            ("kind", Json.String "alert");
            ("title", Json.String title);
            ( "message",
              Json.String
                (Option.value message
                   ~default:"Loading…\nEsc to cancel") );
          ]
      in
      (* watcher: clear exactly this dialog when work settles *)
      let _watcher =
        Thread.create
          (fun () ->
            let rec poll () =
              match !outcome with
              | Some _ ->
                  if not !cancelled then
                    emit
                      (Json.Object
                         [
                           ("type", Json.String "dialog_clear");
                           ( "seq",
                             Json.Number (string_of_int seq) );
                         ])
              | None ->
                  if not !cancelled then begin
                    (* 5ms: the clear latency after work settles
                       is panel-open latency *)
                    Thread.delay 0.005;
                    poll ()
                  end
            in
            poll ())
          ()
      in
      ignore (dialog_await seq);
      (match !outcome with
       | Some (Ok value) -> Some value
       | Some (Error exn) -> raise exn
       | None ->
           cancelled := true;
           None)

type dialog_option = {
  title : string;
  description : string option;
  category : string option;
  disabled : bool;
}

let dialog_option ?description ?category ?(disabled = false) title =
  { title; description; category; disabled }

(* Returns (selected index, filter text): the filter the user
   typed comes back so a toggle/reopen loop can keep the
   search and the selection (dialog_select_full); the plain
   dialog_select drops it. [filter] presets the search box,
   [current] the initially selected option index. *)
let dialog_select_full ~title ?placeholder ?current ?filter options =
  let fields =
    [
      ("kind", Json.String "select");
      ("title", Json.String title);
      ( "options",
        Json.Array
          (List.map
             (fun (o : dialog_option) ->
               Json.Object
                 (("title", Json.String o.title)
                  :: (match o.description with
                      | Some d -> [ ("description", Json.String d) ]
                      | None -> [])
                  @ (match o.category with
                     | Some c -> [ ("category", Json.String c) ]
                     | None -> [])
                  @
                  if o.disabled then [ ("disabled", Json.Bool true) ]
                  else []))
             options) );
    ]
    @ (match placeholder with
       | Some p -> [ ("placeholder", Json.String p) ]
       | None -> [])
    @ (match current with
       | Some i -> [ ("currentIndex", Json.Number (string_of_int i)) ]
       | None -> [])
    @ (match filter with
       | Some text -> [ ("filter", Json.String text) ]
       | None -> [])
    @ [ ("returnFilter", Json.Bool true) ]
  in
  match dialog_request fields with
  | Json.Number n -> (int_of_string_opt n, Option.value filter ~default:"")
  | Json.Object fields ->
      ( (match List.assoc_opt "index" fields with
         | Some (Json.Number n) -> int_of_string_opt n
         | _ -> None),
        Option.value (string_field "filter" (Json.Object fields))
          ~default:"" )
  | _ -> (None, Option.value filter ~default:"")

(* Returns selected index, None on esc/cancel. *)
let dialog_select ~title ?placeholder ?current ?filter options =
  fst (dialog_select_full ~title ?placeholder ?current ?filter options)

(* Keyed select (generic panel interface, user 2026-12-28
   agy swarm board): footer actions with key binds
   (tab/space/p/f/z style) on top of dialog_select. The
   host already presents DialogSelect actions and round-
   trips a bound key as {type:dialog_action,seq,index,
   selected}; the native SDK never exposed it, so a bound
   key reached nobody. An action answers the round-trip,
   clears exactly this dialog, and returns to the caller,
   whose loop reopens with fresh rows/state (the presented
   rows are immutable, so staying open could never redraw
   a follow/filter/zoom change). [watch] is polled on a
   side thread while the dialog is open; when it turns
   true the dialog clears itself and returns `Refresh --
   the live-follow path (new board posts redraw without a
   keypress). Plugins inherit this interface; no plugin
   invents its own key channel. *)
type dialog_action_spec = { bind : string; title : string }

let dialog_select_actions ~title ?placeholder ?current ?filter
    ?size ?watch ~actions options =
  let fields =
    [
      ("kind", Json.String "select");
      ("title", Json.String title);
      ( "options",
        Json.Array
          (List.map
             (fun (o : dialog_option) ->
               Json.Object
                 (("title", Json.String o.title)
                  :: (match o.description with
                      | Some d -> [ ("description", Json.String d) ]
                      | None -> [])
                  @ (match o.category with
                     | Some c -> [ ("category", Json.String c) ]
                     | None -> [])
                  @
                  if o.disabled then [ ("disabled", Json.Bool true) ]
                  else []))
             options) );
      ( "actions",
        Json.Array
          (List.map
             (fun (a : dialog_action_spec) ->
               Json.Object
                 [
                   ("bind", Json.String a.bind);
                   ("title", Json.String a.title);
                   ("selection", Json.String "none");
                 ])
             actions) );
      ("returnFilter", Json.Bool true);
    ]
    @ (match placeholder with
       | Some p -> [ ("placeholder", Json.String p) ]
       | None -> [])
    @ (match current with
       | Some i -> [ ("currentIndex", Json.Number (string_of_int i)) ]
       | None -> [])
    @ (match filter with
       | Some text -> [ ("filter", Json.String text) ]
       | None -> [])
    @ (match size with
       | Some size -> [ ("size", Json.String size) ]
       | None -> [])
  in
  let seq = dialog_emit fields in
  let settled = ref false in
  (match watch with
   | None -> ()
   | Some watch ->
       ignore
         (Thread.create
            (fun () ->
              let rec poll () =
                if not !settled then begin
                  Thread.delay 0.25;
                  if (not !settled) && (try watch () with _ -> false)
                  then
                    emit
                      (Json.Object
                         [
                           ("type", Json.String "dialog_clear");
                           ( "seq",
                             Json.Number (string_of_int seq) );
                         ])
                  else poll ()
                end
              in
              poll ())
            ()));
  let is_mine kind json =
    string_field "type" json = Some kind
    &&
    match Json.find "seq" json with
    | Some (Json.Number n) -> int_of_string_opt n = Some seq
    | _ -> false
  in
  let await () =
    let next =
      if !reader_started then
        take_matching (fun json ->
            is_mine "dialog_result" json
            || is_mine "dialog_action" json)
      else
        (* pre-serve direct reads (frontend modes): same
           demux by hand, foreign frames stay stashed *)
        let rec read () =
          match input_line stdin with
          | exception End_of_file -> None
          | line -> (
              match Json.parse line with
              | Ok json
                when is_mine "dialog_result" json
                     || is_mine "dialog_action" json ->
                  Some json
              | Ok json ->
                  Queue.push json stashed;
                  read ()
              | Error _ -> read ())
        in
        read ()
    in
    match next with
    | None ->
        settled := true;
        `Cancelled ""
    | Some json when is_mine "dialog_action" json ->
        let index =
          match Json.find "index" json with
          | Some (Json.Number n) ->
              Option.value (int_of_string_opt n) ~default:(-1)
          | _ -> -1
        in
        let selected =
          match Json.find "selected" json with
          | Some (Json.Number n) -> int_of_string_opt n
          | _ -> None
        in
        (* settle the host round-trip, then clear exactly
           this dialog; the host answers dialog_result null
           for the clear, consumed here so it never leaks
           into the caller's next dialog *)
        (* direct fd write for both lines: channel emits
           left the clear buffered behind the round-trip
           result (mock host never saw it, panel hung) *)
        let payload =
          Json.to_string
            (Json.Object
               [
                 ("type", Json.String "dialog_action_result");
                 ("seq", Json.Number (string_of_int seq));
               ])
          ^ "\n"
          ^ Json.to_string
              (Json.Object
                 [
                   ("type", Json.String "dialog_clear");
                   ("seq", Json.Number (string_of_int seq));
                 ])
          ^ "\n"
        in
        Mutex.lock emit_mutex;
        (try
           flush stdout;
           let bytes = Bytes.of_string payload in
           let rec write_all offset =
             if offset < Bytes.length bytes then
               let written =
                 Unix.write Unix.stdout bytes offset
                   (Bytes.length bytes - offset)
               in
               write_all (offset + written)
           in
           write_all 0
         with exn ->
           Mutex.unlock emit_mutex;
           raise exn);
        Mutex.unlock emit_mutex;
        settled := true;
        ignore (dialog_await seq);
        `Action (index, selected)
    | Some json -> (
        settled := true;
        match Option.value (Json.find "value" json) ~default:Json.Null with
        | Json.Object fields -> (
            let filter_text =
              Option.value
                (string_field "filter" (Json.Object fields))
                ~default:""
            in
            match List.assoc_opt "index" fields with
            | Some (Json.Number n) -> (
                match int_of_string_opt n with
                | Some index -> `Selected (index, filter_text)
                | None -> `Cancelled filter_text)
            | _ ->
                (* esc/cancel answers {index:null,filter}; a
                   watch clear answers a bare null below --
                   never conflate them or esc would reopen *)
                `Cancelled filter_text)
        | Json.Number n -> (
            match int_of_string_opt n with
            | Some index -> `Selected (index, "")
            | None -> `Cancelled "")
        | _ -> if watch <> None then `Refresh else `Cancelled "")
  in
  await ()

(* Returns entered text, None on esc/cancel. *)
let dialog_prompt ~title ?description ?placeholder ?value
    ?(secret = false) ?(multiline = false) () =
  let fields =
    [ ("kind", Json.String "prompt"); ("title", Json.String title) ]
    @ (match description with
       | Some d -> [ ("description", Json.String d) ]
       | None -> [])
    @ (match placeholder with
       | Some p -> [ ("placeholder", Json.String p) ]
       | None -> [])
    @ (if secret then [ ("secret", Json.Bool true) ] else [])
    @ (if multiline then [ ("multiline", Json.Bool true) ]
       else [])
    @
    match value with
    | Some v -> [ ("value", Json.String v) ]
    | None -> []
  in
  match dialog_request fields with
  | Json.String s -> Some s
  | _ -> None

(* Confirm defaults to Cancel (danger): Enter must never
   destroy by reflex. Pass ~danger:false only for a benign
   proceed/cancel choice where Confirm is the safe default. *)
let dialog_confirm ~title ?message ?confirm_label ?cancel_label
    ?(danger = true) () =
  let fields =
    [
      ("kind", Json.String "confirm");
      ("title", Json.String title);
      ("danger", Json.Bool danger);
    ]
    @ (match message with
       | Some m -> [ ("message", Json.String m) ]
       | None -> [])
    @ (match confirm_label with
       | Some l -> [ ("confirmLabel", Json.String l) ]
       | None -> [])
    @
    match cancel_label with
    | Some l -> [ ("cancelLabel", Json.String l) ]
    | None -> []
  in
  match dialog_request fields with Json.Bool b -> b | _ -> false

let dialog_alert ~title ?message () =
  let fields =
    [ ("kind", Json.String "alert"); ("title", Json.String title) ]
    @
    match message with
    | Some m -> [ ("message", Json.String m) ]
    | None -> []
  in
  ignore (dialog_request fields)

(* Fire-and-forget success/info toast: shown by the host
   when the command settles, instead of a blocking alert
   for a short success message. *)
let dialog_toast ?title ?(variant = "success") message =
  emit
    (Json.Object
       ([
          ("type", Json.String "toast");
          ("message", Json.String message);
          ("variant", Json.String variant);
        ]
        @
        match title with
        | Some title -> [ ("title", Json.String title) ]
        | None -> []))

type tui_plugin = {
  id : string;
  commands : tui_command list;
  toasts : string list;
  slots : string list;
  slot_texts : (string * string * string) list;
  on_cleanup : unit -> unit;
}

(* Live slot texts / command descriptions: a plugin whose
   language (or other state) changes at runtime registers
   providers; serve_tui re-reads them on every dispatch and
   slot render instead of freezing the values captured at
   startup (lang switch updating the sidebar/slash menu). *)
let slot_texts_provider :
    (unit -> (string * string * string) list) option ref =
  ref None

let set_slot_texts_provider provider =
  slot_texts_provider := Some provider

let commands_provider : (unit -> tui_command list) option ref =
  ref None

let set_commands_provider provider =
  commands_provider := Some provider

(* Indicator meaning interface (user 2026-12-28 /icon-mean):
   a plugin that puts an icon on the composer info bar
   (prompt.footer.indicator slot) inherits this interface and
   registers what each icon means; the host aggregates core +
   plugin entries into the /icon-mean legend. Entries publish
   as JSON on the meta slot alongside the footer claim, so
   state stays live with the same poll. Undeclared footer
   icons are marked undeclared in the legend. *)
type indicator_meta = {
  icon : string;
  name : string;
  meaning : string;
  command : string;
  state : string;
}

let indicator_meta_provider : (unit -> indicator_meta list) option ref =
  ref None

let set_indicator_meta_provider provider =
  indicator_meta_provider := Some provider

let indicator_meta_slot_texts () =
  match !indicator_meta_provider with
  | None -> []
  | Some provider -> (
      try
        match provider () with
        | [] -> []
        | entries ->
            [
              ( "append",
                "prompt.footer.indicator.meta",
                Json.to_string
                  (Json.Array
                     (List.map
                        (fun e ->
                          Json.Object
                            [
                              ("icon", Json.String e.icon);
                              ("name", Json.String e.name);
                              ("meaning", Json.String e.meaning);
                              ("command", Json.String e.command);
                              ("state", Json.String e.state);
                            ])
                        entries)) );
            ]
      with _ -> [])

let current_slot_texts (plugin : tui_plugin) =
  (match !slot_texts_provider with
   | Some provider -> (try provider () with _ -> plugin.slot_texts)
   | None -> plugin.slot_texts)
  @ indicator_meta_slot_texts ()

let current_commands (plugin : tui_plugin) =
  match !commands_provider with
  | Some provider -> (try provider () with _ -> plugin.commands)
  | None -> plugin.commands

let command_json (command : tui_command) =
  Json.Object
    ([
       ("key", Json.String command.key);
       ( "id",
         match command.id with
         | Some id -> Json.String id
         | None -> Json.Null );
       ( "title",
         match command.title with
         | Some title -> Json.String title
         | None -> Json.Null );
       ( "description",
         match command.description with
         | Some description -> Json.String description
         | None -> Json.Null );
     ]
    @ (match command.slash_name with
       | Some slash -> [ ("slash", Json.String slash) ]
       | None -> [])
    @ (if command.slash_arguments then
         [ ("arguments", Json.Bool true) ]
       else [])
    @ (match command.prompt_prefix with
       | Some prefix -> [ ("promptPrefix", Json.String prefix) ]
       | None -> [])
    @
    match command.context_menu with
    | Some title -> [ ("contextMenu", Json.String title) ]
    | None -> [])

(* Host reqId correlation: echo the request's reqId on its
   result so the host can drop a late reply to a timed-out
   request instead of accepting it as the next request's
   same-type result. *)
let req_id_fields json =
  match json with
  | Json.Object fields -> (
      match List.assoc_opt "reqId" fields with
      | Some value -> [ ("reqId", value) ]
      | None -> [])
  | _ -> []

let serve_tui (plugin : tui_plugin) =
  emit
    (Json.Object
       [
         ("type", Json.String "ready");
         ("id", Json.String plugin.id);
         ( "commands",
           Json.Array
             (List.map command_json (current_commands plugin)) );
         ("bindings", Json.Array []);
         ("modes", Json.Array []);
         ( "toasts",
           Json.Array
             (List.map
                (fun message ->
                  Json.Object [ ("message", Json.String message) ])
                plugin.toasts) );
         ("slots", Json.Array (List.map (fun s -> Json.String s) plugin.slots));
         ( "slotTexts",
           Json.Array
             (List.map
                (fun (placement, path, text) ->
                  Json.Object
                    [
                      ("placement", Json.String placement);
                      ("path", Json.String path);
                      ("text", Json.String text);
                    ])
                (current_slot_texts plugin)) );
         ("pages", Json.Array []);
       ]);
  let slot_texts_json () =
    Json.Array
      (List.map
         (fun (placement, path, text) ->
           Json.Object
             [
               ("placement", Json.String placement);
               ("path", Json.String path);
               ("text", Json.String text);
             ])
         (current_slot_texts plugin))
  in
  let commands_json () =
    Json.Array (List.map command_json (current_commands plugin))
  in
  start_reader ();
  let rec loop () =
    (* Drop stale dialog answers (queued ui.dialog.show
       answered after the panel moved on): seq-matched
       dialog_await never consumes another dialog's answer,
       so without pruning they accumulate in [pending]
       forever and every take_matching scans past them.
       Only seq < latest emitted: the latest may still be
       awaited by the running command. *)
    with_inbox_lock (fun () ->
        pending :=
          List.filter
            (fun json ->
              not
                (string_field "type" json = Some "dialog_result"
                &&
                match Json.find "seq" json with
                | Some (Json.Number n) -> (
                    match int_of_string_opt n with
                    | Some seq -> seq < !dialog_seq
                    | None -> true)
                | _ -> true))
            !pending);
    match
      take_matching (fun json ->
          match string_field "type" json with
          | Some "dialog_result" -> false
          | Some _ -> true
          | None -> false)
    with
    | None -> ()
    | Some json -> (
            match string_field "type" json with
            | Some "dispatch" ->
                (* Only a request raised by this command may ride
                   its dispatch_result; drop any stale one left by
                   setup/slot rendering. *)
                open_session_request := None;
                let id =
                  Option.value (string_field "id" json) ~default:""
                in
                let input = string_field "input" json in
                dispatch_session_id :=
                  Option.value (string_field "sessionID" json)
                    ~default:"";
                let command =
                  List.find_opt
                    (fun (c : tui_command) ->
                      c.key = id || c.id = Some id || c.slash_name = Some id)
                    plugin.commands
                in
                (match command with
                 | None ->
                     emit
                       (Json.Object
                          ([
                            ("type", Json.String "dispatch_result");
                            ( "error",
                              Json.String ("Unknown command: " ^ id) );
                            ("toasts", Json.Array []);
                            ("slotTexts", slot_texts_json ());
                            ("commands", commands_json ());
                          ]
                          @ (match !open_session_request with
                             | Some id ->
                                 open_session_request := None;
                                 [ ("openSession", Json.String id) ]
                             | None -> [])
                          @ req_id_fields json))
                 | Some command -> (
                     match
                       (let beating = ref true in
                        let _thread =
                          Thread.create
                            (fun () ->
                              while !beating do
                                Thread.delay 30.0;
                                if !beating then
                                  try
                                    emit
                                      (Json.Object
                                         [
                                           ( "type",
                                             Json.String
                                               "heartbeat" );
                                         ])
                                  with _ -> ()
                              done)
                            ()
                        in
                        let result =
                          try command.run input
                          with exn ->
                            Error
                              ("plugin command failed: "
                               ^ Printexc.to_string exn)
                        in
                        beating := false;
                        result)
                     with
                     | Ok toasts ->
                         emit
                           (Json.Object
                              ([
                                ("type", Json.String "dispatch_result");
                                ( "toasts",
                                  Json.Array
                                    (List.map
                                       (fun message ->
                                         Json.Object
                                           [
                                             ( "message",
                                               Json.String message );
                                           ])
                                       toasts) );
                                ("slotTexts", slot_texts_json ());
                            ("commands", commands_json ());
                              ]
                              @ (match (try command.run_theme input with _ -> None) with
                                 | Some theme -> [ ("theme", theme) ]
                                 | None -> [])
                              @
(match (try command.run_layout input with _ -> None) with
                               | Some layout -> [ ("layout", layout) ]
                               | None -> [])
                              @
                              (match (try command.run_mode input with _ -> None) with
                               | Some mode -> [ ("mode", Json.String mode) ]
                               | None -> [])
                              @
                              (match (try command.run_permission input with _ -> None) with
                               | Some permission ->
                                   [ ("permission", Json.String permission) ]
                               | None -> [])
                              @
                              (match (try command.run_model input with _ -> None) with
                               | Some model ->
                                   [ ("model", Json.String model) ]
                               | None -> [])
                              @
                              (match
                                 (try command.run_compaction_model input
                                  with _ -> None)
                               with
                               | Some model ->
                                   [ ("compactionModel", Json.String model) ]
                               | None -> [])
                              @
                              (match
                                 (try command.run_call_limit input
                                  with _ -> None)
                               with
                               | Some limit ->
                                   [ ("callLimit", Json.String limit) ]
                               | None -> [])
                              @
                              (match
                                 (try command.run_rotate_upstream input
                                  with _ -> None)
                               with
                               | Some rotate ->
                                   [ ("rotateUpstream", Json.String rotate) ]
                               | None -> [])
                              @
                              (match
                                 (try command.run_priten_auto input
                                  with _ -> None)
                               with
                               | Some request ->
                                   [ ("pritenAuto", Json.String request) ]
                               | None -> [])
                              @
                              (match !open_session_request with
                               | Some id ->
                                   open_session_request := None;
                                   [ ("openSession", Json.String id) ]
                               | None -> [])
                              @ req_id_fields json))
                     | Error message ->
                         emit
                           (Json.Object
                              ([
                                ("type", Json.String "dispatch_result");
                                ("error", Json.String message);
                                ("toasts", Json.Array []);
                                ("slotTexts", slot_texts_json ());
                            ("commands", commands_json ());
                              ]
                              @ (match !open_session_request with
                                 | Some id ->
                                     open_session_request := None;
                                     [ ("openSession", Json.String id) ]
                                 | None -> [])
                              @ req_id_fields json))));
                loop ()
            | Some "slot_render" ->
                (match json with
                 | Json.Object fields -> (
                     match List.assoc_opt "input" fields with
                     | Some (Json.Object input) ->
                         dispatch_session_id :=
                           Option.value
                             (string_field "sessionID"
                                (Json.Object input))
                             ~default:!dispatch_session_id
                     | _ -> ())
                 | _ -> ());
                emit
                  (Json.Object
                     ([
                        ("type", Json.String "slot_render_result");
                        ("slotTexts", slot_texts_json ());
                        ("commands", commands_json ());
                      ]
                     @ req_id_fields json));
                (* slot rendering cannot switch sessions *)
                open_session_request := None;
                loop ()
            | Some "cleanup" ->
                (* a raising cleanup must still answer: the host
                   deactivate waits on cleanup_result, then on
                   waitpid -- no reply wedged toggle-off *)
                (try plugin.on_cleanup () with _ -> ());
                emit
                  (Json.Object
                     ([ ("type", Json.String "cleanup_result") ]
                     @ req_id_fields json))
            | _ -> loop ())
  in
  loop ()

(* ---------- plugin frontend renderer ----------
   A plugin may ship its own frontend renderer executable
   (conventionally [frontend] beside its [tui] part). The host
   spawns it when the plugin's mode is entered and speaks NDJSON:
   renderer -> {"type":"hello","name":...,"exitSlashes":[...],
   "keys":[...]} once, then host -> {"type":"frame", ...state
   snapshot...} / {"type":"key","key":...} and renderer ->
   frame_result / key_result. The renderer owns ALL layout:
   header, transcript cells, composer, footer/status, working
   animation, its keymap state (expand/collapse panels etc.).
   The host owns the session engine, input editing and the tty,
   and only paints the lines the renderer returns. This is a
   real plugin TUI, not a host-rendered descriptor/theme. *)

let frontend_renderer_path () =
  (* Win32 packages ship [frontend.exe] beside [tui.exe];
     Windows only launches executables with their extension *)
  Filename.concat
    (Filename.dirname Sys.executable_name)
    (if Sys.os_type = "Win32" then "frontend.exe" else "frontend")

let frontend_layout_json () =
  Json.Object
    [ ("frontendRenderer", Json.String (frontend_renderer_path ())) ]

(* text helpers for renderer authors: display width (CJK wide =
   2, combining/ANSI ignored), wrap, pad, truncate *)
let fe_strip_ansi text =
  let buf = Buffer.create (String.length text) in
  let i = ref 0 in
  while !i < String.length text do
    if text.[!i] = '\027' && !i + 1 < String.length text
       && text.[!i + 1] = '['
    then begin
      i := !i + 2;
      while !i < String.length text
            && not (text.[!i] >= '@' && text.[!i] <= '~')
      do incr i done;
      if !i < String.length text then incr i
    end
    else begin Buffer.add_char buf text.[!i]; incr i end
  done;
  Buffer.contents buf

let fe_codepoints text =
  let rec go i acc =
    if i >= String.length text then List.rev acc
    else
      let c = Char.code text.[i] in
      let len =
        if c < 0x80 then 1 else if c < 0xE0 then 2
        else if c < 0xF0 then 3 else 4
      in
      let len = min len (String.length text - i) in
      let cp =
        if len = 1 then c
        else if len = 2 then ((c land 0x1F) lsl 6) lor (Char.code text.[i+1] land 0x3F)
        else if len = 3 then ((c land 0x0F) lsl 12) lor ((Char.code text.[i+1] land 0x3F) lsl 6) lor (Char.code text.[i+2] land 0x3F)
        else ((c land 0x07) lsl 18) lor ((Char.code text.[i+1] land 0x3F) lsl 12) lor ((Char.code text.[i+2] land 0x3F) lsl 6) lor (Char.code text.[i+3] land 0x3F)
      in
      go (i + len) ((cp, String.sub text i len) :: acc)
  in
  go 0 []

let fe_cp_width cp =
  if cp < 0x20 || (cp >= 0x7F && cp < 0xA0) then 0
  else if (cp >= 0x1100 && cp <= 0x115F) || (cp >= 0x2E80 && cp <= 0xA4CF)
          || (cp >= 0xAC00 && cp <= 0xD7A3) || (cp >= 0xF900 && cp <= 0xFAFF)
          || (cp >= 0xFE30 && cp <= 0xFE6F) || (cp >= 0xFF00 && cp <= 0xFF60)
          || (cp >= 0x20000 && cp <= 0x3FFFD)
  then 2
  else 1

let fe_width text =
  fe_strip_ansi text |> fe_codepoints
  |> List.fold_left (fun acc (cp, _) -> acc + fe_cp_width cp) 0

let fe_pad width text =
  let w = fe_width text in
  if w >= width then text else text ^ String.make (width - w) ' '

let fe_truncate width text =
  if fe_width text <= width then text
  else begin
    let buf = Buffer.create (String.length text) in
    let used = ref 0 in
    List.iter
      (fun (cp, ch) ->
        let cw = fe_cp_width cp in
        if !used + cw <= max 0 (width - 1) then begin
          Buffer.add_string buf ch; used := !used + cw
        end)
      (fe_codepoints (fe_strip_ansi text));
    Buffer.contents buf ^ "…"
  end

let fe_wrap width text =
  (* word wrap one logical line; long words hard-split *)
  if width <= 0 then [ text ]
  else if text = "" then [ "" ]
  else begin
    let words = String.split_on_char ' ' text in
    let lines = ref [] and cur = ref "" in
    let push () = lines := !cur :: !lines; cur := "" in
    let add_word word =
      if fe_width word > width then begin
        if !cur <> "" then push ();
        let chunk = ref "" and used = ref 0 in
        List.iter
          (fun (cp, ch) ->
            let cw = fe_cp_width cp in
            if !used + cw > width && !chunk <> "" then begin
              lines := !chunk :: !lines; chunk := ""; used := 0
            end;
            chunk := !chunk ^ ch; used := !used + cw)
          (fe_codepoints word);
        cur := !chunk
      end
      else if !cur = "" then cur := word
      else if fe_width !cur + 1 + fe_width word <= width then
        cur := !cur ^ " " ^ word
      else begin push (); cur := word end
    in
    List.iter add_word words;
    if !cur <> "" || !lines = [] then push ();
    List.rev !lines
  end

let fe_style ~fg ?(bold = false) ?(dim = false) text =
  if Sys.getenv_opt "NO_COLOR" <> None then text
  else
    "\027[" ^ (if bold then "1;" else "") ^ (if dim then "2;" else "")
    ^ "38;2;" ^ fg ^ "m" ^ text ^ "\027[0m"

(* A renderer may ask the host for one generic action with the
   frame it just painted (currently "load-older-history": the
   next frame snapshot then carries [olderEntries], the chunk of
   transcript entries immediately before the loaded window, and
   [hasOlderHistory] whether more remain; the snapshot always
   carries [hasOlderHistory]). Set during [render]; cleared by
   [serve_frontend] after emitting. *)
let fe_frame_action : string option ref = ref None

type frontend_frame = {
  settled : string list; (* newly settled scrollback lines *)
  live : string list;
  footer : string list;
  cursor_row : int; (* within footer *)
  cursor_col : int;
}

(* Frontend capability hooks (generic host protocol): a plugin
   frontend may own more than rendering --
   - [session_id]/[title]: the single global conversation this
     frontend resumes on entry (host creates/resumes it);
   - [on_context]: per-turn tool injection. Host sends
     {"type":"context","sessionID":...}; plugin answers fields
     {"tools":[{name,description,inputSchema}]} (an optional
     "instruction" string is appended to the system prompt).
     The tools join that session's turns only; calls come back
     as {"type":"tool","name":...,"input":{...},"state":{...}}
     and the plugin answers {"result":text} / {"error":text} /
     {"action":{...}} (a generic host core action to execute,
     whose receipt becomes the tool result);
   - [on_command]: submitted input line. Host sends
     {"type":"command","text":...,"state":{...live snapshot:
     provider/model/variant/agent/directory/sessionID/messages/
     goal/running/thinking/toolsDisplay/models/agents/themes/
     connected...}}; plugin answers {"action":{...}} where
     action.kind is "prompt" (send to model), "exit", "mode"
     (switch frontend, action.mode), "notice" (action.text),
     or "host" (action.op + args: a generic core action the
     host executes -- switch_model/switch_agent/switch_variant/
     switch_dir/reset/compact/goal_submit/rename/undo/redo/
     copy_last/export/timeline/find/usage/list_mcps/
     list_plugins/list_skills/diff/todo/jobs/subagents/
     worktrees/settings/editor/clear_screen/btw). Slash
     parsing, validation, fuzzy matching and all notice text
     are the plugin's; the host only executes core actions.
   - [on_header]: initial system entry text for the frontend
     ({"text":...}, empty for none), given the state snapshot.
   - [on_cleanup]: run when the host closes the renderer
     (mode switch away / exit), e.g. to clear shared state;
   - [blockers]: the renderer draws the question/permission
     blocker footer itself (from the snapshot's
     question/approval fields); without it the host keeps its
     own blocker footer. *)
let serve_frontend ~name ~exit_slashes ~keys ~render ~on_key
    ?(blockers = false) ?session_id ?(global_session = false) ?title
    ?on_context ?on_command ?on_tool ?on_header ?on_cleanup () =  emit
    (Json.Object
       [
         ("type", Json.String "hello");
         ("name", Json.String name);
         ( "exitSlashes",
           Json.Array (List.map (fun s -> Json.String s) exit_slashes) );
         ("keys", Json.Array (List.map (fun s -> Json.String s) keys));
         ("blockers", Json.Bool blockers);
         ( "sessionId",
           match session_id with
           | Some id -> Json.String id
           | None -> Json.Null );
         ("globalSession", Json.Bool global_session);
         ( "title",
           match title with
           | Some title -> Json.String title
           | None -> Json.Null );
       ]);
  let strings lines =
    Json.Array (List.map (fun s -> Json.String s) lines)
  in
  let rec loop () =
    match input_line stdin with
    | exception End_of_file -> ()
    | line -> (
        match Json.parse line with
        | Error _ -> loop ()
        | Ok json -> (
            match string_field "type" json with
            | Some "frame" ->
                fe_frame_action := None;
                let frame = render json in
                let action = !fe_frame_action in
                fe_frame_action := None;
                emit
                  (Json.Object
                     ([
                       ("type", Json.String "frame_result");
                       ("settled", strings frame.settled);
                       ("live", strings frame.live);
                       ("footer", strings frame.footer);
                       ( "cursorRow",
                         Json.Number (string_of_int frame.cursor_row) );
                       ( "cursorCol",
                         Json.Number (string_of_int frame.cursor_col) );
                      ]
                      @ (match action with
                         | Some action -> [ ("action", Json.String action) ]
                         | None -> [])));
                loop ()
            | Some "key" ->
                let key =
                  Option.value (string_field "key" json) ~default:""
                in
                let action = on_key key json in
                emit
                  (Json.Object
                     [
                       ("type", Json.String "key_result");
                       ("action", Json.String action);
                     ]);
                loop ()
            | Some ("context" | "command" | "tool" | "header" as kind) ->
                let handler =
                  match kind with
                  | "context" -> on_context
                  | "command" -> on_command
                  | "tool" -> on_tool
                  | _ -> on_header
                in
                let fields =
                  match handler with
                  | Some handler -> (
                      match handler json with
                      | Json.Object fields -> fields
                      | _ -> [])
                  | None -> (
                      match kind with
                      | "command" ->
                          [ ( "action",
                              Json.Object
                                [ ("kind", Json.String "prompt") ] ) ]
                      | "tool" ->
                          [ ("error", Json.String "unknown tool") ]
                      | _ -> [])
                in
                emit
                  (Json.Object
                     (("type", Json.String (kind ^ "_result")) :: fields));
                loop ()
            | Some "cleanup" ->
                Option.iter (fun cleanup -> cleanup ()) on_cleanup;
                emit (Json.Object [ ("type", Json.String "cleanup_result") ])
            | _ -> loop ()))
  in
  loop ()

(* variant for renderers that draw blocker footers themselves;
   same capability hooks as [serve_frontend] *)
let serve_frontend_blockers ~name ~exit_slashes ~keys ~render ~on_key
    ?session_id ?global_session ?title ?on_context ?on_command ?on_tool
    ?on_header ?on_cleanup () =
  serve_frontend ~name ~exit_slashes ~keys ~render ~on_key ~blockers:true
    ?session_id ?global_session ?title ?on_context ?on_command ?on_tool
    ?on_header ?on_cleanup ()

(* frame-request field accessors for renderer authors *)
let fe_int name json =
  match Json.find name json with
  | Some (Json.Number n) -> int_of_string_opt n |> Option.value ~default:0
  | _ -> 0

let fe_bool name json = Json.find name json = Some (Json.Bool true)

let fe_string name json =
  Option.value (string_field name json) ~default:""

let fe_entries name json =
  match Json.find name json with
  | Some (Json.Array items) ->
      List.filter_map
        (function
          | Json.Object _ as entry ->
              Some (fe_string "kind" entry, fe_string "text" entry)
          | _ -> None)
        items
  | _ -> []

(* entries with structured detail (tool input JSON) *)
let fe_entries_detail name json =
  match Json.find name json with
  | Some (Json.Array items) ->
      List.filter_map
        (function
          | Json.Object _ as entry ->
              Some
                ( fe_string "kind" entry,
                  fe_string "text" entry,
                  fe_string "detail" entry )
          | _ -> None)
        items
  | _ -> []

let fe_strings name json =
  match Json.find name json with
  | Some (Json.Array items) ->
      List.filter_map (function Json.String s -> Some s | _ -> None) items
  | _ -> []

(* ---------- plugin layout frame renderer ----------
   A plugin may own a layout surface inside the host TUI (e.g. a
   split view): the host spawns its [frontend] executable and
   speaks NDJSON -- hello {"name":...,"kind":"layout"}, then
   host -> {"type":"layout", ...snapshot...} (terminal size,
   direction/ratio/scroll, the live pane's already-rendered
   lines at the size the plugin last requested, the other
   pane's raw tail lines/title/status) and renderer ->
   {"type":"layout_result","lines":[...full frame...],
   "mainWidth":n,"mainHeight":n,"otherRect":[x,y,w,h]}.
   Geometry, separators, pane headers, wrapping and tail
   slicing are the plugin's; the host is a generic frame
   client: it renders its own live pane at the requested size,
   paints the returned lines, and routes clicks/keys through
   the generic layout-request hook. A first request carries
   no main lines; the plugin answers the geometry it wants. *)
let serve_layout ~name ~render =
  emit
    (Json.Object
       [
         ("type", Json.String "hello");
         ("name", Json.String name);
         ("kind", Json.String "layout");
         ("exitSlashes", Json.Array []);
         ("keys", Json.Array []);
       ]);
  let rec loop () =
    match input_line stdin with
    | exception End_of_file -> ()
    | line -> (
        match Json.parse line with
        | Error _ -> loop ()
        | Ok json -> (
            match string_field "type" json with
            | Some "layout" ->
                let fields =
                  match render json with
                  | Json.Object fields -> fields
                  | _ -> []
                in
                emit
                  (Json.Object
                     (("type", Json.String "layout_result") :: fields));
                loop ()
            | Some "cleanup" ->
                emit (Json.Object [ ("type", Json.String "cleanup_result") ])
            | _ -> loop ()))
  in
  loop ()

(* ---- plain-language errors for simplified frontends ----
   Every system/provider/tool error is shown as what it is, why,
   and what to do, with the raw error kept after it. Never a bare
   "429". Idempotent: text the host already explained (leading ⚠)
   passes through unchanged. *)
let fe_contains hay needle =
  let n = String.length hay and m = String.length needle in
  if m = 0 then true
  else if m > n then false
  else
    let rec go i =
      if i + m > n then false
      else if String.sub hay i m = needle then true
      else go (i + 1)
    in
    go 0

let fe_retry_hint raw =
  let low = String.lowercase_ascii raw in
  let grab marker =
    let rec find i =
      if i + String.length marker > String.length low then None
      else if String.sub low i (String.length marker) = marker then
        Some (i + String.length marker)
      else find (i + 1)
    in
    match find 0 with
    | None -> None
    | Some start ->
        let rest =
          String.sub raw start (String.length raw - start) |> String.trim
        in
        let rest =
          if String.length rest > 0 && rest.[0] = ':' then
            String.trim (String.sub rest 1 (String.length rest - 1))
          else rest
        in
        let stop =
          let rec go i =
            if i >= String.length rest then i
            else
              match rest.[i] with
              | ',' | '}' | '"' | '\n' -> i
              | _ -> go (i + 1)
          in
          go 0
        in
        let value = String.trim (String.sub rest 0 stop) in
        if value = "" then None else Some value
  in
  match grab "retryafterms" with
  | Some ms -> (
      match int_of_string_opt ms with
      | Some n when n > 0 ->
          let minutes = n / 60000 in
          if minutes >= 1 then
            Some (Printf.sprintf "约 %d 分钟后额度窗口重置" minutes)
          else Some "额度窗口即将重置"
      | _ -> None)
  | None -> (
      match grab "retry-after" with
      | Some v -> Some ("服务端建议 " ^ v ^ " 后重试")
      | None -> None)

let fe_explain_error raw =
  let raw = String.trim raw in
  if raw = "" then ""
  else if fe_contains raw "怎么办：" then raw
  else
    let low = String.lowercase_ascii raw in
    let has s = fe_contains low s in
    let what, why, fix =
      if
        has "freeusagelimit" || has "free usage limit" || has "free-limit"
        || has "free limit"
      then
        ( "免费模型额度用完了（429）",
          "这个出口 IP 的 free 额度窗口耗尽，不是程序坏了",
          match fe_retry_hint raw with
          | Some hint -> hint ^ "；也可以先切换到其他模型继续"
          | None -> "等额度窗口重置，或切换到其他模型继续" )
      else if
        has "429" || has "rate limit" || has "rate_limit"
        || has "too many requests"
      then
        ( "请求太频繁，被服务端限流了（429）",
          "短时间内请求过多，触发了 provider 的速率限制",
          match fe_retry_hint raw with
          | Some hint -> hint ^ "；或切换到其他模型"
          | None -> "稍等一会儿再发，或切换到其他模型" )
      else if
        has "401" || has "unauthorized" || has "invalid api key"
        || has "invalid_api_key" || has "authentication"
      then
        ( "身份验证没通过（401）",
          "这个 provider 的 API key 无效、过期，或还没登录",
          "检查 key 是否正确，或换一个已登录的 provider/模型" )
      else if has "403" || has "forbidden" || has "permission denied" then
        ( "没有权限（403）",
          "当前账号/key 无权访问这个模型或资源",
          "换一个有权限的模型，或检查账号套餐" )
      else if has "404" || has "not found" || has "model_not_found" then
        ( "找不到请求的模型或资源（404）",
          "模型名可能写错，或该模型已下线",
          "用 /models 看可用模型，换一个再试" )
      else if
        has "context"
        && (has "length" || has "window" || has "too long" || has "exceed")
      then
        ( "上下文太长了",
          "对话历史超过了模型的上下文窗口",
          "用 /compact 压缩上下文，或 /new 重新开始" )
      else if
        has "econnrefused" || has "connection refused" || has "err_proxy"
        || has "proxy"
      then
        ( "连不上代理或服务端",
          "代理没开、地址端口不对，或服务端拒绝连接",
          "检查 ALL_PROXY/https_proxy 设置和代理是否在运行；不用代理就清掉这两个变量" )
      else if
        has "etimedout" || has "timed out" || has "timeout" || has "deadline"
      then
        ( "请求超时",
          "网络太慢或服务端长时间没响应",
          "重试一次；反复超时就检查网络/代理，或切换模型" )
      else if
        has "enotfound" || has "dns" || has "name resolution"
        || has "could not resolve"
      then
        ( "域名解析失败",
          "DNS 查不到服务端地址，通常是网络或代理问题",
          "检查网络连接和 DNS；走代理的话确认代理能解析域名（socks5h）" )
      else if
        has "econnreset" || has "connection reset" || has "broken pipe"
        || has "socket hang up"
      then
        ( "连接中途断了",
          "服务端或中间网络把连接关了，回复没传完",
          "直接重试；反复出现检查代理/网络稳定性" )
      else if has "tls" || has "certificate" || has "ssl" || has "handshake"
      then
        ( "TLS 安全连接失败",
          "证书校验或握手出问题，可能是代理拦截或系统时间不对",
          "检查系统时间；走代理时确认代理支持 CONNECT 隧道" )
      else if
        has "500" || has "502" || has "503" || has "504"
        || has "internal server error" || has "bad gateway"
        || has "service unavailable" || has "overloaded"
      then
        ( "服务端自己出故障了（5xx）",
          "provider 服务器错误或过载，不是本地问题",
          "等一会儿重试，或切换到其他模型" )
      else if has "no such file" || has "enoent" then
        ( "文件或目录不存在",
          "路径写错，或文件已被移动/删除",
          "确认路径是否写对" )
      else if
        has "permission" && (has "denied" || has "eacces" || has "eperm")
      then
        ( "本地权限不足",
          "当前用户无权读写这个文件/目录",
          "换一个有权限的目录，或检查文件权限" )
      else if
        has "quota" || has "insufficient" || has "billing" || has "credit"
      then
        ( "额度/余额不足",
          "这个 provider 的配额或余额用完了",
          "充值/等配额重置，或切换到其他模型" )
      else if has "sqrequest" then
        ( "请求通道（sqrequest）出问题",
          "独立请求程序没找到或退出了",
          "确认 sqrequest 和主程序放在同一目录，或设置 OPENCODE_SQREQUEST 指向它" )
      else
        ( "出错了",
          "暂时没归到已知类别，原始错误在下面",
          "可以重试一次；反复出现把原始错误发给开发者看" )
    in
    Printf.sprintf "⚠ %s。%s。怎么办：%s。\n（原始错误：%s）" what why fix
      raw

(* Heuristic for notice/status text: only error-looking notices get
   the plain-language treatment; ordinary notices pass through. *)
let fe_looks_like_error text =
  let low = String.lowercase_ascii text in
  List.exists (fe_contains low)
    [
      "429"; "401"; "403"; "404"; "500"; "502"; "503"; "504"; "error";
      "failed"; "failure"; "exception"; "timeout"; "timed out"; "refused";
      "denied"; "invalid"; "unauthorized"; "forbidden"; "not found";
      "econn"; "enotfound"; "enoent"; "eacces"; "quota"; "overloaded";
      "⚠"; "失败"; "出错"; "错误"; "超时"; "限流"; "额度";
    ]

(* ---- generic snapshot extras: question / goal / agents / approval ----
   The host sends these in every frame (null/[] when absent); older
   hosts omit them and the parsers return None/[]. *)
type fe_option = { label : string; description : string; checked : bool }

type fe_field = {
  key : string;
  label : string;
  description : string;
  type_ : string;
  required : bool;
  custom : bool;
  options : fe_option list;
  answer : string;
}

type fe_question = {
  title : string;
  fields : fe_field list;
  tab : int;
  selected : int;
  editing : bool;
  text : string;
  error : string;
  review : bool;
  single : bool;
}

let fe_question json =
  match Json.find "question" json with
  | Some (Json.Object _ as q) ->
      let fields =
        match Json.find "fields" q with
        | Some (Json.Array items) ->
            List.filter_map
              (function
                | Json.Object _ as field ->
                    let options =
                      match Json.find "options" field with
                      | Some (Json.Array opts) ->
                          List.filter_map
                            (function
                              | Json.Object _ as opt ->
                                  Some
                                    {
                                      label = fe_string "label" opt;
                                      description =
                                        fe_string "description" opt;
                                      checked = fe_bool "checked" opt;
                                    }
                              | _ -> None)
                            opts
                      | _ -> []
                    in
                    Some
                      {
                        key = fe_string "key" field;
                        label = fe_string "label" field;
                        description = fe_string "description" field;
                        type_ = fe_string "type" field;
                        required = fe_bool "required" field;
                        custom = fe_bool "custom" field;
                        options;
                        answer = fe_string "answer" field;
                      }
                | _ -> None)
              items
        | _ -> []
      in
      Some
        {
          title = fe_string "title" q;
          fields;
          tab = fe_int "tab" q;
          selected = fe_int "selected" q;
          editing = fe_bool "editing" q;
          text = fe_string "text" q;
          error = fe_string "error" q;
          review = fe_bool "review" q;
          single = fe_bool "single" q;
        }
  | _ -> None

type fe_goal = {
  objective : string;
  status : string; (* active | paused | complete *)
  reason : string;
  rounds : int;
  max_rounds : int;
}

let fe_goal json =
  match Json.find "goal" json with
  | Some (Json.Object _ as goal) ->
      Some
        {
          objective = fe_string "objective" goal;
          status = fe_string "status" goal;
          reason = fe_string "reason" goal;
          rounds = fe_int "rounds" goal;
          max_rounds = fe_int "maxRounds" goal;
        }
  | _ -> None

type fe_agent = {
  id : string;
  name : string;
  description : string;
  mode : string; (* primary | subagent | all *)
  current : bool;
}

let fe_agents json =
  match Json.find "agents" json with
  | Some (Json.Array items) ->
      List.filter_map
        (function
          | Json.Object _ as agent ->
              Some
                {
                  id = fe_string "id" agent;
                  name = fe_string "name" agent;
                  description = fe_string "description" agent;
                  mode = fe_string "mode" agent;
                  current = fe_bool "current" agent;
                }
          | _ -> None)
        items
  | _ -> []

type fe_approval = {
  action : string;
  resources : string list;
  message : string;
  stage : string; (* permission | always | reject *)
  options : string list;
  selected : int;
  always_lines : string list;
  reject_message : string;
}

let fe_approval json =
  match Json.find "approval" json with
  | Some (Json.Object _ as approval) ->
      Some
        {
          action = fe_string "action" approval;
          resources = fe_strings "resources" approval;
          message = fe_string "message" approval;
          stage =
            (match fe_string "stage" approval with
             | "" -> "permission"
             | stage -> stage);
          options = fe_strings "options" approval;
          selected = fe_int "selected" approval;
          always_lines = fe_strings "alwaysLines" approval;
          reject_message = fe_string "rejectMessage" approval;
        }
  | _ -> None
