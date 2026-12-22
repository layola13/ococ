(* esp32 text host: minimal assembly for the device build and for
   desktop P0 verification (docs/esp32.md sections 6-8).

   One session, JSONL persistence, AGENTS.md memory with device
   caps, seven tools (read/glob/grep/edit/write/webfetch/websearch
   when a search backend is configured). No TUI, no server, no
   plugins, no codemode: the runner is the stock
   [Session_runner] with a provider built by
   [Runner_routing.stream] over the trimmed two-provider catalog. *)

let keep_tools = Runner_provider.esp32_tool_names

let default_websearch_enabled () =
  match Sys.getenv_opt "EXA_API_KEY" with
  | Some key when key <> "" -> true
  | _ -> (
      match Sys.getenv_opt "TAVILY_API_KEY" with
      | Some key when key <> "" -> true
      | _ -> false)

(* Device instruction caps (docs/esp32.md section 8.2): single file
   and combined budget both 32KB; truncation is marked. *)
let device_max_file_bytes = 32 * 1024
let device_max_total_bytes = 32 * 1024

let truncate_utf8 text max_bytes =
  if String.length text <= max_bytes then text
  else
    let cut = ref max_bytes in
    (* back off to a char boundary *)
    while !cut > 0 && (Char.code text.[!cut] land 0xC0) = 0x80 do
      decr cut
    done;
    String.sub text 0 !cut ^ "\n[AGENTS.md truncated on device]"

let device_discover ~root ~start () : string list =
  (* Global memory at <root>/AGENTS.md, then nearest project file
     from [start] upward. Reuses Instructions discovery so the
     semantics (nearest wins per directory, CLAUDE.md fallback)
     match desktop. *)
  let global =
    let path = Filename.concat root "AGENTS.md" in
    match Instructions.read_file path with
    | Instructions.Found f -> [ f ]
    | _ -> []
  in
  let stop = root in
  let project =
    Instructions.discover_up ~start ~stop:(Some stop)
      ~names:(Instructions.filenames ~claude:true)
      ()
  in
  let files : Instructions.file list = global @ project.files in
  let seen = Hashtbl.create 8 in
  let files =
    List.filter
      (fun (f : Instructions.file) ->
         if Hashtbl.mem seen f.Instructions.path then false
         else (
           Hashtbl.add seen f.Instructions.path ();
           true))
      files
  in
  let texts = List.map (fun (f : Instructions.file) -> f.content) files in
  let joined = String.concat "\n\n" texts in
  if String.length joined <= device_max_total_bytes then texts
  else [ truncate_utf8 joined device_max_total_bytes ]

let build_instructions ~root ~cwd =
  let discovered = device_discover ~root ~start:cwd () in
  let capped =
    List.map
      (fun text -> truncate_utf8 text device_max_file_bytes)
      discovered
  in
  match capped with
  | [] -> ""
  | _ ->
      Instructions.render
        (List.map
           (fun content -> { Instructions.path = "AGENTS.md"; content })
           capped)

type t = {
  store : Session_store.t;
  runner : Session_runner.t;
  session : Session.t;
  root : string;
  cwd : string;
}

(* The embedded full catalog snapshot (Catalog_snapshot) is a megabyte
   of DATA the device cannot afford, so the device passes no bundled
   snapshot and instead writes the trimmed catalog text into the cache
   on first boot; Catalog_fetch reads it from there. *)
let load_catalog root =
  let cache_dir = Filename.concat root "cache" in
  let options =
    {
      (Catalog_fetch.default_options
         ~bundled:
           (Catalog_fetch.Raw_gzip_base64 Catalog_snapshot_esp32.gzip_base64)
         ~app_version:"esp32" ~user_agent:"opencode-esp32/0.1" ~cache_dir ()) with
      fetch_enabled = false;
    }
  in
  let fetch = Catalog_fetch.create options in
  match Catalog_fetch.get fetch with
  | Ok base -> Models_catalog.prepare base
  | Error _ -> []

let create ~root ~cwd ?(on_event = fun _ -> ()) ?(ask = fun _ ->
    (Permission.Reject, Some Permission.permission_rejected_feedback))
    ?model_ref ?app_name ?app_version ?app_channel () =
  Esp32_session_file.ensure_dir root;
  Tool_loop.allowed_names := Some keep_tools;
  let home = Option.value (Sys.getenv_opt "HOME") ~default:root in
  let store = Session_store.create_store () in
  Session_store.set_cache_limits store ~max_hydrated:4
    ~max_hydrated_bytes:(4 * 1024 * 1024);
  Esp32_session_file.install store root;
  let catalog =
    load_catalog root
    |> Free_models.prepare ~getenv:Sys.getenv_opt ~connected:false
  in
  let websearch = default_websearch_enabled () in
  let tools = Runner_provider.esp32_tools ~websearch () in
  let agents = Agent.registry_of (Agent.builtins ~home ()) in
  (* Request identity 1:1 with the desktop CLI (session/model-request.ts
     headers): the User-Agent is opencode/<channel>/<version>/<client>,
     x-opencode-client is the client name, and x-opencode-project is the
     git-remote/directory hash of the working directory. Leaving these at
     their defaults (unknown/unknown/opencode, "global") changed the
     headers the free gateway sees. The identity comes from Release
     directly rather than Cli_wire.release_identity so the device image
     does not pull the whole CLI/TUI wiring (Connect, Tui, Goal) in. *)
  let channel =
    Release.channel_of ~env_channel:(Sys.getenv_opt "OPENCODE_CHANNEL")
      ~env_version:(Sys.getenv_opt "OPENCODE_VERSION") ~branch:"latest"
  in
  let version =
    match
      Release.version_of
        ~env_version:(Sys.getenv_opt "OPENCODE_VERSION")
        ~channel ~build_number:"0"
    with
    | Ok version -> version
    | Error _ -> "2.6.6"
  in
  let app_name = Option.value app_name ~default:"cli" in
  let app_version = Option.value app_version ~default:version in
  let app_channel = Option.value app_channel ~default:channel in
  let project_id = Project_id.resolve cwd in
  let rp_config =
    Runner_provider.create ~catalog
      ~credentials:(Credential.create_store ())
      ~app_name ~app_version ~app_channel ~project_id
      ~tools ~directory:cwd ()
  in
  (* ESP32_MODEL=provider/model and ESP32_VARIANT=<id> are the
     device equivalents of --model provider/model#variant; without
     them the free-model preference order picks. *)
  let model_of_env () =
    match Sys.getenv_opt "ESP32_MODEL" with
    | Some s when s <> "" -> (
        match String.split_on_char '/' s with
        | [ pid; mid ] -> Some { Message.id = mid; providerID = pid; variant = None }
        | _ -> None)
    | _ -> None
  in
  let model =
    match (model_ref, model_of_env ()) with
    | Some m, _ -> m
    | None, Some m -> m
    | None, None -> (
        match
          Free_models.default_model ~getenv:Sys.getenv_opt ~connected:false
            ~connected_ids:[] ~configured:None ~recent:None catalog
        with
        | Some (info : Models_catalog.model_info) ->
            {
              Message.id = info.Models_catalog.id;
              providerID = info.Models_catalog.provider_id;
              variant = None;
            }
        | None ->
            { Message.id = "iceman-free"; providerID = "opencode"; variant = None })
  in
  let model =
    match Sys.getenv_opt "ESP32_VARIANT" with
    | Some v when v <> "" -> { model with Message.variant = Some v }
    | _ -> model
  in
  let provider (request : Session_runner.request) =
    Runner_routing.stream rp_config request
  in
  let runner =
    Session_runner.create ~store ~agents ~cwd ~provider ~on_event ~ask
      ~sleep_ms:(fun _ -> ()) ()
  in
  let session =
    match
      Session_store.create store ~agent:Agent.default_id
        ~model
        ~location:{ Session.directory = cwd; workspaceID = None }
        ()
    with
    | Ok session -> session
    | Error _ -> failwith "esp32_host: session create failed"
  in
  { store; runner; session; root; cwd }

(* One user turn on the session, then drain whatever was queued
   behind it (a prompt admitted while the turn ran), like the desktop
   queue/steer path. Returns the last outcome. *)
let prompt t text =
  let session_id = Session.id t.session in
  let last = ref (Session_runner.prompt t.runner ~session_id text) in
  while Session_runner.pending t.runner session_id <> [] do
    last := Session_runner.drain t.runner ~session_id ()
  done;
  !last

let session_id t = Session.id t.session

let history t = Session.history t.session

let save t = Esp32_session_file.write_session t.root t.session
