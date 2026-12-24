(* Lite: AI SDK package names map to the native provider packages
   below (retained, catalog routing depends on it); legacy AI SDK
   settings/option translation is not included, settings pass
   through unchanged. *)
type shape = Responses | Completions
type context = {
  provider_id : string;
  canonical : string option;
  model_id : string option;
  shape : shape option;
}
type variant = {
  id : string;
  settings : Json.t option;
  headers : (string * string) list option;
  body : Json.t option;
}
type target = {
  package : string option;
  settings : Json.t option;
  headers : (string * string) list option;
  body : Json.t option;
  variants : variant list option;
}
type rewrite_input = { context : context; specifier : string option; builtins : string list }

let packages =
  [
    ("@ai-sdk/amazon-bedrock", "@opencode/ai/providers/amazon-bedrock");
    ("@ai-sdk/alibaba", "@opencode/ai/providers/alibaba/chat");
    ("@ai-sdk/anthropic", "@opencode/ai/providers/anthropic");
    ("@ai-sdk/azure", "@opencode/ai/providers/azure/responses");
    ("@ai-sdk/cerebras", "@opencode/ai/providers/cerebras");
    ("@ai-sdk/cohere", "@opencode/ai/providers/cohere");
    ("@ai-sdk/deepinfra", "@opencode/ai/providers/deepinfra");
    ("@ai-sdk/google", "@opencode/ai/providers/google");
    ("@ai-sdk/google-vertex", "@opencode/ai/providers/google-vertex");
    ("@ai-sdk/google-vertex/anthropic", "@opencode/ai/providers/google-vertex/messages");
    ("@ai-sdk/groq", "@opencode/ai/providers/groq");
    ("@ai-sdk/mistral", "@opencode/ai/providers/mistral");
    ("@ai-sdk/openai", "@opencode/ai/providers/openai");
    ("@ai-sdk/openai-compatible", "@opencode/ai/providers/openai-compatible");
    ("@ai-sdk/togetherai", "@opencode/ai/providers/togetherai");
    ("@ai-sdk/xai", "@opencode/ai/providers/xai");
    ("@ai-sdk/gateway", "@opencode/ai/providers/vercel-ai-gateway");
    ("@openrouter/ai-sdk-provider", "@opencode/ai/providers/openrouter");
    ("ai-gateway-provider", "@opencode/ai/providers/cloudflare-ai-gateway");
    ("venice-ai-sdk-provider", "@opencode/ai/providers/venice");
  ]

let native ?settings:_ _context npm = List.assoc_opt npm packages

let rewrite target input =
  match input.specifier with
  | None -> target
  | Some specifier -> (
      match List.assoc_opt specifier packages with
      | Some replacement -> { target with package = Some replacement }
      | None -> target)
