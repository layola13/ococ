(* oracle_src models_catalog.ml  *)
type activation = Auto | Enabled | Disabled

type cost = {
  tier_size : int option;
  input : float;
  output : float;
  cache_read : float;
  cache_write : float;
}

type capabilities = {
  tools : bool;
  input : string list;
  output : string list;
  temperature : bool option;
  (* capabilities.reasoning.updates: catalog api.capabilities.
     effort_updates (only a tested true turns it on) or config
     compatibility.supportsEffortUpdates, which may also turn it
     off. None keeps the protocol's model-id detection. *)
  reasoning_updates : bool option;
  (* capabilities.reasoning.blockBinding: config compatibility
     supportsThinkingBlockBinding. None keeps Claude >= 5.1
     model-id detection (claude-model.ts). *)
  reasoning_block_binding : bool option;
  (* capabilities.tools.async: catalog tools.async or config
     compatibility.supportsAsyncTools. None keeps model-id
     detection (gpt-6). *)
  tools_async : bool option;
  (* capabilities.tools.freeform: catalog api.capabilities.tools.
     freeform formats (models-dev.ts route freeform, known formats
     only), or config capabilities.freeform. None/empty: freeform
     tools go out as JSON tools. *)
  tools_freeform : string list option;
  (* capabilities.tools.updates: bundled ai catalog
     (providers/catalog/{anthropic,openai,opencode}.json) kinds
     add/remove/replace; core models.dev does not read it. *)
  tools_updates : string list;
  (* capabilities.systemUpdates: models.dev
     api.capabilities.system_updates === true, or config
     compatibility.supportsSystemUpdates (may turn off). None
     keeps protocol model-id detection. *)
  system_updates : bool option;
}

type variant = {
  id : string;
  settings : Json.t option;
  headers : (string * string) list option;
  body : Json.t option;
}

type model_info = {
  id : string;
  model_id : string;
  provider_id : string;
  canonical : string option;
  type_ : string;
  family : string option;
  name : string;
  package : string option;
  settings : Json.t option;
  headers : (string * string) list option;
  body : Json.t option;
  capabilities : capabilities;
  variants : variant list;
  released : float;
  cost : cost list;
  status : string;
  enabled : bool;
  (* experimental.speed (schema/model.ts Speed): base model id, speed
     name, faster flag. *)
  speed : (string * string * bool) option;
  (* experimental.promotion (schema/model.ts Promotion): factor and
     the UTC day it runs until. *)
  promotion : (float * string) option;
  limit_context : int;
  limit_input : int option;
  limit_output : int;
}

type provider_info = {
  id : string;
  canonical : string option;
  integration_id : string option;
  name : string;
  activation : activation;
  package : string;
  settings : Json.t option;
  headers : (string * string) list option;
  body : Json.t option;
  identity : string option;
}

type snapshot = {
  provider : provider_info;
  models : model_info list;
  environment : string list;
}

type catalog = snapshot list

let empty_provider id =
  {
    id;
    canonical = None;
    integration_id = None;
    name = id;
    activation = Auto;
    package = "";
    settings = None;
    headers = None;
    body = None;
    identity = None;
  }

(* Model.Info.default in packages/schema/src/model.ts. *)

let empty_model provider_id id =
  {
    id;
    model_id = id;
    provider_id;
    canonical = None;
    type_ = "chat";
    family = None;
    name = id;
    package = None;
    settings = None;
    headers = None;
    body = None;
    capabilities =
      { tools = true; input = [ "text"; "image" ]; output = [ "text" ]; temperature = None; reasoning_updates = None; reasoning_block_binding = None; tools_async = None; tools_freeform = None; tools_updates = []; system_updates = None };
    variants = [];
    released = 0.;
    cost = [];
    status = "active";
    enabled = true;
    speed = None;
    promotion = None;
    limit_context = 200_000;
    limit_input = None;
    limit_output = 32_000;
  }

let supports_text (model : model_info) =
  let has_text items =
    items = []
    || List.exists
         (fun item ->
           String.length item >= 4 && String.sub item 0 4 = "text")
         items
  in
  has_text model.capabilities.input && has_text model.capabilities.output

(* --- JSON helpers --- *)

let field name value = Json.find name value

let field_string name value = Option.bind (field name value) Json.as_string

let field_bool name value = Option.bind (field name value) Json.as_bool

let field_float name value = Option.bind (field name value) Json.as_float

let field_int name value = Option.bind (field name value) Json.as_int

let rec merge_json base overlay =
  match (base, overlay) with
  | Json.Object left, Json.Object right ->
      let merged =
        List.fold_left
          (fun acc (key, value) ->
            match List.assoc_opt key acc with
            | Some existing ->
                List.map
                  (fun (k, v) ->
                    if k = key then (k, merge_json existing value)
                    else (k, v))
                  acc
            | None -> acc @ [ (key, value) ])
          left right
      in
      Json.Object merged
  | _, value -> value

let merge_overlay base overlay =
  match (base, overlay) with
  | None, value | value, None -> value
  | Some left, Some right -> Some (merge_json left right)

(* compatibility.supportsPromptCacheKey (model-compatibility.ts,
   model-resolver.ts capabilities()): carried in settings under its
   own name so provider < model < variant precedence follows the
   settings merge in the runner; model_to_json/provider_to_json
   move it back to compatibility and keep it out of settings. *)

let with_prompt_cache_compatibility settings compatibility =
  let settings =
    match Option.bind compatibility (field_bool "supportsPromptCacheKey") with
    | Some value ->
        merge_overlay settings
          (Some (Json.Object [ ("supportsPromptCacheKey", Json.Bool value) ]))
    | None -> settings
  in
  (* compatibility string fields ride in settings like
     supportsPromptCacheKey; to_json moves them back. *)
  List.fold_left
    (fun settings name ->
      match Option.bind compatibility (field_string name) with
      | Some value ->
          merge_overlay settings
            (Some (Json.Object [ (name, Json.String value) ]))
      | None -> settings)
    settings [ "reasoningField"; "maxTokensField"; "mediaInput" ]

let merge_headers base overlay =
  match (base, overlay) with
  | None, value | value, None -> value
  | Some left, Some right ->
      Some
        (List.fold_left
           (fun acc (key, value) ->
             let lower = String.lowercase_ascii key in
             if
               List.exists
                 (fun (other, _) -> String.lowercase_ascii other = lower)
                 acc
             then
               List.map
                 (fun (other, old) ->
                   if String.lowercase_ascii other = lower then (key, value)
                   else (other, old))
                 acc
             else acc @ [ (key, value) ])
           left right)

(* --- models.dev source decoding --- *)

let configured_api_key (provider : provider_info) =
  match Option.bind provider.settings (field_string "apiKey") with
  | Some key when key <> "" -> Some key
  | _ -> None

(* Provider.snapshot availability: disabled never, enabled always,
   auto needs a connection. A connection is a stored credential
   (connected_ids), a non-empty env value, or settings.apiKey. *)

let provider_available ~getenv ~connected_ids (snapshot : snapshot) =
  match snapshot.provider.activation with
  | Disabled -> false
  | Enabled -> true
  | Auto ->
      List.mem snapshot.provider.id connected_ids
      || (match snapshot.provider.integration_id with
          | Some integration_id -> List.mem integration_id connected_ids
          | None -> false)
      || configured_api_key snapshot.provider <> None
      || Provider_env.lookup ~getenv
           (Provider_env.credential_env_names snapshot.provider.id
              snapshot.environment)
         <> None

let available_catalog ~getenv ~connected_ids catalog =
  List.filter (provider_available ~getenv ~connected_ids) catalog

let all_models catalog =
  List.concat_map (fun snapshot -> snapshot.models) catalog

let find_model catalog provider_id model_id =
  List.find_opt
    (fun (model : model_info) -> model.provider_id = provider_id && model.id = model_id)
    (all_models catalog)

let preferred_free =
  [ "big-pickle"; "deepseek-v4.1-flash-free"; "muse-spark-1.3-contributor-free" ]

let prefer_free models =
  let free_only =
    models <> []
    && List.for_all
         (fun (model : model_info) ->
           model.provider_id = "opencode"
           && not (List.exists (fun (cost : cost) -> cost.input > 0.) model.cost))
         models
  in
  if not free_only then models
  else
    let picks =
      List.filter_map
        (fun id -> List.find_opt (fun (model : model_info) -> model.id = id) models)
        preferred_free
    in
    picks
    @ List.filter (fun (model : model_info) -> not (List.mem model picks)) models

(* Provider.Settings keys (schema/provider.ts) and the settings a
   model inherits (schema/model.ts picks compaction/cache/encoding).
   nativeSettings drops every key OpenCode reads itself;
   modelSettings drops provider-only keys (core/provider.ts). *)

let speed_offered catalog (model : model_info) =
  match model.speed with
  | None -> true
  | Some (base, _, _) -> (
      match find_model catalog model.provider_id base with
      | Some base_model -> base_model.enabled
      | None -> false)

(* Model.available: enabled chat models, newest release first. *)

let available_models catalog =
  all_models catalog
  |> List.filter (fun (model : model_info) ->
         model.enabled && model.type_ = "chat" && speed_offered catalog model)
  |> List.sort (fun (left : model_info) (right : model_info) -> compare right.released left.released)
  |> prefer_free

let default_model catalog ~configured ~recent =
  let enabled provider_id model_id =
    match find_model catalog provider_id model_id with
    | Some model when model.enabled && model.type_ = "chat" -> Some model
    | _ -> None
  in
  let from_configured =
    Option.bind configured (fun (ref : Model_ref.t) ->
        enabled ref.provider_id ref.model_id)
  in
  let from_recent =
    Option.bind recent (fun (provider_id, model_id) ->
        enabled provider_id model_id)
  in
  match from_configured with
  | Some _ as model -> model
  | None -> (
      match from_recent with
      | Some _ as model -> model
      | None -> List.find_opt supports_text (available_models catalog))

(* Model.small: first active text model of the preferred families. *)
