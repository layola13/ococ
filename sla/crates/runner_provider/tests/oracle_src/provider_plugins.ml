(* oracle_src provider_plugins.ml  *)
let trim = String.trim

let strip_trailing_slashes s =
  let n = ref (String.length s) in
  while !n > 0 && s.[!n - 1] = '/' do
    decr n
  done;
  String.sub s 0 !n

let starts_with ~prefix s =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

let ends_with ~suffix s =
  String.length s >= String.length suffix
  && String.sub s (String.length s - String.length suffix)
       (String.length suffix)
     = suffix

let contains_ci needle haystack =
  let n = String.lowercase_ascii needle in
  let h = String.lowercase_ascii haystack in
  let ln = String.length n and lh = String.length h in
  let rec go i = i + ln <= lh && (String.sub h i ln = n || go (i + 1)) in
  ln = 0 || go 0

(* gateway.ts gatewayURL: http(s) only, query/hash dropped, trailing
   slashes dropped, and the client suffix removed. *)

let gateway_url input suffix =
  let input = trim input in
  if not (starts_with ~prefix:"http://" input || starts_with ~prefix:"https://" input)
  then None
  else
    let cut =
      let rec find i =
        if i >= String.length input then String.length input
        else if input.[i] = '?' || input.[i] = '#' then i
        else find (i + 1)
      in
      find 0
    in
    let path = strip_trailing_slashes (String.sub input 0 cut) in
    (* A bare origin with no host is not a URL. *)
    let scheme_end = if starts_with ~prefix:"https://" path then 8 else 7 in
    if String.length path <= scheme_end then None
    else if suffix <> "" && ends_with ~suffix path then
      Some (String.sub path 0 (String.length path - String.length suffix))
    else Some path

(* gateway.ts catalogAliases / makers, for resolving a gateway model
   ID's catalog entry. *)

let user_agent ~channel ~version ~name =
  Printf.sprintf "opencode/%s/%s/%s" channel version name

(* ---------- github-copilot.ts ---------- *)

module Copilot = struct
  let client_id = "Ov23li8tweQw6odWQebz"
  let api_version = "2026-08-01"
  let user_api_version = "2025-04-01"
  let polling_safety_margin_ms = 3000
  let utility_title_models = [ "gpt-4o-mini" ]

  let normalize_domain input =
    (* github-copilot.ts normalizeDomain: no trim, strip scheme,
       remove exactly one trailing slash. *)
    let s =
      if starts_with ~prefix:"https://" input then
        String.sub input 8 (String.length input - 8)
      else if starts_with ~prefix:"http://" input then
        String.sub input 7 (String.length input - 7)
      else input
    in
    if ends_with ~suffix:"/" s then String.sub s 0 (String.length s - 1)
    else s

  let device_url domain = "https://" ^ domain ^ "/login/device/code"
  let token_url domain = "https://" ^ domain ^ "/login/oauth/access_token"

  let user_url enterprise =
    (match enterprise with
     | Some domain -> "https://api." ^ normalize_domain domain
     | None -> "https://api.github.com")
    ^ "/copilot_internal/user"

  let base_url enterprise =
    match enterprise with
    | Some domain -> "https://copilot-api." ^ normalize_domain domain
    | None -> "https://api.githubcopilot.com"

  (* Account-specific endpoint from credential metadata wins. *)
  let base_url_of_metadata ~api_endpoint ~enterprise_url =
    match api_endpoint with
    | Some endpoint when trim endpoint <> "" ->
        strip_trailing_slashes (trim endpoint)
    | _ -> base_url enterprise_url

  (* Only an explicit entitlement denial blocks login. *)
  let entitlement_error ~chat_enabled ~can_signup_for_limited =
    if chat_enabled then None
    else if can_signup_for_limited then
      Some
        "This GitHub account is not signed up for GitHub Copilot. Sign up \
         for Copilot Free at https://github.com/features/copilot/plans and \
         connect again."
    else
      Some
        "This GitHub account does not have GitHub Copilot access. It needs \
         an active Copilot subscription or a seat assigned by an \
         organization."

  let interaction_type ~kind ~is_child =
    match kind with
    | "compaction" -> "conversation-compaction"
    | "title" -> "conversation-background"
    | _ when is_child -> "conversation-subagent"
    | _ -> "conversation-agent"

  (* applyHeaders: the chat request header set. *)
  let request_headers ~token ~user_agent ~agent ~vision ~existing_initiator =
    let headers =
      [
        ("Authorization", "Bearer " ^ token);
        ("User-Agent", user_agent);
        ("Openai-Intent", "conversation-edits");
        ("X-GitHub-Api-Version", api_version);
      ]
    in
    let headers =
      if agent then headers @ [ ("x-initiator", "agent") ]
      else if existing_initiator then headers
      else headers @ [ ("x-initiator", "user") ]
    in
    if vision then headers @ [ ("Copilot-Vision-Request", "true") ] else headers
end

(* ---------- azure.ts ---------- *)

module Gateway_plugin = struct
  type spec = {
    provider_id : string;
    key_env : string list;
    base_url_env : string list;
    key_header : string option;
    default_root : string option;
    non_chat_markers : string list;
    max_pages : int option;
  }

  let litellm =
    {
      provider_id = "litellm";
      key_env = [ "LITELLM_API_KEY"; "LITELLM_PROXY_API_KEY" ];
      base_url_env = [ "LITELLM_BASE_URL"; "LITELLM_PROXY_URL" ];
      key_header = None;
      default_root = None;
      non_chat_markers = [];
      max_pages = None;
    }

  let portkey =
    {
      provider_id = "portkey";
      key_env = [ "PORTKEY_API_KEY" ];
      base_url_env = [ "PORTKEY_BASE_URL" ];
      key_header = Some "x-portkey-api-key";
      default_root = Some "https://api.portkey.ai";
      non_chat_markers =
        [ "embed"; "rerank"; "moderation"; "whisper"; "transcribe"; "tts";
          "dall-e"; "image-gen" ];
      max_pages = Some 50;
    }

  let kong =
    {
      provider_id = "kong";
      key_env = [ "KONG_API_KEY" ];
      base_url_env = [ "KONG_BASE_URL" ];
      key_header = Some "apikey";
      default_root = None;
      non_chat_markers = [];
      max_pages = None;
    }

  let bifrost =
    {
      provider_id = "bifrost";
      key_env = [ "BIFROST_API_KEY" ];
      base_url_env = [ "BIFROST_BASE_URL" ];
      key_header = Some "x-bf-vk";
      default_root = None;
      non_chat_markers =
        [ "embed"; "rerank"; "moderation"; "whisper"; "transcri"; "tts";
          "dall-e"; "image"; "audio"; "realtime"; "speech"; "container" ];
      max_pages = Some 20;
    }

  let is_chat_model spec id =
    not (List.exists (fun marker -> contains_ci marker id) spec.non_chat_markers)

  (* LiteLLM chat modes kept from deployment discovery. *)
  let litellm_chat_mode mode = mode = "chat" || mode = "responses"
end
