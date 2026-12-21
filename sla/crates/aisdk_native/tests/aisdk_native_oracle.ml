(* Differential oracle for aisdk_native: drives the real
   lib/aisdk_native.ml (with real lib/json.ml) case for case
   with aisdk_native_harness.sla. *)
open Aisdk_native

let out line = print_endline line
let bool_str b = if b then "true" else "false"
let opt_str = function None -> "none" | Some s -> "some:" ^ s
let parse text = Json.parse_exn text
let opt_json = function
  | None -> "none" | Some v -> "some:" ^ Json.to_string v
let headers_str headers =
  "[" ^ String.concat ";" (List.map (fun (k, v) -> k ^ "=" ^ v) headers) ^ "]"
let opt_headers = function
  | None -> "none" | Some h -> "some:" ^ headers_str h
let fields_str fields = Json.to_string (Json.Object fields)
let strs_str list = "[" ^ String.concat "," list ^ "]"
let pairs_str table =
  "[" ^ String.concat ";" (List.map (fun (k, v) -> k ^ "->" ^ v) table) ^ "]"
let spec_opt_str spec key =
  match Json.find key spec with Some (Json.String s) -> Some s | _ -> None
let spec_opt_json spec key = Json.find key spec
let headers_of_json = function
  | Json.Object fields ->
      List.filter_map
        (fun (k, v) -> match v with Json.String s -> Some (k, s) | _ -> None)
        fields
  | _ -> []
let spec_opt_headers spec key =
  Option.map headers_of_json (Json.find key spec)
let spec_context spec =
  {
    provider_id = Option.value (spec_opt_str spec "provider_id") ~default:"";
    canonical = spec_opt_str spec "canonical";
    model_id = spec_opt_str spec "model_id";
    shape =
      (match spec_opt_str spec "shape" with
      | Some "completions" -> Some Completions
      | Some _ -> Some Responses
      | None -> None);
  }
let spec_variant spec : variant =
  {
    id = Option.value (spec_opt_str spec "id") ~default:"";
    settings = spec_opt_json spec "settings";
    headers = spec_opt_headers spec "headers";
    body = spec_opt_json spec "body";
  }
let spec_target spec : target =
  {
    package = spec_opt_str spec "package";
    settings = spec_opt_json spec "settings";
    headers = spec_opt_headers spec "headers";
    body = spec_opt_json spec "body";
    variants =
      (match Json.find "variants" spec with
      | Some (Json.Array items) -> Some (List.map spec_variant items)
      | _ -> None);
  }
let variant_str (v : variant) =
  v.id ^ "|settings=" ^ opt_json v.settings ^ "|headers="
  ^ opt_headers v.headers ^ "|body=" ^ opt_json v.body
let target_str (t : target) =
  "package=" ^ opt_str t.package ^ " settings=" ^ opt_json t.settings
  ^ " headers=" ^ opt_headers t.headers ^ " body=" ^ opt_json t.body
  ^ " variants="
  ^ (match t.variants with
    | None -> "none"
    | Some variants ->
        "some:[" ^ String.concat ";" (List.map variant_str variants) ^ "]")
let opt_json_text text present =
  if present then Some (parse text) else None
let opt_headers_text text present =
  if present then Some (headers_of_json (parse text)) else None
let strs_of_json text =
  match parse text with
  | Json.Array items ->
      List.filter_map
        (function Json.String s -> Some s | _ -> None)
        items
  | _ -> []

let () =

  out ("prefix none is=" ^ bool_str (is_aisdk None) ^ " pkg=" ^ opt_str (package_name None));
  out ("prefix  is=" ^ bool_str (is_aisdk (Some {json||json})) ^ " aisdk=" ^ aisdk {json||json} ^ " pkg=" ^ opt_str (package_name (Some {json||json})));
  out ("prefix aisdk: is=" ^ bool_str (is_aisdk (Some {json|aisdk:|json})) ^ " aisdk=" ^ aisdk {json|aisdk:|json} ^ " pkg=" ^ opt_str (package_name (Some {json|aisdk:|json})));
  out ("prefix aisdk:@ai-sdk/openai is=" ^ bool_str (is_aisdk (Some {json|aisdk:@ai-sdk/openai|json})) ^ " aisdk=" ^ aisdk {json|aisdk:@ai-sdk/openai|json} ^ " pkg=" ^ opt_str (package_name (Some {json|aisdk:@ai-sdk/openai|json})));
  out ("prefix @ai-sdk/openai is=" ^ bool_str (is_aisdk (Some {json|@ai-sdk/openai|json})) ^ " aisdk=" ^ aisdk {json|@ai-sdk/openai|json} ^ " pkg=" ^ opt_str (package_name (Some {json|@ai-sdk/openai|json})));
  out ("prefix @opencode-ai/ai/providers/openai is=" ^ bool_str (is_aisdk (Some {json|@opencode-ai/ai/providers/openai|json})) ^ " aisdk=" ^ aisdk {json|@opencode-ai/ai/providers/openai|json} ^ " pkg=" ^ opt_str (package_name (Some {json|@opencode-ai/ai/providers/openai|json})));
  out ("prefix @opencode-ai/ai/ is=" ^ bool_str (is_aisdk (Some {json|@opencode-ai/ai/|json})) ^ " aisdk=" ^ aisdk {json|@opencode-ai/ai/|json} ^ " pkg=" ^ opt_str (package_name (Some {json|@opencode-ai/ai/|json})));
  out ("prefix @opencode-ai/ai is=" ^ bool_str (is_aisdk (Some {json|@opencode-ai/ai|json})) ^ " aisdk=" ^ aisdk {json|@opencode-ai/ai|json} ^ " pkg=" ^ opt_str (package_name (Some {json|@opencode-ai/ai|json})));
  out ("prefix @opencode-ai/other/x is=" ^ bool_str (is_aisdk (Some {json|@opencode-ai/other/x|json})) ^ " aisdk=" ^ aisdk {json|@opencode-ai/other/x|json} ^ " pkg=" ^ opt_str (package_name (Some {json|@opencode-ai/other/x|json})));
  out ("prefix aisdk:aisdk:x is=" ^ bool_str (is_aisdk (Some {json|aisdk:aisdk:x|json})) ^ " aisdk=" ^ aisdk {json|aisdk:aisdk:x|json} ^ " pkg=" ^ opt_str (package_name (Some {json|aisdk:aisdk:x|json})));
  out ("prefix AISDK:x is=" ^ bool_str (is_aisdk (Some {json|AISDK:x|json})) ^ " aisdk=" ^ aisdk {json|AISDK:x|json} ^ " pkg=" ^ opt_str (package_name (Some {json|AISDK:x|json})));
  out ("prefix aisdk is=" ^ bool_str (is_aisdk (Some {json|aisdk|json})) ^ " aisdk=" ^ aisdk {json|aisdk|json} ^ " pkg=" ^ opt_str (package_name (Some {json|aisdk|json})));
  out ("sap " ^ strs_str sap_ai_core_packages);
  out ("packages " ^ pairs_str packages);
  List.iter
    (fun (provider, table) -> out ("host " ^ provider ^ " " ^ pairs_str table))
    hosts;
  out ("legacy " ^ pairs_str legacy_vertex);
  out ("protocols " ^ pairs_str (protocols "demo"));
  out ("bedrock_keys " ^ strs_str bedrock_keys);
  out ("converse_keys " ^ strs_str converse_keys);
  out ("openrouter_keys " ^ strs_str openrouter_keys);
  out ("sdk_settings " ^ strs_str sdk_settings);
  List.iter
    (fun (key, mapping) ->
      let kind, rename =
        match mapping with
        | Rename name -> (0, name)
        | Map _ -> (1, "")
        | Wire _ -> (2, "")
        | Sdk_only -> (3, "")
      in
      out
        ("option " ^ key ^ " kind=" ^ string_of_int kind ^ " rename=" ^ rename))
    option_table;
  out ("merge " ^ opt_json (merge_overlay (opt_json_text {json||json} false) (opt_json_text {json||json} false)));
  out ("merge " ^ opt_json (merge_overlay (opt_json_text {json||json} false) (opt_json_text {json|{"a":1}|json} true)));
  out ("merge " ^ opt_json (merge_overlay (opt_json_text {json|{"a":1}|json} true) (opt_json_text {json||json} false)));
  out ("merge " ^ opt_json (merge_overlay (opt_json_text {json|{"a":1,"b":{"x":1,"y":2},"c":[1,2]}|json} true) (opt_json_text {json|{"b":{"y":3,"z":4},"d":null,"c":[3]}|json} true)));
  out ("merge " ^ opt_json (merge_overlay (opt_json_text {json|{"a":{"deep":{"p":1,"q":2}}}|json} true) (opt_json_text {json|{"a":{"deep":{"q":9,"r":3},"s":4}}|json} true)));
  out ("merge " ^ opt_json (merge_overlay (opt_json_text {json|{"a":1}|json} true) (opt_json_text {json|{"a":{"b":2}}|json} true)));
  out ("merge " ^ opt_json (merge_overlay (opt_json_text {json|{"a":{"b":2}}|json} true) (opt_json_text {json|{"a":1}|json} true)));
  out ("merge " ^ opt_json (merge_overlay (opt_json_text {json|[1,2]|json} true) (opt_json_text {json|{"a":1}|json} true)));
  out ("merge " ^ opt_json (merge_overlay (opt_json_text {json|{"a":1}|json} true) (opt_json_text {json|[1]|json} true)));
  out ("merge " ^ opt_json (merge_overlay (opt_json_text {json|"str"|json} true) (opt_json_text {json|42|json} true)));
  out ("merge " ^ opt_json (merge_overlay (opt_json_text {json|null|json} true) (opt_json_text {json|{"a":1}|json} true)));
  out ("merge " ^ opt_json (merge_overlay (opt_json_text {json|{}|json} true) (opt_json_text {json|{}|json} true)));
  out ("merge " ^ opt_json (merge_overlay (opt_json_text {json|{"a":null}|json} true) (opt_json_text {json|{"a":null}|json} true)));
  out ("merge " ^ opt_json (merge_overlay (opt_json_text {json|{"a":{"b":1},"z":0}|json} true) (opt_json_text {json|{"a":null}|json} true)));
  let dup_fields =
    [
      ("a", Json.Number "1");
      ("b", Json.Object [ ("x", Json.Number "1"); ("x", Json.Number "2"); ("y", Json.Number "3") ]);
      ("a", Json.Number "2");
    ]
  in
  out ("dedupe " ^ fields_str (dedupe dup_fields));
  out
    ("merge_dup "
    ^ opt_json
        (merge_overlay (Some (Json.Object dup_fields))
           (Some (parse {json|{"b":{"y":9},"c":3}|json}))));
  out ("fields_of_obj " ^ fields_str (fields_of (Json.Object dup_fields)));
  out ("fields_of_arr " ^ fields_str (fields_of (parse "[1]")));
  let sf = set_field dup_fields "b" Json.Null in
  out ("set_field_existing " ^ fields_str sf);
  out ("set_field_new " ^ fields_str (set_field sf "z" (Json.Bool true)));
  out ("omit " ^ fields_str (omit_fields dup_fields [ "a"; "nope" ]));
  out ("string_field " ^ opt_str (string_field dup_fields "a"));
  out
    ("contains " ^ bool_str (contains "anthropic.claude" "anthropic.") ^ " "
    ^ bool_str (contains "abc" "") ^ " " ^ bool_str (contains "abc" "abcd"));
  out ("headers " ^ opt_headers (merge_headers (opt_headers_text {json||json} false) (opt_headers_text {json||json} false)));
  out ("headers " ^ opt_headers (merge_headers (opt_headers_text {json||json} false) (opt_headers_text {json|{"A":"1"}|json} true)));
  out ("headers " ^ opt_headers (merge_headers (opt_headers_text {json|{"A":"1"}|json} true) (opt_headers_text {json||json} false)));
  out ("headers " ^ opt_headers (merge_headers (opt_headers_text {json|{"Content-Type":"a","x-one":"1"}|json} true) (opt_headers_text {json|{"content-type":"b","X-Two":"2"}|json} true)));
  out ("headers " ^ opt_headers (merge_headers (opt_headers_text {json|{}|json} true) (opt_headers_text {json|{}|json} true)));
  out ("headers " ^ opt_headers (merge_headers (opt_headers_text {json|{"a":"1","A":"2"}|json} true) (opt_headers_text {json|{"a":"3"}|json} true)));
  out ("headers " ^ opt_headers (merge_headers (opt_headers_text {json|{"B":"1"}|json} true) (opt_headers_text {json|{"b":"2","B":"3"}|json} true)));
  out ("decode " ^ fields_str (decode_settings (parse {json|{}|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|{"apiKey":"k","baseURL":"u","unknown":[1,{"x":true}],"region":5}|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|{"headers":{"A":"1","B":2},"api_keys":{"p":"k"},"extraBody":{"a":1},"useCompletionUrls":true}|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|{"headers":{"A":"1"},"api_keys":{},"extraBody":[1],"useCompletionUrls":"yes"}|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|{"auth":"bearer"}|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|{"auth":"sigv4"}|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|{"auth":"oauth"}|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|{"auth":1}|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|{"credentials":{"accessKeyId":"AK","secretAccessKey":"SK","sessionToken":"ST","region":"r1","extra":"e"}}|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|{"credentials":{"region":"r1","secretAccessKey":"SK","accessKeyId":"AK"}}|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|{"credentials":{"accessKeyId":"AK"}}|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|{"credentials":{"accessKeyId":1,"secretAccessKey":"SK"}}|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|{"credentials":"nope"}|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|{"anthropicBeta":["a","b"],"reasoningConfig":{"type":"enabled","budgetTokens":100,"display":"d","maxReasoningEffort":"high","junk":1}}|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|{"anthropicBeta":["a",1],"reasoningConfig":{"type":2,"budgetTokens":"100"}}|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|{"reasoningConfig":"x","additionalModelRequestFields":{"anthropic_beta":["b"],"output_config":{"effort":"low"},"reasoning":{"effort":"x"},"custom":{"deep":1},"plain":2}}|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|{"additionalModelRequestFields":{"anthropic_beta":"no","output_config":[1],"reasoning":null}}|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|{"additionalModelRequestFields":[1]}|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|{"accessKeyId":"AK","secretAccessKey":"SK","sessionToken":"ST","serviceTier":"priority","appName":"app","appUrl":"url","bearerToken":"bt","endpoint":"ep"}|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|[1,2]|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|"str"|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|null|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|42|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|true|json})));
  out ("decode " ^ fields_str (decode_settings (parse {json|{"headers":{},"extraBody":{},"anthropicBeta":[],"reasoningConfig":{}}|json})));
  let dup_settings =
    Json.Object
      [
        ("apiKey", Json.String "first");
        ("apiKey", Json.String "last");
        ( "headers",
          Json.Object [ ("A", Json.String "1"); ("A", Json.String "2") ] );
      ]
  in
  out ("decode_dup " ^ fields_str (decode_settings dup_settings));
  out
    ("headers_of_settings "
    ^ opt_headers
        (headers_of_settings
           (decode_settings (parse {json|{"headers":{"A":"1"}}|json}))));
  out
    ("headers_of_settings_none "
    ^ opt_headers (headers_of_settings (decode_settings (parse "{}"))));
  List.iter
    (fun (npm, _) ->
      out
        ("native_pkg " ^ npm ^ " -> "
        ^ opt_str
            (native
               { provider_id = "generic"; canonical = None; model_id = None; shape = None }
               npm)))
    packages;
  List.iter
    (fun (provider, table) ->
      List.iter
        (fun (npm, _) ->
          out
            ("native_host " ^ provider ^ " " ^ npm ^ " -> "
            ^ opt_str
                (native
                   { provider_id = provider; canonical = None; model_id = None; shape = None }
                   npm)))
        table)
    hosts;
  out ("native anthropic @ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"anthropic"}|json})) {json|@ai-sdk/openai|json}));
  out ("native anthropic @ai-sdk/anthropic -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"anthropic"}|json})) {json|@ai-sdk/anthropic|json}));
  out ("native anthropic @ai-sdk/openai-compatible -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"anthropic"}|json})) {json|@ai-sdk/openai-compatible|json}));
  out ("native anthropic @ai-sdk/amazon-bedrock -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"anthropic"}|json})) {json|@ai-sdk/amazon-bedrock|json}));
  out ("native anthropic @ai-sdk/amazon-bedrock/mantle -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"anthropic"}|json})) {json|@ai-sdk/amazon-bedrock/mantle|json}));
  out ("native anthropic @ai-sdk/azure -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"anthropic"}|json})) {json|@ai-sdk/azure|json}));
  out ("native anthropic @ai-sdk/mistral -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"anthropic"}|json})) {json|@ai-sdk/mistral|json}));
  out ("native anthropic ai-gateway-provider -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"anthropic"}|json})) {json|ai-gateway-provider|json}));
  out ("native anthropic @ai-sdk/unknown -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"anthropic"}|json})) {json|@ai-sdk/unknown|json}));
  out ("native anthropic aisdk:@ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"anthropic"}|json})) {json|aisdk:@ai-sdk/openai|json}));
  out ("native_azure_settings anthropic -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"anthropic"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings anthropic -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":true}|json}) (spec_context (parse {json|{"provider_id":"anthropic"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings anthropic -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":false}|json}) (spec_context (parse {json|{"provider_id":"anthropic"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings anthropic -> " ^ opt_str (native ~settings:(parse {json|{}|json}) (spec_context (parse {json|{"provider_id":"anthropic"}|json})) "@ai-sdk/azure"));
  out ("native alibaba @ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"alibaba"}|json})) {json|@ai-sdk/openai|json}));
  out ("native alibaba @ai-sdk/anthropic -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"alibaba"}|json})) {json|@ai-sdk/anthropic|json}));
  out ("native alibaba @ai-sdk/openai-compatible -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"alibaba"}|json})) {json|@ai-sdk/openai-compatible|json}));
  out ("native alibaba @ai-sdk/amazon-bedrock -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"alibaba"}|json})) {json|@ai-sdk/amazon-bedrock|json}));
  out ("native alibaba @ai-sdk/amazon-bedrock/mantle -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"alibaba"}|json})) {json|@ai-sdk/amazon-bedrock/mantle|json}));
  out ("native alibaba @ai-sdk/azure -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"alibaba"}|json})) {json|@ai-sdk/azure|json}));
  out ("native alibaba @ai-sdk/mistral -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"alibaba"}|json})) {json|@ai-sdk/mistral|json}));
  out ("native alibaba ai-gateway-provider -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"alibaba"}|json})) {json|ai-gateway-provider|json}));
  out ("native alibaba @ai-sdk/unknown -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"alibaba"}|json})) {json|@ai-sdk/unknown|json}));
  out ("native alibaba aisdk:@ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"alibaba"}|json})) {json|aisdk:@ai-sdk/openai|json}));
  out ("native_azure_settings alibaba -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"alibaba"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings alibaba -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":true}|json}) (spec_context (parse {json|{"provider_id":"alibaba"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings alibaba -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":false}|json}) (spec_context (parse {json|{"provider_id":"alibaba"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings alibaba -> " ^ opt_str (native ~settings:(parse {json|{}|json}) (spec_context (parse {json|{"provider_id":"alibaba"}|json})) "@ai-sdk/azure"));
  out ("native cloudflare-ai-gateway @ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"cloudflare-ai-gateway"}|json})) {json|@ai-sdk/openai|json}));
  out ("native cloudflare-ai-gateway @ai-sdk/anthropic -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"cloudflare-ai-gateway"}|json})) {json|@ai-sdk/anthropic|json}));
  out ("native cloudflare-ai-gateway @ai-sdk/openai-compatible -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"cloudflare-ai-gateway"}|json})) {json|@ai-sdk/openai-compatible|json}));
  out ("native cloudflare-ai-gateway @ai-sdk/amazon-bedrock -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"cloudflare-ai-gateway"}|json})) {json|@ai-sdk/amazon-bedrock|json}));
  out ("native cloudflare-ai-gateway @ai-sdk/amazon-bedrock/mantle -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"cloudflare-ai-gateway"}|json})) {json|@ai-sdk/amazon-bedrock/mantle|json}));
  out ("native cloudflare-ai-gateway @ai-sdk/azure -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"cloudflare-ai-gateway"}|json})) {json|@ai-sdk/azure|json}));
  out ("native cloudflare-ai-gateway @ai-sdk/mistral -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"cloudflare-ai-gateway"}|json})) {json|@ai-sdk/mistral|json}));
  out ("native cloudflare-ai-gateway ai-gateway-provider -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"cloudflare-ai-gateway"}|json})) {json|ai-gateway-provider|json}));
  out ("native cloudflare-ai-gateway @ai-sdk/unknown -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"cloudflare-ai-gateway"}|json})) {json|@ai-sdk/unknown|json}));
  out ("native cloudflare-ai-gateway aisdk:@ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"cloudflare-ai-gateway"}|json})) {json|aisdk:@ai-sdk/openai|json}));
  out ("native_azure_settings cloudflare-ai-gateway -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"cloudflare-ai-gateway"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings cloudflare-ai-gateway -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":true}|json}) (spec_context (parse {json|{"provider_id":"cloudflare-ai-gateway"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings cloudflare-ai-gateway -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":false}|json}) (spec_context (parse {json|{"provider_id":"cloudflare-ai-gateway"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings cloudflare-ai-gateway -> " ^ opt_str (native ~settings:(parse {json|{}|json}) (spec_context (parse {json|{"provider_id":"cloudflare-ai-gateway"}|json})) "@ai-sdk/azure"));
  out ("native google-vertex @ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"google-vertex"}|json})) {json|@ai-sdk/openai|json}));
  out ("native google-vertex @ai-sdk/anthropic -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"google-vertex"}|json})) {json|@ai-sdk/anthropic|json}));
  out ("native google-vertex @ai-sdk/openai-compatible -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"google-vertex"}|json})) {json|@ai-sdk/openai-compatible|json}));
  out ("native google-vertex @ai-sdk/amazon-bedrock -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"google-vertex"}|json})) {json|@ai-sdk/amazon-bedrock|json}));
  out ("native google-vertex @ai-sdk/amazon-bedrock/mantle -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"google-vertex"}|json})) {json|@ai-sdk/amazon-bedrock/mantle|json}));
  out ("native google-vertex @ai-sdk/azure -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"google-vertex"}|json})) {json|@ai-sdk/azure|json}));
  out ("native google-vertex @ai-sdk/mistral -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"google-vertex"}|json})) {json|@ai-sdk/mistral|json}));
  out ("native google-vertex ai-gateway-provider -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"google-vertex"}|json})) {json|ai-gateway-provider|json}));
  out ("native google-vertex @ai-sdk/unknown -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"google-vertex"}|json})) {json|@ai-sdk/unknown|json}));
  out ("native google-vertex aisdk:@ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"google-vertex"}|json})) {json|aisdk:@ai-sdk/openai|json}));
  out ("native_azure_settings google-vertex -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"google-vertex"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings google-vertex -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":true}|json}) (spec_context (parse {json|{"provider_id":"google-vertex"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings google-vertex -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":false}|json}) (spec_context (parse {json|{"provider_id":"google-vertex"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings google-vertex -> " ^ opt_str (native ~settings:(parse {json|{}|json}) (spec_context (parse {json|{"provider_id":"google-vertex"}|json})) "@ai-sdk/azure"));
  out ("native zai-coding-plan @ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"zai-coding-plan"}|json})) {json|@ai-sdk/openai|json}));
  out ("native zai-coding-plan @ai-sdk/anthropic -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"zai-coding-plan"}|json})) {json|@ai-sdk/anthropic|json}));
  out ("native zai-coding-plan @ai-sdk/openai-compatible -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"zai-coding-plan"}|json})) {json|@ai-sdk/openai-compatible|json}));
  out ("native zai-coding-plan @ai-sdk/amazon-bedrock -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"zai-coding-plan"}|json})) {json|@ai-sdk/amazon-bedrock|json}));
  out ("native zai-coding-plan @ai-sdk/amazon-bedrock/mantle -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"zai-coding-plan"}|json})) {json|@ai-sdk/amazon-bedrock/mantle|json}));
  out ("native zai-coding-plan @ai-sdk/azure -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"zai-coding-plan"}|json})) {json|@ai-sdk/azure|json}));
  out ("native zai-coding-plan @ai-sdk/mistral -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"zai-coding-plan"}|json})) {json|@ai-sdk/mistral|json}));
  out ("native zai-coding-plan ai-gateway-provider -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"zai-coding-plan"}|json})) {json|ai-gateway-provider|json}));
  out ("native zai-coding-plan @ai-sdk/unknown -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"zai-coding-plan"}|json})) {json|@ai-sdk/unknown|json}));
  out ("native zai-coding-plan aisdk:@ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"zai-coding-plan"}|json})) {json|aisdk:@ai-sdk/openai|json}));
  out ("native_azure_settings zai-coding-plan -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"zai-coding-plan"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings zai-coding-plan -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":true}|json}) (spec_context (parse {json|{"provider_id":"zai-coding-plan"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings zai-coding-plan -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":false}|json}) (spec_context (parse {json|{"provider_id":"zai-coding-plan"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings zai-coding-plan -> " ^ opt_str (native ~settings:(parse {json|{}|json}) (spec_context (parse {json|{"provider_id":"zai-coding-plan"}|json})) "@ai-sdk/azure"));
  out ("native unknown-host @ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"unknown-host"}|json})) {json|@ai-sdk/openai|json}));
  out ("native unknown-host @ai-sdk/anthropic -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"unknown-host"}|json})) {json|@ai-sdk/anthropic|json}));
  out ("native unknown-host @ai-sdk/openai-compatible -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"unknown-host"}|json})) {json|@ai-sdk/openai-compatible|json}));
  out ("native unknown-host @ai-sdk/amazon-bedrock -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"unknown-host"}|json})) {json|@ai-sdk/amazon-bedrock|json}));
  out ("native unknown-host @ai-sdk/amazon-bedrock/mantle -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"unknown-host"}|json})) {json|@ai-sdk/amazon-bedrock/mantle|json}));
  out ("native unknown-host @ai-sdk/azure -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"unknown-host"}|json})) {json|@ai-sdk/azure|json}));
  out ("native unknown-host @ai-sdk/mistral -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"unknown-host"}|json})) {json|@ai-sdk/mistral|json}));
  out ("native unknown-host ai-gateway-provider -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"unknown-host"}|json})) {json|ai-gateway-provider|json}));
  out ("native unknown-host @ai-sdk/unknown -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"unknown-host"}|json})) {json|@ai-sdk/unknown|json}));
  out ("native unknown-host aisdk:@ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"unknown-host"}|json})) {json|aisdk:@ai-sdk/openai|json}));
  out ("native_azure_settings unknown-host -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"unknown-host"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings unknown-host -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":true}|json}) (spec_context (parse {json|{"provider_id":"unknown-host"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings unknown-host -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":false}|json}) (spec_context (parse {json|{"provider_id":"unknown-host"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings unknown-host -> " ^ opt_str (native ~settings:(parse {json|{}|json}) (spec_context (parse {json|{"provider_id":"unknown-host"}|json})) "@ai-sdk/azure"));
  out ("native amazon-bedrock @ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude-x"}|json})) {json|@ai-sdk/openai|json}));
  out ("native amazon-bedrock @ai-sdk/anthropic -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude-x"}|json})) {json|@ai-sdk/anthropic|json}));
  out ("native amazon-bedrock @ai-sdk/openai-compatible -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude-x"}|json})) {json|@ai-sdk/openai-compatible|json}));
  out ("native amazon-bedrock @ai-sdk/amazon-bedrock -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude-x"}|json})) {json|@ai-sdk/amazon-bedrock|json}));
  out ("native amazon-bedrock @ai-sdk/amazon-bedrock/mantle -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude-x"}|json})) {json|@ai-sdk/amazon-bedrock/mantle|json}));
  out ("native amazon-bedrock @ai-sdk/azure -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude-x"}|json})) {json|@ai-sdk/azure|json}));
  out ("native amazon-bedrock @ai-sdk/mistral -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude-x"}|json})) {json|@ai-sdk/mistral|json}));
  out ("native amazon-bedrock ai-gateway-provider -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude-x"}|json})) {json|ai-gateway-provider|json}));
  out ("native amazon-bedrock @ai-sdk/unknown -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude-x"}|json})) {json|@ai-sdk/unknown|json}));
  out ("native amazon-bedrock aisdk:@ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude-x"}|json})) {json|aisdk:@ai-sdk/openai|json}));
  out ("native_azure_settings amazon-bedrock -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude-x"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings amazon-bedrock -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":true}|json}) (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude-x"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings amazon-bedrock -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":false}|json}) (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude-x"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings amazon-bedrock -> " ^ opt_str (native ~settings:(parse {json|{}|json}) (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude-x"}|json})) "@ai-sdk/azure"));
  out ("native amazon-bedrock @ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"openai.gpt-oss-120b"}|json})) {json|@ai-sdk/openai|json}));
  out ("native amazon-bedrock @ai-sdk/anthropic -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"openai.gpt-oss-120b"}|json})) {json|@ai-sdk/anthropic|json}));
  out ("native amazon-bedrock @ai-sdk/openai-compatible -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"openai.gpt-oss-120b"}|json})) {json|@ai-sdk/openai-compatible|json}));
  out ("native amazon-bedrock @ai-sdk/amazon-bedrock -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"openai.gpt-oss-120b"}|json})) {json|@ai-sdk/amazon-bedrock|json}));
  out ("native amazon-bedrock @ai-sdk/amazon-bedrock/mantle -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"openai.gpt-oss-120b"}|json})) {json|@ai-sdk/amazon-bedrock/mantle|json}));
  out ("native amazon-bedrock @ai-sdk/azure -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"openai.gpt-oss-120b"}|json})) {json|@ai-sdk/azure|json}));
  out ("native amazon-bedrock @ai-sdk/mistral -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"openai.gpt-oss-120b"}|json})) {json|@ai-sdk/mistral|json}));
  out ("native amazon-bedrock ai-gateway-provider -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"openai.gpt-oss-120b"}|json})) {json|ai-gateway-provider|json}));
  out ("native amazon-bedrock @ai-sdk/unknown -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"openai.gpt-oss-120b"}|json})) {json|@ai-sdk/unknown|json}));
  out ("native amazon-bedrock aisdk:@ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"openai.gpt-oss-120b"}|json})) {json|aisdk:@ai-sdk/openai|json}));
  out ("native_azure_settings amazon-bedrock -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"openai.gpt-oss-120b"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings amazon-bedrock -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":true}|json}) (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"openai.gpt-oss-120b"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings amazon-bedrock -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":false}|json}) (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"openai.gpt-oss-120b"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings amazon-bedrock -> " ^ opt_str (native ~settings:(parse {json|{}|json}) (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"openai.gpt-oss-120b"}|json})) "@ai-sdk/azure"));
  out ("native amazon-bedrock @ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"meta.llama"}|json})) {json|@ai-sdk/openai|json}));
  out ("native amazon-bedrock @ai-sdk/anthropic -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"meta.llama"}|json})) {json|@ai-sdk/anthropic|json}));
  out ("native amazon-bedrock @ai-sdk/openai-compatible -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"meta.llama"}|json})) {json|@ai-sdk/openai-compatible|json}));
  out ("native amazon-bedrock @ai-sdk/amazon-bedrock -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"meta.llama"}|json})) {json|@ai-sdk/amazon-bedrock|json}));
  out ("native amazon-bedrock @ai-sdk/amazon-bedrock/mantle -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"meta.llama"}|json})) {json|@ai-sdk/amazon-bedrock/mantle|json}));
  out ("native amazon-bedrock @ai-sdk/azure -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"meta.llama"}|json})) {json|@ai-sdk/azure|json}));
  out ("native amazon-bedrock @ai-sdk/mistral -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"meta.llama"}|json})) {json|@ai-sdk/mistral|json}));
  out ("native amazon-bedrock ai-gateway-provider -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"meta.llama"}|json})) {json|ai-gateway-provider|json}));
  out ("native amazon-bedrock @ai-sdk/unknown -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"meta.llama"}|json})) {json|@ai-sdk/unknown|json}));
  out ("native amazon-bedrock aisdk:@ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"meta.llama"}|json})) {json|aisdk:@ai-sdk/openai|json}));
  out ("native_azure_settings amazon-bedrock -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"meta.llama"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings amazon-bedrock -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":true}|json}) (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"meta.llama"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings amazon-bedrock -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":false}|json}) (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"meta.llama"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings amazon-bedrock -> " ^ opt_str (native ~settings:(parse {json|{}|json}) (spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"meta.llama"}|json})) "@ai-sdk/azure"));
  out ("native amazon-bedrock @ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock"}|json})) {json|@ai-sdk/openai|json}));
  out ("native amazon-bedrock @ai-sdk/anthropic -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock"}|json})) {json|@ai-sdk/anthropic|json}));
  out ("native amazon-bedrock @ai-sdk/openai-compatible -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock"}|json})) {json|@ai-sdk/openai-compatible|json}));
  out ("native amazon-bedrock @ai-sdk/amazon-bedrock -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock"}|json})) {json|@ai-sdk/amazon-bedrock|json}));
  out ("native amazon-bedrock @ai-sdk/amazon-bedrock/mantle -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock"}|json})) {json|@ai-sdk/amazon-bedrock/mantle|json}));
  out ("native amazon-bedrock @ai-sdk/azure -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock"}|json})) {json|@ai-sdk/azure|json}));
  out ("native amazon-bedrock @ai-sdk/mistral -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock"}|json})) {json|@ai-sdk/mistral|json}));
  out ("native amazon-bedrock ai-gateway-provider -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock"}|json})) {json|ai-gateway-provider|json}));
  out ("native amazon-bedrock @ai-sdk/unknown -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock"}|json})) {json|@ai-sdk/unknown|json}));
  out ("native amazon-bedrock aisdk:@ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock"}|json})) {json|aisdk:@ai-sdk/openai|json}));
  out ("native_azure_settings amazon-bedrock -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"amazon-bedrock"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings amazon-bedrock -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":true}|json}) (spec_context (parse {json|{"provider_id":"amazon-bedrock"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings amazon-bedrock -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":false}|json}) (spec_context (parse {json|{"provider_id":"amazon-bedrock"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings amazon-bedrock -> " ^ opt_str (native ~settings:(parse {json|{}|json}) (spec_context (parse {json|{"provider_id":"amazon-bedrock"}|json})) "@ai-sdk/azure"));
  out ("native azure @ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json})) {json|@ai-sdk/openai|json}));
  out ("native azure @ai-sdk/anthropic -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json})) {json|@ai-sdk/anthropic|json}));
  out ("native azure @ai-sdk/openai-compatible -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json})) {json|@ai-sdk/openai-compatible|json}));
  out ("native azure @ai-sdk/amazon-bedrock -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json})) {json|@ai-sdk/amazon-bedrock|json}));
  out ("native azure @ai-sdk/amazon-bedrock/mantle -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json})) {json|@ai-sdk/amazon-bedrock/mantle|json}));
  out ("native azure @ai-sdk/azure -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json})) {json|@ai-sdk/azure|json}));
  out ("native azure @ai-sdk/mistral -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json})) {json|@ai-sdk/mistral|json}));
  out ("native azure ai-gateway-provider -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json})) {json|ai-gateway-provider|json}));
  out ("native azure @ai-sdk/unknown -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json})) {json|@ai-sdk/unknown|json}));
  out ("native azure aisdk:@ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json})) {json|aisdk:@ai-sdk/openai|json}));
  out ("native_azure_settings azure -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings azure -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":true}|json}) (spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings azure -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":false}|json}) (spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings azure -> " ^ opt_str (native ~settings:(parse {json|{}|json}) (spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json})) "@ai-sdk/azure"));
  out ("native azure @ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json})) {json|@ai-sdk/openai|json}));
  out ("native azure @ai-sdk/anthropic -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json})) {json|@ai-sdk/anthropic|json}));
  out ("native azure @ai-sdk/openai-compatible -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json})) {json|@ai-sdk/openai-compatible|json}));
  out ("native azure @ai-sdk/amazon-bedrock -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json})) {json|@ai-sdk/amazon-bedrock|json}));
  out ("native azure @ai-sdk/amazon-bedrock/mantle -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json})) {json|@ai-sdk/amazon-bedrock/mantle|json}));
  out ("native azure @ai-sdk/azure -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json})) {json|@ai-sdk/azure|json}));
  out ("native azure @ai-sdk/mistral -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json})) {json|@ai-sdk/mistral|json}));
  out ("native azure ai-gateway-provider -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json})) {json|ai-gateway-provider|json}));
  out ("native azure @ai-sdk/unknown -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json})) {json|@ai-sdk/unknown|json}));
  out ("native azure aisdk:@ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json})) {json|aisdk:@ai-sdk/openai|json}));
  out ("native_azure_settings azure -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings azure -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":true}|json}) (spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings azure -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":false}|json}) (spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings azure -> " ^ opt_str (native ~settings:(parse {json|{}|json}) (spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json})) "@ai-sdk/azure"));
  out ("native azure @ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure"}|json})) {json|@ai-sdk/openai|json}));
  out ("native azure @ai-sdk/anthropic -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure"}|json})) {json|@ai-sdk/anthropic|json}));
  out ("native azure @ai-sdk/openai-compatible -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure"}|json})) {json|@ai-sdk/openai-compatible|json}));
  out ("native azure @ai-sdk/amazon-bedrock -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure"}|json})) {json|@ai-sdk/amazon-bedrock|json}));
  out ("native azure @ai-sdk/amazon-bedrock/mantle -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure"}|json})) {json|@ai-sdk/amazon-bedrock/mantle|json}));
  out ("native azure @ai-sdk/azure -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure"}|json})) {json|@ai-sdk/azure|json}));
  out ("native azure @ai-sdk/mistral -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure"}|json})) {json|@ai-sdk/mistral|json}));
  out ("native azure ai-gateway-provider -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure"}|json})) {json|ai-gateway-provider|json}));
  out ("native azure @ai-sdk/unknown -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure"}|json})) {json|@ai-sdk/unknown|json}));
  out ("native azure aisdk:@ai-sdk/openai -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure"}|json})) {json|aisdk:@ai-sdk/openai|json}));
  out ("native_azure_settings azure -> " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings azure -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":true}|json}) (spec_context (parse {json|{"provider_id":"azure"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings azure -> " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":false}|json}) (spec_context (parse {json|{"provider_id":"azure"}|json})) "@ai-sdk/azure"));
  out ("native_azure_settings azure -> " ^ opt_str (native ~settings:(parse {json|{}|json}) (spec_context (parse {json|{"provider_id":"azure"}|json})) "@ai-sdk/azure"));
  out ("mantle none -> " ^ mantle None);
  out ("mantle anthropic.claude -> " ^ mantle (Some {json|anthropic.claude|json}));
  out ("mantle openai.gpt-oss -> " ^ mantle (Some {json|openai.gpt-oss|json}));
  out ("mantle xanthropic.y -> " ^ mantle (Some {json|xanthropic.y|json}));
  out ("mantle gpt-oss -> " ^ mantle (Some {json|gpt-oss|json}));
  out ("mantle  -> " ^ mantle (Some {json||json}));
  out
    ("resolve @ai-sdk/openai anthropic -> "
    ^ opt_str
        (resolve {json|@ai-sdk/openai|json}
           {
             context = spec_context (parse {json|{"provider_id":"anthropic"}|json});
             specifier = Some {json|@ai-sdk/openai|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @ai-sdk/openai azure -> "
    ^ opt_str
        (resolve {json|@ai-sdk/openai|json}
           {
             context = spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json});
             specifier = Some {json|@ai-sdk/openai|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @ai-sdk/openai amazon-bedrock -> "
    ^ opt_str
        (resolve {json|@ai-sdk/openai|json}
           {
             context = spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude"}|json});
             specifier = Some {json|@ai-sdk/openai|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @ai-sdk/openai alibaba -> "
    ^ opt_str
        (resolve {json|@ai-sdk/openai|json}
           {
             context = spec_context (parse {json|{"provider_id":"alibaba"}|json});
             specifier = Some {json|@ai-sdk/openai|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @ai-sdk/openai google-vertex -> "
    ^ opt_str
        (resolve {json|@ai-sdk/openai|json}
           {
             context = spec_context (parse {json|{"provider_id":"google-vertex"}|json});
             specifier = Some {json|@ai-sdk/openai|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve aisdk:@ai-sdk/openai anthropic -> "
    ^ opt_str
        (resolve {json|aisdk:@ai-sdk/openai|json}
           {
             context = spec_context (parse {json|{"provider_id":"anthropic"}|json});
             specifier = Some {json|aisdk:@ai-sdk/openai|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve aisdk:@ai-sdk/openai azure -> "
    ^ opt_str
        (resolve {json|aisdk:@ai-sdk/openai|json}
           {
             context = spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json});
             specifier = Some {json|aisdk:@ai-sdk/openai|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve aisdk:@ai-sdk/openai amazon-bedrock -> "
    ^ opt_str
        (resolve {json|aisdk:@ai-sdk/openai|json}
           {
             context = spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude"}|json});
             specifier = Some {json|aisdk:@ai-sdk/openai|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve aisdk:@ai-sdk/openai alibaba -> "
    ^ opt_str
        (resolve {json|aisdk:@ai-sdk/openai|json}
           {
             context = spec_context (parse {json|{"provider_id":"alibaba"}|json});
             specifier = Some {json|aisdk:@ai-sdk/openai|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve aisdk:@ai-sdk/openai google-vertex -> "
    ^ opt_str
        (resolve {json|aisdk:@ai-sdk/openai|json}
           {
             context = spec_context (parse {json|{"provider_id":"google-vertex"}|json});
             specifier = Some {json|aisdk:@ai-sdk/openai|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve aisdk:custom-pkg anthropic -> "
    ^ opt_str
        (resolve {json|aisdk:custom-pkg|json}
           {
             context = spec_context (parse {json|{"provider_id":"anthropic"}|json});
             specifier = Some {json|aisdk:custom-pkg|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve aisdk:custom-pkg azure -> "
    ^ opt_str
        (resolve {json|aisdk:custom-pkg|json}
           {
             context = spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json});
             specifier = Some {json|aisdk:custom-pkg|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve aisdk:custom-pkg amazon-bedrock -> "
    ^ opt_str
        (resolve {json|aisdk:custom-pkg|json}
           {
             context = spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude"}|json});
             specifier = Some {json|aisdk:custom-pkg|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve aisdk:custom-pkg alibaba -> "
    ^ opt_str
        (resolve {json|aisdk:custom-pkg|json}
           {
             context = spec_context (parse {json|{"provider_id":"alibaba"}|json});
             specifier = Some {json|aisdk:custom-pkg|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve aisdk:custom-pkg google-vertex -> "
    ^ opt_str
        (resolve {json|aisdk:custom-pkg|json}
           {
             context = spec_context (parse {json|{"provider_id":"google-vertex"}|json});
             specifier = Some {json|aisdk:custom-pkg|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/amazon-bedrock/mantle anthropic -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/amazon-bedrock/mantle|json}
           {
             context = spec_context (parse {json|{"provider_id":"anthropic"}|json});
             specifier = Some {json|@opencode/ai/providers/amazon-bedrock/mantle|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/amazon-bedrock/mantle azure -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/amazon-bedrock/mantle|json}
           {
             context = spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json});
             specifier = Some {json|@opencode/ai/providers/amazon-bedrock/mantle|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/amazon-bedrock/mantle amazon-bedrock -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/amazon-bedrock/mantle|json}
           {
             context = spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude"}|json});
             specifier = Some {json|@opencode/ai/providers/amazon-bedrock/mantle|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/amazon-bedrock/mantle alibaba -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/amazon-bedrock/mantle|json}
           {
             context = spec_context (parse {json|{"provider_id":"alibaba"}|json});
             specifier = Some {json|@opencode/ai/providers/amazon-bedrock/mantle|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/amazon-bedrock/mantle google-vertex -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/amazon-bedrock/mantle|json}
           {
             context = spec_context (parse {json|{"provider_id":"google-vertex"}|json});
             specifier = Some {json|@opencode/ai/providers/amazon-bedrock/mantle|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/amazon-bedrock-mantle anthropic -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/amazon-bedrock-mantle|json}
           {
             context = spec_context (parse {json|{"provider_id":"anthropic"}|json});
             specifier = Some {json|@opencode/ai/providers/amazon-bedrock-mantle|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/amazon-bedrock-mantle azure -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/amazon-bedrock-mantle|json}
           {
             context = spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json});
             specifier = Some {json|@opencode/ai/providers/amazon-bedrock-mantle|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/amazon-bedrock-mantle amazon-bedrock -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/amazon-bedrock-mantle|json}
           {
             context = spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude"}|json});
             specifier = Some {json|@opencode/ai/providers/amazon-bedrock-mantle|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/amazon-bedrock-mantle alibaba -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/amazon-bedrock-mantle|json}
           {
             context = spec_context (parse {json|{"provider_id":"alibaba"}|json});
             specifier = Some {json|@opencode/ai/providers/amazon-bedrock-mantle|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/amazon-bedrock-mantle google-vertex -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/amazon-bedrock-mantle|json}
           {
             context = spec_context (parse {json|{"provider_id":"google-vertex"}|json});
             specifier = Some {json|@opencode/ai/providers/amazon-bedrock-mantle|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/google-vertex-chat anthropic -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/google-vertex-chat|json}
           {
             context = spec_context (parse {json|{"provider_id":"anthropic"}|json});
             specifier = Some {json|@opencode/ai/providers/google-vertex-chat|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/google-vertex-chat azure -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/google-vertex-chat|json}
           {
             context = spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json});
             specifier = Some {json|@opencode/ai/providers/google-vertex-chat|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/google-vertex-chat amazon-bedrock -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/google-vertex-chat|json}
           {
             context = spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude"}|json});
             specifier = Some {json|@opencode/ai/providers/google-vertex-chat|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/google-vertex-chat alibaba -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/google-vertex-chat|json}
           {
             context = spec_context (parse {json|{"provider_id":"alibaba"}|json});
             specifier = Some {json|@opencode/ai/providers/google-vertex-chat|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/google-vertex-chat google-vertex -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/google-vertex-chat|json}
           {
             context = spec_context (parse {json|{"provider_id":"google-vertex"}|json});
             specifier = Some {json|@opencode/ai/providers/google-vertex-chat|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/google-vertex-mistral anthropic -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/google-vertex-mistral|json}
           {
             context = spec_context (parse {json|{"provider_id":"anthropic"}|json});
             specifier = Some {json|@opencode/ai/providers/google-vertex-mistral|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/google-vertex-mistral azure -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/google-vertex-mistral|json}
           {
             context = spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json});
             specifier = Some {json|@opencode/ai/providers/google-vertex-mistral|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/google-vertex-mistral amazon-bedrock -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/google-vertex-mistral|json}
           {
             context = spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude"}|json});
             specifier = Some {json|@opencode/ai/providers/google-vertex-mistral|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/google-vertex-mistral alibaba -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/google-vertex-mistral|json}
           {
             context = spec_context (parse {json|{"provider_id":"alibaba"}|json});
             specifier = Some {json|@opencode/ai/providers/google-vertex-mistral|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/google-vertex-mistral google-vertex -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/google-vertex-mistral|json}
           {
             context = spec_context (parse {json|{"provider_id":"google-vertex"}|json});
             specifier = Some {json|@opencode/ai/providers/google-vertex-mistral|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/azure anthropic -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/azure|json}
           {
             context = spec_context (parse {json|{"provider_id":"anthropic"}|json});
             specifier = Some {json|@opencode/ai/providers/azure|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/azure azure -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/azure|json}
           {
             context = spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json});
             specifier = Some {json|@opencode/ai/providers/azure|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/azure amazon-bedrock -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/azure|json}
           {
             context = spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude"}|json});
             specifier = Some {json|@opencode/ai/providers/azure|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/azure alibaba -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/azure|json}
           {
             context = spec_context (parse {json|{"provider_id":"alibaba"}|json});
             specifier = Some {json|@opencode/ai/providers/azure|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/azure google-vertex -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/azure|json}
           {
             context = spec_context (parse {json|{"provider_id":"google-vertex"}|json});
             specifier = Some {json|@opencode/ai/providers/azure|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/azure/responses anthropic -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/azure/responses|json}
           {
             context = spec_context (parse {json|{"provider_id":"anthropic"}|json});
             specifier = Some {json|@opencode/ai/providers/azure/responses|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/azure/responses azure -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/azure/responses|json}
           {
             context = spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json});
             specifier = Some {json|@opencode/ai/providers/azure/responses|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/azure/responses amazon-bedrock -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/azure/responses|json}
           {
             context = spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude"}|json});
             specifier = Some {json|@opencode/ai/providers/azure/responses|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/azure/responses alibaba -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/azure/responses|json}
           {
             context = spec_context (parse {json|{"provider_id":"alibaba"}|json});
             specifier = Some {json|@opencode/ai/providers/azure/responses|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/azure/responses google-vertex -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/azure/responses|json}
           {
             context = spec_context (parse {json|{"provider_id":"google-vertex"}|json});
             specifier = Some {json|@opencode/ai/providers/azure/responses|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/azure/chat anthropic -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/azure/chat|json}
           {
             context = spec_context (parse {json|{"provider_id":"anthropic"}|json});
             specifier = Some {json|@opencode/ai/providers/azure/chat|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/azure/chat azure -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/azure/chat|json}
           {
             context = spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json});
             specifier = Some {json|@opencode/ai/providers/azure/chat|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/azure/chat amazon-bedrock -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/azure/chat|json}
           {
             context = spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude"}|json});
             specifier = Some {json|@opencode/ai/providers/azure/chat|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/azure/chat alibaba -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/azure/chat|json}
           {
             context = spec_context (parse {json|{"provider_id":"alibaba"}|json});
             specifier = Some {json|@opencode/ai/providers/azure/chat|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode/ai/providers/azure/chat google-vertex -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/azure/chat|json}
           {
             context = spec_context (parse {json|{"provider_id":"google-vertex"}|json});
             specifier = Some {json|@opencode/ai/providers/azure/chat|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode-ai/ai/providers/openai anthropic -> "
    ^ opt_str
        (resolve {json|@opencode-ai/ai/providers/openai|json}
           {
             context = spec_context (parse {json|{"provider_id":"anthropic"}|json});
             specifier = Some {json|@opencode-ai/ai/providers/openai|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode-ai/ai/providers/openai azure -> "
    ^ opt_str
        (resolve {json|@opencode-ai/ai/providers/openai|json}
           {
             context = spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json});
             specifier = Some {json|@opencode-ai/ai/providers/openai|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode-ai/ai/providers/openai amazon-bedrock -> "
    ^ opt_str
        (resolve {json|@opencode-ai/ai/providers/openai|json}
           {
             context = spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude"}|json});
             specifier = Some {json|@opencode-ai/ai/providers/openai|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode-ai/ai/providers/openai alibaba -> "
    ^ opt_str
        (resolve {json|@opencode-ai/ai/providers/openai|json}
           {
             context = spec_context (parse {json|{"provider_id":"alibaba"}|json});
             specifier = Some {json|@opencode-ai/ai/providers/openai|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @opencode-ai/ai/providers/openai google-vertex -> "
    ^ opt_str
        (resolve {json|@opencode-ai/ai/providers/openai|json}
           {
             context = spec_context (parse {json|{"provider_id":"google-vertex"}|json});
             specifier = Some {json|@opencode-ai/ai/providers/openai|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve my-builtin anthropic -> "
    ^ opt_str
        (resolve {json|my-builtin|json}
           {
             context = spec_context (parse {json|{"provider_id":"anthropic"}|json});
             specifier = Some {json|my-builtin|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve my-builtin azure -> "
    ^ opt_str
        (resolve {json|my-builtin|json}
           {
             context = spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json});
             specifier = Some {json|my-builtin|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve my-builtin amazon-bedrock -> "
    ^ opt_str
        (resolve {json|my-builtin|json}
           {
             context = spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude"}|json});
             specifier = Some {json|my-builtin|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve my-builtin alibaba -> "
    ^ opt_str
        (resolve {json|my-builtin|json}
           {
             context = spec_context (parse {json|{"provider_id":"alibaba"}|json});
             specifier = Some {json|my-builtin|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve my-builtin google-vertex -> "
    ^ opt_str
        (resolve {json|my-builtin|json}
           {
             context = spec_context (parse {json|{"provider_id":"google-vertex"}|json});
             specifier = Some {json|my-builtin|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve unknown-pkg anthropic -> "
    ^ opt_str
        (resolve {json|unknown-pkg|json}
           {
             context = spec_context (parse {json|{"provider_id":"anthropic"}|json});
             specifier = Some {json|unknown-pkg|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve unknown-pkg azure -> "
    ^ opt_str
        (resolve {json|unknown-pkg|json}
           {
             context = spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json});
             specifier = Some {json|unknown-pkg|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve unknown-pkg amazon-bedrock -> "
    ^ opt_str
        (resolve {json|unknown-pkg|json}
           {
             context = spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude"}|json});
             specifier = Some {json|unknown-pkg|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve unknown-pkg alibaba -> "
    ^ opt_str
        (resolve {json|unknown-pkg|json}
           {
             context = spec_context (parse {json|{"provider_id":"alibaba"}|json});
             specifier = Some {json|unknown-pkg|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve unknown-pkg google-vertex -> "
    ^ opt_str
        (resolve {json|unknown-pkg|json}
           {
             context = spec_context (parse {json|{"provider_id":"google-vertex"}|json});
             specifier = Some {json|unknown-pkg|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @ai-sdk/azure anthropic -> "
    ^ opt_str
        (resolve {json|@ai-sdk/azure|json}
           {
             context = spec_context (parse {json|{"provider_id":"anthropic"}|json});
             specifier = Some {json|@ai-sdk/azure|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @ai-sdk/azure azure -> "
    ^ opt_str
        (resolve {json|@ai-sdk/azure|json}
           {
             context = spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json});
             specifier = Some {json|@ai-sdk/azure|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @ai-sdk/azure amazon-bedrock -> "
    ^ opt_str
        (resolve {json|@ai-sdk/azure|json}
           {
             context = spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude"}|json});
             specifier = Some {json|@ai-sdk/azure|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @ai-sdk/azure alibaba -> "
    ^ opt_str
        (resolve {json|@ai-sdk/azure|json}
           {
             context = spec_context (parse {json|{"provider_id":"alibaba"}|json});
             specifier = Some {json|@ai-sdk/azure|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @ai-sdk/azure google-vertex -> "
    ^ opt_str
        (resolve {json|@ai-sdk/azure|json}
           {
             context = spec_context (parse {json|{"provider_id":"google-vertex"}|json});
             specifier = Some {json|@ai-sdk/azure|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @ai-sdk/amazon-bedrock/mantle anthropic -> "
    ^ opt_str
        (resolve {json|@ai-sdk/amazon-bedrock/mantle|json}
           {
             context = spec_context (parse {json|{"provider_id":"anthropic"}|json});
             specifier = Some {json|@ai-sdk/amazon-bedrock/mantle|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @ai-sdk/amazon-bedrock/mantle azure -> "
    ^ opt_str
        (resolve {json|@ai-sdk/amazon-bedrock/mantle|json}
           {
             context = spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json});
             specifier = Some {json|@ai-sdk/amazon-bedrock/mantle|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @ai-sdk/amazon-bedrock/mantle amazon-bedrock -> "
    ^ opt_str
        (resolve {json|@ai-sdk/amazon-bedrock/mantle|json}
           {
             context = spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude"}|json});
             specifier = Some {json|@ai-sdk/amazon-bedrock/mantle|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @ai-sdk/amazon-bedrock/mantle alibaba -> "
    ^ opt_str
        (resolve {json|@ai-sdk/amazon-bedrock/mantle|json}
           {
             context = spec_context (parse {json|{"provider_id":"alibaba"}|json});
             specifier = Some {json|@ai-sdk/amazon-bedrock/mantle|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @ai-sdk/amazon-bedrock/mantle google-vertex -> "
    ^ opt_str
        (resolve {json|@ai-sdk/amazon-bedrock/mantle|json}
           {
             context = spec_context (parse {json|{"provider_id":"google-vertex"}|json});
             specifier = Some {json|@ai-sdk/amazon-bedrock/mantle|json};
             builtins = strs_of_json {json|["my-builtin","@ai-sdk/openai"]|json};
           }
           None));
  out
    ("resolve @ai-sdk/azure azure -> "
    ^ opt_str
        (resolve {json|@ai-sdk/azure|json}
           {
             context = spec_context (parse {json|{"provider_id":"azure"}|json});
             specifier = Some {json|@ai-sdk/azure|json};
             builtins = strs_of_json {json|[]|json};
           }
           (Some (parse {json|{"useCompletionUrls":true}|json}))));
  out
    ("resolve @opencode/ai/providers/azure azure -> "
    ^ opt_str
        (resolve {json|@opencode/ai/providers/azure|json}
           {
             context = spec_context (parse {json|{"provider_id":"azure"}|json});
             specifier = Some {json|@opencode/ai/providers/azure|json};
             builtins = strs_of_json {json|[]|json};
           }
           (Some (parse {json|{"useCompletionUrls":true}|json}))));
  out
    ("resolve aisdk:@ai-sdk/azure azure -> "
    ^ opt_str
        (resolve {json|aisdk:@ai-sdk/azure|json}
           {
             context = spec_context (parse {json|{"provider_id":"azure"}|json});
             specifier = Some {json|aisdk:@ai-sdk/azure|json};
             builtins = strs_of_json {json|[]|json};
           }
           (Some (parse {json|{"useCompletionUrls":true}|json}))));
  out ("bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"apiKey":"k","baseURL":"https://bedrock.${AWS_REGION}.amazonaws.com","region":"us-east-1","bearerToken":"bt","endpoint":"ep","credentials":{"accessKeyId":"AK","secretAccessKey":"SK","sessionToken":"ST","region":"eu-1"},"headers":{"A":"1"},"custom":1}|json})) false));
  out ("bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"baseURL":"https://${AWS_REGION}/${AWS_REGION}","credentials":{"accessKeyId":"AK","secretAccessKey":"SK","region":"ap-1"}}|json})) true));
  out ("bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"endpoint":"https://ep.${AWS_REGION}","region":"r2","bearerToken":"bt"}|json})) false));
  out ("bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"accessKeyId":"AK","secretAccessKey":"SK","sessionToken":"ST","region":"r3","additionalModelRequestFields":{"x":1},"reasoningConfig":{"type":"enabled"},"anthropicBeta":["b"],"serviceTier":"priority"}|json})) true));
  out ("bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"accessKeyId":"AK","secretAccessKey":"SK","region":"r3"}|json})) false));
  out ("bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{}|json})) false));
  out ("bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"apiKey":"k","bearerToken":"bt"}|json})) true));
  out ("bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"credentials":{"accessKeyId":"AK"},"region":"r4","baseURL":"u"}|json})) false));
  out ("bedrock_thinking " ^ opt_json (bedrock_thinking (Some {json|anthropic.claude-x|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"adaptive","display":"summarized","maxReasoningEffort":"high","budgetTokens":50},"anthropicBeta":["beta1"],"additionalModelRequestFields":{"anthropic_beta":["beta0"],"output_config":{"format":"json"},"custom":1},"serviceTier":"priority"}|json}))));
  out ("bedrock_request " ^ opt_json (bedrock_request (Some {json|anthropic.claude-x|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"adaptive","display":"summarized","maxReasoningEffort":"high","budgetTokens":50},"anthropicBeta":["beta1"],"additionalModelRequestFields":{"anthropic_beta":["beta0"],"output_config":{"format":"json"},"custom":1},"serviceTier":"priority"}|json}))));
  out ("bedrock_thinking " ^ opt_json (bedrock_thinking (Some {json|anthropic.claude-x|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"enabled","budgetTokens":100}}|json}))));
  out ("bedrock_request " ^ opt_json (bedrock_request (Some {json|anthropic.claude-x|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"enabled","budgetTokens":100}}|json}))));
  out ("bedrock_thinking " ^ opt_json (bedrock_thinking (Some {json|openai.gpt-oss-120b|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"enabled","maxReasoningEffort":"low","budgetTokens":10},"additionalModelRequestFields":{"reasoning":{"x":1}}}|json}))));
  out ("bedrock_request " ^ opt_json (bedrock_request (Some {json|openai.gpt-oss-120b|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"enabled","maxReasoningEffort":"low","budgetTokens":10},"additionalModelRequestFields":{"reasoning":{"x":1}}}|json}))));
  out ("bedrock_thinking " ^ opt_json (bedrock_thinking (Some {json|openai.gpt-5|json}) (decode_settings (parse {json|{"reasoningConfig":{"maxReasoningEffort":"medium"},"additionalModelRequestFields":{"reasoning":{"summary":"auto"}}}|json}))));
  out ("bedrock_request " ^ opt_json (bedrock_request (Some {json|openai.gpt-5|json}) (decode_settings (parse {json|{"reasoningConfig":{"maxReasoningEffort":"medium"},"additionalModelRequestFields":{"reasoning":{"summary":"auto"}}}|json}))));
  out ("bedrock_thinking " ^ opt_json (bedrock_thinking (Some {json|meta.llama|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"enabled","maxReasoningEffort":"high","budgetTokens":7}}|json}))));
  out ("bedrock_request " ^ opt_json (bedrock_request (Some {json|meta.llama|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"enabled","maxReasoningEffort":"high","budgetTokens":7}}|json}))));
  out ("bedrock_thinking " ^ opt_json (bedrock_thinking (Some {json|meta.llama|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"adaptive","maxReasoningEffort":"high"}}|json}))));
  out ("bedrock_request " ^ opt_json (bedrock_request (Some {json|meta.llama|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"adaptive","maxReasoningEffort":"high"}}|json}))));
  out ("bedrock_thinking " ^ opt_json (bedrock_thinking (Some {json|meta.llama|json}) (decode_settings (parse {json|{"reasoningConfig":{"maxReasoningEffort":"high"}}|json}))));
  out ("bedrock_request " ^ opt_json (bedrock_request (Some {json|meta.llama|json}) (decode_settings (parse {json|{"reasoningConfig":{"maxReasoningEffort":"high"}}|json}))));
  out ("bedrock_thinking " ^ opt_json (bedrock_thinking None (decode_settings (parse {json|{"serviceTier":"flex"}|json}))));
  out ("bedrock_request " ^ opt_json (bedrock_request None (decode_settings (parse {json|{"serviceTier":"flex"}|json}))));
  out ("bedrock_thinking " ^ opt_json (bedrock_thinking (Some {json|anthropic.claude|json}) (decode_settings (parse {json|{}|json}))));
  out ("bedrock_request " ^ opt_json (bedrock_request (Some {json|anthropic.claude|json}) (decode_settings (parse {json|{}|json}))));
  out ("bedrock_thinking " ^ opt_json (bedrock_thinking (Some {json|x|json}) (decode_settings (parse {json|{"anthropicBeta":[],"additionalModelRequestFields":{}}|json}))));
  out ("bedrock_request " ^ opt_json (bedrock_request (Some {json|x|json}) (decode_settings (parse {json|{"anthropicBeta":[],"additionalModelRequestFields":{}}|json}))));
  out ("bedrock_thinking " ^ opt_json (bedrock_thinking (Some {json|anthropic.claude|json}) (decode_settings (parse {json|{"anthropicBeta":["b1","b2"],"additionalModelRequestFields":{"anthropic_beta":"notarray"}}|json}))));
  out ("bedrock_request " ^ opt_json (bedrock_request (Some {json|anthropic.claude|json}) (decode_settings (parse {json|{"anthropicBeta":["b1","b2"],"additionalModelRequestFields":{"anthropic_beta":"notarray"}}|json}))));
  out ("openrouter " ^ opt_headers (openrouter_request (decode_settings (parse {json|{"appName":"My App","appUrl":"https://app.example","api_keys":{"openai":"k1","anthropic":"k2"},"headers":{"x-custom":"v","X-OpenRouter-Title":"override"}}|json}))));
  out ("openrouter " ^ opt_headers (openrouter_request (decode_settings (parse {json|{"api_keys":{}}|json}))));
  out ("openrouter " ^ opt_headers (openrouter_request (decode_settings (parse {json|{}|json}))));
  out ("openrouter " ^ opt_headers (openrouter_request (decode_settings (parse {json|{"appName":"A"}|json}))));
  out ("openrouter " ^ opt_headers (openrouter_request (decode_settings (parse {json|{"headers":{"A":"1"}}|json}))));
  out ("openrouter " ^ opt_headers (openrouter_request (decode_settings (parse {json|{"api_keys":{"a":"quote\"back\\slash\nline\u0001ctl"}}|json}))));
  let ov = options {json|@opencode/ai/providers/amazon-bedrock|json} (Some {json|anthropic.claude-x|json}) (decode_settings (parse {json|{"apiKey":"k","region":"us","headers":{"A":"1"},"extraBody":{"x":1},"useCompletionUrls":true,"appName":"app","compatibility":{"a":1},"reasoningConfig":{"type":"enabled","budgetTokens":99},"anthropicBeta":["b"],"serviceTier":"priority"}|json})) in
  out
    ("options settings=" ^ fields_str ov.overlay_settings ^ " headers="
    ^ opt_headers ov.overlay_headers ^ " body=" ^ opt_json ov.overlay_body);
  let ov = options {json|@opencode/ai/providers/amazon-bedrock|json} None (decode_settings (parse {json|{"region":"us","reasoningConfig":{"type":"enabled","budgetTokens":99},"extraBody":{"x":1}}|json})) in
  out
    ("options settings=" ^ fields_str ov.overlay_settings ^ " headers="
    ^ opt_headers ov.overlay_headers ^ " body=" ^ opt_json ov.overlay_body);
  let ov = options {json|@opencode/ai/providers/amazon-bedrock/mantle/messages|json} (Some {json|anthropic.claude|json}) (decode_settings (parse {json|{"bearerToken":"bt","endpoint":"https://ep.${AWS_REGION}","region":"eu","reasoningConfig":{"type":"enabled","budgetTokens":5}}|json})) in
  out
    ("options settings=" ^ fields_str ov.overlay_settings ^ " headers="
    ^ opt_headers ov.overlay_headers ^ " body=" ^ opt_json ov.overlay_body);
  let ov = options {json|@opencode/ai/providers/openrouter|json} (Some {json|some/model|json}) (decode_settings (parse {json|{"apiKey":"k","appName":"App","appUrl":"u","api_keys":{"p":"k"},"compatibility":true,"headers":{"B":"2"},"extraBody":{"y":2}}|json})) in
  out
    ("options settings=" ^ fields_str ov.overlay_settings ^ " headers="
    ^ opt_headers ov.overlay_headers ^ " body=" ^ opt_json ov.overlay_body);
  let ov = options {json|@opencode/ai/providers/openai|json} (Some {json|gpt-x|json}) (decode_settings (parse {json|{"apiKey":"k","headers":{"A":"1"},"extraBody":{"z":3},"unknown":true}|json})) in
  out
    ("options settings=" ^ fields_str ov.overlay_settings ^ " headers="
    ^ opt_headers ov.overlay_headers ^ " body=" ^ opt_json ov.overlay_body);
  let ov = options {json|@opencode/ai/providers/openrouter|json} None (decode_settings (parse {json|{"apiKey":"k"}|json})) in
  out
    ("options settings=" ^ fields_str ov.overlay_settings ^ " headers="
    ^ opt_headers ov.overlay_headers ^ " body=" ^ opt_json ov.overlay_body);
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"anthropic"}|json});
             specifier = Some {json|@ai-sdk/anthropic|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"package":"old"}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"anthropic"}|json});
             specifier = Some {json|@ai-sdk/anthropic|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"package":"@opencode/ai/providers/anthropic"}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"anthropic"}|json});
             specifier = Some {json|@opencode/ai/providers/anthropic|json};
             builtins = strs_of_json {json|["@opencode/ai/providers/anthropic"]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"settings":{"apiKey":"k","headers":{"A":"1"},"extraBody":{"x":1}},"headers":{"a":"override","B":"2"},"body":{"x":9,"y":2}}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"openai"}|json});
             specifier = Some {json|@ai-sdk/openai|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"settings":{"apiKey":"k"}}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"my-host","canonical":"canon-host"}|json});
             specifier = Some {json|@ai-sdk/openai-compatible|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"settings":{"apiKey":"k","provider":"preset"}}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"my-host"}|json});
             specifier = Some {json|@ai-sdk/openai-compatible|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"my-host","canonical":"canon"}|json});
             specifier = Some {json|@ai-sdk/openai-compatible|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"settings":{"apiKey":"k"}}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"my-host"}|json});
             specifier = Some {json|@ai-sdk/openai-compatible|json};
             builtins = strs_of_json {json|["@ai-sdk/openai-compatible"]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"settings":{"region":"us-east-1","bearerToken":"bt","endpoint":"https://bedrock.${AWS_REGION}.x","reasoningConfig":{"type":"enabled","budgetTokens":42},"anthropicBeta":["b"],"serviceTier":"priority","extraBody":{"old":1}},"body":{"keep":true}}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude-x"}|json});
             specifier = Some {json|@ai-sdk/amazon-bedrock|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"settings":{"credentials":{"accessKeyId":"AK","secretAccessKey":"SK","region":"eu"},"reasoningConfig":{"type":"adaptive","display":"d","maxReasoningEffort":"high"}}}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude-x"}|json});
             specifier = Some {json|@ai-sdk/amazon-bedrock|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"settings":{"reasoningConfig":{"maxReasoningEffort":"low"}}}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"openai.gpt-oss-20b"}|json});
             specifier = Some {json|@ai-sdk/amazon-bedrock|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"settings":{"reasoningConfig":{"maxReasoningEffort":"low"}}}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"openai.gpt-5"}|json});
             specifier = Some {json|@ai-sdk/amazon-bedrock|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"settings":{"apiKey":"k","appName":"App","appUrl":"https://a","api_keys":{"p":"k"},"compatibility":{"x":1},"headers":{"H":"1"}},"headers":{"h":"2"}}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"openrouter","model_id":"m"}|json});
             specifier = Some {json|@openrouter/ai-sdk-provider|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"settings":{"useCompletionUrls":true,"apiKey":"k"}}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"azure"}|json});
             specifier = Some {json|@ai-sdk/azure|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"settings":{"apiKey":"k"}}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json});
             specifier = Some {json|@ai-sdk/azure|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"settings":{"apiKey":"k"}}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json});
             specifier = Some {json|@ai-sdk/azure|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"settings":{"apiKey":"k"},"variants":[{"id":"v1","settings":{"apiKey":"vk","headers":{"V":"1"},"extraBody":{"a":1}},"headers":{"v":"2"},"body":{"a":9,"b":1}},{"id":"v2"},{"id":"v3","settings":null,"headers":{},"body":null}]}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"anthropic"}|json});
             specifier = Some {json|@ai-sdk/anthropic|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"settings":{"appName":"App","api_keys":{"p":"k"}},"variants":[{"id":"v1","settings":{"appName":"VApp"},"headers":{"X-OpenRouter-Title":"vt"}}]}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"openrouter"}|json});
             specifier = Some {json|@openrouter/ai-sdk-provider|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"settings":{"region":"us","reasoningConfig":{"type":"enabled","budgetTokens":1}},"variants":[{"id":"v1","settings":{"region":"eu","reasoningConfig":{"type":"adaptive","maxReasoningEffort":"high"}}}]}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude"}|json});
             specifier = Some {json|@ai-sdk/amazon-bedrock|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"package":"keep","settings":{"apiKey":"k"}}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"anthropic"}|json});
             specifier = None;
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"package":"keep","settings":{"apiKey":"k"}}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"anthropic"}|json});
             specifier = Some {json|unknown-pkg|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"settings":[1,2]}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"anthropic"}|json});
             specifier = Some {json|@ai-sdk/anthropic|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"settings":null}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"anthropic"}|json});
             specifier = Some {json|@ai-sdk/anthropic|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"settings":{"apiKey":123,"auth":"oauth","unknown":{"deep":[true,null]}}}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"google"}|json});
             specifier = Some {json|aisdk:@ai-sdk/google|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"alibaba"}|json});
             specifier = Some {json|@ai-sdk/anthropic|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"alibaba"}|json});
             specifier = Some {json|@ai-sdk/openai|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"cloudflare-ai-gateway"}|json});
             specifier = Some {json|ai-gateway-provider|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"google-vertex"}|json});
             specifier = Some {json|@ai-sdk/mistral|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude"}|json});
             specifier = Some {json|@ai-sdk/amazon-bedrock/mantle|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"openai.gpt-oss"}|json});
             specifier = Some {json|@opencode/ai/providers/amazon-bedrock-mantle|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"google-vertex"}|json});
             specifier = Some {json|@opencode/ai/providers/google-vertex-responses|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"settings":{"useCompletionUrls":true}}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"azure"}|json});
             specifier = Some {json|@opencode/ai/providers/azure/responses|json};
             builtins = strs_of_json {json|[]|json};
           }));
  out
    ("rewrite "
    ^ target_str
        (rewrite
           (spec_target (parse {json|{"package":"@opencode/ai/providers/openai"}|json}))
           {
             context = spec_context (parse {json|{"provider_id":"openai"}|json});
             specifier = Some {json|@opencode-ai/ai/providers/openai|json};
             builtins = strs_of_json {json|["@opencode/ai/providers/openai"]|json};
           }));
  out ("native_options " ^ fields_str (native_options (fields_of (parse {json|{"reasoningEffort":"high","logitBias":{"1":1},"customKey":42,"store":true}|json})) (strs_of_json {json|["reasoningEffort","store"]|json})));
  out ("native_options " ^ fields_str (native_options (fields_of (parse {json|{"reasoningEffort":"high"}|json})) (strs_of_json {json|[]|json})));
  out ("native_options " ^ fields_str (native_options (fields_of (parse {json|{"disableParallelToolUse":true,"parallelToolCalls":true}|json})) (strs_of_json {json|["parallelToolCalls"]|json})));
  out ("native_options " ^ fields_str (native_options (fields_of (parse {json|{"parallelToolCalls":false,"disableParallelToolUse":false}|json})) (strs_of_json {json|["parallelToolCalls"]|json})));
  out ("native_options " ^ fields_str (native_options (fields_of (parse {json|{"disableParallelToolUse":"yes"}|json})) (strs_of_json {json|["parallelToolCalls"]|json})));
  out ("native_options " ^ fields_str (native_options (fields_of (parse {json|{"logprobs":5,"topLogprobs":3}|json})) (strs_of_json {json|["topLogprobs"]|json})));
  out ("native_options " ^ fields_str (native_options (fields_of (parse {json|{"logprobs":5}|json})) (strs_of_json {json|[]|json})));
  out ("native_options " ^ fields_str (native_options (fields_of (parse {json|{"logprobs":"many"}|json})) (strs_of_json {json|["topLogprobs"]|json})));
  out ("native_options " ^ fields_str (native_options (fields_of (parse {json|{"thinkingConfig":{"thinkingLevel":"high","includeThoughts":true,"temperature":1}}|json})) (strs_of_json {json|["thinkingConfig","thinkingLevel","thinkingSummaries"]|json})));
  out ("native_options " ^ fields_str (native_options (fields_of (parse {json|{"thinkingConfig":{"includeThoughts":false}}|json})) (strs_of_json {json|["thinkingSummaries"]|json})));
  out ("native_options " ^ fields_str (native_options (fields_of (parse {json|{"thinkingConfig":{"thinkingLevel":"low"}}|json})) (strs_of_json {json|["thinkingConfig"]|json})));
  out ("native_options " ^ fields_str (native_options (fields_of (parse {json|{"thinkingConfig":"raw"}|json})) (strs_of_json {json|["thinkingConfig","thinkingLevel"]|json})));
  out ("native_options " ^ fields_str (native_options (fields_of (parse {json|{"thinkingConfig":"raw"}|json})) (strs_of_json {json|[]|json})));
  out ("native_options " ^ fields_str (native_options (fields_of (parse {json|{"reasoningFormat":"parsed"}|json})) (strs_of_json {json|["includeReasoning"]|json})));
  out ("native_options " ^ fields_str (native_options (fields_of (parse {json|{"reasoningFormat":"hidden"}|json})) (strs_of_json {json|["includeReasoning"]|json})));
  out ("native_options " ^ fields_str (native_options (fields_of (parse {json|{"reasoningFormat":"raw","includeReasoning":true}|json})) (strs_of_json {json|["includeReasoning"]|json})));
  out ("native_options " ^ fields_str (native_options (fields_of (parse {json|{"effort":"max","cacheControl":{"type":"ephemeral"},"sendReasoning":true,"name":"x","extraBody":{"a":1},"includeUsage":false}|json})) (strs_of_json {json|["effort","cacheControl"]|json})));
  out ("native_options " ^ fields_str (native_options (fields_of (parse {json|{"unknownA":1,"unknownB":[2],"reasoningEffort":"low"}|json})) (strs_of_json {json|["reasoningEffort"]|json})));
  out ("native_options " ^ fields_str (native_options (fields_of (parse {json|{}|json})) (strs_of_json {json|["reasoningEffort"]|json})));
  out ("native_options " ^ fields_str (native_options (fields_of (parse {json|{"topLogprobs":2,"logprobs":7}|json})) (strs_of_json {json|["topLogprobs"]|json})));
  let dup_native =
    [
      ("reasoningEffort", Json.String "low");
      ("custom", Json.Number "1");
      ("reasoningEffort", Json.String "high");
      ("custom", Json.Number "2");
    ]
  in
  out
    ("native_options_dup "
    ^ fields_str (native_options dup_native [ "reasoningEffort" ]));
  (* AD6 expanded coverage: lenient/decode/merge/azure/replace_all boundaries *)
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"apiKey":0,"baseURL":0}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"apiKey":-0,"baseURL":-0}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"apiKey":true,"baseURL":true}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"apiKey":null,"baseURL":null}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"apiKey":[],"baseURL":[]}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"apiKey":{},"baseURL":{}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"apiKey":"","baseURL":""}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"apiKey":"\u0041\u00e9\u4e2d\ud83d\ude00","baseURL":"\u0041\u00e9\u4e2d\ud83d\ude00"}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"apiKey":"a\/b\\c\"d\ne\tf\u0001g","baseURL":"a\/b\\c\"d\ne\tf\u0001g"}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"apiKey":"\ud800 lone","baseURL":"\ud800 lone"}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"apiKey":"\udc00","baseURL":"\udc00"}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"apiKey":"\u0000end","baseURL":"\u0000end"}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"apiKey":"k","apiKey":5}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"apiKey":5,"apiKey":"k"}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"\u0061piKey":"esc","apiKey":"plain"}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"APIKEY":"upper","ApiKey":"mixed"}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"useCompletionUrls":1}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"useCompletionUrls":0}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"useCompletionUrls":"true"}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"useCompletionUrls":null}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"useCompletionUrls":[]}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"useCompletionUrls":{}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"useCompletionUrls":false}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"headers":{"A":"1","B":2},"api_keys":{"A":"1","B":2}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"headers":{"A":null},"api_keys":{"A":null}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"headers":{"A":{"x":"y"}},"api_keys":{"A":{"x":"y"}}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"headers":{"A":["x"]},"api_keys":{"A":["x"]}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"headers":{"":"empty-key"},"api_keys":{"":"empty-key"}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"headers":{"A":"1","A":"2"},"api_keys":{"A":"1","A":"2"}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"headers":{"\u0041":"esc","A":"plain"},"api_keys":{"\u0041":"esc","A":"plain"}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"headers":{"x":"\u00e9\u4e2d"},"api_keys":{"x":"\u00e9\u4e2d"}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"headers":[],"api_keys":[]}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"headers":"str","api_keys":"str"}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"headers":5,"api_keys":5}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"headers":null,"api_keys":null}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"extraBody":{"n":0,"m":-0,"big":123456789012345678901234567890,"e":1e400,"s":5e-324,"f":0.1,"g":1E+09,"h":-9223372036854775808}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"extraBody":{"deep":{"a":{"b":{"c":{"d":[1,{"e":null}]}}}}}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"extraBody":{"arr":[[[{"x":1}]]],"empty":{},"ea":[]}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"extraBody":{"dup":1,"dup":2}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"extraBody":[]}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"extraBody":"x"}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"extraBody":null}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"extraBody":true}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"extraBody":3.5}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"anthropicBeta":[]}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"anthropicBeta":[""]}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"anthropicBeta":["a","a","b"]}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"anthropicBeta":["\u0042","\ud83d\ude00"]}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"anthropicBeta":["a",null]}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"anthropicBeta":[["a"]]}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"anthropicBeta":[{"a":1}]}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"anthropicBeta":"a"}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"anthropicBeta":[1]}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"anthropicBeta":null}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"auth":"Bearer"}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"auth":"bearer "}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"auth":" bearer"}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"auth":""}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"auth":null}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"auth":["bearer"]}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"auth":{"a":1}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"auth":true}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"unknown":{"nested":[true,null,1e-999]},"":1,"__proto__":{"polluted":true}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"region":"","endpoint":"","bearerToken":"","serviceTier":"","appName":"","appUrl":""}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"credentials":{"accessKeyId":"","secretAccessKey":""}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"credentials":{"accessKeyId":"AK","secretAccessKey":"SK","sessionToken":5,"region":null}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"credentials":{"sessionToken":"ST","region":"r","secretAccessKey":"SK","accessKeyId":"AK","x":1}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"credentials":{"accessKeyId":"AK","accessKeyId":"AK2","secretAccessKey":"SK"}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"credentials":{"accessKeyId":null,"secretAccessKey":"SK"}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"credentials":{"secretAccessKey":"SK"}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"credentials":{}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"credentials":{"accessKeyId":"\u0041K","secretAccessKey":"S\u0001K","region":"\u00e9"}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"credentials":[]}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"credentials":"x"}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"credentials":null}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"credentials":5}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"reasoningConfig":{"type":"enabled","budgetTokens":0}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"reasoningConfig":{"type":"enabled","budgetTokens":-1}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"reasoningConfig":{"type":"enabled","budgetTokens":1.5}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"reasoningConfig":{"type":"enabled","budgetTokens":1e9}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"reasoningConfig":{"type":"enabled","budgetTokens":12345678901234567890}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"reasoningConfig":{"type":"enabled","budgetTokens":"100"}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"reasoningConfig":{"type":"enabled","budgetTokens":true}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"reasoningConfig":{"type":"enabled","budgetTokens":null}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"reasoningConfig":{"type":1,"display":2,"maxReasoningEffort":3,"budgetTokens":4}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"reasoningConfig":{"display":"summarized","type":"adaptive","maxReasoningEffort":"max","extra":{"x":1}}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"reasoningConfig":{"type":"enabled","type":"adaptive","budgetTokens":1,"budgetTokens":2}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"reasoningConfig":{}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"reasoningConfig":[]}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"reasoningConfig":"x"}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"reasoningConfig":null}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"additionalModelRequestFields":{"anthropic_beta":[],"output_config":{},"reasoning":{}}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"additionalModelRequestFields":{"anthropic_beta":["a",1],"output_config":"x","reasoning":[1],"keep":[1,2]}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"additionalModelRequestFields":{"anthropic_beta":null,"output_config":null,"reasoning":null,"keep":null}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"additionalModelRequestFields":{"custom":{"anthropic_beta":"nested-untouched"},"anthropic_beta":["b"]}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"additionalModelRequestFields":{"a":1,"a":2,"output_config":{"effort":"low","effort":"high"}}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"additionalModelRequestFields":{}}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"additionalModelRequestFields":[]}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"additionalModelRequestFields":"x"}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"additionalModelRequestFields":null}|json})));
  out ("ad6_decode " ^ fields_str (decode_settings (parse {json|{"additionalModelRequestFields":5}|json})));
  out ("ad6_headers_raw " ^ opt_headers (headers_of_settings (fields_of (parse {json|{"headers":{"A":"1","B":2,"C":null,"D":"4"}}|json}))));
  out ("ad6_headers_raw " ^ opt_headers (headers_of_settings (fields_of (parse {json|{"headers":{}}|json}))));
  out ("ad6_headers_raw " ^ opt_headers (headers_of_settings (fields_of (parse {json|{"headers":[]}|json}))));
  out ("ad6_headers_raw " ^ opt_headers (headers_of_settings (fields_of (parse {json|{"headers":"x"}|json}))));
  out ("ad6_headers_raw " ^ opt_headers (headers_of_settings (fields_of (parse {json|{}|json}))));
  out ("ad6_headers_raw " ^ opt_headers (headers_of_settings (fields_of (parse {json|{"headers":{"A":"1","A":"2"}}|json}))));
  out ("ad6_headers_raw " ^ opt_headers (headers_of_settings (fields_of (parse {json|{"headers":{"":"v","\u0041":"esc"}}|json}))));
  out ("ad6_headers_raw " ^ opt_headers (headers_of_settings (fields_of (parse {json|{"other":{"A":"1"}}|json}))));
  out ("ad6_merge " ^ opt_json (merge_overlay (Some (parse {json|{"a":{"b":{"c":{"d":1,"e":2}}}}|json})) (Some (parse {json|{"a":{"b":{"c":{"e":3,"f":4},"g":5}}}|json}))));
  out ("ad6_merge " ^ opt_json (merge_overlay (Some (parse {json|{"a":[1,{"x":1}]}|json})) (Some (parse {json|{"a":[{"y":2}]}|json}))));
  out ("ad6_merge " ^ opt_json (merge_overlay (Some (parse {json|{"a":"s","b":true,"c":null,"d":1.5}|json})) (Some (parse {json|{"a":{"o":1},"b":{"o":2},"c":{"o":3},"d":{"o":4}}|json}))));
  out ("ad6_merge " ^ opt_json (merge_overlay (Some (parse {json|{"a":{"o":1}}|json})) (Some (parse {json|{"a":[1]}|json}))));
  out ("ad6_merge " ^ opt_json (merge_overlay (Some (parse {json|{"a":{}}|json})) (Some (parse {json|{"a":{"b":{}}}|json}))));
  out ("ad6_merge " ^ opt_json (merge_overlay (Some (parse {json|{"a":{"b":{}}}|json})) (Some (parse {json|{"a":{}}|json}))));
  out ("ad6_merge " ^ opt_json (merge_overlay (Some (parse {json|{"x":1,"a":{"p":1},"y":2}|json})) (Some (parse {json|{"a":{"q":2},"z":3,"x":9}|json}))));
  out ("ad6_merge " ^ opt_json (merge_overlay (Some (parse {json|{"a":1,"a":2,"b":{"c":1,"c":2}}|json})) (Some (parse {json|{"b":{"c":3,"d":4},"a":5}|json}))));
  out ("ad6_merge " ^ opt_json (merge_overlay (Some (parse {json|{"__proto__":{"a":1},"constructor":1}|json})) (Some (parse {json|{"__proto__":{"b":2}}|json}))));
  out ("ad6_merge " ^ opt_json (merge_overlay (Some (parse {json|{"":"empty","\u00e9":{"x":1}}|json})) (Some (parse {json|{"":{"nested":true},"\u00e9":{"y":2}}|json}))));
  out ("ad6_merge " ^ opt_json (merge_overlay (Some (parse {json|{"n":1e400,"m":-0}|json})) (Some (parse {json|{"n":5e-324,"k":123456789012345678901234567890}|json}))));
  out ("ad6_merge " ^ opt_json (merge_overlay (Some (parse {json|{"a":{"b":1}}|json})) (Some (parse {json|{"a":{"b":{"c":2}}}|json}))));
  out ("ad6_merge " ^ opt_json (merge_overlay (Some (parse {json|{"a":{"b":{"c":2}}}|json})) (Some (parse {json|{"a":{"b":1}}|json}))));
  out ("ad6_merge " ^ opt_json (merge_overlay (Some (parse {json|{}|json})) (Some (parse {json|{"a":{"b":{"c":{}}}}|json}))));
  out ("ad6_merge " ^ opt_json (merge_overlay (Some (parse {json|{"a":{"b":{"c":{}}}}|json})) (Some (parse {json|{}|json}))));
  out ("ad6_headers " ^ opt_headers (merge_headers (opt_headers_text {json|{"X-A":"1","x-b":"2"}|json} true) (opt_headers_text {json|{"x-a":"3","X-B":"4","X-C":"5"}|json} true)));
  out ("ad6_headers " ^ opt_headers (merge_headers (opt_headers_text {json|{"":"1"}|json} true) (opt_headers_text {json|{"":"2"}|json} true)));
  out ("ad6_headers " ^ opt_headers (merge_headers (opt_headers_text {json|{"\u00c4":"1"}|json} true) (opt_headers_text {json|{"\u00e4":"2"}|json} true)));
  out ("ad6_headers " ^ opt_headers (merge_headers (opt_headers_text {json|{"A":"1","a":"2","A":"3"}|json} true) (opt_headers_text {json|{}|json} true)));
  out ("ad6_headers " ^ opt_headers (merge_headers (opt_headers_text {json|{}|json} true) (opt_headers_text {json|{"B":"1","b":"2"}|json} true)));
  out ("ad6_headers " ^ opt_headers (merge_headers (opt_headers_text {json|{"Content-Type":"a"}|json} true) (opt_headers_text {json|{"CONTENT-TYPE":"b","content-type":"c"}|json} true)));
  out ("ad6_native " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_native " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":true}|json}) (spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_native " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":false}|json}) (spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_native " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":"true"}|json}) (spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_native " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":1}|json}) (spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_native " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":null}|json}) (spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_native " ^ opt_str (native ~settings:(parse {json|{}|json}) (spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_native " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":{"x":true}}|json}) (spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_native " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_native " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":true}|json}) (spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_native " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":false}|json}) (spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_native " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":"true"}|json}) (spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_native " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":1}|json}) (spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_native " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":null}|json}) (spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_native " ^ opt_str (native ~settings:(parse {json|{}|json}) (spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_native " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":{"x":true}}|json}) (spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_native " ^ opt_str (native (spec_context (parse {json|{"provider_id":"azure"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_native " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":true}|json}) (spec_context (parse {json|{"provider_id":"azure"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_native " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":false}|json}) (spec_context (parse {json|{"provider_id":"azure"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_native " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":"true"}|json}) (spec_context (parse {json|{"provider_id":"azure"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_native " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":1}|json}) (spec_context (parse {json|{"provider_id":"azure"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_native " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":null}|json}) (spec_context (parse {json|{"provider_id":"azure"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_native " ^ opt_str (native ~settings:(parse {json|{}|json}) (spec_context (parse {json|{"provider_id":"azure"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_native " ^ opt_str (native ~settings:(parse {json|{"useCompletionUrls":{"x":true}}|json}) (spec_context (parse {json|{"provider_id":"azure"}|json})) {json|@ai-sdk/azure|json}));
  out ("ad6_rewrite " ^ target_str (rewrite (spec_target (parse {json|{"settings":{"useCompletionUrls":true,"apiKey":"k"}}|json})) { context = spec_context (parse {json|{"provider_id":"azure"}|json}); specifier = Some {json|aisdk:@ai-sdk/azure|json}; builtins = strs_of_json {json|[]|json} }));
  out ("ad6_rewrite " ^ target_str (rewrite (spec_target (parse {json|{"settings":{"useCompletionUrls":"yes"}}|json})) { context = spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json}); specifier = Some {json|aisdk:@ai-sdk/azure|json}; builtins = strs_of_json {json|[]|json} }));
  out ("ad6_rewrite " ^ target_str (rewrite (spec_target (parse {json|{}|json})) { context = spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json}); specifier = Some {json|aisdk:@ai-sdk/azure|json}; builtins = strs_of_json {json|["@opencode/ai/providers/azure/chat"]|json} }));
  out ("ad6_rewrite " ^ target_str (rewrite (spec_target (parse {json|{"settings":{"useCompletionUrls":true,"apiKey":"k"}}|json})) { context = spec_context (parse {json|{"provider_id":"azure"}|json}); specifier = Some {json|@opencode/ai/providers/azure|json}; builtins = strs_of_json {json|[]|json} }));
  out ("ad6_rewrite " ^ target_str (rewrite (spec_target (parse {json|{"settings":{"useCompletionUrls":"yes"}}|json})) { context = spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json}); specifier = Some {json|@opencode/ai/providers/azure|json}; builtins = strs_of_json {json|[]|json} }));
  out ("ad6_rewrite " ^ target_str (rewrite (spec_target (parse {json|{}|json})) { context = spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json}); specifier = Some {json|@opencode/ai/providers/azure|json}; builtins = strs_of_json {json|["@opencode/ai/providers/azure/chat"]|json} }));
  out ("ad6_rewrite " ^ target_str (rewrite (spec_target (parse {json|{"settings":{"useCompletionUrls":true,"apiKey":"k"}}|json})) { context = spec_context (parse {json|{"provider_id":"azure"}|json}); specifier = Some {json|@opencode/ai/providers/azure/responses|json}; builtins = strs_of_json {json|[]|json} }));
  out ("ad6_rewrite " ^ target_str (rewrite (spec_target (parse {json|{"settings":{"useCompletionUrls":"yes"}}|json})) { context = spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json}); specifier = Some {json|@opencode/ai/providers/azure/responses|json}; builtins = strs_of_json {json|[]|json} }));
  out ("ad6_rewrite " ^ target_str (rewrite (spec_target (parse {json|{}|json})) { context = spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json}); specifier = Some {json|@opencode/ai/providers/azure/responses|json}; builtins = strs_of_json {json|["@opencode/ai/providers/azure/chat"]|json} }));
  out ("ad6_rewrite " ^ target_str (rewrite (spec_target (parse {json|{"settings":{"useCompletionUrls":true,"apiKey":"k"}}|json})) { context = spec_context (parse {json|{"provider_id":"azure"}|json}); specifier = Some {json|@opencode/ai/providers/azure/chat|json}; builtins = strs_of_json {json|[]|json} }));
  out ("ad6_rewrite " ^ target_str (rewrite (spec_target (parse {json|{"settings":{"useCompletionUrls":"yes"}}|json})) { context = spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json}); specifier = Some {json|@opencode/ai/providers/azure/chat|json}; builtins = strs_of_json {json|[]|json} }));
  out ("ad6_rewrite " ^ target_str (rewrite (spec_target (parse {json|{}|json})) { context = spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json}); specifier = Some {json|@opencode/ai/providers/azure/chat|json}; builtins = strs_of_json {json|["@opencode/ai/providers/azure/chat"]|json} }));
  out ("ad6_rewrite " ^ target_str (rewrite (spec_target (parse {json|{"settings":{"useCompletionUrls":true,"apiKey":"k"}}|json})) { context = spec_context (parse {json|{"provider_id":"azure"}|json}); specifier = Some {json|@opencode-ai/ai/providers/azure|json}; builtins = strs_of_json {json|[]|json} }));
  out ("ad6_rewrite " ^ target_str (rewrite (spec_target (parse {json|{"settings":{"useCompletionUrls":"yes"}}|json})) { context = spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json}); specifier = Some {json|@opencode-ai/ai/providers/azure|json}; builtins = strs_of_json {json|[]|json} }));
  out ("ad6_rewrite " ^ target_str (rewrite (spec_target (parse {json|{}|json})) { context = spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json}); specifier = Some {json|@opencode-ai/ai/providers/azure|json}; builtins = strs_of_json {json|["@opencode/ai/providers/azure/chat"]|json} }));
  out ("ad6_rewrite " ^ target_str (rewrite (spec_target (parse {json|{"settings":{"useCompletionUrls":true,"apiKey":"k"}}|json})) { context = spec_context (parse {json|{"provider_id":"azure"}|json}); specifier = Some {json|@opencode-ai/ai/providers/azure/responses|json}; builtins = strs_of_json {json|[]|json} }));
  out ("ad6_rewrite " ^ target_str (rewrite (spec_target (parse {json|{"settings":{"useCompletionUrls":"yes"}}|json})) { context = spec_context (parse {json|{"provider_id":"azure","shape":"completions"}|json}); specifier = Some {json|@opencode-ai/ai/providers/azure/responses|json}; builtins = strs_of_json {json|[]|json} }));
  out ("ad6_rewrite " ^ target_str (rewrite (spec_target (parse {json|{}|json})) { context = spec_context (parse {json|{"provider_id":"azure","shape":"responses"}|json}); specifier = Some {json|@opencode-ai/ai/providers/azure/responses|json}; builtins = strs_of_json {json|["@opencode/ai/providers/azure/chat"]|json} }));
  out ("ad6_bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"baseURL":"${AWS_REGION}","region":""}|json})) false));
  out ("ad6_bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"baseURL":"${AWS_REGION}${AWS_REGION}","region":"r"}|json})) false));
  out ("ad6_bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"baseURL":"x${AWS_REGION}y${AWS_REGION}z","region":"${AWS_REGION}"}|json})) false));
  out ("ad6_bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"baseURL":"${AWS_REGIO} ${AWS_REGION} ${AWS_REGIONX}","region":"r"}|json})) false));
  out ("ad6_bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"baseURL":"${AWS_REGION","region":"r"}|json})) false));
  out ("ad6_bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"baseURL":"https://h/${AWS_REGION}","credentials":{"accessKeyId":"AK","secretAccessKey":"SK","region":"cred-r"}}|json})) true));
  out ("ad6_bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"baseURL":5,"endpoint":"https://ep/${AWS_REGION}","region":"r"}|json})) false));
  out ("ad6_bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"baseURL":"","endpoint":"https://ep","region":"r"}|json})) false));
  out ("ad6_bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"endpoint":"https://ep/${AWS_REGION}"}|json})) false));
  out ("ad6_bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"baseURL":"https://h","region":"\u00e9\u4e2d"}|json})) false));
  out ("ad6_bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"apiKey":"","bearerToken":"bt"}|json})) false));
  out ("ad6_bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"apiKey":"k","bearerToken":""}|json})) true));
  out ("ad6_bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"credentials":{"accessKeyId":"","secretAccessKey":"","sessionToken":"","region":""}}|json})) true));
  out ("ad6_bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"accessKeyId":"AK","secretAccessKey":"SK","credentials":{"accessKeyId":"CAK"}}|json})) false));
  out ("ad6_bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"accessKeyId":"AK","secretAccessKey":"SK","sessionToken":"ST","region":"top","credentials":{"region":"cred"}}|json})) true));
  out ("ad6_bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"credentialProvider":{"x":1},"custom":{"keep":1}}|json})) true));
  out ("ad6_bedrock_settings " ^ fields_str (bedrock_settings (decode_settings (parse {json|{"credentialProvider":{"x":1},"custom":{"keep":1}}|json})) false));
  out ("ad6_thinking " ^ opt_json (bedrock_thinking (Some {json|anthropic.claude|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"enabled","budgetTokens":0}}|json}))));
  out ("ad6_bedrock_request " ^ opt_json (bedrock_request (Some {json|anthropic.claude|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"enabled","budgetTokens":0}}|json}))));
  out ("ad6_thinking " ^ opt_json (bedrock_thinking (Some {json|anthropic.claude|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"enabled"}}|json}))));
  out ("ad6_bedrock_request " ^ opt_json (bedrock_request (Some {json|anthropic.claude|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"enabled"}}|json}))));
  out ("ad6_thinking " ^ opt_json (bedrock_thinking (Some {json|anthropic.claude|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"Enabled","budgetTokens":5}}|json}))));
  out ("ad6_bedrock_request " ^ opt_json (bedrock_request (Some {json|anthropic.claude|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"Enabled","budgetTokens":5}}|json}))));
  out ("ad6_thinking " ^ opt_json (bedrock_thinking (Some {json|xanthropic|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"enabled","budgetTokens":-3}}|json}))));
  out ("ad6_bedrock_request " ^ opt_json (bedrock_request (Some {json|xanthropic|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"enabled","budgetTokens":-3}}|json}))));
  out ("ad6_thinking " ^ opt_json (bedrock_thinking (Some {json|anthropic|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"adaptive","display":"","maxReasoningEffort":""}}|json}))));
  out ("ad6_bedrock_request " ^ opt_json (bedrock_request (Some {json|anthropic|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"adaptive","display":"","maxReasoningEffort":""}}|json}))));
  out ("ad6_thinking " ^ opt_json (bedrock_thinking (Some {json|openai.gpt-oss|json}) (decode_settings (parse {json|{"reasoningConfig":{"maxReasoningEffort":"low"},"additionalModelRequestFields":{"reasoning":{"effort":"old","x":1},"anthropic_beta":[1,"keep"]},"anthropicBeta":["b"]}|json}))));
  out ("ad6_bedrock_request " ^ opt_json (bedrock_request (Some {json|openai.gpt-oss|json}) (decode_settings (parse {json|{"reasoningConfig":{"maxReasoningEffort":"low"},"additionalModelRequestFields":{"reasoning":{"effort":"old","x":1},"anthropic_beta":[1,"keep"]},"anthropicBeta":["b"]}|json}))));
  out ("ad6_thinking " ^ opt_json (bedrock_thinking (Some {json|openai.gpt-5|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"enabled","maxReasoningEffort":"high","budgetTokens":9},"additionalModelRequestFields":{"reasoning":"notrecord"}}|json}))));
  out ("ad6_bedrock_request " ^ opt_json (bedrock_request (Some {json|openai.gpt-5|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"enabled","maxReasoningEffort":"high","budgetTokens":9},"additionalModelRequestFields":{"reasoning":"notrecord"}}|json}))));
  out ("ad6_thinking " ^ opt_json (bedrock_thinking (Some {json|meta.llama|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"adaptive","maxReasoningEffort":"high","budgetTokens":9}}|json}))));
  out ("ad6_bedrock_request " ^ opt_json (bedrock_request (Some {json|meta.llama|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"adaptive","maxReasoningEffort":"high","budgetTokens":9}}|json}))));
  out ("ad6_thinking " ^ opt_json (bedrock_thinking (Some {json|meta.llama|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"disabled","maxReasoningEffort":"high"}}|json}))));
  out ("ad6_bedrock_request " ^ opt_json (bedrock_request (Some {json|meta.llama|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"disabled","maxReasoningEffort":"high"}}|json}))));
  out ("ad6_thinking " ^ opt_json (bedrock_thinking None (decode_settings (parse {json|{"anthropicBeta":["b"],"serviceTier":"","additionalModelRequestFields":{"custom":1}}|json}))));
  out ("ad6_bedrock_request " ^ opt_json (bedrock_request None (decode_settings (parse {json|{"anthropicBeta":["b"],"serviceTier":"","additionalModelRequestFields":{"custom":1}}|json}))));
  out ("ad6_thinking " ^ opt_json (bedrock_thinking (Some {json||json}) (decode_settings (parse {json|{"reasoningConfig":{"maxReasoningEffort":"high"}}|json}))));
  out ("ad6_bedrock_request " ^ opt_json (bedrock_request (Some {json||json}) (decode_settings (parse {json|{"reasoningConfig":{"maxReasoningEffort":"high"}}|json}))));
  out ("ad6_thinking " ^ opt_json (bedrock_thinking (Some {json|openai.|json}) (decode_settings (parse {json|{"reasoningConfig":{"maxReasoningEffort":"high"}}|json}))));
  out ("ad6_bedrock_request " ^ opt_json (bedrock_request (Some {json|openai.|json}) (decode_settings (parse {json|{"reasoningConfig":{"maxReasoningEffort":"high"}}|json}))));
  out ("ad6_thinking " ^ opt_json (bedrock_thinking (Some {json|anthropic.openai.gpt-oss|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"adaptive","display":"d","maxReasoningEffort":"high"}}|json}))));
  out ("ad6_bedrock_request " ^ opt_json (bedrock_request (Some {json|anthropic.openai.gpt-oss|json}) (decode_settings (parse {json|{"reasoningConfig":{"type":"adaptive","display":"d","maxReasoningEffort":"high"}}|json}))));
  out ("ad6_openrouter " ^ opt_headers (openrouter_request (decode_settings (parse {json|{"appName":"","appUrl":"","api_keys":{"":""}}|json}))));
  out ("ad6_openrouter " ^ opt_headers (openrouter_request (decode_settings (parse {json|{"appName":5,"appUrl":null,"api_keys":{"a":1}}|json}))));
  out ("ad6_openrouter " ^ opt_headers (openrouter_request (decode_settings (parse {json|{"api_keys":{"b":"2","a":"1"},"headers":{"x-provider-api-keys":"override"}}|json}))));
  out ("ad6_openrouter " ^ opt_headers (openrouter_request (decode_settings (parse {json|{"api_keys":{"k":"\u00e9\ud83d\ude00\u0001"}}|json}))));
  out ("ad6_openrouter " ^ opt_headers (openrouter_request (decode_settings (parse {json|{"appName":"T","headers":{"http-referer":"h","HTTP-Referer":"H2"}}|json}))));
  out ("ad6_openrouter " ^ opt_headers (openrouter_request (decode_settings (parse {json|{"compatibility":{"deep":1},"apiKey":"k"}|json}))));
  let ov = options {json|@opencode/ai/providers/amazon-bedrock|json} (Some {json|anthropic.claude|json}) (decode_settings (parse {json|{"baseURL":"https://${AWS_REGION}.h/${AWS_REGION}","region":"r1","headers":{"A":"1"},"extraBody":{"x":1},"reasoningConfig":{"type":"enabled","budgetTokens":3},"serviceTier":"flex"}|json})) in out ("ad6_options settings=" ^ fields_str ov.overlay_settings ^ " headers=" ^ opt_headers ov.overlay_headers ^ " body=" ^ opt_json ov.overlay_body);
  let ov = options {json|@opencode/ai/providers/amazon-bedrock|json} None (decode_settings (parse {json|{"baseURL":"https://${AWS_REGION}.h","region":"r1","reasoningConfig":{"type":"enabled","budgetTokens":3},"extraBody":{"x":1}}|json})) in out ("ad6_options settings=" ^ fields_str ov.overlay_settings ^ " headers=" ^ opt_headers ov.overlay_headers ^ " body=" ^ opt_json ov.overlay_body);
  let ov = options {json|@opencode/ai/providers/amazon-bedrock/mantle/chat|json} (Some {json|openai.gpt-oss|json}) (decode_settings (parse {json|{"endpoint":"https://${AWS_REGION}","bearerToken":"bt","reasoningConfig":{"maxReasoningEffort":"low"}}|json})) in out ("ad6_options settings=" ^ fields_str ov.overlay_settings ^ " headers=" ^ opt_headers ov.overlay_headers ^ " body=" ^ opt_json ov.overlay_body);
  let ov = options {json|@opencode/ai/providers/openrouter|json} (Some {json|m|json}) (decode_settings (parse {json|{"appName":"T","api_keys":{},"headers":{},"extraBody":null,"compatibility":false}|json})) in out ("ad6_options settings=" ^ fields_str ov.overlay_settings ^ " headers=" ^ opt_headers ov.overlay_headers ^ " body=" ^ opt_json ov.overlay_body);
  let ov = options {json|@opencode/ai/providers/openrouter|json} None (decode_settings (parse {json|{"headers":{"A":"1"},"extraBody":{"y":2},"useCompletionUrls":true}|json})) in out ("ad6_options settings=" ^ fields_str ov.overlay_settings ^ " headers=" ^ opt_headers ov.overlay_headers ^ " body=" ^ opt_json ov.overlay_body);
  let ov = options {json|@opencode/ai/providers/azure/chat|json} None (decode_settings (parse {json|{"useCompletionUrls":true,"headers":{"A":"1"},"extraBody":{"z":3},"appName":"drop?"}|json})) in out ("ad6_options settings=" ^ fields_str ov.overlay_settings ^ " headers=" ^ opt_headers ov.overlay_headers ^ " body=" ^ opt_json ov.overlay_body);
  let ov = options {json|@opencode/ai/providers/openai-compatible|json} (Some {json|m|json}) (decode_settings (parse {json|{"provider":"preset","headers":{},"extraBody":{}}|json})) in out ("ad6_options settings=" ^ fields_str ov.overlay_settings ^ " headers=" ^ opt_headers ov.overlay_headers ^ " body=" ^ opt_json ov.overlay_body);
  out ("ad6_rewrite " ^ target_str (rewrite (spec_target (parse {json|{"settings":{"baseURL":"https://${AWS_REGION}.h","region":"r","credentials":{"accessKeyId":"AK","secretAccessKey":"SK"}},"variants":[{"id":"v1","settings":{"bearerToken":"bt","endpoint":"https://${AWS_REGION}"},"headers":{"A":"1"},"body":{"x":1}},{"id":"v2"}]}|json})) { context = spec_context (parse {json|{"provider_id":"amazon-bedrock","model_id":"anthropic.claude"}|json}); specifier = Some {json|@ai-sdk/amazon-bedrock|json}; builtins = strs_of_json {json|[]|json} }));
  out ("ad6_rewrite " ^ target_str (rewrite (spec_target (parse {json|{"settings":{"appName":"T","api_keys":{"p":"k"},"headers":{"X-OpenRouter-Title":"own"}},"headers":{"x-openrouter-title":"target"}}|json})) { context = spec_context (parse {json|{"provider_id":"openrouter"}|json}); specifier = Some {json|@openrouter/ai-sdk-provider|json}; builtins = strs_of_json {json|[]|json} }));
  out ("ad6_native_options " ^ fields_str (native_options (fields_of (parse {json|{"logprobs":0,"topLogprobs":0}|json})) (strs_of_json {json|["topLogprobs"]|json})));
  out ("ad6_native_options " ^ fields_str (native_options (fields_of (parse {json|{"logprobs":-1,"disableParallelToolUse":false}|json})) (strs_of_json {json|["topLogprobs","parallelToolCalls"]|json})));
  out ("ad6_native_options " ^ fields_str (native_options (fields_of (parse {json|{"thinkingConfig":{"thinkingLevel":null,"includeThoughts":"yes"}}|json})) (strs_of_json {json|["thinkingConfig","thinkingLevel","thinkingSummaries"]|json})));
  out ("ad6_native_options " ^ fields_str (native_options (fields_of (parse {json|{"thinkingConfig":{}}|json})) (strs_of_json {json|["thinkingConfig","thinkingLevel","thinkingSummaries"]|json})));
  out ("ad6_native_options " ^ fields_str (native_options (fields_of (parse {json|{"reasoningFormat":"Parsed","effort":null}|json})) (strs_of_json {json|["includeReasoning","effort"]|json})));
  out ("ad6_native_options " ^ fields_str (native_options (fields_of (parse {json|{"custom":1,"custom2":2}|json})) (strs_of_json {json|["custom"]|json})));
  out "done"
