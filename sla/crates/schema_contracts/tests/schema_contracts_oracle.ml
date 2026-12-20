(* Differential oracle for the schema_contracts crate. Drives
   the real lib/schema_contracts.ml + real lib/json.ml + real
   lib/model_ref.ml (copied verbatim by the runner); the only
   stub is Message.Identifier.ascending, fixed to the suffix
   the SLA harness injects into sc_workspace_id_create
   (message_stub.ml). The SLA harness mirrors every case below
   in the same order with the same input literal. *)

module S = Schema_contracts

let j s = Json.parse_exn s

let esc s =
  let buf = Buffer.create (String.length s + 8) in
  String.iter
    (fun c ->
      let code = Char.code c in
      if c = '"' then Buffer.add_string buf "\\\""
      else if c = '\\' then Buffer.add_string buf "\\\\"
      else if c = '\n' then Buffer.add_string buf "\\n"
      else if c = '\r' then Buffer.add_string buf "\\r"
      else if c = '\t' then Buffer.add_string buf "\\t"
      else if code >= 32 && code <= 126 then Buffer.add_char buf c
      else Buffer.add_string buf (Printf.sprintf "\\x%02x" code))
    s;
  Buffer.contents buf

let out name payload = Printf.printf "%s [%s]\n" name payload
let inp s = "in=" ^ esc s ^ " -> "
let show_bool b = if b then "true" else "false"
let show_opt_str = function Some s -> "some:" ^ esc s | None -> "none"
let show_opt_int = function
  | Some n -> "some:" ^ string_of_int n
  | None -> "none"
let show_float_bits f = Printf.sprintf "%016Lx" (Int64.bits_of_float f)
let show_opt_float = function
  | Some f -> "some:" ^ show_float_bits f
  | None -> "none"
let show_json v = esc (Json.to_string v)
let show_jr = function
  | Ok v -> "ok:" ^ show_json v
  | Error e -> "err:" ^ esc e
let show_sr = function
  | Ok v -> "ok:" ^ esc v
  | Error e -> "err:" ^ esc e
let show_str_list xs = "[" ^ String.concat ";" (List.map esc xs) ^ "]"
let show_target = function
  | S.Session_target s -> "session(" ^ esc s ^ ")"
  | S.Subagent_target { subagent; model } ->
      "subagent(" ^ esc subagent ^ "," ^ show_opt_str model ^ ")"
let show_target_r = function
  | Ok t -> "ok:" ^ show_target t
  | Error e -> "err:" ^ esc e
let show_def (d : S.event_definition) =
  esc d.type_
  ^ (match d.durable with
     | None -> "|eph"
     | Some (agg, v) -> "|dur:" ^ esc agg ^ ":" ^ string_of_int v)
let show_entries entries =
  "["
  ^ String.concat ";"
      (List.map (fun (k, d) -> esc k ^ "=" ^ show_def d) entries)
  ^ "]"
let show_action = function
  | Some (a : S.go_action) -> "some:" ^ esc a.kind ^ "@" ^ esc a.url
  | None -> "none"
let show_refusal = function
  | None -> "none"
  | Some (r : S.go_refusal) ->
      "some(ws=" ^ show_opt_str r.workspace ^ ",reason="
      ^ show_opt_str r.reason ^ ",resumes=" ^ show_opt_float r.resumes_at_ms
      ^ ",limit=" ^ show_opt_str r.limit_name ^ ",product="
      ^ show_opt_str r.product ^ ",source=" ^ show_opt_str r.source
      ^ ",action=" ^ show_action r.action ^ ",secondary="
      ^ show_action r.secondary ^ ")"

let () =

  out "color01" (inp "" ^ esc (S.agent_color_encode ""));
  out "color02" (inp "red" ^ esc (S.agent_color_encode "red"));
  out "color03" (inp "#ff0000" ^ esc (S.agent_color_encode "#ff0000"));
  out "color04" (inp "a b\tc" ^ esc (S.agent_color_encode "a b\tc"));
  out "color05" (inp "é🎨" ^ esc (S.agent_color_encode "é🎨"));
  out "color06" (inp "null" ^ esc (S.agent_color_encode "null"));
  out "hns01" (inp "" ^ show_bool (S.has_non_space ""));
  out "hns02" (inp " " ^ show_bool (S.has_non_space " "));
  out "hns03" (inp "\t\n\r " ^ show_bool (S.has_non_space "\t\n\r "));
  out "hns04" (inp " a" ^ show_bool (S.has_non_space " a"));
  out "hns05" (inp "a " ^ show_bool (S.has_non_space "a "));
  out "hns06" (inp " " ^ show_bool (S.has_non_space " "));
  out "hns07" (inp "x" ^ show_bool (S.has_non_space "x"));
  out "hns08" (inp "<vt>" ^ show_bool (S.has_non_space (String.make 1 (Char.chr 11))));
  out "hns09" (inp "<ff>" ^ show_bool (S.has_non_space (String.make 1 (Char.chr 12))));
  out "modelvalid01" (inp "a/b" ^ show_bool (S.automation_model_valid "a/b"));
  out "modelvalid02" (inp "a/b/c" ^ show_bool (S.automation_model_valid "a/b/c"));
  out "modelvalid03" (inp "a/b#v" ^ show_bool (S.automation_model_valid "a/b#v"));
  out "modelvalid04" (inp "a/b/c#v" ^ show_bool (S.automation_model_valid "a/b/c#v"));
  out "modelvalid05" (inp "" ^ show_bool (S.automation_model_valid ""));
  out "modelvalid06" (inp "a" ^ show_bool (S.automation_model_valid "a"));
  out "modelvalid07" (inp "/b" ^ show_bool (S.automation_model_valid "/b"));
  out "modelvalid08" (inp "a/" ^ show_bool (S.automation_model_valid "a/"));
  out "modelvalid09" (inp "a/#v" ^ show_bool (S.automation_model_valid "a/#v"));
  out "modelvalid10" (inp "a/b#" ^ show_bool (S.automation_model_valid "a/b#"));
  out "modelvalid11" (inp "a#b/c" ^ show_bool (S.automation_model_valid "a#b/c"));
  out "modelvalid12" (inp "a/b#v#w" ^ show_bool (S.automation_model_valid "a/b#v#w"));
  out "modelvalid13" (inp "#a/b" ^ show_bool (S.automation_model_valid "#a/b"));
  out "modelvalid14" (inp "a//b" ^ show_bool (S.automation_model_valid "a//b"));
  out "modelvalid15" (inp " / " ^ show_bool (S.automation_model_valid " / "));
  out "modelvalid16" (inp "é/mé#vé" ^ show_bool (S.automation_model_valid "é/mé#vé"));
  out "wsid01" (inp "wrk_a" ^ show_bool (S.is_workspace_id "wrk_a"));
  out "wsid02" (inp "wrk_" ^ show_bool (S.is_workspace_id "wrk_"));
  out "wsid03" (inp "wrk" ^ show_bool (S.is_workspace_id "wrk"));
  out "wsid04" (inp "wrk_ab-c_d9" ^ show_bool (S.is_workspace_id "wrk_ab-c_d9"));
  out "wsid05" (inp "wrk_a b" ^ show_bool (S.is_workspace_id "wrk_a b"));
  out "wsid06" (inp "wrk_a.b" ^ show_bool (S.is_workspace_id "wrk_a.b"));
  out "wsid07" (inp "WRK_abc" ^ show_bool (S.is_workspace_id "WRK_abc"));
  out "wsid08" (inp "wrk_é" ^ show_bool (S.is_workspace_id "wrk_é"));
  out "wsid09" (inp "xwrk_abc" ^ show_bool (S.is_workspace_id "xwrk_abc"));
  out "wsid10" (inp "wrk__" ^ show_bool (S.is_workspace_id "wrk__"));
  out "wsid11" (inp "wrk_-" ^ show_bool (S.is_workspace_id "wrk_-"));
  out "wsid12" (inp "" ^ show_bool (S.is_workspace_id ""));
  out "wsid13" (inp "wrk_a/b" ^ show_bool (S.is_workspace_id "wrk_a/b"));
  out "wscreate01" (esc (S.workspace_id_create ()));
  out "atarget01" (inp "{\"session\":\"s1\"}" ^ show_target_r (S.automation_target_decode (j "{\"session\":\"s1\"}")));
  out "atarget02" (inp "{\"session\":\"\"}" ^ show_target_r (S.automation_target_decode (j "{\"session\":\"\"}")));
  out "atarget03" (inp "{\"session\":1}" ^ show_target_r (S.automation_target_decode (j "{\"session\":1}")));
  out "atarget04" (inp "{\"session\":\"s\",\"extra\":1}" ^ show_target_r (S.automation_target_decode (j "{\"session\":\"s\",\"extra\":1}")));
  out "atarget05" (inp "{\"session\":\"s\",\"model\":\"a/b\"}" ^ show_target_r (S.automation_target_decode (j "{\"session\":\"s\",\"model\":\"a/b\"}")));
  out "atarget06" (inp "{\"subagent\":\"bot\"}" ^ show_target_r (S.automation_target_decode (j "{\"subagent\":\"bot\"}")));
  out "atarget07" (inp "{\"subagent\":\"bot\",\"model\":\"a/b\"}" ^ show_target_r (S.automation_target_decode (j "{\"subagent\":\"bot\",\"model\":\"a/b\"}")));
  out "atarget08" (inp "{\"subagent\":\"bot\",\"model\":\"a/b#v\"}" ^ show_target_r (S.automation_target_decode (j "{\"subagent\":\"bot\",\"model\":\"a/b#v\"}")));
  out "atarget09" (inp "{\"subagent\":\"bot\",\"model\":\"bad\"}" ^ show_target_r (S.automation_target_decode (j "{\"subagent\":\"bot\",\"model\":\"bad\"}")));
  out "atarget10" (inp "{\"subagent\":\"bot\",\"model\":\"\"}" ^ show_target_r (S.automation_target_decode (j "{\"subagent\":\"bot\",\"model\":\"\"}")));
  out "atarget11" (inp "{\"subagent\":\"bot\",\"model\":null}" ^ show_target_r (S.automation_target_decode (j "{\"subagent\":\"bot\",\"model\":null}")));
  out "atarget12" (inp "{\"subagent\":\"bot\",\"model\":3}" ^ show_target_r (S.automation_target_decode (j "{\"subagent\":\"bot\",\"model\":3}")));
  out "atarget13" (inp "{\"subagent\":\"\"}" ^ show_target_r (S.automation_target_decode (j "{\"subagent\":\"\"}")));
  out "atarget14" (inp "{\"subagent\":\"bot\",\"session\":\"s\"}" ^ show_target_r (S.automation_target_decode (j "{\"subagent\":\"bot\",\"session\":\"s\"}")));
  out "atarget15" (inp "{\"subagent\":\"bot\",\"x\":1}" ^ show_target_r (S.automation_target_decode (j "{\"subagent\":\"bot\",\"x\":1}")));
  out "atarget16" (inp "{}" ^ show_target_r (S.automation_target_decode (j "{}")));
  out "atarget17" (inp "[]" ^ show_target_r (S.automation_target_decode (j "[]")));
  out "atarget18" (inp "\"session\"" ^ show_target_r (S.automation_target_decode (j "\"session\"")));
  out "atarget19" (inp "null" ^ show_target_r (S.automation_target_decode (j "null")));
  out "atarget20" (inp "42" ^ show_target_r (S.automation_target_decode (j "42")));
  out "atarget21" (inp "true" ^ show_target_r (S.automation_target_decode (j "true")));
  out "atarget22" (inp "{\"subagent\":\" bot \",\"model\":\"a/b/c\"}" ^ show_target_r (S.automation_target_decode (j "{\"subagent\":\" bot \",\"model\":\"a/b/c\"}")));
  out "atarget23" (inp "{\"session\":\"s\",\"session\":\"t\"}" ^ show_target_r (S.automation_target_decode (j "{\"session\":\"s\",\"session\":\"t\"}")));
  out "atarget24" (inp "{\"subagent\":\"b\",\"model\":\"a/b\",\"model\":\"bad\"}" ^ show_target_r (S.automation_target_decode (j "{\"subagent\":\"b\",\"model\":\"a/b\",\"model\":\"bad\"}")));
  out "atargetenc01" (show_json (S.automation_target_encode (S.Session_target "s1")));
  out "atargetenc02" (show_json (S.automation_target_encode (S.Session_target "")));
  out "atargetenc03" (show_json (S.automation_target_encode (S.Subagent_target { subagent = "bot"; model = None })));
  out "atargetenc04" (show_json (S.automation_target_encode (S.Subagent_target { subagent = "bot"; model = Some "a/b#v" })));
  out "atargetenc05" (show_json (S.automation_target_encode (S.Subagent_target { subagent = ""; model = Some "" })));
  out "trigenc01" (inp "{\"type\":\"event\",\"args\":null}" ^ show_json (S.automation_trigger_encode (j "{\"type\":\"event\",\"args\":null}")));
  out "trigenc02" (inp "{\"a\":null,\"b\":1,\"c\":null}" ^ show_json (S.automation_trigger_encode (j "{\"a\":null,\"b\":1,\"c\":null}")));
  out "trigenc03" (inp "{\"a\":{\"b\":null}}" ^ show_json (S.automation_trigger_encode (j "{\"a\":{\"b\":null}}")));
  out "trigenc04" (inp "{}" ^ show_json (S.automation_trigger_encode (j "{}")));
  out "trigenc05" (inp "[]" ^ show_json (S.automation_trigger_encode (j "[]")));
  out "trigenc06" (inp "\"x\"" ^ show_json (S.automation_trigger_encode (j "\"x\"")));
  out "trigenc07" (inp "null" ^ show_json (S.automation_trigger_encode (j "null")));
  out "trigenc08" (inp "3" ^ show_json (S.automation_trigger_encode (j "3")));
  out "trigenc09" (inp "{\"a\":false,\"b\":0,\"c\":\"\"}" ^ show_json (S.automation_trigger_encode (j "{\"a\":false,\"b\":0,\"c\":\"\"}")));
  out "trigenc10" (inp "{\"a\":null,\"a\":2}" ^ show_json (S.automation_trigger_encode (j "{\"a\":null,\"a\":2}")));
  out "trigdec01" (inp "{\"type\":\"event\",\"server\":\"s\",\"event\":\"e\"}" ^ show_jr (S.automation_trigger_decode (j "{\"type\":\"event\",\"server\":\"s\",\"event\":\"e\"}")));
  out "trigdec02" (inp "{\"type\":\"event\",\"server\":\"s\",\"event\":\"e\",\"args\":{}}" ^ show_jr (S.automation_trigger_decode (j "{\"type\":\"event\",\"server\":\"s\",\"event\":\"e\",\"args\":{}}")));
  out "trigdec03" (inp "{\"type\":\"event\",\"server\":\"s\",\"event\":\"e\",\"args\":{\"x\":1}}" ^ show_jr (S.automation_trigger_decode (j "{\"type\":\"event\",\"server\":\"s\",\"event\":\"e\",\"args\":{\"x\":1}}")));
  out "trigdec04" (inp "{\"type\":\"event\",\"server\":\"s\",\"event\":\"e\",\"args\":null}" ^ show_jr (S.automation_trigger_decode (j "{\"type\":\"event\",\"server\":\"s\",\"event\":\"e\",\"args\":null}")));
  out "trigdec05" (inp "{\"type\":\"event\",\"server\":\"s\",\"event\":\"e\",\"args\":[]}" ^ show_jr (S.automation_trigger_decode (j "{\"type\":\"event\",\"server\":\"s\",\"event\":\"e\",\"args\":[]}")));
  out "trigdec06" (inp "{\"type\":\"event\",\"server\":\"\",\"event\":\"e\"}" ^ show_jr (S.automation_trigger_decode (j "{\"type\":\"event\",\"server\":\"\",\"event\":\"e\"}")));
  out "trigdec07" (inp "{\"type\":\"event\",\"server\":\"s\",\"event\":\"\"}" ^ show_jr (S.automation_trigger_decode (j "{\"type\":\"event\",\"server\":\"s\",\"event\":\"\"}")));
  out "trigdec08" (inp "{\"type\":\"event\",\"server\":\"s\"}" ^ show_jr (S.automation_trigger_decode (j "{\"type\":\"event\",\"server\":\"s\"}")));
  out "trigdec09" (inp "{\"type\":\"event\",\"event\":\"e\"}" ^ show_jr (S.automation_trigger_decode (j "{\"type\":\"event\",\"event\":\"e\"}")));
  out "trigdec10" (inp "{\"type\":\"event\",\"server\":1,\"event\":\"e\"}" ^ show_jr (S.automation_trigger_decode (j "{\"type\":\"event\",\"server\":1,\"event\":\"e\"}")));
  out "trigdec11" (inp "{\"type\":\"at\",\"when\":1}" ^ show_jr (S.automation_trigger_decode (j "{\"type\":\"at\",\"when\":1}")));
  out "trigdec12" (inp "{\"type\":\"every\"}" ^ show_jr (S.automation_trigger_decode (j "{\"type\":\"every\"}")));
  out "trigdec13" (inp "{\"type\":\"cron\",\"x\":null}" ^ show_jr (S.automation_trigger_decode (j "{\"type\":\"cron\",\"x\":null}")));
  out "trigdec14" (inp "{\"type\":\"AT\"}" ^ show_jr (S.automation_trigger_decode (j "{\"type\":\"AT\"}")));
  out "trigdec15" (inp "{\"type\":\"\"}" ^ show_jr (S.automation_trigger_decode (j "{\"type\":\"\"}")));
  out "trigdec16" (inp "{}" ^ show_jr (S.automation_trigger_decode (j "{}")));
  out "trigdec17" (inp "{\"type\":1}" ^ show_jr (S.automation_trigger_decode (j "{\"type\":1}")));
  out "trigdec18" (inp "\"event\"" ^ show_jr (S.automation_trigger_decode (j "\"event\"")));
  out "trigdec19" (inp "[]" ^ show_jr (S.automation_trigger_decode (j "[]")));
  out "trigdec20" (inp "null" ^ show_jr (S.automation_trigger_decode (j "null")));
  out "trigdec21" (inp "{\"type\":\"event\",\"server\":\" \",\"event\":\" \"}" ^ show_jr (S.automation_trigger_decode (j "{\"type\":\"event\",\"server\":\" \",\"event\":\" \"}")));
  out "coderes01" (inp "null" ^ show_jr (S.automation_code_result_decode (j "null")));
  out "coderes02" (inp "{}" ^ show_jr (S.automation_code_result_decode (j "{}")));
  out "coderes03" (inp "{\"state\":\"done\"}" ^ show_jr (S.automation_code_result_decode (j "{\"state\":\"done\"}")));
  out "coderes04" (inp "{\"state\":123,\"done\":true}" ^ show_jr (S.automation_code_result_decode (j "{\"state\":123,\"done\":true}")));
  out "coderes05" (inp "{\"done\":false}" ^ show_jr (S.automation_code_result_decode (j "{\"done\":false}")));
  out "coderes06" (inp "{\"done\":null}" ^ show_jr (S.automation_code_result_decode (j "{\"done\":null}")));
  out "coderes07" (inp "{\"done\":\"yes\"}" ^ show_jr (S.automation_code_result_decode (j "{\"done\":\"yes\"}")));
  out "coderes08" (inp "{\"done\":1}" ^ show_jr (S.automation_code_result_decode (j "{\"done\":1}")));
  out "coderes09" (inp "{\"extra\":1}" ^ show_jr (S.automation_code_result_decode (j "{\"extra\":1}")));
  out "coderes10" (inp "{\"send\":{\"prompt\":\"hi\"}}" ^ show_jr (S.automation_code_result_decode (j "{\"send\":{\"prompt\":\"hi\"}}")));
  out "coderes11" (inp "{\"send\":{\"prompt\":\"  \"}}" ^ show_jr (S.automation_code_result_decode (j "{\"send\":{\"prompt\":\"  \"}}")));
  out "coderes12" (inp "{\"send\":{\"prompt\":\"\"}}" ^ show_jr (S.automation_code_result_decode (j "{\"send\":{\"prompt\":\"\"}}")));
  out "coderes13" (inp "{\"send\":{\"prompt\":\"\\t\\n x\"}}" ^ show_jr (S.automation_code_result_decode (j "{\"send\":{\"prompt\":\"\\t\\n x\"}}")));
  out "coderes14" (inp "{\"send\":{}}" ^ show_jr (S.automation_code_result_decode (j "{\"send\":{}}")));
  out "coderes15" (inp "{\"send\":{\"prompt\":1}}" ^ show_jr (S.automation_code_result_decode (j "{\"send\":{\"prompt\":1}}")));
  out "coderes16" (inp "{\"send\":{\"prompt\":\"hi\",\"x\":1}}" ^ show_jr (S.automation_code_result_decode (j "{\"send\":{\"prompt\":\"hi\",\"x\":1}}")));
  out "coderes17" (inp "{\"send\":{\"prompt\":\"hi\",\"to\":{\"subagent\":\"bot\"}}}" ^ show_jr (S.automation_code_result_decode (j "{\"send\":{\"prompt\":\"hi\",\"to\":{\"subagent\":\"bot\"}}}")));
  out "coderes18" (inp "{\"send\":{\"prompt\":\"hi\",\"to\":{\"subagent\":\" \"}}}" ^ show_jr (S.automation_code_result_decode (j "{\"send\":{\"prompt\":\"hi\",\"to\":{\"subagent\":\" \"}}}")));
  out "coderes19" (inp "{\"send\":{\"prompt\":\"hi\",\"to\":{\"subagent\":\"bot\",\"model\":\"a/b\"}}}" ^ show_jr (S.automation_code_result_decode (j "{\"send\":{\"prompt\":\"hi\",\"to\":{\"subagent\":\"bot\",\"model\":\"a/b\"}}}")));
  out "coderes20" (inp "{\"send\":{\"prompt\":\"hi\",\"to\":{\"subagent\":\"bot\",\"model\":\"bad\"}}}" ^ show_jr (S.automation_code_result_decode (j "{\"send\":{\"prompt\":\"hi\",\"to\":{\"subagent\":\"bot\",\"model\":\"bad\"}}}")));
  out "coderes21" (inp "{\"send\":{\"prompt\":\"hi\",\"to\":{\"subagent\":\"bot\",\"model\":null}}}" ^ show_jr (S.automation_code_result_decode (j "{\"send\":{\"prompt\":\"hi\",\"to\":{\"subagent\":\"bot\",\"model\":null}}}")));
  out "coderes22" (inp "{\"send\":{\"prompt\":\"hi\",\"to\":{\"model\":\"a/b\"}}}" ^ show_jr (S.automation_code_result_decode (j "{\"send\":{\"prompt\":\"hi\",\"to\":{\"model\":\"a/b\"}}}")));
  out "coderes23" (inp "{\"send\":{\"prompt\":\"hi\",\"to\":{\"subagent\":\"bot\",\"x\":1}}}" ^ show_jr (S.automation_code_result_decode (j "{\"send\":{\"prompt\":\"hi\",\"to\":{\"subagent\":\"bot\",\"x\":1}}}")));
  out "coderes24" (inp "{\"send\":{\"prompt\":\"hi\",\"to\":null}}" ^ show_jr (S.automation_code_result_decode (j "{\"send\":{\"prompt\":\"hi\",\"to\":null}}")));
  out "coderes25" (inp "{\"send\":{\"prompt\":\"hi\",\"to\":\"bot\"}}" ^ show_jr (S.automation_code_result_decode (j "{\"send\":{\"prompt\":\"hi\",\"to\":\"bot\"}}")));
  out "coderes26" (inp "{\"send\":null}" ^ show_jr (S.automation_code_result_decode (j "{\"send\":null}")));
  out "coderes27" (inp "{\"send\":\"hi\"}" ^ show_jr (S.automation_code_result_decode (j "{\"send\":\"hi\"}")));
  out "coderes28" (inp "{\"send\":[]}" ^ show_jr (S.automation_code_result_decode (j "{\"send\":[]}")));
  out "coderes29" (inp "{\"state\":\"x\",\"done\":true,\"send\":{\"prompt\":\"p\",\"to\":{\"subagent\":\"b\",\"model\":\"p/m#v\"}}}" ^ show_jr (S.automation_code_result_decode (j "{\"state\":\"x\",\"done\":true,\"send\":{\"prompt\":\"p\",\"to\":{\"subagent\":\"b\",\"model\":\"p/m#v\"}}}")));
  out "coderes30" (inp "[]" ^ show_jr (S.automation_code_result_decode (j "[]")));
  out "coderes31" (inp "\"x\"" ^ show_jr (S.automation_code_result_decode (j "\"x\"")));
  out "coderes32" (inp "42" ^ show_jr (S.automation_code_result_decode (j "42")));
  out "coderes33" (inp "true" ^ show_jr (S.automation_code_result_decode (j "true")));
  out "token01" (inp "0.0,0.0,0.0,0.0,0.0" ^ show_float_bits (S.token_usage_total { S.input = 0.0; output = 0.0; reasoning = 0.0; cache_read = 0.0; cache_write = 0.0 }));
  out "token02" (inp "1.0,2.0,3.0,4.0,5.0" ^ show_float_bits (S.token_usage_total { S.input = 1.0; output = 2.0; reasoning = 3.0; cache_read = 4.0; cache_write = 5.0 }));
  out "token03" (inp "0.1,0.2,0.3,0.4,0.5" ^ show_float_bits (S.token_usage_total { S.input = 0.1; output = 0.2; reasoning = 0.3; cache_read = 0.4; cache_write = 0.5 }));
  out "token04" (inp "-1.5,2.5,-0.0,0.0,100.25" ^ show_float_bits (S.token_usage_total { S.input = -1.5; output = 2.5; reasoning = -0.0; cache_read = 0.0; cache_write = 100.25 }));
  out "token05" (inp "1e308,1e308,0.0,0.0,0.0" ^ show_float_bits (S.token_usage_total { S.input = 1e308; output = 1e308; reasoning = 0.0; cache_read = 0.0; cache_write = 0.0 }));
  out "token06" (inp "5e-324,5e-324,0.0,0.0,0.0" ^ show_float_bits (S.token_usage_total { S.input = 5e-324; output = 5e-324; reasoning = 0.0; cache_read = 0.0; cache_write = 0.0 }));
  out "token07" (inp "9007199254740992.0,1.0,1.0,0.0,0.0" ^ show_float_bits (S.token_usage_total { S.input = 9007199254740992.0; output = 1.0; reasoning = 1.0; cache_read = 0.0; cache_write = 0.0 }));
  out "vcsconst01" (show_str_list (S.vcs_base_sources));
  out "vcsconst02" (show_str_list (S.vcs_modes));
  out "vcsbase01" (inp "{\"name\":\"main\",\"ref\":\"abc\",\"source\":\"reflog\"}" ^ show_jr (S.vcs_base_decode (j "{\"name\":\"main\",\"ref\":\"abc\",\"source\":\"reflog\"}")));
  out "vcsbase02" (inp "{\"name\":\"\",\"ref\":\"\",\"source\":\"default\"}" ^ show_jr (S.vcs_base_decode (j "{\"name\":\"\",\"ref\":\"\",\"source\":\"default\"}")));
  out "vcsbase03" (inp "{\"name\":\"m\",\"ref\":\"r\",\"source\":\"other\"}" ^ show_jr (S.vcs_base_decode (j "{\"name\":\"m\",\"ref\":\"r\",\"source\":\"other\"}")));
  out "vcsbase04" (inp "{\"name\":\"m\",\"ref\":\"r\"}" ^ show_jr (S.vcs_base_decode (j "{\"name\":\"m\",\"ref\":\"r\"}")));
  out "vcsbase05" (inp "{\"name\":\"m\",\"source\":\"reflog\"}" ^ show_jr (S.vcs_base_decode (j "{\"name\":\"m\",\"source\":\"reflog\"}")));
  out "vcsbase06" (inp "{\"ref\":\"r\",\"source\":\"reflog\"}" ^ show_jr (S.vcs_base_decode (j "{\"ref\":\"r\",\"source\":\"reflog\"}")));
  out "vcsbase07" (inp "{\"name\":1,\"ref\":\"r\",\"source\":\"reflog\"}" ^ show_jr (S.vcs_base_decode (j "{\"name\":1,\"ref\":\"r\",\"source\":\"reflog\"}")));
  out "vcsbase08" (inp "{\"name\":\"m\",\"ref\":\"r\",\"source\":\"REFLOG\"}" ^ show_jr (S.vcs_base_decode (j "{\"name\":\"m\",\"ref\":\"r\",\"source\":\"REFLOG\"}")));
  out "vcsbase09" (inp "{\"name\":\"m\",\"ref\":\"r\",\"source\":\"reflog\",\"extra\":[1]}" ^ show_jr (S.vcs_base_decode (j "{\"name\":\"m\",\"ref\":\"r\",\"source\":\"reflog\",\"extra\":[1]}")));
  out "vcsbase10" (inp "{}" ^ show_jr (S.vcs_base_decode (j "{}")));
  out "vcsbase11" (inp "[]" ^ show_jr (S.vcs_base_decode (j "[]")));
  out "vcsbase12" (inp "null" ^ show_jr (S.vcs_base_decode (j "null")));
  out "vcsmode01" (inp "\"working\"" ^ show_sr (S.vcs_mode_decode (j "\"working\"")));
  out "vcsmode02" (inp "\"branch\"" ^ show_sr (S.vcs_mode_decode (j "\"branch\"")));
  out "vcsmode03" (inp "\"committed\"" ^ show_sr (S.vcs_mode_decode (j "\"committed\"")));
  out "vcsmode04" (inp "\"Working\"" ^ show_sr (S.vcs_mode_decode (j "\"Working\"")));
  out "vcsmode05" (inp "\"\"" ^ show_sr (S.vcs_mode_decode (j "\"\"")));
  out "vcsmode06" (inp "\" working\"" ^ show_sr (S.vcs_mode_decode (j "\" working\"")));
  out "vcsmode07" (inp "1" ^ show_sr (S.vcs_mode_decode (j "1")));
  out "vcsmode08" (inp "null" ^ show_sr (S.vcs_mode_decode (j "null")));
  out "vcsmode09" (inp "{}" ^ show_sr (S.vcs_mode_decode (j "{}")));
  out "vcsmode10" (inp "[\"working\"]" ^ show_sr (S.vcs_mode_decode (j "[\"working\"]")));
  out "vcsmode11" (inp "true" ^ show_sr (S.vcs_mode_decode (j "true")));
  out "wtcreate01" (inp "{\"projectID\":\"p\"}" ^ show_jr (S.worktree_create_input_decode (j "{\"projectID\":\"p\"}")));
  out "wtcreate02" (inp "{\"projectID\":\"\"}" ^ show_jr (S.worktree_create_input_decode (j "{\"projectID\":\"\"}")));
  out "wtcreate03" (inp "{\"projectID\":\"p\",\"name\":\"x\"}" ^ show_jr (S.worktree_create_input_decode (j "{\"projectID\":\"p\",\"name\":\"x\"}")));
  out "wtcreate04" (inp "{\"projectID\":\"p\",\"strategy\":\"s\"}" ^ show_jr (S.worktree_create_input_decode (j "{\"projectID\":\"p\",\"strategy\":\"s\"}")));
  out "wtcreate05" (inp "{\"projectID\":\"p\",\"location\":\"/x\"}" ^ show_jr (S.worktree_create_input_decode (j "{\"projectID\":\"p\",\"location\":\"/x\"}")));
  out "wtcreate06" (inp "{\"projectID\":\"p\",\"strategy\":null}" ^ show_jr (S.worktree_create_input_decode (j "{\"projectID\":\"p\",\"strategy\":null}")));
  out "wtcreate07" (inp "{\"strategy\":\"s\"}" ^ show_jr (S.worktree_create_input_decode (j "{\"strategy\":\"s\"}")));
  out "wtcreate08" (inp "{\"projectID\":1}" ^ show_jr (S.worktree_create_input_decode (j "{\"projectID\":1}")));
  out "wtcreate09" (inp "{}" ^ show_jr (S.worktree_create_input_decode (j "{}")));
  out "wtcreate10" (inp "[]" ^ show_jr (S.worktree_create_input_decode (j "[]")));
  out "wtcreate11" (inp "null" ^ show_jr (S.worktree_create_input_decode (j "null")));
  out "wtcreate12" (inp "\"p\"" ^ show_jr (S.worktree_create_input_decode (j "\"p\"")));
  out "wtremove01" (inp "{\"projectID\":\"p\",\"directory\":\"/d\"}" ^ show_jr (S.worktree_remove_input_decode (j "{\"projectID\":\"p\",\"directory\":\"/d\"}")));
  out "wtremove02" (inp "{\"projectID\":\"\",\"directory\":\"\"}" ^ show_jr (S.worktree_remove_input_decode (j "{\"projectID\":\"\",\"directory\":\"\"}")));
  out "wtremove03" (inp "{\"projectID\":\"p\"}" ^ show_jr (S.worktree_remove_input_decode (j "{\"projectID\":\"p\"}")));
  out "wtremove04" (inp "{\"directory\":\"/d\"}" ^ show_jr (S.worktree_remove_input_decode (j "{\"directory\":\"/d\"}")));
  out "wtremove05" (inp "{\"projectID\":\"p\",\"directory\":1}" ^ show_jr (S.worktree_remove_input_decode (j "{\"projectID\":\"p\",\"directory\":1}")));
  out "wtremove06" (inp "{}" ^ show_jr (S.worktree_remove_input_decode (j "{}")));
  out "wtremove07" (inp "null" ^ show_jr (S.worktree_remove_input_decode (j "null")));
  out "wtdir01" (inp "{\"directory\":\"/d\",\"strategy\":\"s\"}" ^ show_jr (S.worktree_directory_decode (j "{\"directory\":\"/d\",\"strategy\":\"s\"}")));
  out "wtdir02" (inp "{\"directory\":\"\",\"strategy\":\"\"}" ^ show_jr (S.worktree_directory_decode (j "{\"directory\":\"\",\"strategy\":\"\"}")));
  out "wtdir03" (inp "{\"directory\":\"/d\"}" ^ show_jr (S.worktree_directory_decode (j "{\"directory\":\"/d\"}")));
  out "wtdir04" (inp "{\"strategy\":\"s\"}" ^ show_jr (S.worktree_directory_decode (j "{\"strategy\":\"s\"}")));
  out "wtdir05" (inp "{\"directory\":\"/d\",\"strategy\":null}" ^ show_jr (S.worktree_directory_decode (j "{\"directory\":\"/d\",\"strategy\":null}")));
  out "wtdir06" (inp "{}" ^ show_jr (S.worktree_directory_decode (j "{}")));
  out "wtdir07" (inp "[]" ^ show_jr (S.worktree_directory_decode (j "[]")));
  out "wterr01" (inp "boom" ^ show_json (S.worktree_operation_error_encode ~message:"boom" ()));
  out "wterr02" (inp "boom" ^ show_json (S.worktree_operation_error_encode ~message:"boom" ~force_required:true ()));
  out "wterr03" (inp "" ^ show_json (S.worktree_operation_error_encode ~message:"" ~force_required:false ()));
  out "wterr04" (inp "a\"b\\c" ^ show_json (S.worktree_operation_error_encode ~message:"a\"b\\c" ()));
  out "sesserrid01" (esc (S.session_error_identifier));
  out "sesserr01" (inp "{\"type\":\"T\",\"message\":\"m\"}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\"}")));
  out "sesserr02" (inp "{\"type\":\"\",\"message\":\"\"}" ^ show_jr (S.session_error_decode (j "{\"type\":\"\",\"message\":\"\"}")));
  out "sesserr03" (inp "{\"type\":\"T\",\"message\":\"m\",\"status\":200}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"status\":200}")));
  out "sesserr04" (inp "{\"type\":\"T\",\"message\":\"m\",\"status\":100}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"status\":100}")));
  out "sesserr05" (inp "{\"type\":\"T\",\"message\":\"m\",\"status\":599}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"status\":599}")));
  out "sesserr06" (inp "{\"type\":\"T\",\"message\":\"m\",\"status\":99}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"status\":99}")));
  out "sesserr07" (inp "{\"type\":\"T\",\"message\":\"m\",\"status\":600}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"status\":600}")));
  out "sesserr08" (inp "{\"type\":\"T\",\"message\":\"m\",\"status\":200.0}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"status\":200.0}")));
  out "sesserr09" (inp "{\"type\":\"T\",\"message\":\"m\",\"status\":2e2}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"status\":2e2}")));
  out "sesserr10" (inp "{\"type\":\"T\",\"message\":\"m\",\"status\":200.5}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"status\":200.5}")));
  out "sesserr11" (inp "{\"type\":\"T\",\"message\":\"m\",\"status\":\"200\"}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"status\":\"200\"}")));
  out "sesserr12" (inp "{\"type\":\"T\",\"message\":\"m\",\"status\":null}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"status\":null}")));
  out "sesserr13" (inp "{\"type\":\"T\",\"message\":\"m\",\"status\":-200}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"status\":-200}")));
  out "sesserr14" (inp "{\"type\":\"T\",\"message\":\"m\",\"status\":9007199254740992}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"status\":9007199254740992}")));
  out "sesserr15" (inp "{\"type\":\"T\",\"message\":\"m\",\"response\":{\"body\":\"b\"}}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"response\":{\"body\":\"b\"}}")));
  out "sesserr16" (inp "{\"type\":\"T\",\"message\":\"m\",\"response\":{\"body\":\"\",\"extra\":1}}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"response\":{\"body\":\"\",\"extra\":1}}")));
  out "sesserr17" (inp "{\"type\":\"T\",\"message\":\"m\",\"response\":{}}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"response\":{}}")));
  out "sesserr18" (inp "{\"type\":\"T\",\"message\":\"m\",\"response\":{\"body\":1}}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"response\":{\"body\":1}}")));
  out "sesserr19" (inp "{\"type\":\"T\",\"message\":\"m\",\"response\":\"b\"}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"response\":\"b\"}")));
  out "sesserr20" (inp "{\"type\":\"T\",\"message\":\"m\",\"response\":null}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"response\":null}")));
  out "sesserr21" (inp "{\"type\":\"T\",\"message\":\"m\",\"retryAfterMs\":0}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"retryAfterMs\":0}")));
  out "sesserr22" (inp "{\"type\":\"T\",\"message\":\"m\",\"retryAfterMs\":1500}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"retryAfterMs\":1500}")));
  out "sesserr23" (inp "{\"type\":\"T\",\"message\":\"m\",\"retryAfterMs\":-1}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"retryAfterMs\":-1}")));
  out "sesserr24" (inp "{\"type\":\"T\",\"message\":\"m\",\"retryAfterMs\":1.5}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"retryAfterMs\":1.5}")));
  out "sesserr25" (inp "{\"type\":\"T\",\"message\":\"m\",\"retryAfterMs\":1e3}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"retryAfterMs\":1e3}")));
  out "sesserr26" (inp "{\"type\":\"T\",\"message\":\"m\",\"status\":500,\"response\":{\"body\":\"b\"},\"retryAfterMs\":5,\"future\":{\"x\":1}}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"status\":500,\"response\":{\"body\":\"b\"},\"retryAfterMs\":5,\"future\":{\"x\":1}}")));
  out "sesserr27" (inp "{\"type\":\"T\",\"message\":\"m\",\"status\":1,\"response\":{},\"retryAfterMs\":-1}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"status\":1,\"response\":{},\"retryAfterMs\":-1}")));
  out "sesserr28" (inp "{\"type\":\"T\",\"message\":\"m\",\"response\":{},\"retryAfterMs\":-1}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"response\":{},\"retryAfterMs\":-1}")));
  out "sesserr29" (inp "{\"message\":\"m\"}" ^ show_jr (S.session_error_decode (j "{\"message\":\"m\"}")));
  out "sesserr30" (inp "{\"type\":\"T\"}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\"}")));
  out "sesserr31" (inp "{\"type\":1,\"message\":\"m\"}" ^ show_jr (S.session_error_decode (j "{\"type\":1,\"message\":\"m\"}")));
  out "sesserr32" (inp "{}" ^ show_jr (S.session_error_decode (j "{}")));
  out "sesserr33" (inp "[]" ^ show_jr (S.session_error_decode (j "[]")));
  out "sesserr34" (inp "null" ^ show_jr (S.session_error_decode (j "null")));
  out "sesserr35" (inp "\"x\"" ^ show_jr (S.session_error_decode (j "\"x\"")));
  out "sesserr36" (inp "{\"type\":\"T\",\"message\":\"m\",\"status\":200,\"status\":404}" ^ show_jr (S.session_error_decode (j "{\"type\":\"T\",\"message\":\"m\",\"status\":200,\"status\":404}")));
  out "asint01" (inp "0" ^ show_opt_int (Json.as_int (j "0")));
  out "asint02" (inp "-0" ^ show_opt_int (Json.as_int (j "-0")));
  out "asint03" (inp "1" ^ show_opt_int (Json.as_int (j "1")));
  out "asint04" (inp "-1" ^ show_opt_int (Json.as_int (j "-1")));
  out "asint05" (inp "1.0" ^ show_opt_int (Json.as_int (j "1.0")));
  out "asint06" (inp "1.5" ^ show_opt_int (Json.as_int (j "1.5")));
  out "asint07" (inp "1e2" ^ show_opt_int (Json.as_int (j "1e2")));
  out "asint08" (inp "1E+2" ^ show_opt_int (Json.as_int (j "1E+2")));
  out "asint09" (inp "9007199254740991" ^ show_opt_int (Json.as_int (j "9007199254740991")));
  out "asint10" (inp "9007199254740992" ^ show_opt_int (Json.as_int (j "9007199254740992")));
  out "asint11" (inp "-9007199254740991" ^ show_opt_int (Json.as_int (j "-9007199254740991")));
  out "asint12" (inp "1e15" ^ show_opt_int (Json.as_int (j "1e15")));
  out "asint13" (inp "123456789.0" ^ show_opt_int (Json.as_int (j "123456789.0")));
  out "asint14" (inp "\"5\"" ^ show_opt_int (Json.as_int (j "\"5\"")));
  out "asint15" (inp "null" ^ show_opt_int (Json.as_int (j "null")));
  out "asint16" (inp "true" ^ show_opt_int (Json.as_int (j "true")));
  out "asint17" (inp "[]" ^ show_opt_int (Json.as_int (j "[]")));
  out "asint18" (inp "{}" ^ show_opt_int (Json.as_int (j "{}")));
  out "asint19" (inp "0.5e1" ^ show_opt_int (Json.as_int (j "0.5e1")));
  out "asint20" (inp "5e-1" ^ show_opt_int (Json.as_int (j "5e-1")));
  out "asint21" (inp "100000000000000000000" ^ show_opt_int (Json.as_int (j "100000000000000000000")));
  out "finishconst01" (show_str_list (S.finish_reasons));
  out "finish01" (inp "\"stop\"" ^ show_sr (S.finish_reason_decode (j "\"stop\"")));
  out "finish02" (inp "\"length\"" ^ show_sr (S.finish_reason_decode (j "\"length\"")));
  out "finish03" (inp "\"tool-calls\"" ^ show_sr (S.finish_reason_decode (j "\"tool-calls\"")));
  out "finish04" (inp "\"content-filter\"" ^ show_sr (S.finish_reason_decode (j "\"content-filter\"")));
  out "finish05" (inp "\"error\"" ^ show_sr (S.finish_reason_decode (j "\"error\"")));
  out "finish06" (inp "\"unknown\"" ^ show_sr (S.finish_reason_decode (j "\"unknown\"")));
  out "finish07" (inp "\"Stop\"" ^ show_sr (S.finish_reason_decode (j "\"Stop\"")));
  out "finish08" (inp "\"\"" ^ show_sr (S.finish_reason_decode (j "\"\"")));
  out "finish09" (inp "\"tool_calls\"" ^ show_sr (S.finish_reason_decode (j "\"tool_calls\"")));
  out "finish10" (inp "1" ^ show_sr (S.finish_reason_decode (j "1")));
  out "finish11" (inp "null" ^ show_sr (S.finish_reason_decode (j "null")));
  out "finish12" (inp "{}" ^ show_sr (S.finish_reason_decode (j "{}")));
  out "stepfail01" (inp "{}" ^ show_jr (S.step_failed_decode (j "{}")));
  out "stepfail02" (inp "{\"finish\":\"content-filter\"}" ^ show_jr (S.step_failed_decode (j "{\"finish\":\"content-filter\"}")));
  out "stepfail03" (inp "{\"finish\":\"stop\"}" ^ show_jr (S.step_failed_decode (j "{\"finish\":\"stop\"}")));
  out "stepfail04" (inp "{\"finish\":null}" ^ show_jr (S.step_failed_decode (j "{\"finish\":null}")));
  out "stepfail05" (inp "{\"finish\":1}" ^ show_jr (S.step_failed_decode (j "{\"finish\":1}")));
  out "stepfail06" (inp "{\"finish\":\"\"}" ^ show_jr (S.step_failed_decode (j "{\"finish\":\"\"}")));
  out "stepfail07" (inp "{\"other\":1}" ^ show_jr (S.step_failed_decode (j "{\"other\":1}")));
  out "stepfail08" (inp "[]" ^ show_jr (S.step_failed_decode (j "[]")));
  out "stepfail09" (inp "\"x\"" ^ show_jr (S.step_failed_decode (j "\"x\"")));
  out "stepfail10" (inp "null" ^ show_jr (S.step_failed_decode (j "null")));
  out "stepfail11" (inp "42" ^ show_jr (S.step_failed_decode (j "42")));
  out "stepfail12" (inp "{\"finish\":\"content-filter\",\"x\":[1]}" ^ show_jr (S.step_failed_decode (j "{\"finish\":\"content-filter\",\"x\":[1]}")));
  out "reasoning01" (inp "\"reasoning_content\"" ^ show_sr (S.reasoning_field_decode (j "\"reasoning_content\"")));
  out "reasoning02" (inp "\" \"" ^ show_sr (S.reasoning_field_decode (j "\" \"")));
  out "reasoning03" (inp "\"\"" ^ show_sr (S.reasoning_field_decode (j "\"\"")));
  out "reasoning04" (inp "1" ^ show_sr (S.reasoning_field_decode (j "1")));
  out "reasoning05" (inp "null" ^ show_sr (S.reasoning_field_decode (j "null")));
  out "reasoning06" (inp "{}" ^ show_sr (S.reasoning_field_decode (j "{}")));
  out "reasoning07" (inp "true" ^ show_sr (S.reasoning_field_decode (j "true")));
  out "compatconst01" (show_str_list (S.model_compatibility_fields));
  out "compat01" (inp "{}" ^ show_jr (S.model_compatibility_decode (j "{}")));
  out "compat02" (inp "{\"reasoningField\":\"r\"}" ^ show_jr (S.model_compatibility_decode (j "{\"reasoningField\":\"r\"}")));
  out "compat03" (inp "{\"reasoningField\":\"r\",\"requireReasoning\":true,\"maxTokensField\":\"m\",\"requireFinishReason\":false,\"requireAssistantAfterTool\":true,\"requireSignature\":true,\"supportsEffortUpdates\":false,\"supportsThinkingBlockBinding\":true}" ^ show_jr (S.model_compatibility_decode (j "{\"reasoningField\":\"r\",\"requireReasoning\":true,\"maxTokensField\":\"m\",\"requireFinishReason\":false,\"requireAssistantAfterTool\":true,\"requireSignature\":true,\"supportsEffortUpdates\":false,\"supportsThinkingBlockBinding\":true}")));
  out "compat04" (inp "{\"unknown\":1}" ^ show_jr (S.model_compatibility_decode (j "{\"unknown\":1}")));
  out "compat05" (inp "{\"reasoningField\":\"r\",\"unknown\":null}" ^ show_jr (S.model_compatibility_decode (j "{\"reasoningField\":\"r\",\"unknown\":null}")));
  out "compat06" (inp "{\"ReasoningField\":\"r\"}" ^ show_jr (S.model_compatibility_decode (j "{\"ReasoningField\":\"r\"}")));
  out "compat07" (inp "[]" ^ show_jr (S.model_compatibility_decode (j "[]")));
  out "compat08" (inp "null" ^ show_jr (S.model_compatibility_decode (j "null")));
  out "compat09" (inp "\"x\"" ^ show_jr (S.model_compatibility_decode (j "\"x\"")));
  out "compat10" (inp "1" ^ show_jr (S.model_compatibility_decode (j "1")));
  out "compaction01" (inp "{\"type\":\"native\"}" ^ show_jr (S.provider_compaction_decode (j "{\"type\":\"native\"}")));
  out "compaction02" (inp "{\"type\":\"summary\"}" ^ show_jr (S.provider_compaction_decode (j "{\"type\":\"summary\"}")));
  out "compaction03" (inp "{\"type\":\"Native\"}" ^ show_jr (S.provider_compaction_decode (j "{\"type\":\"Native\"}")));
  out "compaction04" (inp "{\"type\":\"\"}" ^ show_jr (S.provider_compaction_decode (j "{\"type\":\"\"}")));
  out "compaction05" (inp "{}" ^ show_jr (S.provider_compaction_decode (j "{}")));
  out "compaction06" (inp "{\"type\":1}" ^ show_jr (S.provider_compaction_decode (j "{\"type\":1}")));
  out "compaction07" (inp "[]" ^ show_jr (S.provider_compaction_decode (j "[]")));
  out "compaction08" (inp "null" ^ show_jr (S.provider_compaction_decode (j "null")));
  out "compaction09" (inp "{\"type\":\"native\",\"extra\":1}" ^ show_jr (S.provider_compaction_decode (j "{\"type\":\"native\",\"extra\":1}")));
  out "realtimeconst01" (show_str_list (S.realtime_auth_values));
  out "realtime01" (inp "{\"protocol\":\"webrtc\"}" ^ show_jr (S.model_realtime_decode (j "{\"protocol\":\"webrtc\"}")));
  out "realtime02" (inp "{\"protocol\":\"\"}" ^ show_jr (S.model_realtime_decode (j "{\"protocol\":\"\"}")));
  out "realtime03" (inp "{\"protocol\":\"p\",\"auth\":\"ephemeral\"}" ^ show_jr (S.model_realtime_decode (j "{\"protocol\":\"p\",\"auth\":\"ephemeral\"}")));
  out "realtime04" (inp "{\"protocol\":\"p\",\"auth\":\"none\"}" ^ show_jr (S.model_realtime_decode (j "{\"protocol\":\"p\",\"auth\":\"none\"}")));
  out "realtime05" (inp "{\"protocol\":\"p\",\"auth\":\"direct\"}" ^ show_jr (S.model_realtime_decode (j "{\"protocol\":\"p\",\"auth\":\"direct\"}")));
  out "realtime06" (inp "{\"protocol\":\"p\",\"auth\":\"oauth\"}" ^ show_jr (S.model_realtime_decode (j "{\"protocol\":\"p\",\"auth\":\"oauth\"}")));
  out "realtime07" (inp "{\"protocol\":\"p\",\"auth\":null}" ^ show_jr (S.model_realtime_decode (j "{\"protocol\":\"p\",\"auth\":null}")));
  out "realtime08" (inp "{\"protocol\":\"p\",\"auth\":1}" ^ show_jr (S.model_realtime_decode (j "{\"protocol\":\"p\",\"auth\":1}")));
  out "realtime09" (inp "{\"auth\":\"none\"}" ^ show_jr (S.model_realtime_decode (j "{\"auth\":\"none\"}")));
  out "realtime10" (inp "{\"protocol\":1,\"auth\":\"none\"}" ^ show_jr (S.model_realtime_decode (j "{\"protocol\":1,\"auth\":\"none\"}")));
  out "realtime11" (inp "{}" ^ show_jr (S.model_realtime_decode (j "{}")));
  out "realtime12" (inp "[]" ^ show_jr (S.model_realtime_decode (j "[]")));
  out "realtime13" (inp "null" ^ show_jr (S.model_realtime_decode (j "null")));
  out "policyconst01" (show_str_list (S.policy_actions));
  out "policy01" (inp "{\"action\":\"provider.use\",\"resource\":\"openai\",\"effect\":\"allow\"}" ^ show_jr (S.policy_decode (j "{\"action\":\"provider.use\",\"resource\":\"openai\",\"effect\":\"allow\"}")));
  out "policy02" (inp "{\"action\":\"tool.use\",\"resource\":\"\",\"effect\":\"deny\"}" ^ show_jr (S.policy_decode (j "{\"action\":\"tool.use\",\"resource\":\"\",\"effect\":\"deny\"}")));
  out "policy03" (inp "{\"action\":\"integration.use\",\"resource\":\"mcp:server1\",\"effect\":\"allow\"}" ^ show_jr (S.policy_decode (j "{\"action\":\"integration.use\",\"resource\":\"mcp:server1\",\"effect\":\"allow\"}")));
  out "policy04" (inp "{\"action\":\"integration.use\",\"resource\":\"skill:lint\",\"effect\":\"deny\"}" ^ show_jr (S.policy_decode (j "{\"action\":\"integration.use\",\"resource\":\"skill:lint\",\"effect\":\"deny\"}")));
  out "policy05" (inp "{\"action\":\"integration.use\",\"resource\":\"plugin:p1\",\"effect\":\"allow\"}" ^ show_jr (S.policy_decode (j "{\"action\":\"integration.use\",\"resource\":\"plugin:p1\",\"effect\":\"allow\"}")));
  out "policy06" (inp "{\"action\":\"integration.use\",\"resource\":\"other:x\",\"effect\":\"allow\"}" ^ show_jr (S.policy_decode (j "{\"action\":\"integration.use\",\"resource\":\"other:x\",\"effect\":\"allow\"}")));
  out "policy07" (inp "{\"action\":\"integration.use\",\"resource\":\"mcp\",\"effect\":\"allow\"}" ^ show_jr (S.policy_decode (j "{\"action\":\"integration.use\",\"resource\":\"mcp\",\"effect\":\"allow\"}")));
  out "policy08" (inp "{\"action\":\"integration.use\",\"resource\":\"mcp:\",\"effect\":\"allow\"}" ^ show_jr (S.policy_decode (j "{\"action\":\"integration.use\",\"resource\":\"mcp:\",\"effect\":\"allow\"}")));
  out "policy09" (inp "{\"action\":\"integration.use\",\"resource\":\":x\",\"effect\":\"allow\"}" ^ show_jr (S.policy_decode (j "{\"action\":\"integration.use\",\"resource\":\":x\",\"effect\":\"allow\"}")));
  out "policy10" (inp "{\"action\":\"integration.use\",\"resource\":\"mcp:a:b\",\"effect\":\"allow\"}" ^ show_jr (S.policy_decode (j "{\"action\":\"integration.use\",\"resource\":\"mcp:a:b\",\"effect\":\"allow\"}")));
  out "policy11" (inp "{\"action\":\"mcp.use\",\"resource\":\"mcp:x\",\"effect\":\"allow\"}" ^ show_jr (S.policy_decode (j "{\"action\":\"mcp.use\",\"resource\":\"mcp:x\",\"effect\":\"allow\"}")));
  out "policy12" (inp "{\"action\":\"experimental.tool.auto\",\"resource\":\"r\",\"effect\":\"allow\"}" ^ show_jr (S.policy_decode (j "{\"action\":\"experimental.tool.auto\",\"resource\":\"r\",\"effect\":\"allow\"}")));
  out "policy13" (inp "{\"action\":\"experimental.permission.save\",\"resource\":\"r\",\"effect\":\"deny\"}" ^ show_jr (S.policy_decode (j "{\"action\":\"experimental.permission.save\",\"resource\":\"r\",\"effect\":\"deny\"}")));
  out "policy14" (inp "{\"action\":\"experimental.server.pair\",\"resource\":\"r\",\"effect\":\"allow\"}" ^ show_jr (S.policy_decode (j "{\"action\":\"experimental.server.pair\",\"resource\":\"r\",\"effect\":\"allow\"}")));
  out "policy15" (inp "{\"action\":\"integration.connect\",\"resource\":\"r\",\"effect\":\"allow\"}" ^ show_jr (S.policy_decode (j "{\"action\":\"integration.connect\",\"resource\":\"r\",\"effect\":\"allow\"}")));
  out "policy16" (inp "{\"action\":\"skill.use\",\"resource\":\"r\",\"effect\":\"allow\"}" ^ show_jr (S.policy_decode (j "{\"action\":\"skill.use\",\"resource\":\"r\",\"effect\":\"allow\"}")));
  out "policy17" (inp "{\"action\":\"plugin.use\",\"resource\":\"r\",\"effect\":\"deny\"}" ^ show_jr (S.policy_decode (j "{\"action\":\"plugin.use\",\"resource\":\"r\",\"effect\":\"deny\"}")));
  out "policy18" (inp "{\"action\":\"websearch.use\",\"resource\":\"r\",\"effect\":\"allow\"}" ^ show_jr (S.policy_decode (j "{\"action\":\"websearch.use\",\"resource\":\"r\",\"effect\":\"allow\"}")));
  out "policy19" (inp "{\"action\":\"unknown.use\",\"resource\":\"r\",\"effect\":\"allow\"}" ^ show_jr (S.policy_decode (j "{\"action\":\"unknown.use\",\"resource\":\"r\",\"effect\":\"allow\"}")));
  out "policy20" (inp "{\"action\":\"tool.use\",\"resource\":\"r\",\"effect\":\"maybe\"}" ^ show_jr (S.policy_decode (j "{\"action\":\"tool.use\",\"resource\":\"r\",\"effect\":\"maybe\"}")));
  out "policy21" (inp "{\"action\":\"tool.use\",\"resource\":\"r\",\"effect\":\"Allow\"}" ^ show_jr (S.policy_decode (j "{\"action\":\"tool.use\",\"resource\":\"r\",\"effect\":\"Allow\"}")));
  out "policy22" (inp "{\"action\":\"tool.use\",\"effect\":\"allow\"}" ^ show_jr (S.policy_decode (j "{\"action\":\"tool.use\",\"effect\":\"allow\"}")));
  out "policy23" (inp "{\"resource\":\"r\",\"effect\":\"allow\"}" ^ show_jr (S.policy_decode (j "{\"resource\":\"r\",\"effect\":\"allow\"}")));
  out "policy24" (inp "{\"action\":\"tool.use\",\"resource\":\"r\"}" ^ show_jr (S.policy_decode (j "{\"action\":\"tool.use\",\"resource\":\"r\"}")));
  out "policy25" (inp "{\"action\":1,\"resource\":\"r\",\"effect\":\"allow\"}" ^ show_jr (S.policy_decode (j "{\"action\":1,\"resource\":\"r\",\"effect\":\"allow\"}")));
  out "policy26" (inp "{\"action\":\"tool.use\",\"resource\":\"r\",\"effect\":\"allow\",\"extra\":1}" ^ show_jr (S.policy_decode (j "{\"action\":\"tool.use\",\"resource\":\"r\",\"effect\":\"allow\",\"extra\":1}")));
  out "policy27" (inp "{}" ^ show_jr (S.policy_decode (j "{}")));
  out "policy28" (inp "[]" ^ show_jr (S.policy_decode (j "[]")));
  out "policy29" (inp "null" ^ show_jr (S.policy_decode (j "null")));
  out "policies01" (inp "[]" ^ show_jr (S.policies_decode (j "[]")));
  out "policies02" (inp "[{\"action\":\"tool.use\",\"resource\":\"r\",\"effect\":\"allow\"}]" ^ show_jr (S.policies_decode (j "[{\"action\":\"tool.use\",\"resource\":\"r\",\"effect\":\"allow\"}]")));
  out "policies03" (inp "[{\"action\":\"integration.use\",\"resource\":\"skill:s\",\"effect\":\"deny\"},{\"action\":\"provider.use\",\"resource\":\"p\",\"effect\":\"allow\"}]" ^ show_jr (S.policies_decode (j "[{\"action\":\"integration.use\",\"resource\":\"skill:s\",\"effect\":\"deny\"},{\"action\":\"provider.use\",\"resource\":\"p\",\"effect\":\"allow\"}]")));
  out "policies04" (inp "[{\"action\":\"tool.use\",\"resource\":\"r\",\"effect\":\"allow\"},{\"action\":\"bad\",\"resource\":\"r\",\"effect\":\"allow\"}]" ^ show_jr (S.policies_decode (j "[{\"action\":\"tool.use\",\"resource\":\"r\",\"effect\":\"allow\"},{\"action\":\"bad\",\"resource\":\"r\",\"effect\":\"allow\"}]")));
  out "policies05" (inp "[{\"action\":\"bad\",\"resource\":\"r\",\"effect\":\"allow\"},{\"action\":\"tool.use\",\"resource\":\"r\",\"effect\":\"allow\"}]" ^ show_jr (S.policies_decode (j "[{\"action\":\"bad\",\"resource\":\"r\",\"effect\":\"allow\"},{\"action\":\"tool.use\",\"resource\":\"r\",\"effect\":\"allow\"}]")));
  out "policies06" (inp "[1]" ^ show_jr (S.policies_decode (j "[1]")));
  out "policies07" (inp "{}" ^ show_jr (S.policies_decode (j "{}")));
  out "policies08" (inp "null" ^ show_jr (S.policies_decode (j "null")));
  out "policies09" (inp "\"x\"" ^ show_jr (S.policies_decode (j "\"x\"")));
  out "cfgwt01" (inp "{\"directory\":\"/x\"}" ^ show_jr (S.config_worktree_decode (j "{\"directory\":\"/x\"}")));
  out "cfgwt02" (inp "{\"directory\":\" x \"}" ^ show_jr (S.config_worktree_decode (j "{\"directory\":\" x \"}")));
  out "cfgwt03" (inp "{\"directory\":\"\"}" ^ show_jr (S.config_worktree_decode (j "{\"directory\":\"\"}")));
  out "cfgwt04" (inp "{\"directory\":\"   \"}" ^ show_jr (S.config_worktree_decode (j "{\"directory\":\"   \"}")));
  out "cfgwt05" (inp "{\"directory\":\"\\t\\n\"}" ^ show_jr (S.config_worktree_decode (j "{\"directory\":\"\\t\\n\"}")));
  out "cfgwt06" (inp "{\"directory\":1}" ^ show_jr (S.config_worktree_decode (j "{\"directory\":1}")));
  out "cfgwt07" (inp "{}" ^ show_jr (S.config_worktree_decode (j "{}")));
  out "cfgwt08" (inp "[]" ^ show_jr (S.config_worktree_decode (j "[]")));
  out "cfgwt09" (inp "null" ^ show_jr (S.config_worktree_decode (j "null")));
  out "cfgwt10" (inp "{\"directory\":\"/x\",\"extra\":1}" ^ show_jr (S.config_worktree_decode (j "{\"directory\":\"/x\",\"extra\":1}")));
  out "cfgws01" (inp "false" ^ show_jr (S.config_websearch_decode (j "false")));
  out "cfgws02" (inp "true" ^ show_jr (S.config_websearch_decode (j "true")));
  out "cfgws03" (inp "{\"provider\":\"exa\"}" ^ show_jr (S.config_websearch_decode (j "{\"provider\":\"exa\"}")));
  out "cfgws04" (inp "{\"provider\":\"random\"}" ^ show_jr (S.config_websearch_decode (j "{\"provider\":\"random\"}")));
  out "cfgws05" (inp "{\"provider\":\"\"}" ^ show_jr (S.config_websearch_decode (j "{\"provider\":\"\"}")));
  out "cfgws06" (inp "{\"provider\":1}" ^ show_jr (S.config_websearch_decode (j "{\"provider\":1}")));
  out "cfgws07" (inp "{}" ^ show_jr (S.config_websearch_decode (j "{}")));
  out "cfgws08" (inp "null" ^ show_jr (S.config_websearch_decode (j "null")));
  out "cfgws09" (inp "\"exa\"" ^ show_jr (S.config_websearch_decode (j "\"exa\"")));
  out "cfgws10" (inp "0" ^ show_jr (S.config_websearch_decode (j "0")));
  out "cfgws11" (inp "[]" ^ show_jr (S.config_websearch_decode (j "[]")));
  out "cfgws12" (inp "{\"provider\":\"exa\",\"extra\":1}" ^ show_jr (S.config_websearch_decode (j "{\"provider\":\"exa\",\"extra\":1}")));
  out "flagwild01" (esc (S.flag_wildcard));
  out "flagreg01" (inp "all" ^ show_bool (S.flag_registry_contains "all"));
  out "flagreg02" (inp "all_flags" ^ show_bool (S.flag_registry_contains "all_flags"));
  out "flagreg03" (inp "beta" ^ show_bool (S.flag_registry_contains "beta"));
  out "flagreg04" (inp "" ^ show_bool (S.flag_registry_contains ""));
  out "flagreg05" (inp "ALL" ^ show_bool (S.flag_registry_contains "ALL"));
  out "flagreg06" (inp "all " ^ show_bool (S.flag_registry_contains "all "));
  out "flagreg07" (inp "all_flags2" ^ show_bool (S.flag_registry_contains "all_flags2"));
  out "events01_latest" (show_entries (S.event_latest []));
  out "events01_map" (show_entries (S.event_durable_map []));
  out "events02_latest" (show_entries (S.event_latest [S.ephemeral_definition "a"]));
  out "events02_map" (show_entries (S.event_durable_map [S.ephemeral_definition "a"]));
  out "events03_latest" (show_entries (S.event_latest [S.durable_definition "a" ~aggregate:"agg" ~version:(1)]));
  out "events03_map" (show_entries (S.event_durable_map [S.durable_definition "a" ~aggregate:"agg" ~version:(1)]));
  out "events04_latest" (show_entries (S.event_latest [S.durable_definition "a" ~aggregate:"agg" ~version:(1); S.durable_definition "a" ~aggregate:"agg" ~version:(2); S.durable_definition "a" ~aggregate:"agg" ~version:(1)]));
  out "events04_map" (show_entries (S.event_durable_map [S.durable_definition "a" ~aggregate:"agg" ~version:(1); S.durable_definition "a" ~aggregate:"agg" ~version:(2); S.durable_definition "a" ~aggregate:"agg" ~version:(1)]));
  out "events05_latest" (show_entries (S.event_latest [S.durable_definition "a" ~aggregate:"agg" ~version:(2); S.durable_definition "a" ~aggregate:"agg" ~version:(1)]));
  out "events05_map" (show_entries (S.event_durable_map [S.durable_definition "a" ~aggregate:"agg" ~version:(2); S.durable_definition "a" ~aggregate:"agg" ~version:(1)]));
  out "events06_latest" (show_entries (S.event_latest [S.durable_definition "a" ~aggregate:"agg" ~version:(1); S.durable_definition "b" ~aggregate:"agg" ~version:(1); S.durable_definition "a" ~aggregate:"agg2" ~version:(3); S.ephemeral_definition "c"; S.durable_definition "b" ~aggregate:"agg" ~version:(1)]));
  out "events06_map" (show_entries (S.event_durable_map [S.durable_definition "a" ~aggregate:"agg" ~version:(1); S.durable_definition "b" ~aggregate:"agg" ~version:(1); S.durable_definition "a" ~aggregate:"agg2" ~version:(3); S.ephemeral_definition "c"; S.durable_definition "b" ~aggregate:"agg" ~version:(1)]));
  out "events07_latest" (show_entries (S.event_latest [S.durable_definition "x.y" ~aggregate:"agg" ~version:(0); S.durable_definition "x.y" ~aggregate:"agg" ~version:(-1); S.durable_definition "z" ~aggregate:"a" ~version:(100)]));
  out "events07_map" (show_entries (S.event_durable_map [S.durable_definition "x.y" ~aggregate:"agg" ~version:(0); S.durable_definition "x.y" ~aggregate:"agg" ~version:(-1); S.durable_definition "z" ~aggregate:"a" ~version:(100)]));
  out "events08_latest" (show_entries (S.event_latest [S.durable_definition "a" ~aggregate:"" ~version:(1); S.durable_definition "" ~aggregate:"agg" ~version:(1)]));
  out "events08_map" (show_entries (S.event_durable_map [S.durable_definition "a" ~aggregate:"" ~version:(1); S.durable_definition "" ~aggregate:"agg" ~version:(1)]));
  out "eventinv01" (string_of_int (List.length (S.event_inventory ())));
  out "synced01" (inp "agg1" ^ show_json (S.event_log_synced_encode ~aggregate_id:"agg1" ()));
  out "synced02" (inp "agg1" ^ show_json (S.event_log_synced_encode ~aggregate_id:"agg1" ~seq:0 ()));
  out "synced03" (inp "" ^ show_json (S.event_log_synced_encode ~aggregate_id:"" ~seq:(-5) ()));
  out "synced04" (inp "a\"b" ^ show_json (S.event_log_synced_encode ~aggregate_id:"a\"b" ~seq:123456 ()));
  out "legacyconst01" (show_str_list (S.legacy_session_event_types));
  out "legacyconst02" (show_str_list (S.legacy_transient_event_types));
  out "mcpcat01" (inp "{\"resources\":[],\"templates\":[]}" ^ show_jr (S.mcp_resource_catalog_decode (j "{\"resources\":[],\"templates\":[]}")));
  out "mcpcat02" (inp "{\"resources\":[{\"server\":\"s\",\"name\":\"n\",\"uri\":\"u\"}],\"templates\":[{\"server\":\"s\",\"name\":\"n\",\"uriTemplate\":\"u/{x}\"}]}" ^ show_jr (S.mcp_resource_catalog_decode (j "{\"resources\":[{\"server\":\"s\",\"name\":\"n\",\"uri\":\"u\"}],\"templates\":[{\"server\":\"s\",\"name\":\"n\",\"uriTemplate\":\"u/{x}\"}]}")));
  out "mcpcat03" (inp "{\"resources\":[{\"server\":\"s\",\"name\":\"n\"}],\"templates\":[]}" ^ show_jr (S.mcp_resource_catalog_decode (j "{\"resources\":[{\"server\":\"s\",\"name\":\"n\"}],\"templates\":[]}")));
  out "mcpcat04" (inp "{\"resources\":[],\"templates\":[{\"server\":\"s\",\"name\":\"n\",\"uri\":\"u\"}]}" ^ show_jr (S.mcp_resource_catalog_decode (j "{\"resources\":[],\"templates\":[{\"server\":\"s\",\"name\":\"n\",\"uri\":\"u\"}]}")));
  out "mcpcat05" (inp "{\"resources\":[{\"server\":\"s\",\"name\":\"\",\"uri\":\"\"}],\"templates\":[]}" ^ show_jr (S.mcp_resource_catalog_decode (j "{\"resources\":[{\"server\":\"s\",\"name\":\"\",\"uri\":\"\"}],\"templates\":[]}")));
  out "mcpcat06" (inp "{\"resources\":[{\"server\":1,\"name\":\"n\",\"uri\":\"u\"}],\"templates\":[]}" ^ show_jr (S.mcp_resource_catalog_decode (j "{\"resources\":[{\"server\":1,\"name\":\"n\",\"uri\":\"u\"}],\"templates\":[]}")));
  out "mcpcat07" (inp "{\"resources\":{},\"templates\":[]}" ^ show_jr (S.mcp_resource_catalog_decode (j "{\"resources\":{},\"templates\":[]}")));
  out "mcpcat08" (inp "{\"resources\":[]}" ^ show_jr (S.mcp_resource_catalog_decode (j "{\"resources\":[]}")));
  out "mcpcat09" (inp "{\"templates\":[]}" ^ show_jr (S.mcp_resource_catalog_decode (j "{\"templates\":[]}")));
  out "mcpcat10" (inp "{}" ^ show_jr (S.mcp_resource_catalog_decode (j "{}")));
  out "mcpcat11" (inp "[]" ^ show_jr (S.mcp_resource_catalog_decode (j "[]")));
  out "mcpcat12" (inp "null" ^ show_jr (S.mcp_resource_catalog_decode (j "null")));
  out "mcpcat13" (inp "{\"resources\":[1],\"templates\":[]}" ^ show_jr (S.mcp_resource_catalog_decode (j "{\"resources\":[1],\"templates\":[]}")));
  out "mcpcat14" (inp "{\"resources\":[{\"server\":\"s\",\"name\":\"n\",\"uri\":\"u\",\"extra\":1}],\"templates\":[],\"extra\":2}" ^ show_jr (S.mcp_resource_catalog_decode (j "{\"resources\":[{\"server\":\"s\",\"name\":\"n\",\"uri\":\"u\",\"extra\":1}],\"templates\":[],\"extra\":2}")));
  out "mcpcontent01" (inp "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[]}" ^ show_jr (S.mcp_resource_content_decode (j "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[]}")));
  out "mcpcontent02" (inp "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[{\"type\":\"text\",\"text\":\"hi\"}]}" ^ show_jr (S.mcp_resource_content_decode (j "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[{\"type\":\"text\",\"text\":\"hi\"}]}")));
  out "mcpcontent03" (inp "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[{\"type\":\"blob\",\"blob\":\"AA==\"}]}" ^ show_jr (S.mcp_resource_content_decode (j "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[{\"type\":\"blob\",\"blob\":\"AA==\"}]}")));
  out "mcpcontent04" (inp "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[{\"type\":\"text\",\"text\":\"\"},{\"type\":\"blob\",\"blob\":\"\"}]}" ^ show_jr (S.mcp_resource_content_decode (j "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[{\"type\":\"text\",\"text\":\"\"},{\"type\":\"blob\",\"blob\":\"\"}]}")));
  out "mcpcontent05" (inp "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[{\"type\":\"text\"}]}" ^ show_jr (S.mcp_resource_content_decode (j "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[{\"type\":\"text\"}]}")));
  out "mcpcontent06" (inp "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[{\"type\":\"blob\",\"text\":\"hi\"}]}" ^ show_jr (S.mcp_resource_content_decode (j "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[{\"type\":\"blob\",\"text\":\"hi\"}]}")));
  out "mcpcontent07" (inp "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[{\"type\":\"image\",\"data\":\"x\"}]}" ^ show_jr (S.mcp_resource_content_decode (j "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[{\"type\":\"image\",\"data\":\"x\"}]}")));
  out "mcpcontent08" (inp "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[1]}" ^ show_jr (S.mcp_resource_content_decode (j "{\"server\":\"s\",\"uri\":\"u\",\"contents\":[1]}")));
  out "mcpcontent09" (inp "{\"server\":\"s\",\"uri\":\"u\",\"contents\":{}}" ^ show_jr (S.mcp_resource_content_decode (j "{\"server\":\"s\",\"uri\":\"u\",\"contents\":{}}")));
  out "mcpcontent10" (inp "{\"server\":\"s\",\"contents\":[]}" ^ show_jr (S.mcp_resource_content_decode (j "{\"server\":\"s\",\"contents\":[]}")));
  out "mcpcontent11" (inp "{\"uri\":\"u\",\"contents\":[]}" ^ show_jr (S.mcp_resource_content_decode (j "{\"uri\":\"u\",\"contents\":[]}")));
  out "mcpcontent12" (inp "{\"server\":1,\"uri\":\"u\",\"contents\":[]}" ^ show_jr (S.mcp_resource_content_decode (j "{\"server\":1,\"uri\":\"u\",\"contents\":[]}")));
  out "mcpcontent13" (inp "{}" ^ show_jr (S.mcp_resource_content_decode (j "{}")));
  out "mcpcontent14" (inp "null" ^ show_jr (S.mcp_resource_content_decode (j "null")));
  out "goconst01" (show_str_list (S.go_action_kinds));
  out "goaction01" (inp "{\"kind\":\"renew\",\"url\":\"https://opencode.ai/console\"}" ^ show_action (S.go_console_action (j "{\"kind\":\"renew\",\"url\":\"https://opencode.ai/console\"}")));
  out "goaction02" (inp "{\"kind\":\"pay\",\"url\":\"https://app.opencode.ai/x?y=1\"}" ^ show_action (S.go_console_action (j "{\"kind\":\"pay\",\"url\":\"https://app.opencode.ai/x?y=1\"}")));
  out "goaction03" (inp "{\"kind\":\"upgrade\",\"url\":\"https://opencode.ai\"}" ^ show_action (S.go_console_action (j "{\"kind\":\"upgrade\",\"url\":\"https://opencode.ai\"}")));
  out "goaction04" (inp "{\"kind\":\"resume\",\"url\":\"https://opencode.ai/\"}" ^ show_action (S.go_console_action (j "{\"kind\":\"resume\",\"url\":\"https://opencode.ai/\"}")));
  out "goaction05" (inp "{\"kind\":\"extra_usage\",\"url\":\"https://a.b.opencode.ai/p\"}" ^ show_action (S.go_console_action (j "{\"kind\":\"extra_usage\",\"url\":\"https://a.b.opencode.ai/p\"}")));
  out "goaction06" (inp "{\"kind\":\"add_balance\",\"url\":\"https://opencode.ai.evil.com/\"}" ^ show_action (S.go_console_action (j "{\"kind\":\"add_balance\",\"url\":\"https://opencode.ai.evil.com/\"}")));
  out "goaction07" (inp "{\"kind\":\"update_payment\",\"url\":\"https://evilopencode.ai/\"}" ^ show_action (S.go_console_action (j "{\"kind\":\"update_payment\",\"url\":\"https://evilopencode.ai/\"}")));
  out "goaction08" (inp "{\"kind\":\"renew\",\"url\":\"https://user@opencode.ai/\"}" ^ show_action (S.go_console_action (j "{\"kind\":\"renew\",\"url\":\"https://user@opencode.ai/\"}")));
  out "goaction09" (inp "{\"kind\":\"renew\",\"url\":\"https://opencode.ai@evil.com/\"}" ^ show_action (S.go_console_action (j "{\"kind\":\"renew\",\"url\":\"https://opencode.ai@evil.com/\"}")));
  out "goaction10" (inp "{\"kind\":\"renew\",\"url\":\"http://opencode.ai/\"}" ^ show_action (S.go_console_action (j "{\"kind\":\"renew\",\"url\":\"http://opencode.ai/\"}")));
  out "goaction11" (inp "{\"kind\":\"renew\",\"url\":\"https://\"}" ^ show_action (S.go_console_action (j "{\"kind\":\"renew\",\"url\":\"https://\"}")));
  out "goaction12" (inp "{\"kind\":\"renew\",\"url\":\"https://opencode.ai:443/x\"}" ^ show_action (S.go_console_action (j "{\"kind\":\"renew\",\"url\":\"https://opencode.ai:443/x\"}")));
  out "goaction13" (inp "{\"kind\":\"renew\",\"url\":\"https://OPCODE.ai/\"}" ^ show_action (S.go_console_action (j "{\"kind\":\"renew\",\"url\":\"https://OPCODE.ai/\"}")));
  out "goaction14" (inp "{\"kind\":\"unknown\",\"url\":\"https://opencode.ai/\"}" ^ show_action (S.go_console_action (j "{\"kind\":\"unknown\",\"url\":\"https://opencode.ai/\"}")));
  out "goaction15" (inp "{\"kind\":\"renew\"}" ^ show_action (S.go_console_action (j "{\"kind\":\"renew\"}")));
  out "goaction16" (inp "{\"url\":\"https://opencode.ai/\"}" ^ show_action (S.go_console_action (j "{\"url\":\"https://opencode.ai/\"}")));
  out "goaction17" (inp "{\"kind\":1,\"url\":\"https://opencode.ai/\"}" ^ show_action (S.go_console_action (j "{\"kind\":1,\"url\":\"https://opencode.ai/\"}")));
  out "goaction18" (inp "{}" ^ show_action (S.go_console_action (j "{}")));
  out "goaction19" (inp "null" ^ show_action (S.go_console_action (j "null")));
  out "goaction20" (inp "\"x\"" ^ show_action (S.go_console_action (j "\"x\"")));
  out "goaction21" (inp "{\"kind\":\"pay\",\"url\":\"https://x.opencode.ai\"}" ^ show_action (S.go_console_action (j "{\"kind\":\"pay\",\"url\":\"https://x.opencode.ai\"}")));
  out "goaction22" (inp "{\"kind\":\"pay\",\"url\":\"https://.opencode.ai/\"}" ^ show_action (S.go_console_action (j "{\"kind\":\"pay\",\"url\":\"https://.opencode.ai/\"}")));
  out "goworkspace01" (inp "org_abc" ^ show_bool (S.go_workspace_valid "org_abc"));
  out "goworkspace02" (inp "wrk_abc" ^ show_bool (S.go_workspace_valid "wrk_abc"));
  out "goworkspace03" (inp "org_" ^ show_bool (S.go_workspace_valid "org_"));
  out "goworkspace04" (inp "wrk_" ^ show_bool (S.go_workspace_valid "wrk_"));
  out "goworkspace05" (inp "org_a-b_c9" ^ show_bool (S.go_workspace_valid "org_a-b_c9"));
  out "goworkspace06" (inp "org_a b" ^ show_bool (S.go_workspace_valid "org_a b"));
  out "goworkspace07" (inp "org_a.b" ^ show_bool (S.go_workspace_valid "org_a.b"));
  out "goworkspace08" (inp "team_abc" ^ show_bool (S.go_workspace_valid "team_abc"));
  out "goworkspace09" (inp "ORG_abc" ^ show_bool (S.go_workspace_valid "ORG_abc"));
  out "goworkspace10" (inp "" ^ show_bool (S.go_workspace_valid ""));
  out "goworkspace11" (inp "org_é" ^ show_bool (S.go_workspace_valid "org_é"));
  out "iso01" (inp "2027-01-10T00:00:00.000Z" ^ show_opt_float (S.parse_iso_ms "2027-01-10T00:00:00.000Z"));
  out "iso02" (inp "2027-01-10T00:00:00Z" ^ show_opt_float (S.parse_iso_ms "2027-01-10T00:00:00Z"));
  out "iso03" (inp "1970-01-01T00:00:00.000Z" ^ show_opt_float (S.parse_iso_ms "1970-01-01T00:00:00.000Z"));
  out "iso04" (inp "1970-01-01T00:00:01.500Z" ^ show_opt_float (S.parse_iso_ms "1970-01-01T00:00:01.500Z"));
  out "iso05" (inp "1969-12-31T23:59:59.999Z" ^ show_opt_float (S.parse_iso_ms "1969-12-31T23:59:59.999Z"));
  out "iso06" (inp "2024-02-29T12:34:56.789Z" ^ show_opt_float (S.parse_iso_ms "2024-02-29T12:34:56.789Z"));
  out "iso07" (inp "2023-02-29T00:00:00Z" ^ show_opt_float (S.parse_iso_ms "2023-02-29T00:00:00Z"));
  out "iso08" (inp "2027-13-01T00:00:00Z" ^ show_opt_float (S.parse_iso_ms "2027-13-01T00:00:00Z"));
  out "iso09" (inp "2027-00-10T00:00:00Z" ^ show_opt_float (S.parse_iso_ms "2027-00-10T00:00:00Z"));
  out "iso10" (inp "2027-01-32T00:00:00Z" ^ show_opt_float (S.parse_iso_ms "2027-01-32T00:00:00Z"));
  out "iso11" (inp "2027-01-00T00:00:00Z" ^ show_opt_float (S.parse_iso_ms "2027-01-00T00:00:00Z"));
  out "iso12" (inp "2027-01-10T24:00:00Z" ^ show_opt_float (S.parse_iso_ms "2027-01-10T24:00:00Z"));
  out "iso13" (inp "2027-01-10T00:60:00Z" ^ show_opt_float (S.parse_iso_ms "2027-01-10T00:60:00Z"));
  out "iso14" (inp "2027-01-10T00:00:60Z" ^ show_opt_float (S.parse_iso_ms "2027-01-10T00:00:60Z"));
  out "iso15" (inp "2027-01-10T00:00:00.1Z" ^ show_opt_float (S.parse_iso_ms "2027-01-10T00:00:00.1Z"));
  out "iso16" (inp "2027-01-10T00:00:00.12Z" ^ show_opt_float (S.parse_iso_ms "2027-01-10T00:00:00.12Z"));
  out "iso17" (inp "2027-01-10T00:00:00.1234Z" ^ show_opt_float (S.parse_iso_ms "2027-01-10T00:00:00.1234Z"));
  out "iso18" (inp "2027-01-10T00:00:00.Z" ^ show_opt_float (S.parse_iso_ms "2027-01-10T00:00:00.Z"));
  out "iso19" (inp "2027-01-10T00:00:00.abcZ" ^ show_opt_float (S.parse_iso_ms "2027-01-10T00:00:00.abcZ"));
  out "iso20" (inp "2027-01-10T00:00:00+09:00" ^ show_opt_float (S.parse_iso_ms "2027-01-10T00:00:00+09:00"));
  out "iso21" (inp "2027-01-10 00:00:00Z" ^ show_opt_float (S.parse_iso_ms "2027-01-10 00:00:00Z"));
  out "iso22" (inp "2027/01/10T00:00:00Z" ^ show_opt_float (S.parse_iso_ms "2027/01/10T00:00:00Z"));
  out "iso23" (inp "2027-01-10" ^ show_opt_float (S.parse_iso_ms "2027-01-10"));
  out "iso24" (inp "" ^ show_opt_float (S.parse_iso_ms ""));
  out "iso25" (inp "2027-01-10T00:00:0Z" ^ show_opt_float (S.parse_iso_ms "2027-01-10T00:00:0Z"));
  out "iso26" (inp "0001-01-01T00:00:00Z" ^ show_opt_float (S.parse_iso_ms "0001-01-01T00:00:00Z"));
  out "iso27" (inp "9999-12-31T23:59:59.999Z" ^ show_opt_float (S.parse_iso_ms "9999-12-31T23:59:59.999Z"));
  out "iso28" (inp "-001-01-01T00:00:00Z" ^ show_opt_float (S.parse_iso_ms "-001-01-01T00:00:00Z"));
  out "iso29" (inp "0x10-01-01T00:00:00Z" ^ show_opt_float (S.parse_iso_ms "0x10-01-01T00:00:00Z"));
  out "iso30" (inp "2027-+1-10T00:00:00Z" ^ show_opt_float (S.parse_iso_ms "2027-+1-10T00:00:00Z"));
  out "iso31" (inp "2027- 1-10T00:00:00Z" ^ show_opt_float (S.parse_iso_ms "2027- 1-10T00:00:00Z"));
  out "iso32" (inp "2027-01-10T00:00:00XYZ" ^ show_opt_float (S.parse_iso_ms "2027-01-10T00:00:00XYZ"));
  out "iso33" (inp "2027-01-10T00:00:00.9999" ^ show_opt_float (S.parse_iso_ms "2027-01-10T00:00:00.9999"));
  out "iso34" (inp "2_27-01-10T00:00:00Z" ^ show_opt_float (S.parse_iso_ms "2_27-01-10T00:00:00Z"));
  out "intparse01" (inp "0" ^ show_opt_int (int_of_string_opt "0"));
  out "intparse02" (inp "42" ^ show_opt_int (int_of_string_opt "42"));
  out "intparse03" (inp "-42" ^ show_opt_int (int_of_string_opt "-42"));
  out "intparse04" (inp "+42" ^ show_opt_int (int_of_string_opt "+42"));
  out "intparse05" (inp "0x1f" ^ show_opt_int (int_of_string_opt "0x1f"));
  out "intparse06" (inp "0X1F" ^ show_opt_int (int_of_string_opt "0X1F"));
  out "intparse07" (inp "0o17" ^ show_opt_int (int_of_string_opt "0o17"));
  out "intparse08" (inp "0b101" ^ show_opt_int (int_of_string_opt "0b101"));
  out "intparse09" (inp "2_27" ^ show_opt_int (int_of_string_opt "2_27"));
  out "intparse10" (inp "227_" ^ show_opt_int (int_of_string_opt "227_"));
  out "intparse11" (inp "1__2" ^ show_opt_int (int_of_string_opt "1__2"));
  out "intparse12" (inp "_227" ^ show_opt_int (int_of_string_opt "_227"));
  out "intparse13" (inp "0x_1" ^ show_opt_int (int_of_string_opt "0x_1"));
  out "intparse14" (inp "" ^ show_opt_int (int_of_string_opt ""));
  out "intparse15" (inp "+" ^ show_opt_int (int_of_string_opt "+"));
  out "intparse16" (inp "-" ^ show_opt_int (int_of_string_opt "-"));
  out "intparse17" (inp " 42" ^ show_opt_int (int_of_string_opt " 42"));
  out "intparse18" (inp "42 " ^ show_opt_int (int_of_string_opt "42 "));
  out "intparse19" (inp "4a" ^ show_opt_int (int_of_string_opt "4a"));
  out "intparse20" (inp "0x" ^ show_opt_int (int_of_string_opt "0x"));
  out "intparse21" (inp "00x1" ^ show_opt_int (int_of_string_opt "00x1"));
  out "intparse22" (inp "-0x10" ^ show_opt_int (int_of_string_opt "-0x10"));
  out "intparse23" (inp "9999999999999999999" ^ show_opt_int (int_of_string_opt "9999999999999999999"));
  out "gorefusal01" (inp "<none>" ^ show_refusal (S.go_refusal_decode None));
  out "gorefusal02" (inp "" ^ show_refusal (S.go_refusal_decode (Some "")));
  out "gorefusal03" (inp "not json" ^ show_refusal (S.go_refusal_decode (Some "not json")));
  out "gorefusal04" (inp "{}" ^ show_refusal (S.go_refusal_decode (Some "{}")));
  out "gorefusal05" (inp "[]" ^ show_refusal (S.go_refusal_decode (Some "[]")));
  out "gorefusal06" (inp "null" ^ show_refusal (S.go_refusal_decode (Some "null")));
  out "gorefusal07" (inp "{\"metadata\":{}}" ^ show_refusal (S.go_refusal_decode (Some "{\"metadata\":{}}")));
  out "gorefusal08" (inp "{\"metadata\":null}" ^ show_refusal (S.go_refusal_decode (Some "{\"metadata\":null}")));
  out "gorefusal09" (inp "{\"metadata\":[]}" ^ show_refusal (S.go_refusal_decode (Some "{\"metadata\":[]}")));
  out "gorefusal10" (inp "{\"metadata\":{\"workspace\":\"org_abc\",\"reason\":\"lapsed\",\"resumesAt\":\"2027-01-10T00:00:00.000Z\",\"limitName\":\"weekly\",\"product\":\"go-plus\",\"source\":\"go_balance\",\"action\":{\"kind\":\"renew\",\"url\":\"https://opencode.ai/console/org_abc/go\"}}}" ^ show_refusal (S.go_refusal_decode (Some "{\"metadata\":{\"workspace\":\"org_abc\",\"reason\":\"lapsed\",\"resumesAt\":\"2027-01-10T00:00:00.000Z\",\"limitName\":\"weekly\",\"product\":\"go-plus\",\"source\":\"go_balance\",\"action\":{\"kind\":\"renew\",\"url\":\"https://opencode.ai/console/org_abc/go\"}}}")));
  out "gorefusal11" (inp "{\"metadata\":{\"workspace\":\"wrk_x-1\",\"reason\":\"none\",\"product\":\"go-teams\",\"source\":\"balance\",\"secondary\":{\"kind\":\"pay\",\"url\":\"https://app.opencode.ai/pay\"}}}" ^ show_refusal (S.go_refusal_decode (Some "{\"metadata\":{\"workspace\":\"wrk_x-1\",\"reason\":\"none\",\"product\":\"go-teams\",\"source\":\"balance\",\"secondary\":{\"kind\":\"pay\",\"url\":\"https://app.opencode.ai/pay\"}}}")));
  out "gorefusal12" (inp "{\"metadata\":{\"workspace\":\"team_abc\",\"reason\":\"bogus\",\"source\":\"other\",\"resumesAt\":\"soon\"}}" ^ show_refusal (S.go_refusal_decode (Some "{\"metadata\":{\"workspace\":\"team_abc\",\"reason\":\"bogus\",\"source\":\"other\",\"resumesAt\":\"soon\"}}")));
  out "gorefusal13" (inp "{\"metadata\":{\"reason\":\"upcoming\"}}" ^ show_refusal (S.go_refusal_decode (Some "{\"metadata\":{\"reason\":\"upcoming\"}}")));
  out "gorefusal14" (inp "{\"metadata\":{\"reason\":\"paused\"}}" ^ show_refusal (S.go_refusal_decode (Some "{\"metadata\":{\"reason\":\"paused\"}}")));
  out "gorefusal15" (inp "{\"metadata\":{\"reason\":\"ended\"}}" ^ show_refusal (S.go_refusal_decode (Some "{\"metadata\":{\"reason\":\"ended\"}}")));
  out "gorefusal16" (inp "{\"metadata\":{\"reason\":1}}" ^ show_refusal (S.go_refusal_decode (Some "{\"metadata\":{\"reason\":1}}")));
  out "gorefusal17" (inp "{\"metadata\":{\"limitName\":1,\"product\":null}}" ^ show_refusal (S.go_refusal_decode (Some "{\"metadata\":{\"limitName\":1,\"product\":null}}")));
  out "gorefusal18" (inp "{\"metadata\":{\"action\":{\"kind\":\"renew\",\"url\":\"https://evil.com/\"},\"secondary\":{\"kind\":\"pay\",\"url\":\"https://opencode.ai/\"}}}" ^ show_refusal (S.go_refusal_decode (Some "{\"metadata\":{\"action\":{\"kind\":\"renew\",\"url\":\"https://evil.com/\"},\"secondary\":{\"kind\":\"pay\",\"url\":\"https://opencode.ai/\"}}}")));
  out "gorefusal19" (inp "{\"metadata\":{\"resumesAt\":\"1970-01-01T00:00:00Z\"}}" ^ show_refusal (S.go_refusal_decode (Some "{\"metadata\":{\"resumesAt\":\"1970-01-01T00:00:00Z\"}}")));
  out "gorefusal20" (inp "{\"other\":{\"workspace\":\"org_abc\"}}" ^ show_refusal (S.go_refusal_decode (Some "{\"other\":{\"workspace\":\"org_abc\"}}")));
  out "gorefusal21" (inp "{ /*c*/ \"metadata\": {\"reason\": \"lapsed\",}, }" ^ show_refusal (S.go_refusal_decode (Some "{ /*c*/ \"metadata\": {\"reason\": \"lapsed\",}, }")));
  out "gorefusal22" (inp "﻿{\"metadata\":{\"reason\":\"ended\"}}" ^ show_refusal (S.go_refusal_decode (Some "﻿{\"metadata\":{\"reason\":\"ended\"}}")));
  out "gorefusal23" (inp "{\"metadata\":{\"reason\":\"lapsed\",\"reason\":\"ended\"}}" ^ show_refusal (S.go_refusal_decode (Some "{\"metadata\":{\"reason\":\"lapsed\",\"reason\":\"ended\"}}")));
  out "gorefusal24" (inp "{\"metadata\":{\"workspace\":\"org_abc\"},\"metadata\":{\"reason\":\"paused\"}}" ^ show_refusal (S.go_refusal_decode (Some "{\"metadata\":{\"workspace\":\"org_abc\"},\"metadata\":{\"reason\":\"paused\"}}")));
  out "goplan01" (inp "<none>" ^ esc (S.go_plan_name None));
  out "goplan02" (inp "go-teams" ^ esc (S.go_plan_name (Some "go-teams")));
  out "goplan03" (inp "go-plus" ^ esc (S.go_plan_name (Some "go-plus")));
  out "goplan04" (inp "go" ^ esc (S.go_plan_name (Some "go")));
  out "goplan05" (inp "" ^ esc (S.go_plan_name (Some "")));
  out "goplan06" (inp "GO-PLUS" ^ esc (S.go_plan_name (Some "GO-PLUS")));
  out "gopage01" (inp "<none>" ^ esc (S.go_page None));
  out "gopage02" (inp "org_abc" ^ esc (S.go_page (Some "org_abc")));
  out "gopage03" (inp "" ^ esc (S.go_page (Some "")));
  out "gopage04" (inp "a/b" ^ esc (S.go_page (Some "a/b")));
  out "field01" (inp "{\"a\":1}" ^ (function Some v -> "some:" ^ show_json v | None -> "none") (S.field "a" (j "{\"a\":1}")));
  out "field02" (inp "{\"b\":1}" ^ (function Some v -> "some:" ^ show_json v | None -> "none") (S.field "a" (j "{\"b\":1}")));
  out "field03" (inp "[]" ^ (function Some v -> "some:" ^ show_json v | None -> "none") (S.field "a" (j "[]")));
  out "field04" (inp "null" ^ (function Some v -> "some:" ^ show_json v | None -> "none") (S.field "a" (j "null")));
  out "field05" (inp "{\"\":true}" ^ (function Some v -> "some:" ^ show_json v | None -> "none") (S.field "" (j "{\"\":true}")));
  out "field06" (inp "{\"a\":null,\"a\":2}" ^ (function Some v -> "some:" ^ show_json v | None -> "none") (S.field "a" (j "{\"a\":null,\"a\":2}")));
  out "strfield01" (inp "{\"a\":\"x\"}" ^ show_opt_str (S.string_field "a" (j "{\"a\":\"x\"}")));
  out "strfield02" (inp "{\"a\":1}" ^ show_opt_str (S.string_field "a" (j "{\"a\":1}")));
  out "strfield03" (inp "{}" ^ show_opt_str (S.string_field "a" (j "{}")));
  out "strfield04" (inp "\"x\"" ^ show_opt_str (S.string_field "a" (j "\"x\"")))
