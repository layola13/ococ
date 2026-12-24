(* Runner protocol routing extension (lite): only the OpenAI
   Responses protocol and the Cloudflare Workers AI / AI Gateway
   routes are compiled in. The Gemini, Bedrock, Vertex, Google
   Interactions, Venice, Meta and Alibaba native adapters are not
   included in this lite build; their packages resolve to no route
   here and fall through to Runner_provider's explicit
   unsupported-package error. Chat Completions and Anthropic
   Messages packages delegate to Runner_provider unchanged.
   Responses streaming is HTTP SSE only (no pooled websocket). *)

module RP = Runner_provider

type route =
  | Openai_responses
  | Cloudflare_workers_chat
  | Cloudflare_gateway_chat
  | Cloudflare_gateway_responses
  | Cloudflare_gateway_messages

let route_to_string = function
  | Openai_responses -> Provider_responses.adapter
  | Cloudflare_workers_chat -> "cloudflare-workers-ai/chat"
  | Cloudflare_gateway_chat -> "cloudflare-ai-gateway/chat"
  | Cloudflare_gateway_responses -> "cloudflare-ai-gateway/responses"
  | Cloudflare_gateway_messages -> "cloudflare-ai-gateway/messages"

let route_of_package package =
  let package = RP.normalize_package package in
  let responses =
    [
      "@opencode/ai/providers/openai";
      "@opencode/ai/providers/openai/responses";
      "@opencode/ai/providers/openai-compatible/responses";
      "@opencode/ai/providers/openai-compatible-responses";
      "@opencode/ai/providers/azure/responses";
      "@opencode/ai/providers/xai/responses";
      "aisdk:@ai-sdk/openai";
      "@ai-sdk/openai";
    ]
  in
  if List.mem package responses then Some Openai_responses
  else if package = "@opencode/ai/providers/cloudflare-workers-ai" then
    Some Cloudflare_workers_chat
  else if
    package = "@opencode/ai/providers/cloudflare-ai-gateway"
    || package = "ai-gateway-provider"
  then Some Cloudflare_gateway_chat
  else None

let route_of_package_model package model_id =
  let package = RP.normalize_package package in
  if
    package = "@opencode/ai/providers/cloudflare-ai-gateway"
    || package = "ai-gateway-provider"
  then
    Some
      (if RP.starts_with "openai/" model_id then
         Cloudflare_gateway_responses
       else if RP.starts_with "anthropic/" model_id then
         Cloudflare_gateway_messages
       else Cloudflare_gateway_chat)
  else route_of_package package

(* ---------- errors ---------- *)

let error_of_provider (e : Provider_openai.error) =
  (* to-session-error.ts on every route: Console/ChatGPT quota
     refusals, unreachable hosts and certificate failures map to
     their session errors here, not only on the transport path;
     provider.free-limit drives the FreeLimitNotice and the Go
     upsell dialog and settles at once. *)
  let type_, message =
    RP.session_error_of ~problem:e.problem ~message:e.message ~body:e.body
      ~status:e.status ~code:e.code ~http:e.http
  in
  let retryable =
    if type_ = "provider.free-limit" || type_ = "provider.go-active"
    then false
    else
      Provider_transport.retryable_of ~problem:e.problem ~status:e.status
        ~headers:(match e.http with Some http -> http.headers | None -> [])
        ~message:e.message ~code:e.code
  in
  RP.make_provider_error ?code:e.code ~raw_message:e.message ~retryable
    ~type_ ~message ?status:e.status ?retry_after_ms:e.retry_after_ms
    ?body:e.body ?http:e.http ()

let auth_error message =
  RP.make_provider_error ~type_:"provider.auth" ~message ()

let incomplete_stream () =
  error_of_provider
    {
      Provider_openai.message = "The stream ended without a finish event.";
      problem = "incomplete-stream";
      status = None;
      code = None; retry_after_ms = None; body = None; http = None; cause = None;
    }

(* ---------- resolved ---------- *)

type resolved = {
  snapshot : Models_catalog.snapshot;
  model : Models_catalog.model_info;
  variant : Models_catalog.variant option;
  package : string;
  route : route;
  (* Model id as it goes on the wire: Cloudflare Gateway strips or
     rewrites the upstream prefix on its native endpoints and the
     workers-ai/ prefix on Chat; every other route sends model_id. *)
  wire_model_id : string;
  base_url : string;
  url : string;
  auth : Provider_transport.auth;
  auth_source : RP.auth_source;
  credential_id : string option;
  settings : Json.t option;
  headers : (string * string) list;
  (* Provider-generated headers (cf-aig-*, Vertex service tier):
     user/session headers override them, auth replaces its own. *)
  route_headers : (string * string) list;
  require_assistant_content : bool;
  body_overlay : Json.t option;
  timeouts : Provider_transport.timeouts;
}

(* Which Responses routes speak the OpenAI protocol
   (openai-responses.ts) versus generic Open Responses / xAI:
   openai + azure packages and the Cloudflare gateway's native
   OpenAI endpoint reuse it; xai-responses and openai-compatible
   do not. Persistent reasoning, the openai-beta handshake and
   the OpenAI hosted vocabulary belong to the protocol, not to
   the route name. *)
let xai_responses_route resolved =
  resolved.route = Openai_responses
  && (resolved.model.provider_id = "xai"
     || Provider_openai.contains_ci resolved.package "/xai")

let azure_responses_route resolved =
  resolved.route = Openai_responses
  && (resolved.model.provider_id = "azure"
     || Provider_openai.contains_ci resolved.package "/azure")

let openai_protocol_route resolved =
  match resolved.route with
  | Cloudflare_gateway_responses -> true
  | Openai_responses ->
      (not (xai_responses_route resolved))
      && not (Provider_openai.contains_ci resolved.package "openai-compatible")
  | _ -> false

let responses_hosted resolved =
  if xai_responses_route resolved then Some Provider_responses.xai_hosted
  else if openai_protocol_route resolved then
    Some Provider_responses.openai_hosted
  else None

type prepared =
  | Legacy of RP.resolved * Provider_transport.request
  | Extended of resolved * Provider_transport.request

let env_assoc config names =
  List.filter_map
    (fun name ->
      match config.RP.getenv name with
      | Some value when value <> "" -> Some (name, value)
      | _ -> None)
    names

let setting_string settings names =
  match List.find_map (fun name -> RP.json_string_field name settings) names with
  | Some value when value <> "" -> Some value
  | _ -> None

(* settings.apiKey: false is explicit keyless (provider.ts): no
   credential/env/configured secret is sent; caller headers stay.
   A stored credential replaces the setting (model-resolver.ts). *)
let explicit_keyless settings =
  RP.json_field "apiKey" settings = Some (Json.Bool false)

(* encodeURIComponent (Cloudflare account/gateway path segments). *)
let encode_uri_component value =
  let buf = Buffer.create (String.length value) in
  String.iter
    (fun c ->
      if
        (c >= 'A' && c <= 'Z')
        || (c >= 'a' && c <= 'z')
        || (c >= '0' && c <= '9')
        || List.mem c [ '-'; '_'; '.'; '!'; '~'; '*'; '\''; '('; ')' ]
      then Buffer.add_char buf c
      else Buffer.add_string buf (Printf.sprintf "%%%02X" (Char.code c)))
    value;
  Buffer.contents buf

(* URLSearchParams encoding (Endpoint.applyQuery): space is '+',
   alphanumerics and *-._ stay, everything else percent-encodes. *)
let encode_query_component value =
  let buf = Buffer.create (String.length value) in
  String.iter
    (fun c ->
      if
        (c >= 'A' && c <= 'Z')
        || (c >= 'a' && c <= 'z')
        || (c >= '0' && c <= '9')
        || List.mem c [ '*'; '-'; '.'; '_' ]
      then Buffer.add_char buf c
      else if c = ' ' then Buffer.add_char buf '+'
      else Buffer.add_string buf (Printf.sprintf "%%%02X" (Char.code c)))
    value;
  Buffer.contents buf

(* Endpoint.applyQuery: set each parameter, replacing any existing
   values for the same key and keeping unrelated query pairs. *)
let apply_query url pairs =
  match pairs with
  | [] -> url
  | _ ->
      let base, existing =
        match String.index_opt url '?' with
        | None -> (url, [])
        | Some i ->
            let query =
              String.sub url (i + 1) (String.length url - i - 1)
            in
            ( String.sub url 0 i,
              if query = "" then [] else String.split_on_char '&' query )
      in
      let key_of pair =
        match String.index_opt pair '=' with
        | Some i -> String.sub pair 0 i
        | None -> pair
      in
      let kept =
        List.filter
          (fun pair ->
            not
              (List.exists
                 (fun (name, _) -> encode_query_component name = key_of pair)
                 pairs))
          existing
      in
      base ^ "?"
      ^ String.concat "&"
          (kept
          @ List.map
              (fun (name, value) ->
                encode_query_component name ^ "="
                ^ encode_query_component value)
              pairs)

(* settings.queryParams: string values only, in declaration order. *)
let query_params settings =
  match RP.json_field "queryParams" settings with
  | Some (Json.Object fields) ->
      List.filter_map
        (function name, Json.String value -> Some (name, value) | _ -> None)
        fields
  | _ -> []

(* Key-method form answers ride credential metadata (Cloudflare
   accountId/gatewayId, plugin/provider/credential-settings.ts). *)
let credential_metadata_string config snapshot name =
  match
    Credential.active_entry config.RP.credentials (RP.integration_id snapshot)
  with
  | Some { value = Credential.Key { metadata = Some fields; _ }; _ } -> (
      match List.assoc_opt name fields with
      | Some (Json.String value) when value <> "" -> Some value
      | _ -> None)
  | _ -> None

(* Stored credential, then environment, then settings secrets, in the
   same precedence Runner_provider.resolve_auth uses. Returns the
   secret plus whether it arrived as a bearer-style token. *)
let resolve_secret config snapshot (model : Models_catalog.model_info) settings
    ~env_names =
  let provider = snapshot.Models_catalog.provider in
  match provider.identity with
  | Some identity ->
      (* Shared sign-in: identity token only, no saved key, no
         credentialID (see Runner_provider.resolve_auth). *)
      Ok (None, RP.Identity_token identity, None)
  | None -> (
  let credential =
    Credential.active_entry config.RP.credentials (RP.integration_id snapshot)
  in
  match credential with
  | Some entry -> (
      match RP.resolved_credential_value config entry with
      | Error _ as error -> error
      | Ok value -> (
      match value with
      | Credential.Key { key; _ } when key <> "" ->
          Ok (Some (key, `Api_key), RP.Stored_credential entry.id, Some entry.id)
      | Credential.OAuth { access; _ } when access <> "" ->
          Ok
            ( Some (access, `Bearer),
              RP.Stored_credential entry.id,
              Some entry.id )
      | Credential.External _
        when provider.activation = Models_catalog.Enabled ->
          Ok (None, RP.Keyless, Some entry.id)
      | _ -> Error (auth_error "Authorization failed")))
  | None when explicit_keyless settings -> Ok (None, RP.Keyless, None)
  | None -> (
      match Provider_env.lookup ~getenv:config.RP.getenv env_names with
      | Some (name, secret) ->
          Ok (Some (secret, `Api_key), RP.Environment name, None)
      | None -> (
          let configured =
            match
              setting_string settings [ "apiKey"; "gatewayApiKey" ]
            with
            | Some secret -> Some (secret, `Api_key)
            | None ->
                Option.map
                  (fun secret -> (secret, `Bearer))
                  (setting_string settings [ "authToken"; "accessToken" ])
          in
          match configured with
          | Some secret -> Ok (Some secret, RP.Configured_settings, None)
          | None ->
              if provider.activation = Models_catalog.Enabled then
                Ok (None, RP.Keyless, None)
              else
                Error
                  (RP.model_unavailable provider.id model.id))))

let trim_trailing_slashes = RP.trim_trailing_slashes

let join_path base path =
  let base = trim_trailing_slashes (String.trim base) in
  if RP.ends_with path base then base else base ^ path

(* ---------- Bedrock credentials ---------- *)

let select_model config (request : Session_runner.request) =
  match RP.select_model config request with
  | Ok _ as ok -> ok
  | Error _ as error ->
      if request.model.providerID = "" || request.model.id = "" then error
      else
        match
          RP.find_available config.RP.catalog request.model.providerID
            request.model.id
        with
        | None -> error
        | Some (snapshot, model) -> (
            match RP.package_of snapshot model with
            | Some package
              when route_of_package_model package model.model_id <> None ->
                let settings =
                  RP.merge_json_options
                    [ snapshot.provider.settings; model.settings ]
                in
                let has_settings =
                  List.exists
                    (fun name -> RP.json_string_field name settings <> None)
                    [
                      "apiKey"; "gatewayApiKey"; "accessToken"; "authToken";
                      "project"; "profile"; "accountId"; "baseURL";
                    ]
                  || explicit_keyless settings
                  || RP.json_field "credentials" settings <> None
                in
                let has_env =
                  List.exists
                    (fun name ->
                      match config.RP.getenv name with
                      | Some value -> value <> ""
                      | None -> false)
                    [
                      "CLOUDFLARE_API_TOKEN"; "CF_AIG_TOKEN";
                      "CLOUDFLARE_API_KEY"; "CLOUDFLARE_WORKERS_AI_TOKEN";
                      "CLOUDFLARE_ACCOUNT_ID";
                    ]
                in
                let has_credential =
                  Credential.list config.RP.credentials
                    (RP.integration_id snapshot)
                  <> []
                in
                if has_settings || has_env || has_credential then
                  Ok (snapshot, model, request.model.variant)
                else error
            | _ -> error)


let resolve config (request : Session_runner.request) =
  match select_model config request with
  | Error _ as error -> error
  | Ok (snapshot, model, variant_id) -> (
      match RP.resolve_variant model variant_id with
      | Error _ as error -> error
      | Ok variant -> (
          match RP.package_of snapshot model with
          | None ->
              Error
                (RP.no_route
                   (Printf.sprintf "Unsupported package for %s/%s: %s"
                      model.provider_id model.id "unknown"))
          | Some package -> (
              match route_of_package_model package model.model_id with
              | None ->
                  Error
                    (RP.no_route
                       (Printf.sprintf "Unsupported package for %s/%s: %s"
                          model.provider_id model.id package))
              | Some route ->
                  let settings =
                    RP.merge_json_options
                      [
                        snapshot.provider.settings;
                        model.settings;
                        Option.bind variant (fun v -> v.settings);
                        Some request.agent.request.settings;
                      ]
                  in
                  let headers =
                    RP.merge_header_options
                      [
                        snapshot.provider.headers;
                        model.headers;
                        Option.bind variant (fun v -> v.headers);
                        Some request.agent.request.headers;
                      ]
                  in
                  let body_overlay =
                    RP.merge_json_options
                      [
                        snapshot.provider.body;
                        model.body;
                        Option.bind variant (fun v -> v.body);
                        Some request.agent.request.body;
                      ]
                  in
                  let configured_base = RP.json_string_field "baseURL" settings in
                  let substitute base_url =
                    RP.substitute_variables config
                      ~provider_id:model.provider_id ~model_id:model.id
                      settings base_url
                  in
                  let base_required () =
                    Error
                      (RP.no_route
                         (Printf.sprintf
                            "Cannot initialize %s/%s: baseURL is required"
                            model.provider_id model.id))
                  in
                  (* Identity prepare (model-resolver.ts): filled
                     headers, and a named identity replaces the
                     configured key on every route. *)
                  let identity =
                    RP.identity_apply config snapshot headers
                  in
                  let finish ~base_url ~url ~auth ~auth_source ~credential_id
                      ?(wire_model_id = model.model_id)
                      ?(route_headers = [])
                      ?(require_assistant_content = false) () =
                    match identity with
                    | Error _ as error -> error
                    | Ok (headers, identity_auth) ->
                        let auth, auth_source, credential_id =
                          match identity_auth with
                          | Some override -> override
                          | None -> (auth, auth_source, credential_id)
                        in
                        Ok
                          {
                        snapshot;
                        model;
                        variant;
                        package;
                        route;
                        wire_model_id;
                        base_url;
                        url;
                        auth;
                        auth_source;
                        credential_id;
                        settings;
                        headers;
                        route_headers;
                        require_assistant_content;
                        body_overlay;
                            timeouts = RP.timeouts_of config settings model;
                          }
                  in
                  let with_secret ~env_names ~make_auth ~base_url ~url
                      ?wire_model_id ?route_headers
                      ?require_assistant_content () =
                    match identity with
                    | Ok (_, Some _) ->
                        finish ~base_url ~url
                          ~auth:Provider_transport.No_auth
                          ~auth_source:RP.Keyless ~credential_id:None
                          ?wire_model_id ?route_headers
                          ?require_assistant_content ()
                    | _ -> (
                        match
                          resolve_secret config snapshot model settings
                            ~env_names
                        with
                    | Error _ as error -> error
                    | Ok (secret, auth_source, credential_id) ->
                            finish ~base_url ~url
                              ~auth:(make_auth secret)
                              ~auth_source ~credential_id ?wire_model_id
                              ?route_headers ?require_assistant_content ())
                  in
                  (match route with
                   | Openai_responses -> (
                       let base =
                         RP.first_some
                           [
                             configured_base;
                             (if
                                package
                                = "@opencode/ai/providers/openai/responses"
                                || model.provider_id = "openai"
                              then Some Provider_responses.default_base_url
                              else None);
                           ]
                       in
                       match base with
                       | None -> base_required ()
                       | Some base -> (
                           match substitute base with
                           | Error _ as error -> error
                           | Ok base_url ->
                               with_secret
                                 ~env_names:
                                   (if snapshot.environment = [] then
                                      Provider_env.env_names model.provider_id
                                    else snapshot.environment)
                                 ~make_auth:(function
                                   | Some (secret, _) ->
                                       Provider_transport.openai_auth secret
                                   | None -> Provider_transport.No_auth)
                                 ~base_url
                                 ~url:(join_path base_url Provider_responses.path) ()))
                   | Cloudflare_workers_chat | Cloudflare_gateway_chat
                   | Cloudflare_gateway_responses
                   | Cloudflare_gateway_messages -> (
                       let gateway = route <> Cloudflare_workers_chat in
                       let native = gateway && configured_base = None in
                       let account_id =
                         RP.first_some
                           [
                             credential_metadata_string config snapshot
                               "accountId";
                             setting_string settings [ "accountId" ];
                             config.RP.getenv "CLOUDFLARE_ACCOUNT_ID";
                           ]
                       in
                       let gateway_id =
                         let raw =
                           RP.first_some
                             [
                               credential_metadata_string config snapshot
                                 "gatewayId";
                               setting_string settings [ "gatewayId" ];
                               config.RP.getenv "CLOUDFLARE_GATEWAY_ID";
                             ]
                         in
                         match Option.map String.trim raw with
                         | Some id when id <> "" -> id
                         | _ -> "default"
                       in
                       let config_error message =
                         Error
                           (error_of_provider
                              (Provider_openai.classify ~message ()))
                       in
                       let rest_base () =
                         match configured_base with
                         | Some base -> Ok base
                         | None -> (
                             match account_id with
                             | Some account ->
                                 Ok
                                   (Printf.sprintf
                                      "https://api.cloudflare.com/client/v4/accounts/%s/ai/v1"
                                      (encode_uri_component account))
                             | None ->
                                 config_error
                                   (if gateway then
                                      "CloudflareAIGateway.configure \
                                       requires accountId unless baseURL \
                                       is supplied"
                                    else
                                      "CloudflareWorkersAI.configure \
                                       requires accountId unless baseURL \
                                       is supplied"))
                       in
                       let located =
                         match route with
                         | Cloudflare_gateway_responses
                         | Cloudflare_gateway_messages
                           when native -> (
                             match account_id with
                             | None ->
                                 config_error
                                   "CloudflareAIGateway.configure \
                                    requires accountId unless baseURL is \
                                    supplied"
                             | Some account ->
                                 let segment =
                                   if
                                     route
                                     = Cloudflare_gateway_responses
                                   then "openai"
                                   else "anthropic/v1"
                                 in
                                 Ok
                                   (Printf.sprintf
                                      "https://gateway.ai.cloudflare.com/v1/%s/%s/%s"
                                      (encode_uri_component account)
                                      (encode_uri_component gateway_id)
                                      segment))
                         | _ -> rest_base ()
                       in
                       match located with
                       | Error _ as error -> error
                       | Ok base -> (
                           match substitute base with
                           | Error _ as error -> error
                           | Ok base_url ->
                               let strip_prefix prefix value =
                                 if RP.starts_with prefix value then
                                   String.sub value (String.length prefix)
                                     (String.length value
                                      - String.length prefix)
                                 else value
                               in
                               let wire_model_id =
                                 match route with
                                 | Cloudflare_gateway_responses when native ->
                                     strip_prefix "openai/" model.model_id
                                 | Cloudflare_gateway_messages when native ->
                                     strip_prefix "anthropic/"
                                       model.model_id
                                     |> String.map (function
                                          | '.' -> '-'
                                          | c -> c)
                                 | Cloudflare_gateway_chat ->
                                     strip_prefix "workers-ai/"
                                       model.model_id
                                 | _ -> model.model_id
                               in
                               let require_assistant_content =
                                 route = Cloudflare_workers_chat
                                 || (route = Cloudflare_gateway_chat
                                     && RP.starts_with "workers-ai/"
                                          model.model_id)
                               in
                               let option_headers =
                                 if not gateway then []
                                 else
                                   let number_string = function
                                     | Json.Number raw -> (
                                         match float_of_string_opt raw with
                                         | Some value
                                           when Float.is_integer value ->
                                             Some
                                               (string_of_int
                                                  (int_of_float value))
                                         | Some value ->
                                             Some (Printf.sprintf "%g" value)
                                         | None -> None)
                                     | _ -> None
                                   in
                                   let bool_string = function
                                     | Json.Bool value ->
                                         Some (string_of_bool value)
                                     | _ -> None
                                   in
                                   List.filter_map
                                     (fun (name, value) ->
                                       Option.map
                                         (fun value -> (name, value))
                                         value)
                                     [
                                       ( "cf-aig-metadata",
                                         Option.map Json.to_string
                                           (RP.json_field "metadata" settings)
                                       );
                                       ( "cf-aig-cache-ttl",
                                         Option.bind
                                           (RP.json_field "cacheTtl" settings)
                                           number_string );
                                       ( "cf-aig-cache-key",
                                         RP.json_string_field "cacheKey"
                                           settings );
                                       ( "cf-aig-skip-cache",
                                         Option.bind
                                           (RP.json_field "skipCache"
                                              settings)
                                           bool_string );
                                       ( "cf-aig-collect-log",
                                         Option.bind
                                           (RP.json_field "collectLog"
                                              settings)
                                           bool_string );
                                     ]
                               in
                               let route_headers =
                                 option_headers
                                 @
                                 if
                                   gateway
                                   && not
                                        (native
                                        && (route
                                            = Cloudflare_gateway_responses
                                            || route
                                               = Cloudflare_gateway_messages))
                                 then [ ("cf-aig-gateway-id", gateway_id) ]
                                 else []
                               in
                               let url =
                                 join_path base_url
                                   (match route with
                                    | Cloudflare_gateway_responses ->
                                        Provider_responses.path
                                    | Cloudflare_gateway_messages ->
                                        Provider_anthropic.path
                                    | _ -> Provider_openai.path)
                               in
                               let env_names =
                                 if gateway then
                                   [ "CLOUDFLARE_API_TOKEN"; "CF_AIG_TOKEN" ]
                                 else
                                   [
                                     "CLOUDFLARE_API_KEY";
                                     "CLOUDFLARE_WORKERS_AI_TOKEN";
                                     "CLOUDFLARE_API_TOKEN";
                                   ]
                               in
                               let make_auth secret =
                                 match secret with
                                 | None -> Provider_transport.No_auth
                                 | Some secret ->
                                     if
                                       native
                                       && (route
                                           = Cloudflare_gateway_responses
                                           || route
                                              = Cloudflare_gateway_messages)
                                     then
                                       Provider_transport.api_key
                                         ~header:"cf-aig-authorization"
                                         ~prefix:"Bearer " secret
                                     else
                                       Provider_transport.openai_auth secret
                               in
                               let finish_secret secret auth_source
                                   credential_id =
                                 finish ~base_url ~url
                                   ~auth:(make_auth secret) ~auth_source
                                   ~credential_id ~wire_model_id
                                   ~route_headers ~require_assistant_content
                                   ()
                               in
                               (match identity with
                                | Ok (_, Some _) ->
                                    finish_secret None RP.Keyless None
                                | _ -> (
                                    let stored =
                                      Credential.active_entry
                                        config.RP.credentials
                                        (RP.integration_id snapshot)
                                    in
                                    let stored_id =
                                      Option.map
                                        (fun (entry : Credential.entry) ->
                                          entry.id)
                                        stored
                                    in
                                    (* gatewayApiKey ?? apiKey, and the
                                       credential only replaces apiKey:
                                       an explicit gatewayApiKey wins
                                       over the stored credential too. *)
                                    match
                                      if gateway then
                                        setting_string settings
                                          [ "gatewayApiKey" ]
                                      else None
                                    with
                                    | Some secret ->
                                        finish_secret (Some secret)
                                          RP.Configured_settings stored_id
                                    | None -> (
                                        match stored with
                                        | Some entry -> (
                                            match
                                              RP.resolved_credential_value
                                                config entry
                                            with
                                            | Error _ as error -> error
                                            | Ok value -> (
                                                match value with
                                                | Credential.Key { key; _ }
                                                  when key <> "" ->
                                                    finish_secret (Some key)
                                                      (RP.Stored_credential
                                                         entry.id)
                                                      (Some entry.id)
                                                | Credential.OAuth
                                                    { access; _ }
                                                  when access <> "" ->
                                                    finish_secret
                                                      (Some access)
                                                      (RP.Stored_credential
                                                         entry.id)
                                                      (Some entry.id)
                                                | Credential.External _
                                                  when
                                                    snapshot.provider
                                                      .activation
                                                    = Models_catalog.Enabled
                                                  ->
                                                    finish_secret None
                                                      RP.Keyless
                                                      (Some entry.id)
                                                | _ ->
                                                    Error
                                                      (auth_error
                                                         "Authorization \
                                                          failed")))
                                        | None
                                          when explicit_keyless settings ->
                                            finish_secret None RP.Keyless None
                                        | None -> (
                                            match
                                              Provider_env.lookup
                                                ~getenv:config.RP.getenv
                                                env_names
                                            with
                                            | Some (name, secret) ->
                                                finish_secret (Some secret)
                                                  (RP.Environment name) None
                                            | None -> (
                                                match
                                                  setting_string settings
                                                    [
                                                      "apiKey"; "authToken";
                                                      "accessToken";
                                                    ]
                                                with
                                                | Some secret ->
                                                    finish_secret
                                                      (Some secret)
                                                      RP.Configured_settings
                                                      None
                                                | None ->
                                                    if
                                                      snapshot.provider
                                                        .activation
                                                      = Models_catalog.Enabled
                                                    then
                                                      finish_secret None
                                                        RP.Keyless None
                                                    else
                                                      Error
                                                        (RP.model_unavailable
                                                           model.provider_id
                                                           model.id))))))))))))
(* model-resolver.ts Resolved.credentialID: the active
   connection's credential id when the connection is a stored
   credential; env/configured/keyless/identity resolutions carry
   none. Resolving here mirrors prepare() reading the connection
   on every resolve. *)
let credential_id_of config request =
  match resolve config request with
  | Ok resolved -> resolved.credential_id
  | Error _ -> None

(* ---------- history lowering ---------- *)

let native_field native key field =
  match native with
  | Some fields -> (
      match List.assoc_opt key fields with
      | Some (Message.Object inner) -> List.assoc_opt field inner
      | _ -> None)
  | None -> None

let native_string native key field =
  match native_field native key field with
  | Some (Message.String value) -> Some value
  | _ -> None

let cloudflare_chat_body ~provider_id ~require_content
    (request : Session_runner.request) body =
  let replay =
    List.filter_map
      (function
        | Message.Assistant { content; _ } ->
            let details =
              List.find_map
                (function
                  | Message.Reasoning { native; _ } ->
                      native_field native provider_id "reasoningDetails"
                  | _ -> None)
                content
            in
            let field =
              List.find_map
                (function
                  | Message.Reasoning { native; _ } ->
                      native_string native provider_id "reasoningField"
                  | _ -> None)
                content
            in
            let opaque =
              List.find_map
                (function
                  | Message.Reasoning { native; _ } ->
                      native_string native provider_id "reasoningOpaque"
                  | _ -> None)
                content
            in
            if details = None && field = None && opaque = None then None
            else Some (details, field, opaque)
        | _ -> None)
      (Compaction.window_history request.history)
  in
  let queue = ref replay in
  match body with
  | Message.Object fields -> (
      match List.assoc_opt "messages" fields with
      | Some (Message.Array messages) ->
          let messages =
            List.map
              (fun message ->
                match message with
                | Message.Object mfields
                  when List.assoc_opt "role" mfields
                       = Some (Message.String "assistant") ->
                    let mfields =
                      if
                        require_content
                        && (List.assoc_opt "content" mfields = Some Message.Null
                            || List.assoc_opt "content" mfields = None)
                      then
                        ("content", Message.String "")
                        :: List.remove_assoc "content" mfields
                      else mfields
                    in
                    let mfields =
                      match !queue with
                      | [] -> mfields
                      | (details, field, opaque) :: rest ->
                          queue := rest;
                          let mfields =
                            match details with
                            | Some details ->
                                ("reasoning_details", details)
                                :: List.remove_assoc "reasoning_details"
                                     mfields
                            | None -> mfields
                          in
                          (match (field, opaque) with
                           | Some field, Some opaque ->
                               (field, Message.String opaque)
                               :: List.remove_assoc field mfields
                           | _ -> mfields)
                    in
                    Message.Object mfields
                | other -> other)
              messages
          in
          Message.Object
            (("messages", Message.Array messages)
             :: List.remove_assoc "messages" fields)
      | _ -> body)
  | body -> body

(* ---------- request construction ---------- *)

let remove_fields names = function
  | Message.Object fields ->
      Message.Object
        (List.filter (fun (name, _) -> not (List.mem name names)) fields)
  | body -> body

let set_field name value body =
  match remove_fields [ name ] body with
  | Message.Object fields -> Message.Object (fields @ [ (name, value) ])
  | body -> body

let effort_of resolved settings overlay =
  match
    RP.generation_string [ "reasoningEffort"; "reasoning_effort"; "effort" ]
      settings overlay
  with
  | Some _ as value -> value
  | None -> (
      match resolved.variant with
      | Some variant
        when List.mem variant.id
               [ "none"; "minimal"; "low"; "medium"; "high"; "xhigh"; "max" ] ->
          Some variant.id
      | _ -> None)

(* Hosted tool declarations from settings/body: a hostedTools array,
   or tools entries whose type is not function. *)
let hosted_declarations settings overlay =
  let from json =
    match RP.json_field "hostedTools" json with
    | Some (Json.Array items) -> List.map RP.message_json_of_json items
    | _ -> (
        match RP.json_field "tools" json with
        | Some (Json.Array items) ->
            items
            |> List.filter (fun item ->
                   RP.json_string_field "type" (Some item) <> Some "function")
            |> List.map RP.message_json_of_json
        | _ -> [])
  in
  match from overlay with [] -> from settings | hosted -> hosted

let strip_hosted_overlay overlay =
  match overlay with
  | Some (Json.Object fields) ->
      Some
        (Json.Object
           (fields
           |> List.filter (fun (name, _) -> name <> "hostedTools")
           |> List.map (fun (name, value) ->
                  if name = "tools" then
                    match value with
                    | Json.Array items ->
                        ( name,
                          Json.Array
                            (List.filter
                               (fun item ->
                                 RP.json_string_field "type" (Some item)
                                 = Some "function")
                               items) )
                    | _ -> (name, value)
                  else (name, value))))
  | other -> other

(* plugin/verbosity.ts hook: known OpenAI Responses models default
   textVerbosity low unless options/settings/variant set it. *)
let text_verbosity_of resolved settings overlay =
  match
    RP.generation_string [ "textVerbosity"; "verbosity" ] settings overlay
  with
  | Some _ as value -> value
  | None ->
      Verbosity.default ~package:resolved.package
        ~model_id:resolved.model.model_id ~options:overlay ~settings
        ~variant_settings:
          (Option.bind resolved.variant (fun v -> v.settings))

let strip_overlay_keys overlay keys =
  match overlay with
  | Some (Json.Object fields) ->
      Some
        (Json.Object
           (List.filter (fun (name, _) -> not (List.mem name keys)) fields))
  | other -> other

let body_of config (request : Session_runner.request) resolved =
  let settings = resolved.settings in
  let overlay = resolved.body_overlay in
  let max_tokens =
    RP.apply_output_cap ~cap:config.RP.output_cap
      (match
         RP.generation_int [ "maxTokens"; "max_tokens"; "maxOutputTokens" ]
           settings overlay
       with
       | Some value when value > 0 -> Some value
       | _ ->
           if config.RP.request_kind = "title"
              || config.RP.request_kind = "generate"
           then None
           else
             Some
               (RP.fitted_output_limit ~kind:config.RP.request_kind
                  ~tools:
                    (if resolved.model.capabilities.tools then config.RP.tools
                     else [])
                  resolved.model request))
  in
  let temperature =
    if resolved.model.capabilities.temperature = Some false then None
    else RP.generation_float [ "temperature" ] settings overlay
  in
  let tools =
    if resolved.model.capabilities.tools then
      Provider3_wire.project_tools
        ?sanitizer:(Provider3_wire.sanitizer_of_settings settings)
        ?protocol_sanitizer:
          (if
             List.mem resolved.model.provider_id
               [ "moonshotai"; "moonshotai-cn"; "kimi-for-coding" ]
           then Some "moonshot"
           else None)
        ~model_id:resolved.model.model_id config.RP.tools
    else []
  in
  let top_p = RP.generation_float [ "topP"; "top_p" ] settings overlay in
  let paths = config.RP.attachment_paths request.history in
  let hosted_decls = hosted_declarations settings overlay in
  let hosted_tools =
    Provider3_wire.validate_hosted
      ~kind:
        (match resolved.route with
         | Openai_responses | Cloudflare_gateway_responses ->
             Provider3_wire.Hosted_responses
         | Cloudflare_workers_chat | Cloudflare_gateway_chat ->
             Provider3_wire.Hosted_chat
         | Cloudflare_gateway_messages -> Provider3_wire.Hosted_anthropic)
      ~model_id:resolved.model.model_id
      ?sanitizer:(Provider3_wire.sanitizer_of_settings settings)
      hosted_decls
  in
  let hosted_items = RP.hosted_items request in
  let hosted_ids =
    List.filter_map
      (function
        | Message.Object fields -> (
            match List.assoc_opt "id" fields with
            | Some (Message.String id) -> Some id
            | _ -> None)
        | _ -> None)
      hosted_items
  in
  let async_enabled =
    Ai_async_tools.async_enabled_for_catalog
      ~catalog_async:resolved.model.capabilities.tools_async
      ~protocol_async_tools:
        (match resolved.route with
         | Openai_responses | Cloudflare_gateway_responses -> true
         | _ -> false)
      ~provider:resolved.model.provider_id
      ~model_id:resolved.model.model_id ~settings
  in
  let body =
    match resolved.route with
    | Openai_responses | Cloudflare_gateway_responses ->
        let native = Provider3_wire.responses_native settings overlay in
        (* Persistent reasoning is OpenAI-protocol only: generic
           Open Responses routes (Vertex/Bedrock/Venice/xAI/
           openai-compatible) ignore experimental.persistentReasoning
           instead of sending clock/experimental wire fields. *)
        let persistent_deadline =
          if openai_protocol_route resolved then begin
            Provider3_wire.validate_persistent_deadline native;
            native.persistent_deadline
          end
          else None
        in
        let persistent_requested = persistent_deadline <> None in
        let keep_effort_markers, frozen_effort =
          Provider3_wire.effort_plan
            ~protocol:
              (match resolved.route with
               | Openai_responses | Cloudflare_gateway_responses ->
                   Effort_updates.Openai_responses
               | _ -> Effort_updates.Open_responses)
            ~model_id:resolved.model.model_id
            ?updates_override:
              (Provider3_wire.effort_override resolved.model settings)
            ?context_management:
              (if native.context_management = [] then None
               else
                 Some
                   (Message.Array
                      (List.map
                         (fun threshold ->
                           Message.Object
                             (Provider_responses.opt_int_field
                                "compact_threshold" threshold
                                [
                                  ( "type",
                                    Message.String "compaction" );
                                ]))
                         native.context_management)))
            ?reasoning_mode:native.reasoning_mode
            ?body_reasoning_mode:
              (Provider3_wire.body_reasoning_mode overlay)
            ~persistent_reasoning:persistent_requested
            ~current:(effort_of resolved settings overlay) request.history
            request.model
        in
        (if
           persistent_deadline <> None
           && RP.generation_string [ "truncation" ] settings overlay
              = Some "auto"
         then
           failwith
             "OpenAI persistent reasoning requires truncation: \
              \"disabled\"");
        let options =
          {
            Provider_responses.default_options with
            (* statelessResponses default: store false +
               include reasoning.encrypted_content, unless settings
               or overlay explicitly override. *)
            store =
              Some
                (Option.value
                   (RP.first_some
                      [ RP.json_bool_field "store" overlay;
                        RP.json_bool_field "store" settings ])
                   ~default:false);
            metadata = RP.metadata_pairs settings overlay;
            safety_identifier =
              RP.generation_string [ "safetyIdentifier" ] settings overlay;
            include_obfuscation =
              (match RP.json_field "streamOptions" overlay with
               | Some json -> RP.json_bool_field "includeObfuscation" (Some json)
               | None -> (
                   match RP.json_field "streamOptions" settings with
                   | Some json ->
                       RP.json_bool_field "includeObfuscation" (Some json)
                   | None -> None));
            top_logprobs =
              RP.generation_int [ "topLogprobs" ] settings overlay;
            include_ =
              Some
                (Option.value
                   (RP.string_list_field "include" settings overlay)
                   ~default:[ "reasoning.encrypted_content" ]);
            reasoning_effort = frozen_effort;
            reasoning_summary =
              RP.generation_string [ "reasoningSummary" ] settings overlay;
            text_verbosity = text_verbosity_of resolved settings overlay;
            service_tier =
              RP.generation_string [ "serviceTier" ] settings overlay;
            truncation =
              RP.generation_string [ "truncation" ] settings overlay;
            max_tool_calls =
              RP.generation_int [ "maxToolCalls" ] settings overlay;
            parallel_tool_calls =
              RP.first_some
                [ RP.json_bool_field "parallelToolCalls" overlay;
                  RP.json_bool_field "parallelToolCalls" settings ];
          }
        in
        Provider_responses.body
          {
            (Provider_responses.default_request
               ~provider:resolved.model.provider_id
               ~model:resolved.wire_model_id
               (RP.openai_messages ?paths ~exclude_result_ids:hosted_ids
                  ~keep_effort_markers ~async_enabled ~include_hosted:true
                  request))
            with
            Provider_responses.tools;
            max_output_tokens = max_tokens;
            temperature;
            top_p;
            presence_penalty =
              RP.generation_float
                [ "presencePenalty"; "presence_penalty" ]
                settings overlay;
            frequency_penalty =
              RP.generation_float
                [ "frequencyPenalty"; "frequency_penalty" ]
                settings overlay;
            prompt_cache_key =
              RP.responses_prompt_cache_key config request
                ~provider_id:resolved.model.provider_id
                ~package:resolved.package ~settings;
            reasoning_mode = native.reasoning_mode;
            reasoning_context = native.reasoning_context;
            context_management = native.context_management;
            persistent_deadline;
            hosted_tools;
            (* Hosted items ride inline at their history position
               (Assistant_hosted), not tail-appended. *)
            hosted_items = [];
            (* Generic Open Responses adapters (Vertex/Bedrock
               Mantle) have no nativeTool: provider-native tool
               definitions reject instead of lowering. *)
            native_tool_key = Some "openai";
            freeform_formats =
              Option.value resolved.model.capabilities.tools_freeform
                ~default:[];
            tool_updates = resolved.model.capabilities.tools_updates;
            tool_update_extension =
              List.mem resolved.model.provider_id
                [ "openai"; "azure"; "opencode"; "cloudflare-ai-gateway" ];
            options;
          }
    | Cloudflare_workers_chat | Cloudflare_gateway_chat ->
        let body =
          Provider_openai.body
            {
              (Provider_openai.default_request
                 ~provider:resolved.model.provider_id
                 ~model:resolved.wire_model_id
                 (RP.openai_messages ?paths request))
              with
              Provider_openai.base_url = resolved.base_url;
              tools;
              max_tokens;
              temperature;
              top_p;
              frequency_penalty =
                RP.generation_float
                  [ "frequencyPenalty"; "frequency_penalty" ]
                  settings overlay;
              presence_penalty =
                RP.generation_float
                  [ "presencePenalty"; "presence_penalty" ]
                  settings overlay;
              seed = RP.generation_int [ "seed" ] settings overlay;
              stop = RP.generation_stop settings overlay;
              reasoning_effort = effort_of resolved settings overlay;
              service_tier =
                RP.generation_string [ "serviceTier" ] settings overlay;
              parallel_tool_calls =
                RP.first_some
                  [ RP.json_bool_field "parallelToolCalls" overlay;
                    RP.json_bool_field "parallelToolCalls" settings ];
              metadata = RP.metadata_pairs settings overlay;
              safety_identifier =
                RP.generation_string [ "safetyIdentifier" ] settings overlay;
              verbosity = text_verbosity_of resolved settings overlay;
              (* Cloudflare chat is OpenAIChat without an affinity
                 capability: only compatibility opt-in sends it. *)
              prompt_cache_key =
                RP.chat_prompt_cache_key config request
                  ~provider_id:resolved.model.provider_id
                  ~package:resolved.package ~settings;
              freeform_formats =
                Option.value resolved.model.capabilities.tools_freeform
                  ~default:[];
              system_updates =
                resolved.model.capabilities.system_updates = Some true;
              (* cloudflare_chat_body injects the replay itself. *)
              reasoning_replay = false;
            }
        in
        cloudflare_chat_body ~provider_id:resolved.model.provider_id
          ~require_content:resolved.require_assistant_content request body
    | Cloudflare_gateway_messages ->
        let keep_effort_markers, frozen_effort =
          Provider3_wire.effort_plan
            ~protocol:Effort_updates.Anthropic_messages
            ~model_id:resolved.model.model_id
            ?updates_override:
              (Provider3_wire.effort_override resolved.model settings)
            ~current:(effort_of resolved settings overlay) request.history
            request.model
        in
        Provider_anthropic.body
          {
            (Provider_anthropic.default_request
               ~provider:resolved.model.provider_id
               ~model:resolved.wire_model_id
               (RP.anthropic_messages ?paths ~keep_effort_markers
                  ~metadata_key:"cloudflare-ai-gateway" request))
            with
            Provider_anthropic.system = RP.anthropic_system request;
            cache = RP.cache_policy_of_settings settings;
            cache_explicit = RP.cache_explicit_of_settings settings;
            tools;
            max_tokens;
            temperature;
            top_p;
            top_k = RP.generation_int [ "topK"; "top_k" ] settings overlay;
            stop_sequences = RP.generation_stop settings overlay;
            output_effort = frozen_effort;
            block_binding_capability =
              resolved.model.capabilities.reasoning_block_binding;
          }
  in
  let body =
    match resolved.route with
    | Openai_responses | Cloudflare_gateway_responses -> body
    | Cloudflare_workers_chat | Cloudflare_gateway_chat
    | Cloudflare_gateway_messages ->
        Provider3_wire.append_hosted Provider3_wire.Tools_array body
          hosted_tools
  in
  let overlay =
    strip_overlay_keys (strip_hosted_overlay overlay)
      ([
         "accountId"; "gatewayId"; "gatewayApiKey"; "queryParams";
         "project"; "location"; "metadata"; "cacheTtl"; "cacheKey";
         "skipCache"; "collectLog"; "parallelToolCalls"; "serviceTier";
         "promptCacheKey"; "previousInteractionId"; "thinkingLevel";
         "thinkingSummaries"; "safetySettings";
       ]
       )
  in
  let body = RP.apply_body_overlay body overlay in
  let body =
    if async_enabled then
      RP.mark_async_responses_body ~tools:config.RP.tools ~settings
        ~history:request.history body
    else body
  in
  RP.force_stream_and_model body resolved.wire_model_id

let prepare_extended config (request : Session_runner.request) resolved =
  let request = RP.optimize_system config request resolved.model in
  (* model-request.ts prepare: unsupportedParts, then boundMedia
     with learned caps. *)
  let history =
    Media_lowering.unsupported_history
      ~capabilities_input:resolved.model.capabilities.input
      ~provider:(Some resolved.model.provider_id)
      ~api:
        (Some
           (match resolved.route with
            | Openai_responses | Cloudflare_gateway_responses -> "responses"
            | Cloudflare_workers_chat | Cloudflare_gateway_chat ->
                "chat-completions"
            | Cloudflare_gateway_messages -> "messages"))
      request.history
  in
  let history, _sent =
    Media_limit_wire.bound_history ~session_id:request.session_id
      ~route:
        (Media_limit_wire.route ~provider_id:resolved.model.provider_id
           ~model_id:resolved.model.model_id ~base_url:resolved.base_url)
      history
  in
  let request = { request with history } in
  let body = Provider_openai.json_to_string (body_of config request resolved) in
  let user_headers =
    (* Native Cloudflare passthrough auth replaces caller auth
       headers; keyless caller headers stay untouched. *)
    match resolved.auth with
    | Provider_transport.Api_key { header; _ }
      when String.lowercase_ascii header = "cf-aig-authorization" ->
        List.filter
          (fun (name, _) ->
            not
              (List.mem (String.lowercase_ascii name)
                 [ "authorization"; "x-api-key"; "cf-aig-authorization" ]))
          resolved.headers
    | _ -> resolved.headers
  in
  let headers =
    RP.merge_header_options
      [
        (match resolved.route with
         | Cloudflare_gateway_messages -> Some Provider_anthropic.headers
         | _ -> None);
        Some resolved.route_headers;
        Some user_headers;
        Some (RP.session_headers config request);
      ]
  in
  let requested_encoding =
    RP.encoding_of config resolved.settings
      ~provider_id:resolved.model.provider_id ~base_url:resolved.base_url
  in
  let headers, auth = (headers, resolved.auth) in
  let encoding = requested_encoding in
  let headers, auth =
    RP.gateway_header_move config resolved.snapshot
      ~package:resolved.package ~settings:resolved.settings ~headers ~auth
  in
  let transport_request =
    Provider_transport.make_request ~url:resolved.url ~body ~headers ~auth
      ~timeouts:resolved.timeouts ?encoding ~curl_path:config.RP.curl_path ()
  in
  (resolved, transport_request)

let prepare_inner config (request : Session_runner.request) =
  let extended =
    match select_model config request with
    | Ok (snapshot, model, _) -> (
        match RP.package_of snapshot model with
        | Some package ->
            route_of_package_model package model.model_id <> None
        | None -> false)
    | Error _ -> false
  in
  if not extended then
    match RP.prepare config request with
    | Ok (resolved, transport_request) -> Ok (Legacy (resolved, transport_request))
    | Error _ as error -> error
  else
    match resolve config request with
    | Error _ as error -> error
    | Ok resolved ->
        let resolved, transport_request =
          prepare_extended config request resolved
        in
        Ok (Extended (resolved, transport_request))

(* ---------- transport wrappers ---------- *)

exception Provider_failure of Provider_openai.error

let stream_sse_parser ?include_done ?terminal
    (transport_request : Provider_transport.request) ~step ~finish ~on_event =
  let emit events = List.iter on_event events in
  let info = ref None in
  let attach (e : Provider_openai.error) =
    match (e.http, !info) with
    | None, Some (info : Provider_transport.response_info) ->
        Provider_openai.with_http e ~url:transport_request.url
          ~status:info.status ~headers:info.headers
    | _ -> e
  in
  try
    match
      Provider_transport.send_sse ?include_done ?terminal
        ~on_info:(fun received -> info := Some received)
        transport_request ~on_payload:(fun payload ->
          match step payload with
          | Ok events -> emit events
          | Error e ->
              raise
                (Provider_failure
                   (if e.Provider_openai.body = None then
                      { e with Provider_openai.body = Some payload }
                    else e)))
    with
    | Error e -> Error (RP.error_of_transport e)
    | Ok _ -> (
        match finish () with
        | Ok events ->
            emit events;
            Ok ()
        | Error e -> Error (error_of_provider (attach e)))
  with Provider_failure e -> Error (error_of_provider (attach e))

let stream_responses ?(metadata_key = "openresponses") ?include_raw
    ?hosted ?(custom_tools = []) transport_request ~on_event =
  let parser =
    Provider_responses.create_parser ~metadata_key ?include_raw ?hosted
      ~custom_tools ()
  in
  stream_sse_parser ~terminal:Stream.responses_terminal transport_request
    ~step:(Provider_responses.step parser)
    ~finish:(fun () ->
      if parser.finished then Ok []
      else
        Error
          {
            Provider_openai.message =
              "The stream ended without a finish event.";
            problem = "incomplete-stream";
            status = None;
            code = None; retry_after_ms = None; body = None; http = None; cause = None;
          })
    ~on_event

let stream_cloudflare_chat ~metadata_key ?(include_raw = false) ?custom_tools
    transport_request ~on_event =
  let parser =
    Provider_openai.create_parser ~metadata_key ~include_raw ?custom_tools ()
  in
  let details = ref [] in
  let scalar_field = ref None in
  let scalar_text = Buffer.create 64 in
  let decorate events =
    List.map
      (function
        | Turn.Reasoning_end r ->
            let fields = [] in
            let fields =
              if !details = [] then fields
              else
                fields
                @ [
                    ( "reasoningDetails",
                      Message.Array (List.rev !details) );
                  ]
            in
            let fields =
              match !scalar_field with
              | Some field ->
                  fields
                  @ [
                      ("reasoningField", Message.String field);
                      ( "reasoningOpaque",
                        Message.String (Buffer.contents scalar_text) );
                    ]
              | None -> fields
            in
            if fields = [] then Turn.Reasoning_end r
            else
              Turn.Reasoning_end
                {
                  r with
                  native =
                    Some
                      ((metadata_key, Message.Object fields)
                       :: List.filter
                            (fun (k, _) -> k <> metadata_key)
                            (Option.value r.native ~default:[]));
                }
        | event -> event)
      events
  in
  let capture payload =
    match Stream.Json.parse_opt payload with
    | Some json -> (
        match Provider_openai.field "choices" json with
        | Some (Message.Array (choice :: _)) -> (
            match Provider_openai.field "delta" choice with
            | Some delta ->
                (match Provider_openai.field "reasoning_details" delta with
                 | Some (Message.Array items) ->
                     details := List.rev_append items !details
                 | _ -> ());
                List.iter
                  (fun field ->
                    match Provider_openai.string_field field delta with
                    | Some text when text <> "" ->
                        scalar_field := Some field;
                        Buffer.add_string scalar_text text
                    | _ -> ())
                  [ "reasoning_content"; "reasoning"; "reasoning_text" ]
            | None -> ())
        | _ -> ())
    | None -> ()
  in
  stream_sse_parser ~include_done:true ~terminal:Stream.done_terminal
    transport_request
    ~step:(fun payload ->
      capture payload;
      match Provider_openai.step parser payload with
      | Ok events -> Ok (decorate events)
      | Error _ as error -> error)
    ~finish:(fun () ->
      match Provider_openai.finish_events parser with
      | Ok events -> Ok (decorate events)
      | Error _ as error -> error)
    ~on_event

(* Adapter media lowering raises Failure with the original
   invalidRequest wording. *)
let prepare config request =
  try prepare_inner config request
  with Failure message ->
    Error
      (RP.make_provider_error ~type_:"provider.invalid-request" ~message ())

let stream ?on_event ?(include_raw = false) config request =
  (* runner/{llm,step}.ts recoverMedia, as in Runner_provider. *)
  let rec attempt recoveries =
    match prepare config request with
    | Error _ as error -> error
    | Ok (Legacy (resolved, transport_request)) ->
        RP.stream ?on_event ~include_raw ~prepared:(resolved, transport_request) config request
    | Ok (Extended (resolved, transport_request)) ->
      let events = ref [] in
      let emit event =
        events := event :: !events;
        config.RP.on_event event;
        Option.iter (fun callback -> callback event) on_event
      in
      let custom_tools =
        Provider_responses.custom_tools config.RP.tools
          (Option.value resolved.model.capabilities.tools_freeform ~default:[])
      in
      let result =
        match resolved.route with
        | Openai_responses ->
            stream_responses ~include_raw
              ?hosted:(responses_hosted resolved) ~custom_tools
              transport_request ~on_event:emit
        | Cloudflare_workers_chat | Cloudflare_gateway_chat ->
            stream_cloudflare_chat
              ~metadata_key:resolved.model.provider_id ~include_raw
              ~custom_tools transport_request ~on_event:emit
        | Cloudflare_gateway_responses ->
            stream_responses ~metadata_key:"cloudflare-ai-gateway"
              ~include_raw ~hosted:Provider_responses.openai_hosted
              ~custom_tools transport_request ~on_event:emit
        | Cloudflare_gateway_messages -> (
            match
              Provider_transport.stream_anthropic
                ~metadata_key:"cloudflare-ai-gateway" ~include_raw
                transport_request ~on_event:emit
            with
            | Ok _ -> Ok ()
            | Error error -> Error (RP.error_of_transport error))
      in
      (match result with
       | Ok () -> Ok (List.rev !events)
       | Error error ->
           let route =
             Media_limit_wire.route
               ~provider_id:resolved.model.provider_id
               ~model_id:resolved.model.model_id
               ~base_url:resolved.base_url
           in
           let _history, sent =
             Media_limit_wire.bound_history
               ~session_id:request.session_id ~route request.history
           in
           if
             recoveries > 0 && !events = []
             && Media_limit_wire.record_failure
                  ~session_id:request.session_id ~route
                  ~problem:error.error.type_ ~message:error.error.message
                  ~sent
           then attempt (recoveries - 1)
           else Error error)
  in
  attempt Media_limit_wire.max_media_recoveries

let provider config request = stream config request

let make_provider = provider

(* Native provider compaction (compaction.ts compactNatively):
   trigger when the route supports it (retained user messages
   precede the checkpoint), else the endpoint replacement
   window, else the original unsupported wording. The request
   is the unchanged window through the same Responses lowering
   as a turn; the body overlay rides along as prepared.options. *)
let compact_native config (request : Session_runner.request) ~retained =
  let legacy_unsupported =
    match select_model config request with
    | Ok (snapshot, model, _variant) -> (
        match RP.package_of snapshot model with
        | Some package
          when route_of_package_model package model.model_id = None -> (
            match RP.route_of_package package with
            | Some route ->
                Some
                  (RP.make_provider_error
                     ~type_:"provider.unsupported-operation"
                     ~message:
                       (Printf.sprintf
                          "Native compaction is not supported for %s/%s"
                          model.provider_id (RP.route_api_name route))
                     ())
            | None -> None)
        | _ -> None)
    | Error _ -> None
  in
  match legacy_unsupported with
  | Some error -> Error error
  | None -> (
  match resolve config request with
  | Error _ as error -> error
  | Ok resolved -> (
      let package = RP.normalize_package resolved.package in
      let api =
        if resolved.route <> Openai_responses then None
        else if Provider_openai.contains_ci package "azure" then
          Some Provider_compact.Azure_responses
        else if Provider_openai.contains_ci package "xai" then
          Some Provider_compact.Xai_responses
        else Some Provider_compact.Openai_responses
      in
      match api with
      | None ->
          Error
            (RP.make_provider_error
               ~type_:"provider.unsupported-operation"
               ~message:
                 (Printf.sprintf
                    "Native compaction is not supported for %s/%s"
                    resolved.model.provider_id
                    (route_to_string resolved.route))
               ())
      | Some api ->
          let paths = config.RP.attachment_paths request.history in
          let hosted_items = RP.hosted_items request in
          let hosted_ids =
            List.filter_map
              (function
                | Message.Object fields -> (
                    match List.assoc_opt "id" fields with
                    | Some (Message.String id) -> Some id
                    | _ -> None)
                | _ -> None)
              hosted_items
          in
          let responses_request =
            {
              (Provider_responses.default_request
                 ~provider:resolved.model.provider_id
                 ~model:resolved.model.model_id
                 (RP.openai_messages ?paths
                    ~exclude_result_ids:hosted_ids ~include_hosted:true
                    request))
              with
              Provider_responses.tools =
                (if resolved.model.capabilities.tools then config.RP.tools
                 else []);
              prompt_cache_key =
                RP.responses_prompt_cache_key config request
                  ~provider_id:resolved.model.provider_id
                  ~package:resolved.package ~settings:resolved.settings;
              hosted_tools =
                hosted_declarations resolved.settings resolved.body_overlay;
              hosted_items = [];
              (* /compact persistent transform lives in
                 Provider_compact.endpoint_body; xAI has no
                 persistent reasoning. *)
              persistent_deadline =
                (match api with
                 | Provider_compact.Xai_responses
                 | Provider_compact.Unsupported_api _ -> None
                 | Provider_compact.Openai_responses
                 | Provider_compact.Azure_responses ->
                     let native =
                       Provider3_wire.responses_native resolved.settings
                         resolved.body_overlay
                     in
                     Provider3_wire.validate_persistent_deadline native;
                     native.persistent_deadline);
              freeform_formats =
                Option.value resolved.model.capabilities.tools_freeform
                ~default:[];
              options =
                {
                  Provider_responses.default_options with
                  store = Some false;
                  include_ = Some [ "reasoning.encrypted_content" ];
                  reasoning_effort =
                    effort_of resolved resolved.settings
                      resolved.body_overlay;
                };
            }
          in
          let headers, auth =
            RP.gateway_header_move config resolved.snapshot
              ~package:resolved.package ~settings:resolved.settings
              ~headers:resolved.headers ~auth:resolved.auth
          in
          let compact_config =
            {
              (Provider_compact.default_config
                 ~base_url:resolved.base_url)
              with
              headers;
              auth;
              timeouts = resolved.timeouts;
              curl_path = config.RP.curl_path;
              encoding =
                RP.encoding_of config resolved.settings
                  ~provider_id:resolved.model.provider_id
                  ~base_url:resolved.base_url;
            }
          in
          let overlay =
            Option.map RP.message_json_of_json resolved.body_overlay
          in
          let mechanism =
            if Provider_compact.can_compact ~mechanism:"trigger" api then
              Some "trigger"
            else None
          in
          match
            Provider_compact.compact compact_config api ?mechanism
              ?overlay responses_request
          with
          | Error error -> Error (error_of_provider error)
          | Ok (`Trigger response) ->
              Ok
                ( retained
                  @ [ Provider_compact.checkpoint_json response.checkpoint ],
                  response.usage )
          | Ok (`Endpoint response) ->
              Ok
                ( Provider_compact.replacement_window_json
                    response.replacement,
                  response.usage )) )
