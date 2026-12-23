(* par687: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/{model,free_models,
   variant,go_upsell}.rs, dialogs/integration/{mod,form}.rs,
   crates/ui/src/form.rs, crates/local/src/model_pref.rs,
   packages/core/src/plugin/provider/{litellm,bifrost,portkey,
   kong,azure,gateway}.ts; recent test_par675/679/683.ml
   checked first).

   Gaps fixed: the gateway plugins' key methods ask for the
   gateway URL first (litellm/bifrost/portkey/kong baseURLField,
   the answer stored as credential metadata), but only LiteLLM's
   browser method carried the form here, so a key connect never
   collected the URL discovery later reads. And no form dropped
   when config or the environment already named the gateway (or
   the Azure resource), where the original registers the method
   formless because the field would collect an ignored value. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par687: " ^ name)

let only_field integration method_id =
  match Connect.oauth_form integration method_id with
  | Some [ field ] -> field
  | _ -> failwith ("par687: form " ^ integration ^ "/" ^ method_id)

(* --- gateway key forms (provider/{litellm,bifrost,portkey,
   kong}.ts baseURLField) --- *)

let () =
  let field = only_field "litellm" "key" in
  check "litellm key asks the proxy url"
    (field.key = "baseURL" && field.title = Some "LiteLLM proxy URL"
    && field.placeholder = Some "e.g. http://localhost:4000"
    && field.pattern = Some "^https?://\\S+$" && field.required);
  check "litellm key form is the browser form"
    (Connect.oauth_form "litellm" "key"
     = Connect.oauth_form "litellm" "browser");
  let field = only_field "bifrost" "key" in
  check "bifrost key asks the gateway url"
    (field.key = "baseURL" && field.title = Some "Bifrost gateway URL"
    && field.placeholder = Some "e.g. http://localhost:8080"
    && field.pattern = Some "^https?://\\S+$" && field.required);
  let field = only_field "portkey" "key" in
  check "portkey key url is optional, cloud placeholder"
    (field.key = "baseURL"
    && field.title = Some "Gateway URL, for a self-hosted Portkey gateway"
    && field.placeholder = Some "https://api.portkey.ai/v1"
    && field.pattern = Some "^https?://\\S+$" && not field.required);
  let field = only_field "kong" "key" in
  check "kong key asks the route url as a uri"
    (field.key = "baseURL" && field.title = Some "Kong route URL"
    && field.description = Some "The route's URL without /chat/completions"
    && field.placeholder = Some "e.g. https://kong.example.com/openai"
    && field.format = Some "uri" && field.pattern = None && field.required);
  (* the builtin rows carry the forms on their key methods *)
  let builtin = Connect.builtin_integrations ~connections_of:(fun _ -> []) in
  List.iter
    (fun id ->
      let row = List.find (fun item -> item.Connect.id = id) builtin in
      check ("builtin " ^ id ^ " key form")
        (List.exists
           (function
             | Auth_login.Key_method { form = Some [ field ]; _ } ->
                 field.key = "baseURL"
             | _ -> false)
           row.Connect.methods))
    [ "litellm"; "bifrost"; "portkey"; "kong" ]

(* --- preset: config/env already names the gateway, so the
   form drops (litellm.ts gatewayURL(config) ??
   gatewayURL(first truthy env); bifrost/portkey/kong
   gatewayURL(config ?? env)) --- *)

let preset id config env =
  Connect.gateway_base_url_preset ~integration_id:id
    ~config_base_url:config ~getenv:(fun name -> List.assoc_opt name env)

let url text = Some (Json.String text)

let () =
  check "litellm config url presets"
    (preset "litellm" (url "http://localhost:4000") []);
  check "litellm env url presets, second name"
    (preset "litellm" None [ ("LITELLM_PROXY_URL", "http://gw:4000/v1") ]);
  check "litellm empty first env falls to the second"
    (preset "litellm" None
       [ ("LITELLM_BASE_URL", ""); ("LITELLM_PROXY_URL", "http://gw:4000") ]);
  check "litellm invalid first env masks the second"
    (not
       (preset "litellm" None
          [
            ("LITELLM_BASE_URL", "not a url");
            ("LITELLM_PROXY_URL", "http://gw:4000");
          ]));
  check "litellm unusable config still falls through to env"
    (preset "litellm" (url "not a url")
       [ ("LITELLM_BASE_URL", "http://gw:4000") ]);
  check "litellm non-string config falls through to env"
    (preset "litellm" (Some (Json.Number "4000"))
       [ ("LITELLM_BASE_URL", "http://gw:4000") ]);
  check "litellm nothing preset"
    (not (preset "litellm" None []));
  check "kong env url presets"
    (preset "kong" None [ ("KONG_BASE_URL", "https://kong.example.com") ]);
  check "kong present-but-empty config blocks the env"
    (not
       (preset "kong" (url "")
          [ ("KONG_BASE_URL", "https://kong.example.com") ]));
  check "kong non-string config blocks the env"
    (not
       (preset "kong" (Some (Json.Number "1"))
          [ ("KONG_BASE_URL", "https://kong.example.com") ]));
  check "portkey config url presets"
    (preset "portkey" (url "https://gw.example.com/v1") []);
  check "bifrost env url presets"
    (preset "bifrost" None [ ("BIFROST_BASE_URL", "http://localhost:8080") ]);
  check "bifrost ftp config is no preset"
    (not (preset "bifrost" (url "ftp://gw") []));
  check "other integrations never preset"
    (not (preset "openai" (url "http://gw") [ ("OPENAI_BASE_URL", "http://gw") ]))

(* --- azure configuredResource: settings.resourceName
   non-blank, either resource env, or any settings.baseURL
   string drops the resourceName form --- *)

let azure resource base env =
  Connect.azure_resource_preset ~config_resource_name:resource
    ~config_base_url:base ~getenv:(fun name -> List.assoc_opt name env)

let () =
  check "azure nothing configured" (not (azure None None []));
  check "azure config resource presets"
    (azure (url "my-models") None []);
  check "azure blank config resource does not preset"
    (not (azure (url "  ") None []));
  check "azure env resource presets"
    (azure None None [ ("AZURE_RESOURCE_NAME", "my-models") ]);
  check "azure empty first env masks the second"
    (not
       (azure None None
          [
            ("AZURE_RESOURCE_NAME", "");
            ("AZURE_COGNITIVE_SERVICES_RESOURCE_NAME", "my-models");
          ]));
  check "azure second env presets alone"
    (azure None None
       [ ("AZURE_COGNITIVE_SERVICES_RESOURCE_NAME", "my-models") ]);
  check "azure any baseURL string presets, even empty"
    (azure None (url "") []);
  check "azure non-string baseURL does not preset"
    (not (azure None (Some (Json.Number "1")) []))
