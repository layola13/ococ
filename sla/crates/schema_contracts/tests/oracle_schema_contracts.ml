(* Oracle for schema_contracts: runs the verbatim
   lib/schema_contracts.ml (oracle_src) over canonical cases.
   Generated from the shared case table in
   evidence/schema_contracts/gen_cases.py; the SLA harness runs
   the identical cases. *)
open Schema_contracts

let esc s = Json.to_string (Json.String s)
let show_json j = Json.to_string j
let show_json_res = function
  | Ok j -> "ok " ^ show_json j
  | Error e -> "err " ^ esc e
let show_str_res = function
  | Ok s -> "ok " ^ esc s
  | Error e -> "err " ^ esc e
let show_bool b = if b then "true" else "false"
let show_opt_str = function None -> "none" | Some s -> "some " ^ esc s
(* NaN payloads canonicalize to 0x7ff8000000000000, the
   float_bits_util convention (f64_to_bits does the same). *)
let show_bits f =
  if Float.is_nan f then "9221120237041090560"
  else Int64.to_string (Int64.bits_of_float f)
let show_opt_bits = function
  | None -> "none"
  | Some f -> "some " ^ show_bits f
let show_str_list xs = "[" ^ String.concat "," (List.map esc xs) ^ "]"
let show_target_res = function
  | Ok t ->
      let head =
        match t with
        | Session_target s -> "ok session " ^ esc s
        | Subagent_target { subagent; model } ->
            "ok subagent " ^ esc subagent ^ " model " ^ show_opt_str model
      in
      head ^ " enc=" ^ show_json (automation_target_encode t)
  | Error e -> "err " ^ esc e
let show_go_action = function
  | None -> "none"
  | Some a -> "some " ^ a.kind ^ " " ^ esc a.url
let line cat i v = Printf.printf "%s[%d]=%s\n" cat i v
let parse s = Json.parse_exn s

let run_target_decode () =
  let cases = [|
    "{\"session\":\"ses_1\"}";
    "{\"session\":\"\"}";
    "{\"session\":\"  \"}";
    "{\"session\":123}";
    "{\"session\":null}";
    "{\"session\":\"a\",\"model\":\"p/m\"}";
    "{\"session\":\"a\",\"extra\":1}";
    "{\"subagent\":\"build\"}";
    "{\"subagent\":\"\"}";
    "{\"subagent\":\"build\",\"model\":\"anthropic/claude\"}";
    "{\"subagent\":\"build\",\"model\":\"anthropic/claude#fast\"}";
    "{\"subagent\":\"build\",\"model\":\"anthropic/a/b#c\"}";
    "{\"subagent\":\"build\",\"model\":\"noslash\"}";
    "{\"subagent\":\"build\",\"model\":\"/model\"}";
    "{\"subagent\":\"build\",\"model\":\"provider/\"}";
    "{\"subagent\":\"build\",\"model\":\"provider/model#\"}";
    "{\"subagent\":\"build\",\"model\":\"provider/model#a#b\"}";
    "{\"subagent\":\"build\",\"model\":\"pro#vider/model\"}";
    "{\"subagent\":\"build\",\"model\":42}";
    "{\"subagent\":\"build\",\"model\":null}";
    "{\"subagent\":\"build\",\"extra\":true}";
    "{\"session\":\"a\",\"subagent\":\"b\"}";
    "{}";
    "[]";
    "\"session\"";
    "null";
    "42";
    "true";
    "{\"subagent\":\"build\",\"subagent\":\"other\"}";
    "{\"session\":\"first\",\"session\":\"second\"}";
    "{\"model\":\"p/m\"}";
    "{\"subagent\":\" x \"}";
  |] in
  Array.iteri (fun i s -> line "target_decode" i (show_target_res (Schema_contracts.automation_target_decode (parse s)))) cases

let run_trigger_encode () =
  let cases = [|
    "{\"type\":\"event\",\"server\":\"s\",\"event\":\"e\",\"args\":null}";
    "{\"type\":\"event\",\"server\":\"s\",\"event\":\"e\",\"args\":{\"a\":1}}";
    "{\"type\":\"at\",\"at\":null,\"cron\":null}";
    "{\"a\":null,\"b\":false,\"c\":0,\"d\":\"\",\"e\":[]}";
    "{}";
    "[]";
    "\"x\"";
    "null";
    "42";
    "{\"nested\":{\"x\":null}}";
  |] in
  Array.iteri (fun i s -> line "trigger_encode" i (show_json (Schema_contracts.automation_trigger_encode (parse s)))) cases

let run_trigger_decode () =
  let cases = [|
    "{\"type\":\"event\",\"server\":\"s\",\"event\":\"e\"}";
    "{\"type\":\"event\",\"server\":\"s\",\"event\":\"e\",\"args\":{}}";
    "{\"type\":\"event\",\"server\":\"s\",\"event\":\"e\",\"args\":{\"a\":[1,2]}}";
    "{\"type\":\"event\",\"server\":\"s\",\"event\":\"e\",\"args\":null}";
    "{\"type\":\"event\",\"server\":\"s\",\"event\":\"e\",\"args\":[]}";
    "{\"type\":\"event\",\"server\":\"s\",\"event\":\"e\",\"args\":\"x\"}";
    "{\"type\":\"event\",\"server\":\"\",\"event\":\"e\"}";
    "{\"type\":\"event\",\"server\":\"s\",\"event\":\"\"}";
    "{\"type\":\"event\",\"event\":\"e\"}";
    "{\"type\":\"event\",\"server\":\"s\"}";
    "{\"type\":\"event\",\"server\":1,\"event\":\"e\"}";
    "{\"type\":\"at\",\"at\":\"2027-01-01\"}";
    "{\"type\":\"every\",\"every\":60}";
    "{\"type\":\"cron\",\"cron\":\"* * * * *\"}";
    "{\"type\":\"at\"}";
    "{\"type\":\"bogus\"}";
    "{\"type\":\"\"}";
    "{}";
    "[]";
    "\"event\"";
    "null";
    "{\"type\":1}";
    "{\"type\":\"EVENT\",\"server\":\"s\",\"event\":\"e\"}";
    "{\"type\":\"event\",\"server\":\"s\",\"event\":\"e\",\"extra\":1}";
  |] in
  Array.iteri (fun i s -> line "trigger_decode" i (show_json_res (Schema_contracts.automation_trigger_decode (parse s)))) cases

let run_code_result () =
  let cases = [|
    "null";
    "{}";
    "{\"state\":\"done\"}";
    "{\"state\":123}";
    "{\"done\":true}";
    "{\"done\":false}";
    "{\"done\":null}";
    "{\"done\":\"yes\"}";
    "{\"done\":1}";
    "{\"send\":{\"prompt\":\"hi\"}}";
    "{\"send\":{\"prompt\":\"  hi  \"}}";
    "{\"send\":{\"prompt\":\"\"}}";
    "{\"send\":{\"prompt\":\"   \"}}";
    "{\"send\":{\"prompt\":\"\\t\\n\\r \"}}";
    "{\"send\":{\"prompt\":42}}";
    "{\"send\":{}}";
    "{\"send\":null}";
    "{\"send\":\"hi\"}";
    "{\"send\":[]}";
    "{\"send\":{\"prompt\":\"hi\",\"extra\":1}}";
    "{\"send\":{\"prompt\":\"hi\",\"to\":{\"subagent\":\"build\"}}}";
    "{\"send\":{\"prompt\":\"hi\",\"to\":{\"subagent\":\" \"}}}";
    "{\"send\":{\"prompt\":\"hi\",\"to\":{\"subagent\":\"\"}}}";
    "{\"send\":{\"prompt\":\"hi\",\"to\":{}}}";
    "{\"send\":{\"prompt\":\"hi\",\"to\":null}}";
    "{\"send\":{\"prompt\":\"hi\",\"to\":\"build\"}}";
    "{\"send\":{\"prompt\":\"hi\",\"to\":{\"subagent\":\"b\",\"model\":\"p/m\"}}}";
    "{\"send\":{\"prompt\":\"hi\",\"to\":{\"subagent\":\"b\",\"model\":\"bad\"}}}";
    "{\"send\":{\"prompt\":\"hi\",\"to\":{\"subagent\":\"b\",\"model\":1}}}";
    "{\"send\":{\"prompt\":\"hi\",\"to\":{\"subagent\":\"b\",\"extra\":1}}}";
    "{\"state\":\"x\",\"done\":true,\"send\":{\"prompt\":\"go\"}}";
    "{\"extra\":1}";
    "{\"state\":\"x\",\"bogus\":null}";
    "[]";
    "\"x\"";
    "42";
    "true";
  |] in
  Array.iteri (fun i s -> line "code_result" i (show_json_res (Schema_contracts.automation_code_result_decode (parse s)))) cases

let run_vcs_base () =
  let cases = [|
    "{\"name\":\"main\",\"ref\":\"abc\",\"source\":\"reflog\"}";
    "{\"name\":\"main\",\"ref\":\"abc\",\"source\":\"default\"}";
    "{\"name\":\"\",\"ref\":\"\",\"source\":\"reflog\"}";
    "{\"name\":\"main\",\"ref\":\"abc\",\"source\":\"other\"}";
    "{\"name\":\"main\",\"ref\":\"abc\"}";
    "{\"name\":\"main\",\"source\":\"reflog\"}";
    "{\"ref\":\"abc\",\"source\":\"reflog\"}";
    "{\"name\":1,\"ref\":\"abc\",\"source\":\"reflog\"}";
    "{\"name\":\"main\",\"ref\":\"abc\",\"source\":\"reflog\",\"extra\":[1]}";
    "{}";
    "[]";
    "null";
    "\"reflog\"";
  |] in
  Array.iteri (fun i s -> line "vcs_base" i (show_json_res (Schema_contracts.vcs_base_decode (parse s)))) cases

let run_vcs_mode () =
  let cases = [|
    "\"working\"";
    "\"branch\"";
    "\"committed\"";
    "\"Working\"";
    "\"\"";
    "\"other\"";
    "null";
    "42";
    "true";
    "[]";
    "{}";
  |] in
  Array.iteri (fun i s -> line "vcs_mode" i (show_str_res (Schema_contracts.vcs_mode_decode (parse s)))) cases

let run_worktree_create () =
  let cases = [|
    "{\"projectID\":\"p1\"}";
    "{\"projectID\":\"\"}";
    "{\"projectID\":\"p1\",\"name\":\"x\"}";
    "{\"projectID\":\"p1\",\"strategy\":\"copy\"}";
    "{\"projectID\":\"p1\",\"location\":\"/tmp\"}";
    "{\"projectID\":\"p1\",\"strategy\":null}";
    "{\"projectID\":\"p1\",\"location\":null}";
    "{\"strategy\":\"copy\"}";
    "{}";
    "{\"projectID\":42}";
    "[]";
    "null";
  |] in
  Array.iteri (fun i s -> line "worktree_create" i (show_json_res (Schema_contracts.worktree_create_input_decode (parse s)))) cases

let run_worktree_remove () =
  let cases = [|
    "{\"projectID\":\"p1\",\"directory\":\"/tmp/x\"}";
    "{\"projectID\":\"\",\"directory\":\"\"}";
    "{\"projectID\":\"p1\"}";
    "{\"directory\":\"/tmp/x\"}";
    "{}";
    "{\"projectID\":\"p1\",\"directory\":42}";
    "[]";
    "null";
    "{\"projectID\":\"p1\",\"directory\":\"/d\",\"force\":true}";
  |] in
  Array.iteri (fun i s -> line "worktree_remove" i (show_json_res (Schema_contracts.worktree_remove_input_decode (parse s)))) cases

let run_worktree_directory () =
  let cases = [|
    "{\"directory\":\"/d\",\"strategy\":\"copy\"}";
    "{\"directory\":\"\",\"strategy\":\"\"}";
    "{\"directory\":\"/d\"}";
    "{\"strategy\":\"copy\"}";
    "{}";
    "[]";
    "null";
    "{\"directory\":\"/d\",\"strategy\":1}";
  |] in
  Array.iteri (fun i s -> line "worktree_directory" i (show_json_res (Schema_contracts.worktree_directory_decode (parse s)))) cases

let run_session_error () =
  let cases = [|
    "{\"type\":\"api\",\"message\":\"boom\"}";
    "{\"type\":\"\",\"message\":\"\"}";
    "{\"type\":\"api\",\"message\":\"boom\",\"status\":200}";
    "{\"type\":\"api\",\"message\":\"boom\",\"status\":99}";
    "{\"type\":\"api\",\"message\":\"boom\",\"status\":100}";
    "{\"type\":\"api\",\"message\":\"boom\",\"status\":599}";
    "{\"type\":\"api\",\"message\":\"boom\",\"status\":600}";
    "{\"type\":\"api\",\"message\":\"boom\",\"status\":0}";
    "{\"type\":\"api\",\"message\":\"boom\",\"status\":-100}";
    "{\"type\":\"api\",\"message\":\"boom\",\"status\":200.0}";
    "{\"type\":\"api\",\"message\":\"boom\",\"status\":2e2}";
    "{\"type\":\"api\",\"message\":\"boom\",\"status\":200.5}";
    "{\"type\":\"api\",\"message\":\"boom\",\"status\":\"200\"}";
    "{\"type\":\"api\",\"message\":\"boom\",\"status\":null}";
    "{\"type\":\"api\",\"message\":\"boom\",\"status\":true}";
    "{\"type\":\"api\",\"message\":\"boom\",\"response\":{\"body\":\"oops\"}}";
    "{\"type\":\"api\",\"message\":\"boom\",\"response\":{\"body\":\"\"}}";
    "{\"type\":\"api\",\"message\":\"boom\",\"response\":{\"body\":\"b\",\"extra\":1}}";
    "{\"type\":\"api\",\"message\":\"boom\",\"response\":{}}";
    "{\"type\":\"api\",\"message\":\"boom\",\"response\":{\"body\":42}}";
    "{\"type\":\"api\",\"message\":\"boom\",\"response\":\"oops\"}";
    "{\"type\":\"api\",\"message\":\"boom\",\"response\":null}";
    "{\"type\":\"api\",\"message\":\"boom\",\"retryAfterMs\":0}";
    "{\"type\":\"api\",\"message\":\"boom\",\"retryAfterMs\":-1}";
    "{\"type\":\"api\",\"message\":\"boom\",\"retryAfterMs\":1500}";
    "{\"type\":\"api\",\"message\":\"boom\",\"retryAfterMs\":1.5}";
    "{\"type\":\"api\",\"message\":\"boom\",\"retryAfterMs\":\"100\"}";
    "{\"type\":\"api\",\"message\":\"boom\",\"retryAfterMs\":1e3}";
    "{\"type\":\"api\",\"message\":\"boom\",\"status\":503,\"response\":{\"body\":\"b\"},\"retryAfterMs\":250,\"future\":{\"x\":1},\"other\":\"drop\"}";
    "{\"type\":\"api\",\"message\":\"boom\",\"retryAfterMs\":-5,\"status\":99}";
    "{\"type\":\"api\",\"message\":\"boom\",\"status\":99,\"response\":{}}";
    "{\"message\":\"boom\"}";
    "{\"type\":\"api\"}";
    "{\"type\":1,\"message\":\"boom\"}";
    "{}";
    "[]";
    "null";
    "\"api\"";
    "{\"type\":\"api\",\"message\":\"boom\",\"status\":9007199254740993}";
  |] in
  Array.iteri (fun i s -> line "session_error" i (show_json_res (Schema_contracts.session_error_decode (parse s)))) cases

let run_finish_reason () =
  let cases = [|
    "\"stop\"";
    "\"length\"";
    "\"tool-calls\"";
    "\"content-filter\"";
    "\"error\"";
    "\"unknown\"";
    "\"tool_calls\"";
    "\"\"";
    "\"STOP\"";
    "null";
    "0";
    "[]";
  |] in
  Array.iteri (fun i s -> line "finish_reason" i (show_str_res (Schema_contracts.finish_reason_decode (parse s)))) cases

let run_step_failed () =
  let cases = [|
    "{}";
    "{\"finish\":\"content-filter\"}";
    "{\"finish\":\"stop\"}";
    "{\"finish\":\"\"}";
    "{\"finish\":null}";
    "{\"finish\":42}";
    "{\"other\":1}";
    "{\"finish\":\"content-filter\",\"x\":[true]}";
    "[]";
    "null";
    "\"content-filter\"";
  |] in
  Array.iteri (fun i s -> line "step_failed" i (show_json_res (Schema_contracts.step_failed_decode (parse s)))) cases

let run_reasoning_field () =
  let cases = [|
    "\"reasoning_content\"";
    "\" \"";
    "\"\"";
    "null";
    "42";
    "true";
    "{}";
    "[]";
  |] in
  Array.iteri (fun i s -> line "reasoning_field" i (show_str_res (Schema_contracts.reasoning_field_decode (parse s)))) cases

let run_model_compat () =
  let cases = [|
    "{}";
    "{\"reasoningField\":\"reasoning_content\"}";
    "{\"requireReasoning\":true,\"maxTokensField\":\"max_tokens\"}";
    "{\"reasoningField\":\"r\",\"requireReasoning\":true,\"maxTokensField\":\"m\",\"requireFinishReason\":false,\"requireAssistantAfterTool\":true,\"requireSignature\":true,\"supportsEffortUpdates\":false,\"supportsThinkingBlockBinding\":true}";
    "{\"bogus\":true}";
    "{\"reasoningField\":\"r\",\"bogus\":1}";
    "{\"requireReasoning\":\"yes\"}";
    "[]";
    "null";
    "\"x\"";
    "42";
  |] in
  Array.iteri (fun i s -> line "model_compat" i (show_json_res (Schema_contracts.model_compatibility_decode (parse s)))) cases

let run_provider_compaction () =
  let cases = [|
    "{\"type\":\"native\"}";
    "{\"type\":\"summary\"}";
    "{\"type\":\"other\"}";
    "{\"type\":\"\"}";
    "{}";
    "{\"type\":1}";
    "[]";
    "null";
    "{\"type\":\"native\",\"extra\":1}";
  |] in
  Array.iteri (fun i s -> line "provider_compaction" i (show_json_res (Schema_contracts.provider_compaction_decode (parse s)))) cases

let run_model_realtime () =
  let cases = [|
    "{\"protocol\":\"webrtc\"}";
    "{\"protocol\":\"\"}";
    "{\"protocol\":\"ws\",\"auth\":\"ephemeral\"}";
    "{\"protocol\":\"ws\",\"auth\":\"none\"}";
    "{\"protocol\":\"ws\",\"auth\":\"direct\"}";
    "{\"protocol\":\"ws\",\"auth\":\"bogus\"}";
    "{\"protocol\":\"ws\",\"auth\":null}";
    "{\"protocol\":\"ws\",\"auth\":1}";
    "{\"auth\":\"none\"}";
    "{}";
    "{\"protocol\":1}";
    "[]";
    "null";
  |] in
  Array.iteri (fun i s -> line "model_realtime" i (show_json_res (Schema_contracts.model_realtime_decode (parse s)))) cases

let run_policy () =
  let cases = [|
    "{\"action\":\"provider.use\",\"resource\":\"anthropic\",\"effect\":\"allow\"}";
    "{\"action\":\"tool.use\",\"resource\":\"bash\",\"effect\":\"deny\"}";
    "{\"action\":\"experimental.tool.auto\",\"resource\":\"x\",\"effect\":\"allow\"}";
    "{\"action\":\"experimental.permission.save\",\"resource\":\"x\",\"effect\":\"deny\"}";
    "{\"action\":\"experimental.server.pair\",\"resource\":\"x\",\"effect\":\"allow\"}";
    "{\"action\":\"integration.connect\",\"resource\":\"x\",\"effect\":\"allow\"}";
    "{\"action\":\"integration.use\",\"resource\":\"x\",\"effect\":\"allow\"}";
    "{\"action\":\"integration.use\",\"resource\":\"mcp:server1\",\"effect\":\"allow\"}";
    "{\"action\":\"integration.use\",\"resource\":\"skill:my-skill\",\"effect\":\"deny\"}";
    "{\"action\":\"integration.use\",\"resource\":\"plugin:p1\",\"effect\":\"allow\"}";
    "{\"action\":\"integration.use\",\"resource\":\"other:thing\",\"effect\":\"allow\"}";
    "{\"action\":\"integration.use\",\"resource\":\"mcp:\",\"effect\":\"allow\"}";
    "{\"action\":\"integration.use\",\"resource\":\":rest\",\"effect\":\"allow\"}";
    "{\"action\":\"integration.use\",\"resource\":\"mcp:a:b:c\",\"effect\":\"allow\"}";
    "{\"action\":\"integration.use\",\"resource\":\"MCP:server\",\"effect\":\"allow\"}";
    "{\"action\":\"mcp.use\",\"resource\":\"mcp:server\",\"effect\":\"allow\"}";
    "{\"action\":\"skill.use\",\"resource\":\"\",\"effect\":\"allow\"}";
    "{\"action\":\"plugin.use\",\"resource\":\"p\",\"effect\":\"allow\"}";
    "{\"action\":\"websearch.use\",\"resource\":\"*\",\"effect\":\"deny\"}";
    "{\"action\":\"bogus.use\",\"resource\":\"x\",\"effect\":\"allow\"}";
    "{\"action\":\"tool.use\",\"resource\":\"x\",\"effect\":\"maybe\"}";
    "{\"action\":\"tool.use\",\"resource\":\"x\",\"effect\":\"\"}";
    "{\"action\":\"tool.use\",\"effect\":\"allow\"}";
    "{\"resource\":\"x\",\"effect\":\"allow\"}";
    "{\"action\":\"tool.use\",\"resource\":\"x\"}";
    "{\"action\":\"tool.use\",\"resource\":\"x\",\"effect\":\"allow\",\"extra\":1}";
    "{\"action\":\"tool.use\",\"resource\":42,\"effect\":\"allow\"}";
    "{}";
    "[]";
    "null";
    "\"tool.use\"";
  |] in
  Array.iteri (fun i s -> line "policy" i (show_json_res (Schema_contracts.policy_decode (parse s)))) cases

let run_policies () =
  let cases = [|
    "[]";
    "[{\"action\":\"tool.use\",\"resource\":\"bash\",\"effect\":\"allow\"}]";
    "[{\"action\":\"integration.use\",\"resource\":\"mcp:s\",\"effect\":\"allow\"},{\"action\":\"skill.use\",\"resource\":\"k\",\"effect\":\"deny\"}]";
    "[{\"action\":\"tool.use\",\"resource\":\"bash\",\"effect\":\"allow\"},{\"action\":\"bogus\",\"resource\":\"x\",\"effect\":\"allow\"}]";
    "[{\"action\":\"bogus\",\"resource\":\"x\",\"effect\":\"allow\"},{\"action\":\"tool.use\",\"resource\":\"bash\",\"effect\":\"allow\"}]";
    "[null]";
    "[42]";
    "{}";
    "null";
    "\"x\"";
    "[{\"action\":\"integration.use\",\"resource\":\"plugin:p\",\"effect\":\"deny\"}]";
  |] in
  Array.iteri (fun i s -> line "policies" i (show_json_res (Schema_contracts.policies_decode (parse s)))) cases

let run_config_worktree () =
  let cases = [|
    "{\"directory\":\"/tmp/wt\"}";
    "{\"directory\":\"  /tmp  \"}";
    "{\"directory\":\"\"}";
    "{\"directory\":\"   \"}";
    "{\"directory\":\"\\t\\n\"}";
    "{\"directory\":42}";
    "{}";
    "[]";
    "null";
    "{\"directory\":\"/d\",\"strategy\":\"copy\"}";
  |] in
  Array.iteri (fun i s -> line "config_worktree" i (show_json_res (Schema_contracts.config_worktree_decode (parse s)))) cases

let run_config_websearch () =
  let cases = [|
    "false";
    "true";
    "{\"provider\":\"exa\"}";
    "{\"provider\":\"random\"}";
    "{\"provider\":\"\"}";
    "{\"provider\":\" \"}";
    "{\"provider\":42}";
    "{}";
    "null";
    "\"exa\"";
    "[]";
    "{\"provider\":\"exa\",\"extra\":1}";
  |] in
  Array.iteri (fun i s -> line "config_websearch" i (show_json_res (Schema_contracts.config_websearch_decode (parse s)))) cases

let run_mcp_catalog () =
  let cases = [|
    "{\"resources\":[],\"templates\":[]}";
    "{\"resources\":[{\"server\":\"s\",\"name\":\"n\",\"uri\":\"file:///x\"}],\"templates\":[{\"server\":\"s\",\"name\":\"t\",\"uriTemplate\":\"file:///{p}\"}]}";
    "{\"resources\":[{\"server\":\"s\",\"name\":\"n\"}],\"templates\":[]}";
    "{\"resources\":[],\"templates\":[{\"server\":\"s\",\"name\":\"t\",\"uri\":\"u\"}]}";
    "{\"resources\":[{\"server\":\"s\",\"name\":\"n\",\"uri\":42}],\"templates\":[]}";
    "{\"resources\":[{\"server\":\"\",\"name\":\"\",\"uri\":\"\"}],\"templates\":[]}";
    "{\"resources\":[{\"server\":\"s\",\"name\":\"n\",\"uri\":\"u\",\"extra\":1}],\"templates\":[]}";
    "{\"resources\":{},\"templates\":[]}";
    "{\"resources\":[]}";
    "{\"templates\":[]}";
    "{}";
    "[]";
    "null";
    "{\"resources\":[null],\"templates\":[]}";
    "{\"resources\":[],\"templates\":[],\"extra\":1}";
  |] in
  Array.iteri (fun i s -> line "mcp_catalog" i (show_json_res (Schema_contracts.mcp_resource_catalog_decode (parse s)))) cases

let run_mcp_content () =
  let cases = [|
    "{\"server\":\"s\",\"uri\":\"file:///x\",\"contents\":[]}";
    "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[{\"type\":\"text\",\"text\":\"hello\"}]}";
    "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[{\"type\":\"blob\",\"blob\":\"aGk=\"}]}";
    "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[{\"type\":\"text\",\"text\":\"a\"},{\"type\":\"blob\",\"blob\":\"b\"}]}";
    "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[{\"type\":\"text\"}]}";
    "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[{\"type\":\"blob\",\"text\":\"x\"}]}";
    "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[{\"type\":\"other\",\"text\":\"x\"}]}";
    "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[{\"text\":\"x\"}]}";
    "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[{\"type\":\"text\",\"text\":42}]}";
    "{\"server\":\"\",\"uri\":\"\",\"contents\":[]}";
    "{\"uri\":\"u\",\"contents\":[]}";
    "{\"server\":\"s\",\"contents\":[]}";
    "{\"server\":\"s\",\"uri\":\"u\"}";
    "{\"server\":\"s\",\"uri\":\"u\",\"contents\":{}}";
    "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[null]}";
    "{}";
    "[]";
    "null";
  |] in
  Array.iteri (fun i s -> line "mcp_content" i (show_json_res (Schema_contracts.mcp_resource_content_decode (parse s)))) cases

let run_go_action () =
  let cases = [|
    "{\"kind\":\"renew\",\"url\":\"https://opencode.ai/console/go\"}";
    "{\"kind\":\"pay\",\"url\":\"https://console.opencode.ai/pay\"}";
    "{\"kind\":\"update_payment\",\"url\":\"https://a.b.opencode.ai/x?y=1\"}";
    "{\"kind\":\"resume\",\"url\":\"https://opencode.ai\"}";
    "{\"kind\":\"extra_usage\",\"url\":\"https://opencode.ai/\"}";
    "{\"kind\":\"upgrade\",\"url\":\"http://opencode.ai/x\"}";
    "{\"kind\":\"add_balance\",\"url\":\"https://opencode.ai.evil.com/x\"}";
    "{\"kind\":\"renew\",\"url\":\"https://evilopencode.ai/x\"}";
    "{\"kind\":\"renew\",\"url\":\"https://opencode.ai@evil.com/x\"}";
    "{\"kind\":\"renew\",\"url\":\"https://user@opencode.ai/x\"}";
    "{\"kind\":\"renew\",\"url\":\"https://.opencode.ai/x\"}";
    "{\"kind\":\"renew\",\"url\":\"https://opencode.ai:443/x\"}";
    "{\"kind\":\"renew\",\"url\":\"https://sub.opencode.ai:8443/x\"}";
    "{\"kind\":\"renew\",\"url\":\"https://\"}";
    "{\"kind\":\"renew\",\"url\":\"https://opencode.ai \"}";
    "{\"kind\":\"renew\",\"url\":\"HTTPS://opencode.ai/x\"}";
    "{\"kind\":\"bogus\",\"url\":\"https://opencode.ai/x\"}";
    "{\"kind\":\"renew\"}";
    "{\"url\":\"https://opencode.ai/x\"}";
    "{\"kind\":\"renew\",\"url\":42}";
    "{}";
    "[]";
    "null";
    "\"renew\"";
    "{\"kind\":\"renew\",\"url\":\"https://opencode.ai/x\",\"extra\":1}";
  |] in
  Array.iteri (fun i s -> line "go_action" i (show_go_action (Schema_contracts.go_console_action (parse s)))) cases

let run_agent_color () =
  let cases = [|
    "red";
    "#ff0000";
    "";
    " ";
    "not-a-color!";
    "rgb(1,2,3)";
  |] in
  Array.iteri (fun i s -> line "agent_color" i (esc (Schema_contracts.agent_color_encode s))) cases

let run_model_valid () =
  let cases = [|
    "anthropic/claude";
    "a/b";
    "a/b/c";
    "a/b#c";
    "a/b/c#d";
    "noslash";
    "/model";
    "provider/";
    "provider/model#";
    "provider/model#a#b";
    "pro#vider/model";
    "";
    "/";
    "#";
    "a#";
    "#a/b";
    "a//b";
    "a/b# ";
    "a b/c d";
    "provider/model#variant-x_1";
  |] in
  Array.iteri (fun i s -> line "model_valid" i (show_bool (Schema_contracts.automation_model_valid s))) cases

let run_workspace_id () =
  let cases = [|
    "wrk_abc";
    "wrk_A-Z_0-9";
    "wrk_";
    "wrk";
    "wrk_a b";
    "wrk_a.b";
    "wrk_a/b";
    "WRK_abc";
    "wrk__";
    "wrk_-";
    " wrk_abc";
    "wrk_abc ";
    "";
    "org_abc";
    "wrk_é";
  |] in
  Array.iteri (fun i s -> line "workspace_id" i (show_bool (Schema_contracts.is_workspace_id s))) cases

let run_flag_registry () =
  let cases = [|
    "all";
    "all_flags";
    "experimental_x";
    "";
    "ALL";
    "all ";
    " all";
  |] in
  Array.iteri (fun i s -> line "flag_registry" i (show_bool (Schema_contracts.flag_registry_contains s))) cases

let run_go_workspace () =
  let cases = [|
    "org_abc";
    "wrk_abc";
    "org_";
    "wrk_";
    "org";
    "org_a b";
    "org_a.b";
    "ORG_abc";
    "org__x";
    "wrk_-x";
    "";
    "team_abc";
    "org_é";
  |] in
  Array.iteri (fun i s -> line "go_workspace" i (show_bool (Schema_contracts.go_workspace_valid s))) cases

let run_parse_iso () =
  let cases = [|
    "1970-01-01T00:00:00Z";
    "1970-01-01T00:00:00.000Z";
    "2027-01-10T00:00:00.000Z";
    "2024-02-29T12:34:56.789Z";
    "2023-02-29T00:00:00Z";
    "2000-02-29T00:00:00Z";
    "1900-02-29T00:00:00Z";
    "2024-02-30T00:00:00Z";
    "2024-13-01T00:00:00Z";
    "2024-00-10T00:00:00Z";
    "2024-01-32T00:00:00Z";
    "2024-01-00T00:00:00Z";
    "2024-01-01T24:00:00Z";
    "2024-01-01T23:59:60Z";
    "2024-01-01T00:00:00.1Z";
    "2024-01-01T00:00:00.12Z";
    "2024-01-01T00:00:00.1234Z";
    "2024-01-01T00:00:00.1239Z";
    "2024-01-01T00:00:00.9999Z";
    "2024-01-01T00:00:00.Z";
    "2024-01-01T00:00:00";
    "2024-01-01T00:00:00+09:00";
    "2024-01-01 00:00:00Z";
    "2024/01/01T00:00:00Z";
    "2024-01-01t00:00:00Z";
    "24-01-01T00:00:00Z";
    "2024-1-01T00:00:00Z";
    "";
    "not-a-date-at-all-here";
    "1969-12-31T23:59:59.999Z";
    "0001-01-01T00:00:00Z";
    "9999-12-31T23:59:59.999Z";
    "-001-01-01T00:00:00Z";
    "+202-01-01T00:00:00Z";
    "0x7e-01-01T00:00:00Z";
    "2_27-01-01T00:00:00Z";
    "2024-0x-01T00:00:00Z";
    "2024-01-01T00:00:00.000+00:00";
    "2024-01-01T00:00:00junk";
    "2024-03-01T00:00:00Z";
    "2024-12-31T23:59:59Z";
    "2038-01-19T03:14:07Z";
    "2100-03-01T00:00:00Z";
  |] in
  Array.iteri (fun i s -> line "parse_iso" i (show_opt_bits (Schema_contracts.parse_iso_ms s))) cases

let run_constants () =
  line "const" 0 ("vcs_base_sources=" ^ show_str_list vcs_base_sources);
  line "const" 1 ("vcs_modes=" ^ show_str_list vcs_modes);
  line "const" 2 ("finish_reasons=" ^ show_str_list finish_reasons);
  line "const" 3 ("model_compatibility_fields=" ^ show_str_list model_compatibility_fields);
  line "const" 4 ("realtime_auth_values=" ^ show_str_list realtime_auth_values);
  line "const" 5 ("policy_actions=" ^ show_str_list policy_actions);
  line "const" 6 ("legacy_session=" ^ show_str_list legacy_session_event_types);
  line "const" 7 ("legacy_transient=" ^ show_str_list legacy_transient_event_types);
  line "const" 8 ("go_action_kinds=" ^ show_str_list go_action_kinds);
  line "const" 9 ("session_error_identifier=" ^ esc session_error_identifier);
  line "const" 10 ("flag_wildcard=" ^ esc flag_wildcard);
  line "const" 11 ("event_inventory_len=" ^ string_of_int (List.length (event_inventory ())));
  let created = workspace_id_create () in
  line "const" 12 ("workspace_id_create=" ^ esc created);
  line "const" 13 ("workspace_id_create_valid=" ^ show_bool (is_workspace_id created))

let run_encodes () =
  line "encode" 0 (show_json (automation_target_encode (Session_target "ses_9")));
  line "encode" 1 (show_json (automation_target_encode (Subagent_target { subagent = "build"; model = None })));
  line "encode" 2 (show_json (automation_target_encode (Subagent_target { subagent = "build"; model = Some "p/m#v" })));
  line "encode" 3 (show_json (worktree_operation_error_encode ~message:"dirty" ()));
  line "encode" 4 (show_json (worktree_operation_error_encode ~message:"dirty" ~force_required:true ()));
  line "encode" 5 (show_json (worktree_operation_error_encode ~message:"" ~force_required:false ()));
  line "encode" 6 (show_json (event_log_synced_encode ~aggregate_id:"agg1" ()));
  line "encode" 7 (show_json (event_log_synced_encode ~aggregate_id:"agg1" ~seq:0 ()));
  line "encode" 8 (show_json (event_log_synced_encode ~aggregate_id:"" ~seq:(-3) ()))

let run_token () =
  let cases = [|
    [| Int64.float_of_bits (0L); Int64.float_of_bits (0L); Int64.float_of_bits (0L); Int64.float_of_bits (0L); Int64.float_of_bits (0L) |];
    [| Int64.float_of_bits (4609434218613702656L); Int64.float_of_bits (4611686018427387904L); Int64.float_of_bits (0L); Int64.float_of_bits (0L); Int64.float_of_bits (0L) |];
    [| Int64.float_of_bits (4611686018427387904L); Int64.float_of_bits (4611686018427387904L); Int64.float_of_bits (4611686018427387904L); Int64.float_of_bits (4611686018427387904L); Int64.float_of_bits (4611686018427387904L) |];
    [| Int64.float_of_bits (-9223372036854775808L); Int64.float_of_bits (0L); Int64.float_of_bits (0L); Int64.float_of_bits (0L); Int64.float_of_bits (0L) |];
    [| Int64.float_of_bits (-9223372036854775808L); Int64.float_of_bits (-9223372036854775808L); Int64.float_of_bits (-9223372036854775808L); Int64.float_of_bits (-9223372036854775808L); Int64.float_of_bits (-9223372036854775808L) |];
    [| Int64.float_of_bits (9218868437227405312L); Int64.float_of_bits (0L); Int64.float_of_bits (0L); Int64.float_of_bits (0L); Int64.float_of_bits (0L) |];
    [| Int64.float_of_bits (9218868437227405312L); Int64.float_of_bits (-4503599627370496L); Int64.float_of_bits (0L); Int64.float_of_bits (0L); Int64.float_of_bits (0L) |];
    [| Int64.float_of_bits (9221120237041090560L); Int64.float_of_bits (4609434218613702656L); Int64.float_of_bits (0L); Int64.float_of_bits (0L); Int64.float_of_bits (0L) |];
    [| Int64.float_of_bits (1L); Int64.float_of_bits (1L); Int64.float_of_bits (1L); Int64.float_of_bits (1L); Int64.float_of_bits (1L) |];
    [| Int64.float_of_bits (4669207308841189376L); Int64.float_of_bits (4609434218613702656L); Int64.float_of_bits (0L); Int64.float_of_bits (0L); Int64.float_of_bits (0L) |];
    [| Int64.float_of_bits (4845873199050653696L); Int64.float_of_bits (-4616189618054758400L); Int64.float_of_bits (4609434218613702656L); Int64.float_of_bits (0L); Int64.float_of_bits (0L) |];
    [| Int64.float_of_bits (4607182418800017408L); Int64.float_of_bits (4607182418800017408L); Int64.float_of_bits (4607182418800017408L); Int64.float_of_bits (4607182418800017408L); Int64.float_of_bits (4607182418800017408L) |];
  |] in
  Array.iteri
    (fun i a ->
      line "token" i
        (show_bits
           (token_usage_total
              { input = a.(0); output = a.(1); reasoning = a.(2);
                cache_read = a.(3); cache_write = a.(4) })))
    cases

let show_def d =
  d.type_ ^ "|"
  ^ (match d.durable with
     | None -> "-"
     | Some (agg, v) -> agg ^ "." ^ string_of_int v)
let run_events () =
  let scenarios = [|
    [  ];
    [ ephemeral_definition "session.created" ];
    [ durable_definition "a" ~aggregate:"agg" ~version:(1) ];
    [ durable_definition "a" ~aggregate:"agg" ~version:(1); durable_definition "b" ~aggregate:"agg" ~version:(1); ephemeral_definition "c" ];
    [ durable_definition "a" ~aggregate:"agg" ~version:(1); durable_definition "a" ~aggregate:"agg" ~version:(2) ];
    [ durable_definition "a" ~aggregate:"agg" ~version:(2); durable_definition "a" ~aggregate:"agg" ~version:(1) ];
    [ durable_definition "a" ~aggregate:"agg" ~version:(1); durable_definition "a" ~aggregate:"agg" ~version:(1) ];
    [ durable_definition "a" ~aggregate:"agg1" ~version:(1); durable_definition "b" ~aggregate:"agg" ~version:(5); durable_definition "a" ~aggregate:"agg2" ~version:(3); durable_definition "c" ~aggregate:"agg" ~version:(1) ];
    [ durable_definition "a" ~aggregate:"agg" ~version:(3); durable_definition "b" ~aggregate:"agg" ~version:(1); durable_definition "a" ~aggregate:"agg" ~version:(2) ];
    [ durable_definition "x" ~aggregate:"agg" ~version:(0); durable_definition "x" ~aggregate:"agg" ~version:(-1); durable_definition "y" ~aggregate:"agg" ~version:(-5) ];
    [ durable_definition "a" ~aggregate:"" ~version:(1); durable_definition "a" ~aggregate:"other" ~version:(1) ];
    [ durable_definition "dup" ~aggregate:"agg" ~version:(1); durable_definition "dup" ~aggregate:"agg" ~version:(1); durable_definition "dup" ~aggregate:"agg" ~version:(2); durable_definition "dup" ~aggregate:"agg" ~version:(2) ];
  |] in
  Array.iteri
    (fun i defs ->
      let latest = event_latest defs in
      line "event_latest" i
        ("[" ^ String.concat "," (List.map (fun (k, d) -> esc k ^ ":" ^ show_def d) latest) ^ "]");
      let dm = event_durable_map defs in
      line "event_durable" i
        ("[" ^ String.concat "," (List.map (fun (k, d) -> esc k ^ ":" ^ show_def d) dm) ^ "]"))
    scenarios

let show_refusal = function
  | None -> "none"
  | Some r ->
      "some workspace=" ^ show_opt_str r.workspace
      ^ " reason=" ^ show_opt_str r.reason
      ^ " resumes=" ^ show_opt_bits r.resumes_at_ms
      ^ " limit=" ^ show_opt_str r.limit_name
      ^ " product=" ^ show_opt_str r.product
      ^ " source=" ^ show_opt_str r.source
      ^ " action=" ^ show_go_action r.action
      ^ " secondary=" ^ show_go_action r.secondary

let run_refusal () =
  let cases = [|
    None;
    Some "";
    Some "not json";
    Some "{}";
    Some "[]";
    Some "null";
    Some "{\"metadata\":{}}";
    Some "{\"metadata\":{\"workspace\":\"org_abc\",\"reason\":\"lapsed\",\"resumesAt\":\"2027-01-10T00:00:00.000Z\",\"limitName\":\"weekly\",\"product\":\"go-plus\",\"source\":\"go_balance\"}}";
    Some "{\"metadata\":{\"workspace\":\"wrk_xyz-1\",\"reason\":\"none\",\"source\":\"balance\"}}";
    Some "{\"metadata\":{\"workspace\":\"team_abc\",\"reason\":\"bogus\",\"source\":\"other\"}}";
    Some "{\"metadata\":{\"workspace\":42,\"reason\":null,\"resumesAt\":\"junk\",\"limitName\":1,\"product\":true}}";
    Some "{\"metadata\":{\"reason\":\"upcoming\"}}";
    Some "{\"metadata\":{\"reason\":\"paused\"}}";
    Some "{\"metadata\":{\"reason\":\"ended\"}}";
    Some "{\"metadata\":{\"resumesAt\":\"2024-02-29T00:00:00.5Z\"}}";
    Some "{\"metadata\":{\"action\":{\"kind\":\"renew\",\"url\":\"https://opencode.ai/console/go\"},\"secondary\":{\"kind\":\"pay\",\"url\":\"https://console.opencode.ai/pay\"}}}";
    Some "{\"metadata\":{\"action\":{\"kind\":\"renew\",\"url\":\"https://evil.com/x\"},\"secondary\":{\"kind\":\"bogus\",\"url\":\"https://opencode.ai/x\"}}}";
    Some "{\"metadata\":\"nope\"}";
    Some "{\"metadata\":null}";
    Some "{\"other\":{}}";
    Some "{\"metadata\":{\"workspace\":\"org_\",\"product\":\"go-teams\"}}";
    Some "{\"metadata\":{\"limitName\":\"\",\"product\":\"\"}}";
  |] in
  Array.iteri (fun i s -> line "go_refusal" i (show_refusal (go_refusal_decode s))) cases

let run_plan_page () =
  let cases = [|
    None;
    Some "go-teams";
    Some "go-plus";
    Some "go";
    Some "";
    Some "GO-PLUS";
    Some "org_abc";
    Some "wrk_x";
  |] in
  Array.iteri (fun i s -> line "go_plan" i (esc (go_plan_name s))) cases;
  Array.iteri (fun i s -> line "go_page" i (esc (go_page s))) cases

let () =
  run_target_decode ();
  run_trigger_encode ();
  run_trigger_decode ();
  run_code_result ();
  run_vcs_base ();
  run_vcs_mode ();
  run_worktree_create ();
  run_worktree_remove ();
  run_worktree_directory ();
  run_session_error ();
  run_finish_reason ();
  run_step_failed ();
  run_reasoning_field ();
  run_model_compat ();
  run_provider_compaction ();
  run_model_realtime ();
  run_policy ();
  run_policies ();
  run_config_worktree ();
  run_config_websearch ();
  run_mcp_catalog ();
  run_mcp_content ();
  run_go_action ();
  run_agent_color ();
  run_model_valid ();
  run_workspace_id ();
  run_flag_registry ();
  run_go_workspace ();
  run_parse_iso ();
  run_constants ();
  run_encodes ();
  run_token ();
  run_events ();
  run_refusal ();
  run_plan_page ()
