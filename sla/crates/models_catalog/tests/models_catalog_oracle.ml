(* Differential oracle for the models_catalog crate. Drives the
   real lib/models_catalog.ml with real json / variant /
   aisdk_native / provider_packages / provider_env / model_ref /
   config; Service is the verbatim sha1_hex stub (the only
   Service surface models_catalog uses). Mirrored line for line
   by models_catalog_harness.sla. Fixed today, fixed getenv
   assoc, cache files in a fresh temp dir. *)

open Models_catalog

let today = "2026-06-15"

let out label value = Printf.printf "%s [%s]\n" label value
let out_int label value = Printf.printf "%s %d\n" label value
let out_bool label value = Printf.printf "%s %b\n" label value

let opt_str = function None -> "none" | Some s -> "some:" ^ s
let opt_bool = function
  | None -> "none"
  | Some b -> "some:" ^ string_of_bool b
let opt_int = function None -> "none" | Some i -> "some:" ^ string_of_int i
let bits f = Printf.sprintf "%016Lx" (Int64.bits_of_float f)
let opt_bits = function None -> "none" | Some f -> "some:" ^ bits f
let strs xs = String.concat "," xs
let json_text j = Json.to_string j
let opt_json = function None -> "none" | Some j -> "some:" ^ json_text j
let headers_text = function
  | None -> "none"
  | Some hs ->
      "some:"
      ^ String.concat ","
          (List.map (fun (k, v) -> k ^ "=" ^ v) hs)
let costs_text costs =
  json_text (Json.Array (List.map cost_to_json costs))
let variants_text variants =
  json_text (Json.Array (List.map variant_to_json variants))
let catalog_text catalog = json_text (catalog_to_json catalog)
let model_text model = json_text (model_to_json model)
let opt_model = function
  | None -> "none"
  | Some m -> "some:" ^ model_text m
let promotion_text = function
  | None -> "none"
  | Some (factor, until) -> "some:" ^ bits factor ^ "@" ^ until
let date_cost_text = function
  | None -> "none"
  | Some dc -> "some:" ^ json_text (date_cost_to_json dc)

let parse_exn text =
  match Json.parse text with
  | Ok value -> value
  | Error e -> failwith ("parse: " ^ Json.error_to_string e)

let () =
  (* constants *)
  out "default_source" default_source;
  out "model_types" (strs model_types);
  out "catalog_path" catalog_path;
  out_int "cache_ttl_ms" cache_ttl_ms;
  out "cache_key.default" (cache_key default_source);
  out "cache_key.other" (cache_key "https://example.com");
  out "cache_key.empty" (cache_key "");
  out "cache_key.long"
    (cache_key (String.make 200 'x'));
  out "cache_meta_key.default" (cache_meta_key default_source);
  out "cache_meta_key.other" (cache_meta_key "https://example.com");
  (* empties / supports_text *)
  out "empty_provider" (json_text (provider_to_json (empty_provider "p1")));
  out "empty_model" (model_text (empty_model "p1" "m1"));
  let m = empty_model "p" "m" in
  out_bool "supports_text.default" (supports_text m);
  out_bool "supports_text.empty"
    (supports_text
       { m with
         capabilities =
           { m.capabilities with input = []; output = [] } });
  out_bool "supports_text.textual"
    (supports_text
       { m with
         capabilities =
           { m.capabilities with
             input = [ "textual" ]; output = [ "text" ] } });
  out_bool "supports_text.image"
    (supports_text
       { m with
         capabilities =
           { m.capabilities with input = [ "image" ] } });
  out_bool "supports_text.short"
    (supports_text
       { m with
         capabilities =
           { m.capabilities with output = [ "tex" ] } });
  (* field helpers *)
  let doc =
    parse_exn
      {|{"s":"x","b":true,"n":1.5,"i":42,"arr":["a","b"],"mixed":["a",1],"obj":{"k":"v"},"dup":1,"dup":2}|}
  in
  out "field.s" (opt_json (field "s" doc));
  out "field.missing" (opt_json (field "zz" doc));
  out "field.dup" (opt_json (field "dup" doc));
  out "field.nonobj" (opt_json (field "s" (Json.Array [])));
  out "field_string" (opt_str (field_string "s" doc));
  out "field_string.wrong" (opt_str (field_string "n" doc));
  out "field_bool" (opt_bool (field_bool "b" doc));
  out "field_bool.wrong" (opt_bool (field_bool "s" doc));
  out "field_float" (opt_bits (field_float "n" doc));
  out "field_float.int" (opt_bits (field_float "i" doc));
  out "field_int" (opt_int (field_int "i" doc));
  out "field_int.float" (opt_int (field_int "n" doc));
  out "field_string_list"
    (match field_string_list "arr" doc with
     | None -> "none"
     | Some xs -> "some:" ^ strs xs);
  out "field_string_list.mixed"
    (match field_string_list "mixed" doc with
     | None -> "none"
     | Some xs -> "some:" ^ strs xs);
  out "field_string_list.nonarr"
    (match field_string_list "s" doc with
     | None -> "none"
     | Some xs -> "some:" ^ strs xs);
  out "headers_of_json"
    (headers_text
       (headers_of_json (parse_exn {|{"A":"1","B":2,"C":"3"}|})));
  out "headers_of_json.nonobj"
    (headers_text (headers_of_json (Json.Array [])));
  (* json_number *)
  List.iter
    (fun (label, value) ->
      out ("json_number." ^ label) (json_text (json_number value)))
    [ ("zero", 0.); ("negzero", -0.); ("one", 1.); ("neg", -42.);
      ("frac", 1.5); ("price", 0.000003); ("big", 123456789.123);
      ("2^53", 9007199254740992.); ("small", 1e-7); ("exp", 1.25e21);
      ("inf", infinity); ("neginf", neg_infinity); ("nan", nan);
      ("released", 1700000000000.); ("third", 1. /. 3.) ];
  (* merge_json / overlay / prompt-cache compatibility *)
  out "merge_json"
    (json_text
       (merge_json (parse_exn {|{"a":{"x":1,"y":2},"b":1}|})
          (parse_exn {|{"a":{"y":3,"z":4},"c":2}|})));
  out "merge_json.scalar"
    (json_text (merge_json (parse_exn {|{"a":1}|}) (Json.Number "5")));
  out "merge_overlay.none_left"
    (opt_json (merge_overlay None (Some (Json.Number "1"))));
  out "merge_overlay.none_right"
    (opt_json (merge_overlay (Some (Json.Number "1")) None));
  out "merge_overlay.both_none" (opt_json (merge_overlay None None));
  let compat =
    Some
      (parse_exn
         {|{"supportsPromptCacheKey":true,"reasoningField":"reasoning_content","maxTokensField":"max_tokens","mediaInput":"assets","other":1}|})
  in
  let with_compat =
    with_prompt_cache_compatibility
      (Some (parse_exn {|{"apiKey":"k","x":1}|})) compat
  in
  out "with_prompt_cache" (opt_json with_compat);
  out "prompt_cache_compatibility"
    (opt_bool (prompt_cache_compatibility with_compat));
  out "prompt_cache_compatibility.none"
    (opt_bool (prompt_cache_compatibility None));
  out "without_prompt_cache"
    (opt_json (without_prompt_cache_compatibility with_compat));
  out "without_prompt_cache.only"
    (opt_json
       (without_prompt_cache_compatibility
          (Some (parse_exn {|{"supportsPromptCacheKey":false}|}))));
  out "without_prompt_cache.scalar"
    (opt_json (without_prompt_cache_compatibility (Some (Json.Number "3"))));
  out "order_settings"
    (opt_json
       (order_settings (Some (parse_exn {|{"x":1,"apiKey":"k","y":2}|}))));
  out "order_settings.none" (opt_json (order_settings None));
  out "merge_headers"
    (headers_text
       (merge_headers
          (Some [ ("X-A", "1"); ("x-b", "2"); ("X-A", "dup") ])
          (Some [ ("x-a", "9"); ("X-C", "3") ])));
  out "merge_headers.none_left"
    (headers_text (merge_headers None (Some [ ("A", "1") ])));
  out "merge_headers.none_right"
    (headers_text (merge_headers (Some [ ("A", "1") ]) None));
  (* modality / released *)
  List.iter
    (fun value -> out ("modality." ^ value) (modality value))
    [ "application/pdf"; "text/plain"; "image/png"; "audio/wav";
      "video/mp4"; "application/json"; "text"; "" ];
  out "modalities"
    (strs
       (modalities
          [ "text/plain"; "image/png"; "text/html";
            "application/pdf"; "audio/wav" ]));
  List.iter
    (fun date -> out ("released_ms." ^ date) (bits (released_ms date)))
    [ "1970-01-01"; "2024-02-29"; "1969-12-31"; "2026-06-15";
      "not-a-date"; "2026-13-40"; "2026/01/01"; "0001-01-01" ];
  out "zero_cost" (costs_text [ zero_cost ]);
  (* cache_write_price / decode_cost *)
  let cwp label text =
    out ("cache_write_price." ^ label)
      (opt_bits (cache_write_price (parse_exn text)))
  in
  cwp "number" {|{"write":1.5}|};
  cwp "object" {|{"write":{"5m":2.5,"1h":3.5}}|};
  cwp "explicit" {|{"explicit":{"write":4.5}}|};
  cwp "explicit_obj" {|{"explicit":{"write":{"5m":6.5}}}|};
  cwp "none" {|{}|};
  cwp "string" {|{"write":"x"}|};
  let dcost label text =
    out ("decode_cost." ^ label)
      (costs_text (decode_cost (Some (parse_exn text))))
  in
  dcost "basic"
    {|{"text":{"input":{"price":3,"cache":{"read":0.3,"write":3.75}},"output":{"price":15}}}|};
  dcost "tiers"
    {|{"text":{"input":{"price":3,"cache":{"read":0.3},"overrides":[{"when":{"context":{"gt":200000}},"price":6,"cache":{"read":0.6}},{"when":{"service_tier":{"equals":"priority"}},"price":9},{"when":{"context":{"gte":100000}},"price":4}]},"output":{"price":15,"overrides":[{"when":{"context":{"gt":200000}},"price":30}]}}}|};
  dcost "unit_token"
    {|{"text":{"input":{"price":1,"unit":"token"},"output":{"price":2,"unit":"token"}}}|};
  dcost "unit_other"
    {|{"text":{"input":{"price":1,"unit":"request"},"output":{"price":2}}}|};
  dcost "missing_price" {|{"text":{"input":{},"output":{"price":2}}}|};
  dcost "empty" {|{}|};
  out "decode_cost.none" (costs_text (decode_cost None));
  (* utc day / dates *)
  List.iter
    (fun (label, ms) -> out ("utc_day_of_ms." ^ label) (utc_day_of_ms ms))
    [ ("epoch", 0.); ("day1", 86400000.); ("before", -1.);
      ("2026", 1781481600000.); ("leap", 1709164800000.);
      ("frac", 86399999.) ];
  let range lt lte gt gte = { lt; lte; gt; gte } in
  out_bool "matches_date.lt"
    (matches_date (range (Some "2026-07-01") None None None) today);
  out_bool "matches_date.lt_eq"
    (matches_date (range (Some today) None None None) today);
  out_bool "matches_date.lte_eq"
    (matches_date (range None (Some today) None None) today);
  out_bool "matches_date.gt"
    (matches_date (range None None (Some "2026-06-01") None) today);
  out_bool "matches_date.gte_eq"
    (matches_date (range None None None (Some today)) today);
  out_bool "matches_date.empty"
    (matches_date (range None None None None) today);
  List.iter
    (fun date -> out ("next_day." ^ date) (opt_str (next_day date)))
    [ "2026-06-15"; "2026-12-31"; "2024-02-28"; "1970-01-01";
      "bogus"; "9999-12-31" ];
  let drj label text =
    out ("date_range_of_json." ^ label)
      (match date_range_of_json (parse_exn text) with
       | None -> "none"
       | Some d -> "some:" ^ json_text (date_range_to_json d))
  in
  drj "full" {|{"lt":"2026-07-01","gte":"2026-01-01"}|};
  drj "empty" {|{}|};
  drj "wrong_type" {|{"lt":5}|};
  drj "nonobj" {|[]|};
  out "date_range_to_json"
    (json_text
       (date_range_to_json
          (range (Some "a") (Some "b") (Some "c") (Some "d"))));
  (* factors *)
  let factor label text path =
    out ("factor_at." ^ label)
      (bits (factor_at (parse_exn text) path))
  in
  factor "number" "0.5" [ "text"; "input"; "price" ];
  factor "object" {|{"text":{"input":{"price":0.25}}}|}
    [ "text"; "input"; "price" ];
  factor "missing" {|{"text":{}}|} [ "text"; "input"; "price" ];
  factor "ttl_first" {|{"text":{"input":{"cache":{"write":{"5m":2,"1h":3}}}}}|}
    [ "text"; "input"; "cache"; "write" ];
  factor "scalar" {|"x"|} [ "text" ];
  factor "bad_number" {|{"text":"x"}|} [ "text" ];
  List.iter
    (fun (label, text) ->
      out_bool ("valid_factor." ^ label)
        (valid_factor (parse_exn text)))
    [ ("number", "0.5"); ("object", {|{"a":{"b":2}}|});
      ("string", {|"x"|}); ("mixed", {|{"a":"x"}|});
      ("empty_obj", {|{}|}) ];
  let base_costs =
    [ { tier_size = None; input = 3.; output = 15.;
        cache_read = 0.3; cache_write = 3.75 };
      { tier_size = Some 200000; input = 6.; output = 30.;
        cache_read = 0.6; cache_write = 7.5 } ]
  in
  out "scale_mode_cost.number"
    (costs_text (scale_mode_cost base_costs (Json.Number "0.5")));
  out "scale_mode_cost.object"
    (costs_text
       (scale_mode_cost base_costs
          (parse_exn {|{"text":{"input":{"price":0.1}}}|})));
  out "scale_mode_cost.empty"
    (costs_text (scale_mode_cost [] (Json.Number "0.5")));
  (* promotions *)
  let case date input promotion =
    { date;
      case_cost =
        [ { tier_size = None; input; output = input *. 2.;
            cache_read = 0.; cache_write = 0. } ];
      case_promotion = promotion }
  in
  let promo_cases =
    [ case (Some (range (Some "2026-07-01") None None None)) 1.5 None;
      case None 3. None ]
  in
  out "with_promotions"
    (json_text
       (Json.Array
          (List.map date_case_to_json (with_promotions promo_cases))));
  let promo_cases_lte =
    [ case (Some (range None (Some "2026-06-30") None None)) 1. None;
      case (Some (range (Some "2026-08-01") None None None)) 4. None;
      case None 2. None ]
  in
  out "with_promotions.lte"
    (json_text
       (Json.Array
          (List.map date_case_to_json
             (with_promotions promo_cases_lte))));
  out "with_promotions.no_gain"
    (json_text
       (Json.Array
          (List.map date_case_to_json
             (with_promotions
                [ case (Some (range (Some "2026-07-01") None None None))
                    5. None;
                  case None 3. None ]))));
  let mult label text =
    out ("multipliers_of_cost." ^ label)
      (String.concat ";"
         (List.map
            (fun (m : multiplier) ->
              String.concat ","
                (List.map fst m.when_)
              ^ "=" ^ json_text m.factor)
            (multipliers_of_cost (Some (parse_exn text)))))
  in
  mult "dated"
    {|{"multipliers":[{"when":{"date":{"lt":"2026-07-01"}},"factor":0.5},{"when":{"service_tier":{"equals":"priority"}},"factor":2},{"when":{"date":{}},"factor":"bad"}]}|};
  mult "none" {|{}|};
  out "multipliers_of_cost.null"
    (string_of_int (List.length (multipliers_of_cost None)));
  let dated_cost =
    Some
      (parse_exn
         {|{"text":{"input":{"price":3},"output":{"price":15}},"multipliers":[{"when":{"date":{"lt":"2026-07-01"}},"factor":0.5}]}|})
  in
  let bp label collect today' source =
    let promotion, date_cost =
      base_promotion ~collect ~today:today' ~provider_id:"prov"
        ~model_id:"mod" ~source_cost:source base_costs
    in
    out ("base_promotion." ^ label)
      (promotion_text promotion ^ " " ^ date_cost_text date_cost)
  in
  bp "runtime" false today dated_cost;
  bp "collect" true today dated_cost;
  bp "after" false "2026-08-01" dated_cost;
  bp "none" false today None;
  (* tier prices / mode cost *)
  let tier_source =
    Some
      (parse_exn
         {|{"text":{"input":{"price":3,"overrides":[{"when":{"service_tier":{"equals":"priority"}},"price":6,"cache":{"read":0.6,"write":7}},{"when":{"service_tier":{"equals":"priority"},"context":{"gt":200000}},"price":12}]},"output":{"price":15,"overrides":[{"when":{"service_tier":{"equals":"priority"}},"price":30},{"when":{"service_tier":{"equals":"priority"},"context":{"gt":200000}},"price":60}]}}}|})
  in
  out "tier_prices.base"
    (costs_text [ tier_prices ~source_cost:tier_source
                    (List.hd base_costs) "priority" ]);
  out "tier_prices.tier"
    (costs_text [ tier_prices ~source_cost:tier_source
                    (List.nth base_costs 1) "priority" ]);
  out "tier_prices.other"
    (costs_text [ tier_prices ~source_cost:tier_source
                    (List.hd base_costs) "flex" ]);
  out "tier_prices.none"
    (costs_text [ tier_prices ~source_cost:None (List.hd base_costs)
                    "priority" ]);
  let mc label collect source name service_tier mode_json =
    let cost, promotion, date_cost =
      mode_cost ~collect ~today ~provider_id:"prov" ~model_id:"mod"
        ~source_cost:source ~base:base_costs ~name ~service_tier
        ~mode_cost_json:mode_json
    in
    out ("mode_cost." ^ label)
      (costs_text cost ^ " " ^ promotion_text promotion ^ " "
       ^ date_cost_text date_cost)
  in
  mc "own" false None "fast" None
    (Some
       (parse_exn
          {|{"text":{"input":{"price":1},"output":{"price":2}}}|}));
  mc "tier_multiplier" false
    (Some
       (parse_exn
          {|{"multipliers":[{"when":{"service_tier":{"equals":"priority"}},"factor":2}]}|}))
    "priority" None None;
  mc "dated_collect" true
    (Some
       (parse_exn
          {|{"multipliers":[{"when":{"service_tier":{"equals":"priority"},"date":{"lt":"2026-07-01"}},"factor":0.5}]}|}))
    "priority" None None;
  mc "dated_runtime" false
    (Some
       (parse_exn
          {|{"multipliers":[{"when":{"service_tier":{"equals":"priority"},"date":{"lt":"2026-07-01"}},"factor":0.5}]}|}))
    "priority" None None;
  mc "tier_prices_fallback" false tier_source "priority" None None;
  mc "service_tier_name" false tier_source "fast"
    (Some "priority") None;
  mc "no_match" false
    (Some
       (parse_exn
          {|{"multipliers":[{"when":{"service_tier":{"equals":"other"}},"factor":2}]}|}))
    "priority" None None;
  (* bundled tool updates: full tables *)
  let anthropic_models =
    [ "claude-fable-5"; "claude-fable-5-1"; "claude-fable-5-2";
      "claude-haiku-5-5"; "claude-opus-4-8"; "claude-opus-5";
      "claude-opus-5-5"; "claude-sonnet-5-5" ]
  in
  let openai_models =
    [ "gpt-5.6"; "gpt-5.6-cyber"; "gpt-5.6-luna"; "gpt-5.6-sol";
      "gpt-5.6-terra"; "gpt-6-astra"; "gpt-6-astra-healthcare";
      "gpt-6-cyber"; "gpt-6-luna"; "gpt-6-sol"; "gpt-6.1-sol";
      "gpt-6.1-sol-healthcare"; "gpt-6.1-terra"; "gpt-6.2-astra";
      "gpt-6.2-astra-healthcare"; "gpt-6.2-sol";
      "gpt-6.2-sol-healthcare"; "gpt-6.3-astra";
      "gpt-6.3-astra-healthcare"; "gpt-daybreak-blue-latest";
      "gpt-daybreak-red-latest" ]
  in
  let opencode_models =
    [ "gpt-5.6-luna"; "gpt-5.6-sol"; "gpt-5.6-terra"; "gpt-6-astra";
      "gpt-6-luna"; "gpt-6-sol"; "gpt-6.1-sol"; "gpt-6.2-astra";
      "gpt-6.2-sol"; "gpt-6.3-astra"; "gemini-4-argon";
      "gemini-4-carbon"; "gemini-4-hydrogen"; "gemini-4-neon" ]
  in
  List.iter
    (fun id ->
      out ("bundled.anthropic." ^ id)
        (strs (bundled_tool_updates "anthropic" id)))
    (anthropic_models @ [ "claude-other" ]);
  List.iter
    (fun id ->
      out ("bundled.openai." ^ id)
        (strs (bundled_tool_updates "openai" id)))
    (openai_models @ [ "gpt-other" ]);
  List.iter
    (fun id ->
      out ("bundled.opencode." ^ id)
        (strs (bundled_tool_updates "opencode" id)))
    (anthropic_models @ opencode_models @ [ "kimi-k3"; "other" ]);
  out "bundled.other" (strs (bundled_tool_updates "google" "gpt-5.6"));
  out "known_freeform"
    (strs (known_freeform_formats [ "text"; "bogus"; "lark"; "regex" ]));
  out_bool "ends_with.yes" (ends_with "/speech" "pkg/speech");
  out_bool "ends_with.no" (ends_with "/speech" "pkg/chat");
  out_bool "ends_with.long" (ends_with "longer" "short");
    (* route *)
  let route label provider_id model_id type_ recommended text =
    out ("route." ^ label)
      (match
         decode_route ~provider_id ~model_id ~type_ ~recommended
           (parse_exn text)
       with
       | None -> "none"
       | Some r ->
           "some:package=" ^ opt_str r.package ^ " base_url="
           ^ opt_str r.base_url ^ " effort=" ^ opt_bool r.effort_updates
           ^ " system=" ^ opt_bool r.system_updates ^ " freeform="
           ^ (match r.freeform with
              | None -> "none"
              | Some xs -> "some:" ^ strs xs)
           ^ " compat=" ^ opt_json r.compatibility)
  in
  route "opencodeai" "anthropic" "claude-x" "chat" None
    {|{"api":{"messages":{"sdk":{"opencodeai":"@opencode/ai/providers/anthropic"},"base_url":"https://api.example.com","capabilities":{"effort_updates":true,"system_updates":true,"tools":{"freeform":["text","bogus","lark"]}},"compatibility":{"reasoning_field":"reasoning_content","max_tokens_field":"max_completion_tokens","media_input":"state"}}}}|};
  route "unknown_opencodeai" "p" "m" "chat" None
    {|{"api":{"chat-completions":{"sdk":{"opencodeai":"@opencode/ai/providers/not-real-xyz"}}}}|};
  route "aisdk_native" "openai" "gpt-x" "chat" None
    {|{"api":{"responses":{"sdk":{"aisdk":"@ai-sdk/openai"}}}}|};
  route "aisdk_unknown" "p" "m" "chat" None
    {|{"api":{"chat-completions":{"sdk":{"aisdk":"some-sdk"}}}}|};
  route "aisdk_prefixed" "p" "m" "chat" None
    {|{"api":{"chat-completions":{"sdk":{"aisdk":"aisdk:some-sdk"}}}}|};
  route "realtime" "p" "m" "realtime" None
    {|{"api":{"live":{"base_url":"wss://x"},"chat-completions":{"sdk":{"aisdk":"s"}}}}|};
  route "realtime_empty" "p" "m" "realtime" None {|{"api":{}}|};
  route "speech" "p" "m" "speech" None
    {|{"api":{"speech":{"sdk":{"opencodeai":"@opencode/ai/providers/openai/speech"}}}}|};
  route "image" "p" "m" "image" None
    {|{"api":{"images":{"sdk":{"opencodeai":"@opencode/ai/providers/openai/images"}}}}|};
  route "recommended" "p" "m" "chat" (Some "responses")
    {|{"api":{"chat-completions":{"sdk":{"aisdk":"a"}},"responses":{"sdk":{"aisdk":"b"}}}}|};
  route "recommended_vertex" "google-vertex" "m" "chat"
    (Some "responses")
    {|{"api":{"chat-completions":{"sdk":{"aisdk":"a"}},"responses":{"sdk":{"aisdk":"b"}}}}|};
  route "no_api" "p" "m" "chat" None {|{}|};
  route "empty_base_url" "p" "m" "chat" None
    {|{"api":{"chat-completions":{"sdk":{"aisdk":"a"},"base_url":""}}}|};
  route "compat_filtered" "p" "m" "chat" None
    {|{"api":{"chat-completions":{"sdk":{"aisdk":"a"},"compatibility":{"max_tokens_field":"bogus","media_input":"bogus"}}}}|};
  (* source decode: rich catalog *)
  let catalog_json =
    {|{
  "anthropic": {
    "id": "anthropic", "name": "Anthropic", "env": ["ANTHROPIC_API_KEY"],
    "models": {
      "claude-opus-4-8": {
        "id": "claude-opus-4-8", "type": "chat", "name": "Claude Opus",
        "family": "claude-opus", "release_date": "2026-01-15",
        "modalities": {"input": ["text/plain", "image/png", "application/pdf"], "output": ["text/plain"]},
        "capabilities": {"tools": {"supported": true, "async": true}, "reasoning": {"supported": true, "toggle": true, "effort": ["low", "default", "high"]}, "temperature": true},
        "api": {"messages": {"sdk": {"opencodeai": "@opencode/ai/providers/anthropic"}, "base_url": "https://api.anthropic.com", "capabilities": {"effort_updates": true}}},
        "cost": {"text": {"input": {"price": 5, "cache": {"read": 0.5, "write": {"5m": 6.25}}}, "output": {"price": 25}}, "multipliers": [{"when": {"date": {"lt": "2026-07-01"}}, "factor": 0.5}]},
        "limit": {"context": 1000000, "input": 900000, "output": 128000},
        "status": "beta",
        "experimental": {"speed": {"base": "claude-opus-4-8", "id": "fast", "faster": true}}
      },
      "claude-haiku-5-5": {
        "id": "claude-haiku-5-5", "type": "chat", "name": "Haiku",
        "release_date": "2025-10-01",
        "modalities": {"input": ["text"], "output": ["text"]},
        "capabilities": {"tools": {"supported": false}, "reasoning": {"supported": false}},
        "api": {"messages": {"sdk": {"opencodeai": "@opencode/ai/providers/anthropic"}, "base_url": "https://api.anthropic.com"}},
        "limit": {"context": 200000, "output": 64000}
      },
      "broken": {"id": "broken"}
    }
  },
  "openai": {
    "id": "openai", "name": "OpenAI", "env": ["OPENAI_API_KEY"],
    "models": {
      "gpt-6-sol": {
        "id": "gpt-6-sol", "type": "chat", "name": "GPT",
        "release_date": "2026-03-01",
        "modalities": {"input": ["text", "image"], "output": ["text"]},
        "capabilities": {"tools": {"supported": true}, "reasoning": {"supported": true, "effort": ["none", "low", "high"]}},
        "recommended_api": "responses",
        "api": {"chat-completions": {"sdk": {"aisdk": "@ai-sdk/openai"}}, "responses": {"sdk": {"aisdk": "@ai-sdk/openai"}}},
        "cost": {"text": {"input": {"price": 2}, "output": {"price": 8}}},
        "limit": {"context": 400000, "output": 128000}
      }
    }
  },
  "custom-compat": {
    "id": "custom-compat", "name": "Compat", "env": [],
    "models": {
      "m1": {
        "id": "m1", "type": "chat", "name": "M1",
        "release_date": "2024-01-01",
        "modalities": {"input": ["text"], "output": ["text"]},
        "capabilities": {"tools": {"supported": true}, "reasoning": {"supported": true}},
        "api": {"chat-completions": {"sdk": {"opencodeai": "@opencode/ai/providers/openai-compatible"}, "base_url": "https://compat.example.com/v1"}},
        "limit": {"context": 128000, "output": 16000}
      },
      "img1": {
        "id": "img1", "type": "image", "name": "Img",
        "release_date": "2024-06-01",
        "modalities": {"input": ["text"], "output": ["image"]},
        "capabilities": {"tools": {"supported": false}, "reasoning": {"supported": false}},
        "api": {"images": {"sdk": {"opencodeai": "@opencode/ai/providers/openai/images"}}},
        "limit": {"context": 0, "output": 0}
      }
    }
  },
  "openai-codex": {
    "id": "openai-codex", "name": "Codex", "env": [],
    "models": {"x": {"id": "x", "type": "chat", "name": "X", "release_date": "2024-01-01", "modalities": {"input": ["text"], "output": ["text"]}, "capabilities": {"tools": {"supported": true}, "reasoning": {"supported": false}}, "api": {"responses": {"sdk": {"aisdk": "a"}}}}}
  },
  "empty-provider": {"id": "empty-provider", "name": "Empty", "env": [], "models": {}}
}|}
  in
  let catalog_value = parse_exn catalog_json in
  let decoded = decode_catalog ~today catalog_value in
  out "decode_catalog" (catalog_text decoded);
  let compiled_catalog, compiled_costs =
    decode_catalog_for_compile ~today catalog_value
  in
  out "decode_catalog_for_compile.catalog"
    (catalog_text compiled_catalog);
  out "decode_catalog_for_compile.costs"
    (json_text (date_costs_to_json compiled_costs));
  out "decode_catalog.nonobj"
    (catalog_text (decode_catalog ~today (Json.Array [])));
  (* v1 *)
  let v1_json =
    {|{"id":"legacy","name":"Legacy","env":["LEGACY_KEY"],"npm":"@ai-sdk/openai-compatible","api":"https://legacy.example.com/v1","models":{"lm1":{"id":"lm1","name":"Legacy M","release_date":"2023-05-01","family":"legacy-fam","tool_call":true,"reasoning":true,"temperature":false,"modalities":{"input":["text","image"],"output":["text"]},"cost":{"input":1,"output":2,"cache_read":0.1,"cache_write":0.2},"limit":{"context":64000,"output":8000},"status":"alpha"},"lm2":{"id":"lm2","name":"Legacy 2","release_date":"2023-06-01","provider":{"npm":"@ai-sdk/anthropic","api":"https://alt.example.com"}}}}|}
  in
  out_bool "is_v1_provider" (is_v1_provider (parse_exn v1_json));
  out_bool "is_v1_provider.no"
    (is_v1_provider (parse_exn {|{"id":"x"}|}));
  out "convert_v1_provider"
    (opt_json (convert_v1_provider (parse_exn v1_json)));
  out "convert_v1_provider.invalid"
    (opt_json (convert_v1_provider (parse_exn {|{"id":"x"}|})));
  let v1_catalog =
    Json.Object [ ("legacy", parse_exn v1_json) ]
  in
  out "decode_catalog.v1"
    (catalog_text (decode_catalog ~today v1_catalog));
  (* text decode *)
  let text_result label collect text =
    match decode_catalog_text_collect ~today ~collect text with
    | Ok (catalog, costs, count) ->
        out ("decode_text." ^ label)
          ("ok count=" ^ string_of_int count ^ " catalog="
           ^ catalog_text catalog ^ " costs="
           ^ json_text (date_costs_to_json costs))
    | Error e ->
        out ("decode_text." ^ label)
          ("error " ^ Json.error_to_string e ^ " off="
           ^ string_of_int e.offset)
  in
  text_result "sharded" false catalog_json;
  text_result "sharded_collect" true catalog_json;
  text_result "comments" false
    {|{ // comment
       "p": {"id":"p","name":"P","env":[],"models":{"m":{"id":"m","type":"chat","name":"M","release_date":"2024-01-01","modalities":{"input":["text"],"output":["text"]},"capabilities":{"tools":{"supported":true},"reasoning":{"supported":false}},"api":{"chat-completions":{"sdk":{"aisdk":"a"}}},}}},}|};
  text_result "nonobj" false {|[]|};
  text_result "scalar" false {|42|};
  text_result "error" false {|{"p": }|};
  text_result "trailing" false {|{} extra|};
  text_result "empty" false {||};
  text_result "v1_sharded" false
    ("{\"legacy\":" ^ v1_json ^ "}");
  (match decode_catalog_text {|{}|} with
   | Ok catalog -> out "decode_catalog_text" (catalog_text catalog)
   | Error e -> out "decode_catalog_text" ("error " ^ e.message));
  (match decode_catalog_text "{bad" with
   | Ok _ -> out "decode_catalog_text.error" "ok"
   | Error e ->
       out "decode_catalog_text.error"
         (Json.error_to_string e));
  (* scan_spans *)
  let spans label kind text =
    out ("scan_spans." ^ label)
      (match scan_spans text ~kind with
       | None -> "none"
       | Some spans ->
           String.concat ","
             (List.map
                (fun (a, b) ->
                  string_of_int a ^ "-" ^ string_of_int b)
                spans))
  in
  spans "object" `Object {|{"a":1,"b":[1,{"c":"x\"y"}],"d":null}|};
  spans "array" `Array {|[1,"two",{"three":3},[4]]|};
  spans "empty_obj" `Object {|{}|};
  spans "empty_arr" `Array {|[]|};
  spans "trailing_comma" `Object {|{"a":1,}|};
  spans "comment" `Object {|{/*c*/"a":1//x
}|};
  spans "bad" `Object {|{"a":}|};
  spans "wrong_kind" `Array {|{"a":1}|};
  spans "trailing" `Object {|{} x|};
  (* prepare *)
  let bedrock_ids =
    [ "amazon.nova-2-lite-v1:0"; "anthropic.claude-fable-5";
      "anthropic.claude-fable-5-1";
      "anthropic.claude-haiku-4-5-20251001-v1:0";
      "anthropic.claude-haiku-5-5";
      "anthropic.claude-opus-4-1-20250805-v1:0";
      "anthropic.claude-opus-4-5-20251101-v1:0";
      "anthropic.claude-opus-4-7"; "anthropic.claude-opus-4-8";
      "anthropic.claude-opus-5";
      "anthropic.claude-sonnet-4-5-20250929-v1:0";
      "anthropic.claude-sonnet-5"; "anthropic.claude-sonnet-5-5";
      "deepseek.r1-v1:0"; "meta.llama4-maverick-17b-instruct-v1:0";
      "meta.llama4-scout-17b-instruct-v1:0";
      "mistral.pixtral-large-2502-v1:0";
      "writer.palmyra-x4-v1:0"; "writer.palmyra-x5-v1:0" ]
  in
  let mk_model provider_id id =
    { (empty_model provider_id id) with model_id = id }
  in
  let prepare_catalog =
    [ { provider = empty_provider "amazon-bedrock";
        models =
          List.map (mk_model "amazon-bedrock") bedrock_ids
          @ [ mk_model "amazon-bedrock" "keep-me";
              { (mk_model "amazon-bedrock" "old") with
                status = "deprecated" };
              { (mk_model "amazon-bedrock" "imgonly") with
                capabilities =
                  { (empty_model "x" "y").capabilities with
                    input = [ "image" ] } };
              { (mk_model "amazon-bedrock" "imgtype") with
                type_ = "image";
                capabilities =
                  { (empty_model "x" "y").capabilities with
                    input = [ "image" ]; output = [ "image" ] } } ];
        environment = [] };
      { provider = empty_provider "azure-cognitive-services";
        models = [ mk_model "azure-cognitive-services" "m" ];
        environment = [] };
      { provider = empty_provider "google-vertex-anthropic";
        models = [ mk_model "google-vertex-anthropic" "m" ];
        environment = [] } ]
  in
  out "prepare" (catalog_text (prepare prepare_catalog));
    (* overlay cost/model *)
  out "overlay_cost.array"
    (costs_text
       (overlay_cost
          (parse_exn
             {|[{"input":1,"output":2,"cache":{"read":0.1,"write":0.2},"tier":{"size":100}},{"input":3}]|})));
  out "overlay_cost.single"
    (costs_text (overlay_cost (parse_exn {|{"input":1,"output":2}|})));
  out "overlay_cost.invalid"
    (costs_text (overlay_cost (parse_exn {|{"input":1}|})));
  let base_model =
    { (empty_model "prov" "m1") with
      name = "Base"; package = Some "@opencode/ai/providers/anthropic";
      variants =
        [ { id = "low"; settings = Some (parse_exn {|{"effort":"low"}|});
            headers = None; body = None } ] }
  in
  let overlay label ?provider_package base config =
    out ("overlay_model." ^ label)
      (model_text
         (overlay_model ?provider_package "prov" "m1" base
            (parse_exn config)))
  in
  overlay "full" (Some base_model)
    {|{"modelID":"m1-wire","type":"chat","family":"fam","name":"Renamed","settings":{"temperature":0.5},"headers":{"X-A":"1"},"body":{"top_p":0.9},"capabilities":{"tools":false,"input":["text"],"output":["text","image"],"temperature":true,"freeform":["text","bogus"]},"compatibility":{"supportsEffortUpdates":false,"supportsAsyncTools":true,"supportsThinkingBlockBinding":true,"supportsSystemUpdates":false,"supportsPromptCacheKey":true,"reasoningField":"rc"},"releaseDate":"2025-03","cost":{"input":9,"output":18},"disabled":true,"limit":{"context":50000,"input":40000,"output":4000},"realtime":{"voice":"alloy"}}|};
  overlay "variants_array" (Some base_model)
    {|{"variants":[{"id":"low","settings":{"effort":"low2"},"headers":{"H":"v"},"body":{"b":1}},{"id":"high","settings":{"effort":"high"}},{"settings":{}}]}|};
  overlay "variants_object" (Some base_model)
    {|{"variants":{"low":{"effort":"legacy"},"new":{"settings":{"s":1},"headers":{"H":"v"}},"plain":{"x":2}}}|};
  overlay "reasoning" (Some base_model)
    {|{"capabilities":{"reasoning":{"supported":true,"toggle":true,"effort":["low","high"]}}}|};
  overlay "custom_respell" ~provider_package:"@opencode/ai/providers/openai"
    None {|{}|};
  overlay "repackaged_respell" (Some base_model)
    {|{"package":"@opencode/ai/providers/openai"}|};
  overlay "same_package_no_respell" (Some base_model) {|{}|};
  overlay "variants_no_respell" None
    {|{"package":"@opencode/ai/providers/openai","variants":[{"id":"x"}]}|};
  overlay "empty_name" (Some base_model) {|{"name":""}|};
  out "remove_base_url"
    (opt_json
       (remove_base_url
          (Some (parse_exn {|{"baseURL":"u","x":1,"baseURL":"u2"}|}))));
  out "remove_base_url.only"
    (opt_json (remove_base_url (Some (parse_exn {|{"baseURL":"u"}|}))));
  out "remove_base_url.scalar"
    (opt_json (remove_base_url (Some (Json.Number "1"))));
  (* rewrite *)
  let rw_provider label provider =
    out ("rewrite_provider." ^ label)
      (json_text (provider_to_json (rewrite_provider provider)))
  in
  rw_provider "aisdk"
    { (empty_provider "anthropic") with
      package = "@ai-sdk/anthropic";
      settings = Some (parse_exn {|{"apiKey":"k"}|}) };
  rw_provider "bedrock"
    { (empty_provider "amazon-bedrock") with
      package = "@ai-sdk/amazon-bedrock";
      settings =
        Some
          (parse_exn
             {|{"region":"us-east-1","bearerToken":"t","endpoint":"https://x"}|}) };
  rw_provider "unknown"
    { (empty_provider "p") with package = "some-package" };
  rw_provider "empty" (empty_provider "p");
  rw_provider "native_already"
    { (empty_provider "openai") with
      package = "@opencode/ai/providers/openai" };
  let rw_model label ~provider_package ~provider_canonical model =
    out ("rewrite_model." ^ label)
      (model_text
         (rewrite_model ~provider_package ~provider_canonical model))
  in
  rw_model "aisdk" ~provider_package:"@ai-sdk/openai"
    ~provider_canonical:None
    { (empty_model "openai" "gpt-x") with
      variants =
        [ { id = "low";
            settings = Some (parse_exn {|{"reasoningEffort":"low"}|});
            headers = None; body = None } ] };
  rw_model "own_package" ~provider_package:"@ai-sdk/openai"
    ~provider_canonical:(Some "canon")
    { (empty_model "p" "m") with package = Some "@ai-sdk/anthropic" };
  rw_model "none" ~provider_package:"" ~provider_canonical:None
    (empty_model "p" "m");
  (* apply_config *)
  let config_provider ?canonical ?name ?env ?package ?settings ?headers
      ?body ?identity ?models ?compatibility () : Config.provider =
    { canonical; name; env; package; settings; headers; body; identity;
      discovery = None; models; compatibility }
  in
  let apply label catalog providers model =
    let result, configured =
      apply_config catalog
        { Config.empty with providers = Some providers; model }
    in
    out ("apply_config." ^ label)
      (catalog_text result ^ " configured="
       ^ (match configured with
          | None -> "none"
          | Some r -> Model_ref.to_string r))
  in
  apply "overlay_existing" decoded
    [ ( "anthropic",
        config_provider ~name:"Anthropic Custom"
          ~settings:(parse_exn {|{"apiKey":"sk-x","baseURL":"https://custom.example.com"}|})
          ~compatibility:
            (parse_exn {|{"supportsEffortUpdates":false}|})
          ~models:
            [ ( "claude-opus-4-8",
                parse_exn {|{"name":"Opus Custom","disabled":false}|} );
              ("new-model", parse_exn {|{"name":"New"}|}) ]
          () ) ]
    (Some
       { Model_ref.provider_id = "anthropic";
         model_id = "claude-opus-4-8"; variant = None });
  apply "canonical_copy" decoded
    [ ( "my-anthropic",
        config_provider ~canonical:"anthropic" ~name:"Mine"
          ~env:[ "MY_KEY" ] ~identity:"id-1" () ) ]
    None;
  apply "new_provider" decoded
    [ ( "brand-new",
        config_provider ~package:"@ai-sdk/openai-compatible"
          ~settings:(parse_exn {|{"baseURL":"https://new.example.com/v1","apiKey":"k"}|})
          ~models:[ ("nm", parse_exn {|{"name":"NM"}|}) ]
          () ) ]
    None;
  apply "canonical_change" decoded
    [ ( "anthropic",
        config_provider ~canonical:"openai" () ) ]
    None;
  apply "empty" decoded [] None;
  (* availability *)
  let getenv_of pairs name = List.assoc_opt name pairs in
  let avail label ~getenv ~connected snapshot =
    out_bool ("provider_available." ^ label)
      (provider_available ~getenv ~connected_ids:connected snapshot)
  in
  let snap activation provider_id =
    { provider =
        { (empty_provider provider_id) with activation };
      models = []; environment = [ "CUSTOM_KEY" ] }
  in
  avail "disabled" ~getenv:(getenv_of []) ~connected:[]
    (snap Disabled "p");
  avail "enabled" ~getenv:(getenv_of []) ~connected:[]
    (snap Enabled "p");
  avail "auto_connected" ~getenv:(getenv_of []) ~connected:[ "p" ]
    (snap Auto "p");
  avail "auto_integration" ~getenv:(getenv_of [])
    ~connected:[ "integ" ]
    { (snap Auto "p") with
      provider =
        { (snap Auto "p").provider with
          integration_id = Some "integ" } };
  avail "auto_apikey" ~getenv:(getenv_of []) ~connected:[]
    { (snap Auto "p") with
      provider =
        { (snap Auto "p").provider with
          settings = Some (parse_exn {|{"apiKey":"k"}|}) } };
  avail "auto_apikey_empty" ~getenv:(getenv_of []) ~connected:[]
    { (snap Auto "p") with
      provider =
        { (snap Auto "p").provider with
          settings = Some (parse_exn {|{"apiKey":""}|}) } };
  avail "auto_env_catalog"
    ~getenv:(getenv_of [ ("CUSTOM_KEY", "v") ]) ~connected:[]
    (snap Auto "p");
  avail "auto_env_empty"
    ~getenv:(getenv_of [ ("CUSTOM_KEY", "") ]) ~connected:[]
    (snap Auto "p");
  avail "auto_env_known"
    ~getenv:(getenv_of [ ("ANTHROPIC_API_KEY", "v") ]) ~connected:[]
    (snap Auto "anthropic");
  avail "auto_none" ~getenv:(getenv_of []) ~connected:[] (snap Auto "p");
  out "configured_api_key"
    (opt_str
       (configured_api_key
          { (empty_provider "p") with
            settings = Some (parse_exn {|{"apiKey":"k"}|}) }));
  out "available_catalog"
    (catalog_text
       (available_catalog ~getenv:(getenv_of []) ~connected_ids:[ "a" ]
          [ snap Auto "a"; snap Auto "b"; snap Enabled "c" ]));
  out "all_models"
    (strs
       (List.map (fun (m : model_info) -> m.provider_id ^ "/" ^ m.id)
          (all_models decoded)));
  out "find_model" (opt_model (find_model decoded "openai" "gpt-6-sol"));
  out "find_model.missing" (opt_model (find_model decoded "x" "y"));
  (* prefer_free *)
  let free_model id input =
    { (empty_model "opencode" id) with
      cost =
        [ { tier_size = None; input; output = 0.; cache_read = 0.;
            cache_write = 0. } ] }
  in
  out "preferred_free" (strs preferred_free);
  out "prefer_free"
    (strs
       (List.map (fun (m : model_info) -> m.id)
          (prefer_free
             [ free_model "zzz" 0.; free_model "big-pickle" 0.;
               free_model "aaa" 0.;
               free_model "muse-spark-1.3-contributor-free" 0. ])));
  out "prefer_free.paid"
    (strs
       (List.map (fun (m : model_info) -> m.id)
          (prefer_free [ free_model "zzz" 1.; free_model "big-pickle" 0. ])));
  out "prefer_free.empty"
    (strs (List.map (fun (m : model_info) -> m.id) (prefer_free [])));
  out "prefer_free.dup"
    (strs
       (List.map (fun (m : model_info) -> m.id)
          (prefer_free
             [ free_model "big-pickle" 0.; free_model "big-pickle" 0.;
               free_model "aaa" 0. ])));
  (* settings keys / timeouts *)
  out "provider_settings_keys" (strs provider_settings_keys);
  out "model_settings_keys" (strs model_settings_keys);
  let settings_doc =
    Some
      (parse_exn
         {|{"timeout":1,"compaction":2,"cache":3,"apiKey":"k","tls":4}|})
  in
  out "native_settings" (opt_json (native_settings settings_doc));
  out "model_settings" (opt_json (model_settings settings_doc));
  out "omit_settings.scalar"
    (opt_json (omit_settings [ "a" ] (Some (Json.Number "1"))));
  let timeouts label settings family =
    let t, h, c = provider_timeouts settings family in
    let show = function
      | None -> "disabled"
      | Some ms -> string_of_int ms
    in
    out ("provider_timeouts." ^ label)
      (show t ^ "," ^ show h ^ "," ^ show c)
  in
  timeouts "defaults" None None;
  timeouts "gemini" None (Some "gemini-flash");
  timeouts "deepseek" None (Some "deepseek-v4");
  timeouts "values"
    (Some (parse_exn {|{"timeout":5000,"headerTimeout":false,"chunkTimeout":123.9}|}))
    None;
  timeouts "invalid"
    (Some (parse_exn {|{"timeout":0,"headerTimeout":-5,"chunkTimeout":"x"}|}))
    None;
  timeouts "fraction"
    (Some (parse_exn {|{"timeout":0.5}|})) None;
  out "timeout_value.false"
    (match timeout_value (Some (parse_exn {|{"t":false}|})) "t" with
     | Some None -> "some-none"
     | Some (Some ms) -> "some-" ^ string_of_int ms
     | None -> "none");
  (* selection *)
  let sel_model provider_id id released =
    { (empty_model provider_id id) with released }
  in
  let sel_catalog =
    [ { provider = empty_provider "prov";
        models =
          [ sel_model "prov" "old" 1000.; sel_model "prov" "new" 3000.;
            sel_model "prov" "mid" 2000.;
            { (sel_model "prov" "tie-a" 2000.) with name = "Tie A" };
            { (sel_model "prov" "disabled" 4000.) with
              enabled = false };
            { (sel_model "prov" "img" 5000.) with type_ = "image" };
            { (sel_model "prov" "speedy" 6000.) with
              speed = Some ("new", "fast", true) };
            { (sel_model "prov" "orphan-speed" 7000.) with
              speed = Some ("ghost", "fast", true) } ];
        environment = [] };
      { provider = empty_provider "opencode";
        models = [ free_model "big-pickle" 0. ];
        environment = [] } ]
  in
  out_bool "speed_offered.base"
    (speed_offered sel_catalog
       { (empty_model "prov" "s") with
         speed = Some ("new", "fast", true) });
  out_bool "speed_offered.missing"
    (speed_offered sel_catalog
       { (empty_model "prov" "s") with
         speed = Some ("ghost", "fast", true) });
  out_bool "speed_offered.none"
    (speed_offered sel_catalog (empty_model "prov" "s"));
  out "available_models"
    (strs
       (List.map (fun (m : model_info) -> m.provider_id ^ "/" ^ m.id)
          (available_models sel_catalog)));
  out "available_of_types.chat_image"
    (strs
       (List.map (fun (m : model_info) -> m.id)
          (available_of_types sel_catalog [ "chat"; "image" ])));
  out "available_of_types.empty"
    (strs
       (List.map (fun (m : model_info) -> m.id)
          (available_of_types sel_catalog [])));
  out "available_of_types.video"
    (strs
       (List.map (fun (m : model_info) -> m.id)
          (available_of_types sel_catalog [ "video" ])));
  let ref provider_id model_id variant =
    { Model_ref.provider_id; model_id; variant }
  in
  out "default_model.configured"
    (opt_model
       (default_model sel_catalog
          ~configured:(Some (ref "prov" "old" None)) ~recent:None));
  out "default_model.recent"
    (opt_model
       (default_model sel_catalog ~configured:None
          ~recent:(Some ("prov", "mid"))));
  out "default_model.fallback"
    (opt_model
       (default_model sel_catalog
          ~configured:(Some (ref "prov" "disabled" None))
          ~recent:(Some ("prov", "ghost"))));
  out "default_model.empty"
    (opt_model (default_model [] ~configured:None ~recent:None));
  let small_catalog =
    [ { provider = empty_provider "prov";
        models =
          [ { (sel_model "prov" "haiku-1" 1000.) with
              family = Some "claude-haiku" };
            { (sel_model "prov" "luna-1" 500.) with
              family = Some "gpt-luna" };
            { (sel_model "prov" "flash-1" 2000.) with
              family = Some "gemini-flash" } ];
        environment = [] } ]
  in
  out "small_model" (opt_model (small_model small_catalog "prov"));
  out "small_model.missing"
    (opt_model (small_model small_catalog "other"));
  let resolve label input =
    out ("resolve_ref." ^ label)
      (match resolve_ref sel_catalog input with
       | Ok r -> "ok:" ^ Model_ref.to_string r
       | Error e -> "error:" ^ e)
  in
  resolve "ok" "prov/new";
  resolve "invalid" "noslash";
  resolve "invalid_quote" "pro\"v/new";
  resolve "missing" "prov/ghost";
  resolve "image" "prov/img";
  let variant_catalog =
    [ { provider = empty_provider "prov";
        models =
          [ { (sel_model "prov" "vm" 1000.) with
              variants =
                [ { id = "low"; settings = None; headers = None;
                    body = None };
                  { id = "high"; settings = None; headers = None;
                    body = None } ] };
            sel_model "prov" "plain" 900. ];
        environment = [] } ]
  in
  let resolve_v label input =
    out ("resolve_ref." ^ label)
      (match resolve_ref variant_catalog input with
       | Ok r -> "ok:" ^ Model_ref.to_string r
       | Error e -> "error:" ^ e)
  in
  resolve_v "variant_ok" "prov/vm#low";
  resolve_v "variant_missing" "prov/vm#mid";
  resolve_v "variant_none" "prov/plain#low";
    (* JSON encode *)
  List.iter
    (fun a ->
      out ("activation." ^ activation_to_string a)
        (string_of_int
           (match activation_of_string (activation_to_string a) with
            | Auto -> 0
            | Enabled -> 1
            | Disabled -> 2)))
    [ Auto; Enabled; Disabled ];
  out "activation_of_string.other"
    (activation_to_string (activation_of_string "bogus"));
  out "headers_to_json"
    (json_text (headers_to_json [ ("A", "1"); ("B", "2") ]));
  out "cost_to_json" (costs_text base_costs);
  out "variant_to_json"
    (variants_text
       [ { id = "v"; settings = Some (parse_exn {|{"a":1}|});
           headers = Some [ ("H", "x") ];
           body = Some (parse_exn {|{"b":2}|}) };
         { id = "w"; settings = None; headers = None; body = None } ]);
  let rich_model =
    { (empty_model "prov" "rich") with
      model_id = "rich-wire"; canonical = Some "canon";
      family = Some "fam"; name = "Rich";
      package = Some "@opencode/ai/providers/anthropic";
      settings =
        Some
          (parse_exn
             {|{"apiKey":"k","supportsPromptCacheKey":true,"reasoningField":"rc","maxTokensField":"max_tokens","mediaInput":"assets","temperature":0.2}|});
      headers = Some [ ("X-A", "1") ];
      body = Some (parse_exn {|{"top_p":0.9}|});
      capabilities =
        { tools = true; input = [ "text"; "image" ];
          output = [ "text" ]; temperature = Some true;
          reasoning_updates = Some true;
          reasoning_block_binding = Some false;
          tools_async = Some true;
          tools_freeform = Some [ "text"; "lark" ];
          tools_updates = [ "add" ]; system_updates = Some true };
      variants =
        [ { id = "low"; settings = None; headers = None; body = None } ];
      released = 1700000000000.; cost = base_costs; status = "beta";
      speed = Some ("rich", "fast", true);
      promotion = Some (0.5, "2026-07-01");
      limit_context = 200000; limit_input = Some 100000;
      limit_output = 32000 }
  in
  out "model_to_json.rich" (model_text rich_model);
  out "model_to_json.empty_family"
    (model_text { rich_model with family = Some "" });
  let rich_provider =
    { (empty_provider "prov") with
      canonical = Some "canon"; integration_id = Some "integ";
      name = "Provider"; activation = Enabled;
      package = "@opencode/ai/providers/anthropic";
      settings =
        Some (parse_exn {|{"apiKey":"k","supportsPromptCacheKey":false,"timeout":5}|});
      headers = Some [ ("H", "v") ];
      body = Some (parse_exn {|{"b":1}|});
      identity = Some "identity-1" }
  in
  out "provider_to_json.rich" (json_text (provider_to_json rich_provider));
  out "snapshot_to_json"
    (json_text
       (snapshot_to_json
          { provider = rich_provider; models = [ rich_model ];
            environment = [ "KEY" ] }));
  out "snapshot_model"
    (model_text (snapshot_model rich_provider (empty_model "prov" "m")));
  out "snapshot_model_json"
    (json_text (snapshot_model_json rich_provider rich_model));
  out "catalog_to_json" (catalog_text decoded);
  (* discovery *)
  let disc_snap id name =
    { provider = { (empty_provider id) with name };
      models = [ empty_model id "m" ]; environment = [] }
  in
  out_bool "snapshot_changed.same"
    (snapshot_changed (disc_snap "a" "A") (disc_snap "a" "A"));
  out_bool "snapshot_changed.diff"
    (snapshot_changed (disc_snap "a" "A") (disc_snap "a" "B"));
  out_bool "snapshot_changed.nan"
    (snapshot_changed
       { (disc_snap "a" "A") with
         models =
           [ { (empty_model "a" "m") with
               cost =
                 [ { tier_size = None; input = nan; output = 0.;
                     cache_read = 0.; cache_write = 0. } ] } ] }
       { (disc_snap "a" "A") with
         models =
           [ { (empty_model "a" "m") with
               cost =
                 [ { tier_size = None; input = nan; output = 0.;
                     cache_read = 0.; cache_write = 0. } ] } ] });
  out_bool "discovery_changed.same"
    (discovery_changed [ disc_snap "a" "A" ] [ disc_snap "a" "A" ]);
  out_bool "discovery_changed.diff"
    (discovery_changed [ disc_snap "a" "B" ] [ disc_snap "a" "A" ]);
  out_bool "discovery_changed.length"
    (discovery_changed [ disc_snap "a" "A"; disc_snap "b" "B" ]
       [ disc_snap "a" "A" ]);
  out "discovery_overlay"
    (catalog_text
       (discovery_overlay
          ~base:[ disc_snap "a" "A"; disc_snap "b" "B" ]
          [ disc_snap "a" "A"; disc_snap "b" "B2"; disc_snap "c" "C" ]));
  out "merge_discovery_overlay"
    (catalog_text
       (merge_discovery_overlay
          ~previous:[ disc_snap "a" "A-old"; disc_snap "b" "B-old";
                      disc_snap "c" "C-old" ]
          ~failed:[ "a"; "c" ]
          [ disc_snap "a" "A-new"; disc_snap "d" "D" ]));
  out "apply_discovery_overlay"
    (catalog_text
       (apply_discovery_overlay
          [ disc_snap "a" "A"; disc_snap "b" "B" ]
          [ disc_snap "b" "B2"; disc_snap "c" "C" ]));
  (* JSON decode *)
  out "cost_of_json"
    (match cost_of_json (parse_exn {|{"tier":{"size":100},"input":1,"output":2,"cache":{"read":0.1,"write":0.2}}|}) with
     | None -> "none"
     | Some c -> costs_text [ c ]);
  out "cost_of_json.invalid"
    (match cost_of_json (parse_exn {|{"input":1}|}) with
     | None -> "none"
     | Some c -> costs_text [ c ]);
  out "variant_of_json"
    (match variant_of_json (parse_exn {|{"id":"v","settings":{"a":1},"headers":{"H":"x"},"body":{"b":2}}|}) with
     | None -> "none"
     | Some v -> variants_text [ v ]);
  out "variant_of_json.invalid"
    (match variant_of_json (parse_exn {|{}|}) with
     | None -> "none"
     | Some v -> variants_text [ v ]);
  out "model_of_json.roundtrip"
    (opt_model (model_of_json (model_to_json rich_model)));
  out "model_of_json.minimal"
    (opt_model
       (model_of_json
          (parse_exn {|{"id":"m","providerID":"p","name":"M"}|})));
  out "model_of_json.invalid"
    (opt_model (model_of_json (parse_exn {|{"id":"m"}|})));
  out "provider_of_json.roundtrip"
    (match provider_of_json (provider_to_json rich_provider) with
     | None -> "none"
     | Some p -> json_text (provider_to_json p));
  out "provider_of_json.invalid"
    (match provider_of_json (parse_exn {|{"id":"p"}|}) with
     | None -> "none"
     | Some p -> json_text (provider_to_json p));
  out "snapshot_of_json.roundtrip"
    (match
       snapshot_of_json
         (snapshot_to_json
            { provider = rich_provider; models = [ rich_model ];
              environment = [ "KEY" ] })
     with
     | None -> "none"
     | Some s -> json_text (snapshot_to_json s));
  out "snapshot_of_json.invalid"
    (match snapshot_of_json (parse_exn {|{"info":{"id":"p","name":"P"}}|}) with
     | None -> "none"
     | Some s -> json_text (snapshot_to_json s));
  out "catalog_of_json.roundtrip"
    (catalog_text (catalog_of_json (catalog_to_json decoded)));
  out "catalog_of_json.nonarr"
    (catalog_text (catalog_of_json (Json.Object [])));
  let catalog_json_text = Json.to_string (catalog_to_json decoded) in
  out "catalog_of_json_text"
    (match catalog_of_json_text catalog_json_text with
     | None -> "none"
     | Some c -> catalog_text c);
  out "catalog_of_json_text.invalid"
    (match catalog_of_json_text {|[{"info":{"name":"P"},"models":[]}]|} with
     | None -> "none"
     | Some c -> catalog_text c);
  out "catalog_of_json_text.nonarr"
    (match catalog_of_json_text {|{}|} with
     | None -> "none"
     | Some c -> catalog_text c);
  out "catalog_of_json_text.empty"
    (match catalog_of_json_text {|[]|} with
     | None -> "none"
     | Some c -> catalog_text c);
  (* date costs apply / view / compiled *)
  let overrides =
    [ { provider_id = "anthropic"; model_id = "claude-opus-4-8";
        cases =
          [ case (Some (range (Some "2026-07-01") None None None)) 2.5
              (Some (0.5, "2026-07-01"));
            case None 5. None ] };
      { provider_id = "anthropic"; model_id = "claude-opus-4-8";
        cases = [ case None 99. None ] } ]
  in
  out "apply_date_costs"
    (catalog_text (apply_date_costs ~today decoded overrides));
  out "apply_date_costs.after"
    (catalog_text (apply_date_costs ~today:"2026-08-01" decoded overrides));
  out "apply_date_costs.empty"
    (catalog_text (apply_date_costs ~today decoded []));
  out "view.no_promotions"
    (catalog_text (view decoded));
  out "view.promotions"
    (catalog_text (view ~promotions:true decoded));
  out "promotion_to_json"
    (json_text (promotion_to_json (0.5, "2026-07-01")));
  out "promotion_of_json"
    (promotion_text
       (promotion_of_json
          (parse_exn {|{"factor":0.5,"until":"2026-07-01"}|})));
  out "promotion_of_json.invalid"
    (promotion_text (promotion_of_json (parse_exn {|{"factor":0.5}|})));
  out "date_case_to_json"
    (json_text (date_case_to_json (List.hd (List.hd overrides).cases)));
  out "date_case_of_json.roundtrip"
    (match
       date_case_of_json
         (date_case_to_json (List.hd (List.hd overrides).cases))
     with
     | None -> "none"
     | Some c -> json_text (date_case_to_json c));
  out "date_case_of_json.invalid_cost"
    (match date_case_of_json (parse_exn {|{"cost":[{"input":1}]}|}) with
     | None -> "none"
     | Some c -> json_text (date_case_to_json c));
  out "date_cost_of_json.roundtrip"
    (date_cost_text
       (date_cost_of_json (date_cost_to_json (List.hd overrides))));
  out "date_costs_of_json.roundtrip"
    (match date_costs_of_json (date_costs_to_json overrides) with
     | None -> "none"
     | Some os -> json_text (date_costs_to_json os));
  out "date_costs_of_json.invalid"
    (match date_costs_of_json (parse_exn {|[{"providerID":"p"}]|}) with
     | None -> "none"
     | Some os -> json_text (date_costs_to_json os));
  out "date_costs_of_json.nonarr"
    (match date_costs_of_json (Json.Object []) with
     | None -> "none"
     | Some os -> json_text (date_costs_to_json os));
  let compiled = { base = "base64data"; date_costs = overrides } in
  out "compiled_snapshot_to_json"
    (json_text (compiled_snapshot_to_json compiled));
  out "compiled_snapshot_of_json.roundtrip"
    (match compiled_snapshot_of_json (compiled_snapshot_to_json compiled) with
     | None -> "none"
     | Some c -> json_text (compiled_snapshot_to_json c));
  out "compiled_snapshot_of_json.invalid"
    (match compiled_snapshot_of_json (parse_exn {|{"base":"x"}|}) with
     | None -> "none"
     | Some c -> json_text (compiled_snapshot_to_json c));
  (* cache *)
  let meta =
    { updated_at = 1700000000000.; digest = Some "digest-1";
      etag = Some "etag-1"; version = Some "1.0" }
  in
  out "cache_meta_to_json" (json_text (cache_meta_to_json meta));
  out "cache_meta_of_json.roundtrip"
    (match cache_meta_of_json (cache_meta_to_json meta) with
     | None -> "none"
     | Some m -> json_text (cache_meta_to_json m));
  out "cache_meta_of_json.invalid"
    (match cache_meta_of_json (parse_exn {|{}|}) with
     | None -> "none"
     | Some m -> json_text (cache_meta_to_json m));
  let entry =
    make_cache_entry ~date_costs:overrides ~updated_at:1700000000000.
      ~version:"1.0" ~digest:(Some "digest-1") ~etag:(Some "etag-1")
      decoded
  in
  out "make_cache_entry" (json_text (cache_entry_to_json entry));
  out "cache_entry_of_json.roundtrip"
    (match cache_entry_of_json (cache_entry_to_json entry) with
     | None -> "none"
     | Some e -> json_text (cache_entry_to_json e));
  out "cache_entry_of_json.invalid"
    (match cache_entry_of_json (parse_exn {|{"version":"1"}|}) with
     | None -> "none"
     | Some e -> json_text (cache_entry_to_json e));
  out "catalog_of_cache_entry"
    (match catalog_of_cache_entry ~today entry with
     | None -> "none"
     | Some c -> catalog_text c);
  out "catalog_of_cache_entry.bad_base"
    (match catalog_of_cache_entry ~today { entry with base = "{bad" } with
     | None -> "none"
     | Some c -> catalog_text c);
  out "catalog_of_cache_entry.bad_costs"
    (match
       catalog_of_cache_entry ~today
         { entry with date_costs = Json.Array [ Json.Number "1" ] }
     with
     | None -> "none"
     | Some c -> catalog_text c);
  out_bool "cache_usable.yes" (cache_usable ~app_version:"1.0" entry);
  out_bool "cache_usable.no" (cache_usable ~app_version:"2.0" entry);
  out_bool "cache_fresh.yes"
    (cache_fresh ~now_ms:(1700000000000. +. 1000.) meta);
  out_bool "cache_fresh.edge"
    (cache_fresh ~now_ms:(1700000000000. +. 300000.) meta);
  out_bool "cache_fresh.no"
    (cache_fresh ~now_ms:(1700000000000. +. 300001.) meta);
  let cache_path =
    Filename.concat (Filename.get_temp_dir_name ())
      "models_catalog_oracle_cache.json"
  in
  write_cache_file cache_path entry;
  out "read_cache_file"
    (match read_cache_file cache_path with
     | None -> "none"
     | Some e -> json_text (cache_entry_to_json e));
  out "read_cache_file.missing"
    (match read_cache_file (cache_path ^ ".missing-xyz") with
     | None -> "none"
     | Some e -> json_text (cache_entry_to_json e));
  let corrupt_path = cache_path ^ ".corrupt" in
  let oc = open_out_bin corrupt_path in
  output_string oc "{not json";
  close_out oc;
  out "read_cache_file.corrupt"
    (match read_cache_file corrupt_path with
     | None -> "none"
     | Some e -> json_text (cache_entry_to_json e));
  (* Variant supports/resolve across protocols *)
  let supports_text supports =
    String.concat ";"
      (List.map
         (function
           | Variant.Effort None -> "effort:none"
           | Variant.Effort (Some xs) -> "effort:" ^ strs xs
           | Variant.Toggle -> "toggle"
           | Variant.Budget_tokens { min; max } ->
               "budget:" ^ opt_int min ^ "/" ^ opt_int max)
         supports)
  in
  List.iter
    (fun (label, text) ->
      out ("variant_supports." ^ label)
        (supports_text (Variant.supports (parse_exn text))))
    [ ("full",
       {|{"supported":true,"toggle":true,"effort":["low","default","high",3],"budget":{"min":1024,"max":8192}}|});
      ("unsupported", {|{"supported":false,"toggle":true}|});
      ("effort_only", {|{"supported":true,"effort":[]}|});
      ("budget_only", {|{"supported":true,"budget":{}}|}) ];
  let variant_case label ~provider_id ~id ~package ~limit_output supports =
    let model : Variant.model =
      { provider_id; id; model_id = Some id; package; limit_output }
    in
    let variants =
      Variant.resolve ~supports model
      |> List.map (fun (v : Variant.variant) ->
             ({ id = v.id; settings = v.settings; headers = None;
                body = v.body }
              : variant))
    in
    out ("variant_resolve." ^ label) (variants_text variants)
  in
  let effort_none = [ Variant.Effort None ] in
  let effort_values = [ Variant.Effort (Some [ "none"; "low"; "high" ]) ] in
  let toggle = [ Variant.Toggle ] in
  let budget =
    [ Variant.Budget_tokens { min = Some 1024; max = Some 8192 } ]
  in
  let all_supports =
    [ Variant.Toggle; Variant.Effort None;
      Variant.Budget_tokens { min = None; max = None } ]
  in
  let pkg name = Some ("@opencode/ai/providers/" ^ name) in
  variant_case "openai_chat" ~provider_id:"cerebras" ~id:"m"
    ~package:(pkg "cerebras") ~limit_output:32000 effort_none;
  variant_case "openai_responses" ~provider_id:"azure" ~id:"gpt-x"
    ~package:(pkg "azure") ~limit_output:32000 effort_none;
  variant_case "anthropic_effort" ~provider_id:"anthropic"
    ~id:"claude-opus-4-8" ~package:(pkg "anthropic")
    ~limit_output:128000 effort_none;
  variant_case "anthropic_manual" ~provider_id:"anthropic"
    ~id:"claude-sonnet-4-5" ~package:(pkg "anthropic")
    ~limit_output:64000 effort_none;
  variant_case "anthropic_opus45" ~provider_id:"anthropic"
    ~id:"claude-opus-4-5" ~package:(pkg "anthropic")
    ~limit_output:64000 effort_none;
  variant_case "anthropic_toggle" ~provider_id:"anthropic"
    ~id:"claude-fable-5" ~package:(pkg "anthropic")
    ~limit_output:64000 toggle;
  variant_case "anthropic_budget" ~provider_id:"anthropic"
    ~id:"claude-opus-4-8" ~package:(pkg "anthropic")
    ~limit_output:128000 budget;
  variant_case "anthropic_all" ~provider_id:"anthropic"
    ~id:"claude-sonnet-5" ~package:(pkg "anthropic")
    ~limit_output:64000 all_supports;
  variant_case "gemini" ~provider_id:"google" ~id:"gemini-x"
    ~package:(pkg "google") ~limit_output:64000 all_supports;
  variant_case "google_interactions" ~provider_id:"google" ~id:"gemini-x"
    ~package:(pkg "google/interactions") ~limit_output:64000 toggle;
  variant_case "bedrock_claude" ~provider_id:"amazon-bedrock"
    ~id:"anthropic.claude-sonnet-5" ~package:(pkg "amazon-bedrock")
    ~limit_output:64000 all_supports;
  variant_case "bedrock_other" ~provider_id:"amazon-bedrock"
    ~id:"meta.llama" ~package:(pkg "amazon-bedrock")
    ~limit_output:32000 effort_values;
  variant_case "cohere" ~provider_id:"cohere" ~id:"command"
    ~package:(pkg "cohere") ~limit_output:32000 all_supports;
  variant_case "alibaba_chat" ~provider_id:"alibaba" ~id:"qwen-x"
    ~package:(pkg "alibaba") ~limit_output:32000 all_supports;
  variant_case "alibaba_glm" ~provider_id:"alibaba" ~id:"glm-5"
    ~package:(pkg "alibaba") ~limit_output:32000 effort_none;
  variant_case "alibaba_messages" ~provider_id:"alibaba" ~id:"qwen-x"
    ~package:(pkg "alibaba/messages") ~limit_output:32000 all_supports;
  variant_case "baseten" ~provider_id:"baseten" ~id:"glm-5.2"
    ~package:(pkg "baseten") ~limit_output:32000 effort_values;
  variant_case "cloudflare_openai" ~provider_id:"cloudflare-ai-gateway"
    ~id:"openai/gpt-x" ~package:(pkg "cloudflare-ai-gateway")
    ~limit_output:32000 effort_none;
  variant_case "cloudflare_anthropic"
    ~provider_id:"cloudflare-ai-gateway" ~id:"anthropic/claude-sonnet-5"
    ~package:(pkg "cloudflare-ai-gateway") ~limit_output:32000
    effort_none;
  variant_case "workers_ai" ~provider_id:"cloudflare-workers-ai"
    ~id:"m" ~package:(pkg "cloudflare-workers-ai")
    ~limit_output:32000 effort_values;
  variant_case "deepinfra" ~provider_id:"deepinfra" ~id:"m"
    ~package:(pkg "deepinfra") ~limit_output:32000 toggle;
  variant_case "deepinfra_kimi" ~provider_id:"deepinfra"
    ~id:"kimi-k2.7-code" ~package:(pkg "deepinfra")
    ~limit_output:32000 toggle;
  variant_case "deepseek" ~provider_id:"deepseek" ~id:"deepseek-x"
    ~package:(pkg "deepseek") ~limit_output:32000 effort_values;
  variant_case "digitalocean" ~provider_id:"digitalocean" ~id:"m"
    ~package:(pkg "digitalocean/responses") ~limit_output:32000
    effort_none;
  variant_case "vertex_deepseek" ~provider_id:"google-vertex"
    ~id:"deepseek-x" ~package:(pkg "google-vertex/chat")
    ~limit_output:32000 toggle;
  variant_case "minimax" ~provider_id:"minimax" ~id:"minimax-m3"
    ~package:(pkg "minimax") ~limit_output:32000 toggle;
  variant_case "minimax_m2" ~provider_id:"minimax" ~id:"minimax-m2.1"
    ~package:(pkg "minimax") ~limit_output:32000 toggle;
  variant_case "moonshot_chat" ~provider_id:"moonshotai" ~id:"kimi-k2.6"
    ~package:(pkg "moonshot") ~limit_output:32000 toggle;
  variant_case "moonshot_messages" ~provider_id:"moonshotai" ~id:"kimi-k3"
    ~package:(pkg "moonshot/messages") ~limit_output:32000
    effort_none;
  variant_case "openai_compatible_nvidia" ~provider_id:"nvidia"
    ~id:"deepseek-v4" ~package:(pkg "openai-compatible")
    ~limit_output:32000 effort_values;
  variant_case "openrouter" ~provider_id:"openrouter" ~id:"m"
    ~package:(pkg "openrouter") ~limit_output:32000 all_supports;
  variant_case "venice" ~provider_id:"venice" ~id:"m"
    ~package:(pkg "venice") ~limit_output:32000 toggle;
  variant_case "vercel_chat" ~provider_id:"vercel-ai-gateway"
    ~id:"alibaba/qwen" ~package:(pkg "vercel-ai-gateway/chat")
    ~limit_output:32000 budget;
  variant_case "vercel_gateway" ~provider_id:"vercel-ai-gateway"
    ~id:"openai/gpt-x" ~package:(pkg "vercel-ai-gateway")
    ~limit_output:32000 effort_none;
  variant_case "vercel_messages" ~provider_id:"vercel-ai-gateway"
    ~id:"anthropic/claude-sonnet-5"
    ~package:(pkg "vercel-ai-gateway/messages") ~limit_output:32000
    effort_none;
  variant_case "vercel_responses" ~provider_id:"vercel-ai-gateway"
    ~id:"other/model" ~package:(pkg "vercel-ai-gateway/responses")
    ~limit_output:32000 effort_none;
  variant_case "xai" ~provider_id:"xai" ~id:"grok-x" ~package:(pkg "xai")
    ~limit_output:32000 effort_none;
  variant_case "zai_chat" ~provider_id:"zai" ~id:"glm-5.2"
    ~package:(pkg "zai") ~limit_output:32000 effort_values;
  variant_case "zai_coding" ~provider_id:"zai-coding-plan" ~id:"glm-4.6"
    ~package:(pkg "zai-coding-plan") ~limit_output:32000 toggle;
  variant_case "zai_messages" ~provider_id:"zai-coding-plan"
    ~id:"glm-5.3" ~package:(pkg "zai-coding-plan/messages")
    ~limit_output:32000 effort_values;
  variant_case "aisdk_venice" ~provider_id:"venice" ~id:"m"
    ~package:(Some "aisdk:venice-ai-sdk-provider")
    ~limit_output:32000 effort_none;
  variant_case "aisdk_gateway" ~provider_id:"vercel" ~id:"openai/gpt-x"
    ~package:(Some "aisdk:@ai-sdk/gateway") ~limit_output:32000
    effort_none;
  variant_case "aisdk_sap" ~provider_id:"sap" ~id:"anthropic-claude"
    ~package:(Some "aisdk:@jerome-benoit/sap-ai-provider-v2")
    ~limit_output:32000 all_supports;
  variant_case "aisdk_gitlab" ~provider_id:"gitlab" ~id:"claude-sonnet-5"
    ~package:(Some "aisdk:gitlab-ai-provider") ~limit_output:32000
    effort_none;
  variant_case "opencode_none" ~provider_id:"opencode" ~id:"m"
    ~package:(pkg "opencode") ~limit_output:32000 effort_none;
  variant_case "unknown_package" ~provider_id:"p" ~id:"m"
    ~package:(Some "unknown-pkg") ~limit_output:32000 effort_none;
  variant_case "no_package" ~provider_id:"p" ~id:"m" ~package:None
    ~limit_output:32000 effort_none;
  variant_case "small_limit" ~provider_id:"anthropic"
    ~id:"claude-sonnet-4-5" ~package:(pkg "anthropic")
    ~limit_output:1000 toggle;
  ()
