open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("check failed: " ^ name)
let json s = match Json.parse s with Ok j -> j | Error _ -> failwith "json"

let variant_ids variants =
  List.map (fun (v : Variant.variant) -> v.id) variants

let () =
  (* --- Persistent variant on Responses (#74258) --- *)
  let supports =
    Variant.supports
      (json
         {|{"supported":true,"effort":["low","high","max","disabled"]}|})
  in
  let responses =
    Variant.resolve ~supports
      {
        Variant.provider_id = "acme";
        id = "resp-1";
        model_id = Some "resp-1";
        package = Some "@opencode/ai/providers/openai-compatible/responses";
        limit_output = 32000;
      }
  in
  check "responses persistent last"
    (variant_ids responses = [ "low"; "high"; "max"; "persistent" ]);
  let persistent = List.nth responses 3 in
  check "persistent spells disabled effort"
    (Option.map Json.to_string persistent.settings
     = Some
         {|{"reasoningEffort":"disabled","reasoningSummary":"auto","include":["reasoning.encrypted_content"]}|});
  (* Open Responses providers (xai etc.) gain it too. *)
  let xai =
    Variant.resolve ~supports
      {
        Variant.provider_id = "xai";
        id = "grok-x";
        model_id = Some "grok-x";
        package = Some "@opencode/ai/providers/xai";
        limit_output = 32000;
      }
  in
  check "open responses persistent"
    (variant_ids xai = [ "low"; "high"; "max"; "persistent" ]);
  (* Chat keeps its own list: no Persistent, disabled stays. *)
  let chat =
    Variant.resolve ~supports
      {
        Variant.provider_id = "acme";
        id = "chat-1";
        model_id = Some "chat-1";
        package = Some "@opencode/ai/providers/openai-compatible";
        limit_output = 32000;
      }
  in
  check "chat no persistent"
    (variant_ids chat = [ "low"; "high"; "max"; "disabled" ]);
  (* A configured/catalog list without disabled offers none. *)
  let capped =
    Variant.resolve
      ~supports:
        (Variant.supports
           (json {|{"supported":true,"effort":["low","high","xhigh"]}|}))
      {
        Variant.provider_id = "acme";
        id = "resp-1";
        model_id = Some "resp-1";
        package = Some "@opencode/ai/providers/openai/responses";
        limit_output = 32000;
      }
  in
  check "explicit list caps variants"
    (variant_ids capped = [ "low"; "high"; "xhigh" ]);
  (* Effort markers: persistent is disabled for any provider. *)
  check "variant effort persistent"
    (Provider3_wire.variant_effort (Some "persistent") "acme"
     = Some (Some "disabled"));
  (* No subagent inheritance, any provider. *)
  let store = Session_store.create_store () in
  let parent =
    match
      Session_store.create store ~agent:"build"
        ~model:
          { Message.id = "resp-1"; providerID = "acme";
            variant = Some "persistent" }
        ~title:"parent" ()
    with
    | Ok session -> session
    | Error _ -> failwith "parent session"
  in
  check "subagent does not inherit persistent"
    (match Tool_task.Subagent.inherited_model parent with
     | Some ref -> ref.variant = None && ref.providerID = "acme"
     | None -> false);
  (* Per-API effort lists: selected API reasoning wins. *)
  let catalog =
    match
      Models_catalog.decode_catalog_text
        {|{
          "acme": {"id":"acme","name":"Acme","env":["ACME_API_KEY"],"models":{
            "resp-1":{"id":"resp-1","type":"chat","name":"Resp 1",
              "release_date":"2026-01-01",
              "modalities":{"input":["text"],"output":["text"]},
              "capabilities":{"tools":{"supported":true},
                "reasoning":{"supported":true,"effort":["low","high","xhigh"]}},
              "limit":{"context":200000,"output":32000},
              "recommended_api":"responses",
              "api":{
                "chat-completions":{"sdk":{"opencodeai":"@opencode/ai/providers/openai/chat"},
                  "capabilities":{"reasoning":{"supported":true,"effort":["low","high","xhigh"]}}},
                "responses":{"sdk":{"opencodeai":"@opencode/ai/providers/openai/responses"},
                  "capabilities":{"reasoning":{"supported":true,"effort":["low","high","max","disabled"]}}}
              }},
            "chat-1":{"id":"chat-1","type":"chat","name":"Chat 1",
              "release_date":"2026-01-01",
              "modalities":{"input":["text"],"output":["text"]},
              "capabilities":{"tools":{"supported":true},
                "reasoning":{"supported":true,"effort":["low","high","max","disabled"]}},
              "limit":{"context":200000,"output":32000},
              "recommended_api":"chat-completions",
              "api":{
                "chat-completions":{"sdk":{"opencodeai":"@opencode/ai/providers/openai/chat"},
                  "capabilities":{"reasoning":{"supported":true,"effort":["low","high","xhigh"]}}},
                "responses":{"sdk":{"opencodeai":"@opencode/ai/providers/openai/responses"},
                  "capabilities":{"reasoning":{"supported":true,"effort":["low","high","max","disabled"]}}}
              }}
          }},
          "litellm": {"id":"litellm","name":"LiteLLM",
            "env":["LITELLM_API_KEY"],"models":{
            "coder":{"id":"coder","type":"chat","name":"Coder",
              "release_date":"2026-01-01",
              "modalities":{"input":["text"],"output":["text"]},
              "capabilities":{"tools":{"supported":true},
                "reasoning":{"supported":false}},
              "limit":{"context":200000,"output":32000},
              "api":{"chat-completions":{"base_url":"http://127.0.0.1:9/v1",
                "sdk":{"opencodeai":"@opencode/ai/providers/openai-compatible"}}}}
          }}
        }|}
    with
    | Ok catalog -> catalog
    | Error error -> failwith (Json.error_to_string error)
  in
  let resp = Option.get (Models_catalog.find_model catalog "acme" "resp-1") in
  check "per-api responses variants"
    (List.map (fun (v : Models_catalog.variant) -> v.id) resp.variants
     = [ "low"; "high"; "max"; "persistent" ]);
  let chat_model =
    Option.get (Models_catalog.find_model catalog "acme" "chat-1")
  in
  check "per-api chat stops at xhigh"
    (List.map (fun (v : Models_catalog.variant) -> v.id) chat_model.variants
     = [ "low"; "high"; "xhigh" ]);
  (* --- Named LiteLLM gateways (#75096) --- *)
  let config =
    match
      Config.parse_text
        {|{
          "experimental": {"litellm_gateways": false},
          "providers": {
            "staging": {"canonical":"litellm",
              "settings":{"baseURL":"http://127.0.0.1:4001/staging",
                          "apiKey":"key-staging"}},
            "production": {"canonical":"litellm","name":"Production",
              "settings":{"baseURL":"http://127.0.0.1:4002/production",
                          "apiKey":"key-production"}}
          }
        }|}
    with
    | Ok (config, _) -> config
    | Error error -> failwith (Json.error_to_string error)
  in
  (* Leftover false opt-out is ignored in 2.7: gateways still apply. *)
  let merged, _ = Models_catalog.apply_config catalog config in
  let staging =
    List.find
      (fun (s : Models_catalog.snapshot) -> s.provider.id = "staging")
      merged
  in
  check "staging canonical" (staging.provider.canonical = Some "litellm");
  check "staging own name" (staging.provider.name = "staging");
  check "staging no shared env" (staging.environment = []);
  check "staging package"
    (staging.provider.package
     = "@opencode/ai/providers/openai-compatible");
  check "staging own baseURL"
    (Option.bind staging.provider.settings
       (Models_catalog.field_string "baseURL")
     = Some "http://127.0.0.1:4001/staging");
  let staging_model =
    Option.get (Models_catalog.find_model merged "staging" "coder")
  in
  check "staging model provider" (staging_model.provider_id = "staging");
  let production =
    List.find
      (fun (s : Models_catalog.snapshot) -> s.provider.id = "production")
      merged
  in
  check "production own baseURL"
    (Option.bind production.provider.settings
       (Models_catalog.field_string "baseURL")
     = Some "http://127.0.0.1:4002/production");
  (* Discovery decode: reasoning levels + default, per gateway. *)
  let discovered =
    Subscription_models.Litellm.decode_info
      (json
         {|{"data":[{"model_name":"coder",
           "litellm_params":{"model":"openai/coder"},
           "model_info":{"mode":"chat","max_input_tokens":200000,
             "max_output_tokens":32000,"supports_function_calling":true,
             "supports_reasoning":true,
             "reasoning_effort_levels":["low","high"],
             "default_reasoning_effort":"low"}}]}|})
  in
  check "litellm efforts decoded"
    (match discovered with
     | [ item ] -> item.efforts = [ "low"; "high" ]
                   && item.default_effort = Some "low"
     | _ -> false);
  let applied =
    Subscription_models.Litellm.apply ~provider_id:"staging" ~configured:[]
      [] discovered
  in
  check "litellm apply per gateway"
    (match applied with
     | [ model ] ->
         model.provider_id = "staging"
         && List.map (fun (v : Models_catalog.variant) -> v.id) model.variants
            = [ "low"; "high" ]
         && Option.bind model.settings
              (Models_catalog.field_string "reasoningEffort")
            = Some "low"
     | _ -> false);
  (* Browser sign-in dispatch knows named gateways. *)
  check "oauth supported named gateway"
    (Oauth_exec.supported
       ~litellm_gateways:[ ("staging", Some "http://127.0.0.1:4001") ]
       ~integration_id:"staging" ~method_id:"browser"
     && not
          (Oauth_exec.supported ~litellm_gateways:[] ~integration_id:"staging"
             ~method_id:"browser"));
  print_endline "test_cherry27_9 ok"
