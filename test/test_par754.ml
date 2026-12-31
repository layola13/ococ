(* par754: serve config.get provider/model compatibility excess
   strip.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): config.get success is Schema.Array(Config.Entry)
   (protocol/src/groups/config.ts); Config.Info providers is a
   record of ConfigProvider.Info (schema/src/config/provider.ts)
   whose compatibility is ProviderCompatibility and whose models
   record carries ModelConfig with compatibility Compatibility
   (schema/src/model-compatibility.ts). Compatibility is a Struct
   of thirteen optional leaves; ProviderCompatibility omits the
   three model-only leaves supportsThinkingBlockBinding,
   supportsEffortUpdates and supportsSystemUpdates. A schema
   encode drops any other excess and emits leaves in schema
   order.
   Adjacent faces inventoried: agent/model/provider list+get,
   integration list+get, credential list, worktree list,
   websearch.providers, artifact/automation/blob list+get,
   env-secret list, job/machine/shell/pty/persistent-pty lists,
   session diff/asset and push get already rebuild their rows in
   Info shape; reference.list landed par753; project.list is
   parked by the user and untouched here.
   The true gap: config normalize validates named compatibility
   leaves in place but keeps unknown keys (leaf_filter in
   config_load.ml), Config.decode stores provider compatibility
   and the whole models record raw, and Config.info_to_json
   emitted both verbatim, so config.get echoed unknown
   compatibility keys and the model-only leaves at provider
   level. Only the wire encoding shapes; the stored config keeps
   the raw compatibility (internal readers such as
   supportsAsyncTools keep working). Wrong-typed known leaves
   drop when shaping; a non-object compatibility rides verbatim,
   same caliber as par749-par753. Schema-derived, not a
   dual-serve capture. Failures are collected so the red count
   shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let () =
  let mktemp prefix =
    let path = Filename.temp_file prefix "" in
    Sys.remove path;
    Unix.mkdir path 0o755;
    path
  in
  let root = mktemp "par754root" in
  Unix.putenv "HOME" root;
  let field name json = Json.find name json in
  let keys json =
    match json with Json.Object fields -> List.map fst fields | _ -> []
  in
  let parse body =
    match Json.parse body with Ok json -> json | Error _ -> Json.Object []
  in
  let contains hay needle =
    let lh = String.length hay and ln = String.length needle in
    let rec go i = i + ln <= lh && (String.sub hay i ln = needle || go (i + 1)) in
    ln = 0 || go 0
  in
  (* A real config document through parse_document (normalize +
     decode), the way serve seeds config.get entries. Sentinels
     make a leak visible in the raw body; known leaves are
     deliberately out of schema order. *)
  let text =
    {|{
  "providers": {
    "acme": {
      "name": "Acme",
      "compatibility": {
        "mediaInput": "assets",
        "bogusProvider": "drop-provider-compat",
        "supportsThinkingBlockBinding": true,
        "reasoningField": "reasoning_content",
        "supportsEffortUpdates": true,
        "supportsPromptCacheKey": true,
        "supportsSystemUpdates": true,
        "supportsAsyncTools": true
      },
      "models": {
        "m1": {
          "name": "M1",
          "compatibility": {
            "bogusModel": "drop-model-compat",
            "supportsThinkingBlockBinding": true,
            "cacheFormat": "anthropic",
            "supportsAsyncTools": false
          }
        },
        "bare": { "name": "Bare" }
      }
    },
    "plain": { "name": "Plain" }
  }
}|}
  in
  let info, _diagnostics, _refs =
    Config_load.parse_document ~home:root ~dir:root
      ~source:(Filename.concat root "opencode.json") text
  in
  let info = match info with Some info -> info | None -> failwith "parse" in
  let entries =
    Server_seed.entries_json
      [ Config_load.Document { path = Some "opencode.json"; info } ]
  in
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:root ~project_id:"proj_754"
      ~version:"2.6.6" ~config_entries:entries store
  in
  let call path =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "GET %s HTTP/1.1\r\nhost: localhost\r\n\
              content-type: application/json\r\ncontent-length: 0\r\n\r\n"
             path)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  let response = call "/api/config" in
  check "config.get 200" (response.Http_server.status = 200);
  let body = parse response.Http_server.body in
  let entry = match body with Json.Array (e :: _) -> e | _ -> Json.Null in
  let providers =
    match field "info" entry with
    | Some info -> (
        match field "providers" info with Some p -> p | None -> Json.Null)
    | None -> Json.Null
  in
  let acme =
    match field "acme" providers with Some p -> p | None -> Json.Null
  in
  let provider_compat =
    match field "compatibility" acme with Some c -> c | None -> Json.Null
  in
  check "provider compatibility ProviderCompatibility shape/order"
    (keys provider_compat
     = [ "reasoningField"; "supportsPromptCacheKey"; "mediaInput" ]);
  check "provider compatibility values kept"
    (field "reasoningField" provider_compat
     = Some (Json.String "reasoning_content")
     && field "supportsPromptCacheKey" provider_compat = Some (Json.Bool true)
     && field "mediaInput" provider_compat = Some (Json.String "assets"));
  let models =
    match field "models" acme with Some m -> m | None -> Json.Null
  in
  let m1 = match field "m1" models with Some m -> m | None -> Json.Null in
  let model_compat =
    match field "compatibility" m1 with Some c -> c | None -> Json.Null
  in
  check "model compatibility Compatibility shape/order"
    (keys model_compat = [ "cacheFormat"; "supportsThinkingBlockBinding" ]);
  check "model name kept" (field "name" m1 = Some (Json.String "M1"));
  let bare = match field "bare" models with Some m -> m | None -> Json.Null in
  check "bare model has no invented compatibility"
    (field "compatibility" bare = None && field "name" bare = Some (Json.String "Bare"));
  let plain =
    match field "plain" providers with Some p -> p | None -> Json.Null
  in
  check "plain provider has no invented compatibility"
    (field "compatibility" plain = None);
  check "raw body carries no compatibility excess"
    (not (contains response.Http_server.body "drop-provider-compat")
     && not (contains response.Http_server.body "drop-model-compat")
     && not (contains response.Http_server.body "bogusProvider")
     && not (contains response.Http_server.body "bogusModel")
     && not (contains response.Http_server.body "supportsAsyncTools"));
  (* The stored config is not mutated: internal readers still see
     the raw compatibility, model-only and unknown keys included. *)
  let stored_provider =
    match info.Config.providers with
    | Some providers -> List.assoc_opt "acme" providers
    | None -> None
  in
  check "stored provider compatibility unmutated"
    (match stored_provider with
     | Some provider -> (
         match provider.Config.compatibility with
         | Some compat ->
             field "bogusProvider" compat
             = Some (Json.String "drop-provider-compat")
             && field "supportsThinkingBlockBinding" compat
                = Some (Json.Bool true)
             && field "supportsAsyncTools" compat = Some (Json.Bool true)
         | None -> false)
     | None -> false);
  check "stored model compatibility unmutated"
    (match stored_provider with
     | Some provider -> (
         match provider.Config.models with
         | Some models -> (
             match List.assoc_opt "m1" models with
             | Some m1 -> (
                 match field "compatibility" m1 with
                 | Some compat ->
                     field "bogusModel" compat
                     = Some (Json.String "drop-model-compat")
                     && field "supportsAsyncTools" compat
                        = Some (Json.Bool false)
                 | None -> false)
             | None -> false)
         | None -> false)
     | None -> false);
  (* Wrong-typed known leaves drop when shaping and a non-object
     compatibility rides verbatim (unnormalized decode path). *)
  let raw =
    parse
      {|{"providers":{
        "typed":{"compatibility":{"reasoningField":42,"requireReasoning":"yes","cacheFormat":"anthropic"}},
        "odd":{"compatibility":"keep-me"},
        "oddmodel":{"models":{"x":{"compatibility":[1,2]}}}
      }}|}
  in
  let raw_info =
    match Config.decode raw with
    | Ok (info, _) -> info
    | Error _ -> failwith "decode"
  in
  let raw_json = Config.info_to_json raw_info in
  let raw_providers =
    match field "providers" raw_json with Some p -> p | None -> Json.Null
  in
  let typed =
    match field "typed" raw_providers with Some p -> p | None -> Json.Null
  in
  check "wrong-typed compatibility leaves dropped"
    (match field "compatibility" typed with
     | Some compat -> keys compat = [ "cacheFormat" ]
     | None -> false);
  let odd =
    match field "odd" raw_providers with Some p -> p | None -> Json.Null
  in
  check "non-object provider compatibility verbatim"
    (field "compatibility" odd = Some (Json.String "keep-me"));
  let oddmodel =
    match field "oddmodel" raw_providers with Some p -> p | None -> Json.Null
  in
  check "non-object model compatibility verbatim"
    (match field "models" oddmodel with
     | Some models -> (
         match field "x" models with
         | Some x -> (
             match field "compatibility" x with
             | Some (Json.Array [ Json.Number "1"; Json.Number "2" ]) -> true
             | _ -> false)
         | None -> false)
     | None -> false);
  if !failures = [] then
    Printf.printf "test_par754: %d checks ok\n" !total
  else begin
    Printf.printf "test_par754: %d/%d FAILED: %s\n" (List.length !failures)
      !total
      (String.concat ", " (List.rev !failures));
    exit 1
  end
