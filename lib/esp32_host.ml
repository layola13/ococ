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

let load_catalog root =
  let cache_dir = Filename.concat root "cache" in
  let options =
    {
      (Catalog_fetch.default_options ~app_version:"esp32"
         ~user_agent:"opencode-esp32/0.1" ~cache_dir) with
      Catalog_fetch.bundled =
        Some (Catalog_fetch.Raw_gzip_base64 Catalog_snapshot_esp32.gzip_base64);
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
  let agents = Agent.registry_of (Agent.builtins ~home ()) in
  let catalog =
    load_catalog root
    |> Free_models.prepare ~getenv:Sys.getenv_opt ~connected:false
  in
  let websearch = default_websearch_enabled () in
  let tools = Runner_provider.esp32_tools ~websearch () in
  let rp_config =
    Runner_provider.create ~catalog
      ~credentials:(Credential.create_store ())
      ?app_name ?app_version ?app_channel
      ~tools ~directory:cwd ()
  in
  (* ESP32_MODEL=provider/model pins the model (the device equivalent
     of --model); by default the free-model preference order picks. *)
  let env_model =
    match Sys.getenv_opt "ESP32_MODEL" with
    | Some s when s <> "" -> (
        match String.split_on_char '/' s with
        | [ pid; mid ] ->
            Some { Message.id = mid; providerID = pid; variant = None }
        | _ -> None)
    | _ -> None
  in
  (* ESP32_VARIANT=<id> selects a catalog variant (effort etc.),
     the equivalent of --model provider/model#variant. *)
  let model =
    let m = match (model_ref, env_model) with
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
            {
              Message.id = "iceman-free";
              providerID = "opencode";
              variant = None;
            })
    in
    match Sys.getenv_opt "ESP32_VARIANT" with
    | Some v when v <> "" -> { m with Message.variant = Some v }
    | _ -> m
  in
  (* Session_runner already supplies the stock system prompt
     (System_prompt.make over Tool_loop.names, which the free
     gateway judges byte-for-byte). Append the device memory as
     extra system parts instead of replacing it. Names stay the
     stock registry list: Tool_loop.allowed_names is the
     execution gate, the prompt text must not change. *)
  let provider (request : Session_runner.request) =
    let memory =
      if Sys.getenv_opt "ESP32_NO_MEMORY" = Some "1" then ""
      else build_instructions ~root ~cwd
    in
    let request =
      if memory = "" then request
      else { request with system = request.system @ [ memory ] }
    in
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

let prompt t text =
  Session_runner.prompt t.runner ~session_id:(Session.id t.session) text

let session_id t = Session.id t.session

let history t = Session.history t.session

let save t = Esp32_session_file.write_session t.root t.session
