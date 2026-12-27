(* Provider environment variables and config field names, mirroring
   opencode. Provider env lists come from the models.dev snapshot
   (packages/core/src/models-dev/snapshot.txt, SourceProvider.env in
   packages/core/src/models-dev.ts) and the provider plugins under
   packages/core/src/plugin/provider/. A configured provider may
   override the list with providers.<id>.env in config
   (packages/schema/src/config/provider.ts, applied in
   packages/core/src/config/plugin/provider.ts). No default provider
   or model is invented here: config model is optional in the
   original (packages/schema/src/config.ts). *)

let config_model_field = "model"

let config_providers_field = "providers"

let provider_env_field = "env"

(* providers.<id>.settings.apiKey, read by
   packages/core/src/plugin/provider/configured.ts. *)
let provider_settings_api_key_field = "settings.apiKey"

let known_env_names = function
  | "opencode" -> Some [ "OPENCODE_API_KEY" ]
  | "anthropic" -> Some [ "ANTHROPIC_API_KEY" ]
  | "openai" -> Some [ "OPENAI_API_KEY" ]
  (* providers/google.ts auth order, not the snapshot order. *)
  | "google" ->
      Some
        [ "GOOGLE_GENERATIVE_AI_API_KEY"; "GEMINI_API_KEY"; "GOOGLE_API_KEY" ]
  | "google-vertex" -> Some [ "GOOGLE_VERTEX_API_KEY" ]
  | "github-copilot" -> Some [ "COPILOT_GITHUB_TOKEN" ]
  | "azure" ->
      Some
        [
          "AZURE_API_KEY";
          "AZURE_COGNITIVE_SERVICES_API_KEY";
          "AZURE_OPENAI_API_KEY";
        ]
  | "amazon-bedrock" -> Some [ "AWS_BEARER_TOKEN_BEDROCK" ]
  | "cloudflare-ai-gateway" -> Some [ "CLOUDFLARE_API_TOKEN"; "CF_AIG_TOKEN" ]
  | "alibaba" -> Some [ "DASHSCOPE_API_KEY"; "ALIBABA_API_KEY" ]
  | "openrouter" -> Some [ "OPENROUTER_API_KEY" ]
  | "groq" -> Some [ "GROQ_API_KEY" ]
  | "mistral" -> Some [ "MISTRAL_API_KEY" ]
  | "xai" -> Some [ "XAI_API_KEY" ]
  | "meta" -> Some [ "META_API_KEY" ]
  | "deepseek" -> Some [ "DEEPSEEK_API_KEY" ]
  | "bifrost" -> Some [ "BIFROST_API_KEY" ]
  | "kong" -> Some [ "KONG_API_KEY" ]
  | "litellm" -> Some [ "LITELLM_API_KEY"; "LITELLM_PROXY_API_KEY" ]
  | "portkey" -> Some [ "PORTKEY_API_KEY" ]
  | "databricks" -> Some [ "DATABRICKS_TOKEN" ]
  | "neon" -> Some [ "NEON_AI_GATEWAY_TOKEN" ]
  | "cloudflare-workers-ai" ->
      Some [ "CLOUDFLARE_API_KEY"; "CLOUDFLARE_WORKERS_AI_TOKEN"; "CLOUDFLARE_API_TOKEN" ]
  | "snowflake-cortex" -> Some [ "SNOWFLAKE_CORTEX_TOKEN"; "SNOWFLAKE_CORTEX_PAT" ]
  (* Provider package auth env (packages/ai/src/providers/*.ts):
     aliases beyond the models.dev snapshot list, in original
     order. zai also keeps the snapshot name ZHIPU_API_KEY so
     either spelling resolves; the known list still overrides
     the catalog list wholesale (see credential_env_names), so
     catalog setup values are never sent as the credential. *)
  | "digitalocean" ->
      Some
        [
          "DIGITALOCEAN_ACCESS_TOKEN";
          "DIGITALOCEAN_API_KEY";
          "DO_INFERENCE_API_KEY";
        ]
  | "moonshot" | "moonshotai" | "moonshotai-cn" ->
      Some [ "MOONSHOT_API_KEY"; "MOONSHOTAI_API_KEY" ]
  | "togetherai" -> Some [ "TOGETHER_API_KEY"; "TOGETHER_AI_API_KEY" ]
  | "vercel" | "vercel-ai-gateway" ->
      Some [ "AI_GATEWAY_API_KEY"; "VERCEL_OIDC_TOKEN" ]
  | "zai" | "zai-coding-plan" -> Some [ "ZAI_API_KEY"; "ZHIPU_API_KEY" ]
  | "fireworks" | "fireworks-ai" -> Some [ "FIREWORKS_API_KEY" ]
  | "minimax" | "minimax-cn" -> Some [ "MINIMAX_API_KEY" ]
  | "baseten" -> Some [ "BASETEN_API_KEY" ]
  | "cerebras" -> Some [ "CEREBRAS_API_KEY" ]
  | "deepinfra" -> Some [ "DEEPINFRA_API_KEY" ]
  (* Remaining provider package auth env singles. typesafe-ai,
     deepgram, cartesia and assemblyai have no models.dev snapshot
     entry, so without these the catalog fallback is empty and an
     env credential is never found; the rest pin the package name
     over the snapshot list like the singles above. Id variants
     sharing the package env (alibaba-cn, minimax coding plans,
     zhipuai via the zai package) resolve the same names; plan
     ids whose snapshot env is a distinct key (alibaba coding /
     token plans, kimi code plans) keep the catalog list. *)
  | "typesafe-ai" -> Some [ "TYPESAFE_API_KEY" ]
  | "deepgram" -> Some [ "DEEPGRAM_API_KEY" ]
  | "cartesia" -> Some [ "CARTESIA_API_KEY" ]
  | "assemblyai" -> Some [ "ASSEMBLYAI_API_KEY" ]
  | "elevenlabs" -> Some [ "ELEVENLABS_API_KEY" ]
  | "byteplus" -> Some [ "BYTEPLUS_API_KEY" ]
  | "cohere" -> Some [ "COHERE_API_KEY" ]
  | "venice" -> Some [ "VENICE_API_KEY" ]
  | "volcengine" -> Some [ "ARK_API_KEY" ]
  | "alibaba-cn" -> Some [ "DASHSCOPE_API_KEY"; "ALIBABA_API_KEY" ]
  | "minimax-coding-plan" | "minimax-cn-coding-plan" ->
      Some [ "MINIMAX_API_KEY" ]
  | "zhipuai" | "zhipuai-coding-plan" ->
      Some [ "ZAI_API_KEY"; "ZHIPU_API_KEY" ]
  (* Provider plugin env methods (plugin/provider/*.ts) whose
     snapshot entry carries the same single name: pinning them
     here keeps env_names non-empty before the catalog loads,
     so an env-only connection still resolves. modal reads
     MODAL_PROXY_TOKEN directly, gitlab registers GITLAB_TOKEN
     beside its OAuth method, sap-ai-core registers
     AICORE_SERVICE_KEY; poe has no env method in the plugin
     (browser login) but the snapshot env is POE_API_KEY. *)
  | "modal" -> Some [ "MODAL_PROXY_TOKEN" ]
  | "gitlab" -> Some [ "GITLAB_TOKEN" ]
  | "sap-ai-core" -> Some [ "AICORE_SERVICE_KEY" ]
  | "poe" -> Some [ "POE_API_KEY" ]
  | _ -> None

(* Configured providers.<id>.env replaces the built-in list, matching
   config/plugin/provider.ts which registers the configured names as
   the env auth method. *)
let env_names ?configured provider_id =
  match configured with
  | Some names -> names
  | None -> (
      match known_env_names provider_id with Some names -> names | None -> [])

(* Secret lookup names: the provider plugin's env method overrides
   the models.dev catalog list, whose entries include setup values
   (resource name, project, region, host) that must never be sent
   as the credential (models-dev.ts plugin override). Providers
   without a known override keep the catalog list. *)
let credential_env_names provider_id catalog_names =
  match known_env_names provider_id with
  | Some names -> names
  | None -> catalog_names

(* The original treats an empty value as unset: integration.ts filters
   on process.env[name] being truthy and discovery.ts picks the first
   truthy value. *)
let lookup ~getenv names =
  let rec go = function
    | [] -> None
    | name :: rest -> (
        match getenv name with
        | Some value when value <> "" -> Some (name, value)
        | _ -> go rest)
  in
  go names

let present_names ~getenv names =
  List.filter
    (fun name -> match getenv name with Some value -> value <> "" | None -> false)
    names

let getenv name = Sys.getenv_opt name

(* Config model selection: the short string form of
   ConfigModel.Selection (packages/schema/src/config/model.ts), parsed
   with Model.Ref.parse. Absent config model stays absent. *)
let configured_model = function
  | None -> Ok None
  | Some text -> (
      match Model_ref.parse text with
      | Ok ref -> Ok (Some ref)
      | Error message -> Error message)
