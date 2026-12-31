(* par756: serve model.list/provider.list compatibility leaf
   completeness and schema order.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): model.list success is
   Location.response(Array(Model.Info)) and provider.list/get
   Location.response(Provider.Info) (protocol/src/groups/model.ts,
   provider.ts). Model.Info.compatibility is Compatibility and
   Provider.Info.compatibility is ProviderCompatibility
   (schema/src/model-compatibility.ts): thirteen optional leaves
   in schema order, provider omitting the model-only
   supportsThinkingBlockBinding/supportsEffortUpdates/
   supportsSystemUpdates. Core config/plugin/provider.ts copies
   config compatibility onto provider.compatibility and
   model.compatibility wholesale, and core model.ts snapshot
   merge puts provider compatibility under the model's.
   Adjacent faces inventoried: config.get compatibility excess
   strip landed par754, model realtime par755, session/reference
   Public strips par749-par753; agent/command/skill/plugin/mcp/
   integration/worktree/websearch rows are rebuilt in Info shape;
   project.list is parked by the user and untouched.
   The true gap: ococ folds only supportsPromptCacheKey and the
   reasoningField/maxTokensField/mediaInput strings from config
   compatibility into settings and re-emits those (model order
   also off-schema, provider emitting prompt-cache only, the
   other folded strings stripped from settings and lost), so
   requireReasoning/requireFinishReason/requireAssistantAfterTool/
   streamUsage/cacheFormat/requireSignature configured in
   compatibility never reached model.list/provider.list at all,
   even though runner readers already look for several of them
   in settings. Schema-derived, not a dual-serve capture.
   Failures are collected so the red count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let () =
  let field name json = Json.find name json in
  let keys json =
    match json with Json.Object fields -> List.map fst fields | _ -> []
  in
  let contains hay needle =
    let lh = String.length hay and ln = String.length needle in
    let rec go i = i + ln <= lh && (String.sub hay i ln = needle || go (i + 1)) in
    ln = 0 || go 0
  in
  let config =
    match
      Config.parse_text
        {|{
          "providers": {
            "acme": {
              "name": "Acme",
              "package": "@ai-sdk/openai-compatible",
              "settings": {"baseURL": "https://acme.example", "keep": 1},
              "compatibility": {
                "mediaInput": "assets",
                "bogusProvider": "drop-provider-compat",
                "requireSignature": false,
                "reasoningField": "reasoning_content",
                "supportsPromptCacheKey": true,
                "streamUsage": false,
                "requireReasoning": true,
                "cacheFormat": "alibaba",
                "maxTokensField": "max_tokens",
                "requireFinishReason": false,
                "requireAssistantAfterTool": true
              },
              "models": {
                "full": {
                  "name": "Full",
                  "settings": {"keepModel": 2},
                  "compatibility": {
                    "supportsSystemUpdates": true,
                    "mediaInput": "state",
                    "bogusModel": "drop-model-compat",
                    "supportsAsyncTools": true,
                    "requireSignature": true,
                    "reasoningField": "vendor_reasoning",
                    "supportsEffortUpdates": false,
                    "supportsPromptCacheKey": false,
                    "streamUsage": true,
                    "requireReasoning": false,
                    "cacheFormat": "anthropic",
                    "maxTokensField": "max_completion_tokens",
                    "supportsThinkingBlockBinding": true,
                    "requireFinishReason": true,
                    "requireAssistantAfterTool": false
                  }
                },
                "bare": {"name": "Bare"}
              }
            }
          }
        }|}
    with
    | Ok (config, _) -> config
    | Error error -> failwith (Json.error_to_string error)
  in
  let catalog, _ = Models_catalog.apply_config [] config in
  let snapshot =
    List.find (fun s -> s.Models_catalog.provider.id = "acme") catalog
  in
  let model id =
    List.find
      (fun (m : Models_catalog.model_info) -> m.id = id)
      snapshot.models
  in
  (* provider.list/get wire: ProviderCompatibility, schema order,
     model-only leaves and excess absent, settings keep real keys
     and carry no compatibility leaves. *)
  let provider_wire = Models_catalog.provider_to_json snapshot.provider in
  let provider_compat = field "compatibility" provider_wire in
  check "provider compatibility keys schema order"
    (match provider_compat with
     | Some json ->
         keys json
         = [
             "reasoningField";
             "requireReasoning";
             "maxTokensField";
             "requireFinishReason";
             "requireAssistantAfterTool";
             "supportsPromptCacheKey";
             "streamUsage";
             "cacheFormat";
             "requireSignature";
             "mediaInput";
           ]
     | None -> false);
  check "provider compatibility values"
    (match provider_compat with
     | Some json ->
         field "reasoningField" json = Some (Json.String "reasoning_content")
         && field "requireReasoning" json = Some (Json.Bool true)
         && field "streamUsage" json = Some (Json.Bool false)
         && field "cacheFormat" json = Some (Json.String "alibaba")
         && field "requireSignature" json = Some (Json.Bool false)
         && field "mediaInput" json = Some (Json.String "assets")
     | None -> false);
  check "provider excess sentinel dropped"
    (not (contains (Json.to_string provider_wire) "drop-provider-compat"));
  check "provider settings shaped"
    (match field "settings" provider_wire with
     | Some settings ->
         field "keep" settings = Some (Json.Number "1")
         && field "requireReasoning" settings = None
         && field "cacheFormat" settings = None
         && field "reasoningField" settings = None
     | None -> false);
  (* Internal storage: folded leaves ride settings, where the
     runner readers already look (requireReasoning/streamUsage/
     cacheFormat). *)
  check "provider settings carry folded leaves internally"
    (match snapshot.provider.settings with
     | Some settings ->
         field "requireReasoning" settings = Some (Json.Bool true)
         && field "streamUsage" settings = Some (Json.Bool false)
         && field "cacheFormat" settings = Some (Json.String "alibaba")
     | None -> false);
  (* model.list wire for the fully configured model: all thirteen
     leaves, schema order, model values win over provider. *)
  let full = model "full" in
  let full_wire = Models_catalog.snapshot_model_json snapshot.provider full in
  let full_compat = field "compatibility" full_wire in
  check "model compatibility keys schema order"
    (match full_compat with
     | Some json ->
         keys json
         = [
             "reasoningField";
             "requireReasoning";
             "maxTokensField";
             "requireFinishReason";
             "requireAssistantAfterTool";
             "supportsPromptCacheKey";
             "streamUsage";
             "cacheFormat";
             "requireSignature";
             "supportsThinkingBlockBinding";
             "supportsEffortUpdates";
             "supportsSystemUpdates";
             "mediaInput";
           ]
     | None -> false);
  check "model compatibility values"
    (match full_compat with
     | Some json ->
         field "reasoningField" json = Some (Json.String "vendor_reasoning")
         && field "requireReasoning" json = Some (Json.Bool false)
         && field "requireFinishReason" json = Some (Json.Bool true)
         && field "requireAssistantAfterTool" json = Some (Json.Bool false)
         && field "supportsPromptCacheKey" json = Some (Json.Bool false)
         && field "streamUsage" json = Some (Json.Bool true)
         && field "cacheFormat" json = Some (Json.String "anthropic")
         && field "requireSignature" json = Some (Json.Bool true)
         && field "supportsThinkingBlockBinding" json = Some (Json.Bool true)
         && field "supportsEffortUpdates" json = Some (Json.Bool false)
         && field "supportsSystemUpdates" json = Some (Json.Bool true)
         && field "mediaInput" json = Some (Json.String "state")
     | None -> false);
  check "model excess and async sentinel dropped"
    (let raw = Json.to_string full_wire in
     (not (contains raw "drop-model-compat"))
     && not (contains raw "supportsAsyncTools"));
  check "model settings shaped"
    (match field "settings" full_wire with
     | Some settings ->
         field "keepModel" settings = Some (Json.Number "2")
         && field "streamUsage" settings = None
         && field "cacheFormat" settings = None
     | None -> false);
  (* Snapshot inheritance: a model with no compatibility of its
     own lists the provider leaves (core model.ts merge), without
     inventing the model-only three. *)
  let bare_wire =
    Models_catalog.snapshot_model_json snapshot.provider (model "bare")
  in
  check "bare model inherits provider compatibility"
    (match field "compatibility" bare_wire with
     | Some json ->
         field "requireReasoning" json = Some (Json.Bool true)
         && field "cacheFormat" json = Some (Json.String "alibaba")
         && field "supportsThinkingBlockBinding" json = None
         && field "supportsEffortUpdates" json = None
         && field "supportsSystemUpdates" json = None
     | None -> false);
  (* Wrong-typed leaves drop when shaping, same caliber as
     par754; a well-typed sibling still rides. *)
  let typed =
    Models_catalog.overlay_model "acme" "typed" None
      (match
         Json.parse
           {|{"compatibility":{"requireReasoning":"yes","streamUsage":false,"cacheFormat":42,"requireSignature":true}}|}
       with
       | Ok json -> json
       | Error _ -> Json.Object [])
    |> Models_catalog.model_to_json
  in
  check "wrong-typed leaves dropped"
    (match field "compatibility" typed with
     | Some json ->
         keys json = [ "streamUsage"; "requireSignature" ]
     | None -> false);
  (* Catalog cache round-trip: decode folds compatibility back
     into settings and re-encode is stable for model and
     provider. *)
  (match Models_catalog.model_of_json full_wire with
   | None -> check "model round-trip decodes" false
   | Some decoded ->
       let rewire = Models_catalog.model_to_json decoded in
       check "model round-trip compatibility stable"
         (field "compatibility" rewire = full_compat));
  (match Models_catalog.provider_of_json provider_wire with
   | None -> check "provider round-trip decodes" false
   | Some decoded ->
       let rewire = Models_catalog.provider_to_json decoded in
       check "provider round-trip compatibility stable"
         (field "compatibility" rewire = provider_compat));
  if !failures = [] then
    Printf.printf "par756 ok (%d checks)\n" !total
  else begin
    Printf.printf "par756 FAILED %d/%d: %s\n" (List.length !failures) !total
      (String.concat ", " (List.rev !failures));
    exit 1
  end
