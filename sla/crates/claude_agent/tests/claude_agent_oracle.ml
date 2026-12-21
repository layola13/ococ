(* Differential oracle for claude_agent: prints the same
   name=value rows as claude_agent_harness.sla, using the
   original OCaml module verbatim (git e5af7620) with real
   Json/Global_paths/Message, the PRE stubs for
   Media_lowering/Models_catalog/Provider_bedrock/
   Provider_plugins/Turn, and the original Claude_agent_proc.
   The subprocess face is a fake `claude` executable written
   into CA_WORK that answers initialize/user frames with the
   same frames the SLA harness scripts through CaWorld.
   Random uuids (fork, run_once record) are compared
   structurally, exactly as in the harness. *)

module CA = Claude_agent
module Proc = Claude_agent_proc

let line name value = Printf.printf "claude_agent.%s=%s\n%!" name value
let b v = if v then "1" else "0"
let opt = function Some s -> s | None -> "-"
let opti = function Some n -> string_of_int n | None -> "-"
let jparse text =
  match Json.parse text with Ok j -> j | Error _ -> Json.String "parse-error"
let jtext j = Json.to_string j

let failure_text = function
  | None -> "-"
  | Some (f : CA.failure) ->
      Printf.sprintf "%s|limited=%s|retry=%s|status=%s|body=%s" f.message
        (b f.limited) (opti f.retry_after_ms) (opti f.status) (opt f.body)

let usage_text (u : Turn.usage) =
  let f = function Some v -> Printf.sprintf "%g" v | None -> "-" in
  Printf.sprintf
    "ctx=%s,in=%s,out=%s,nc=%s,cr=%s,cw=%s,rs=%s,tot=%s,cost=%s,src=%s"
    (f u.contextTokens) (f u.inputTokens) (f u.outputTokens)
    (f u.nonCachedInputTokens) (f u.cacheReadInputTokens)
    (f u.cacheWriteInputTokens) (f u.reasoningTokens) (f u.totalTokens)
    (f u.cost_usd) (opt u.cost_source)

let finish_reason_text = function
  | Turn.Stop -> "0"
  | Turn.Length -> "1"
  | Turn.Tool_calls -> "2"
  | Turn.Content_filter -> "3"
  | Turn.Error -> "4"
  | Turn.Unknown -> "5"

let event_text = function
  | Turn.Text_start { id; _ } -> "text_start:" ^ id
  | Turn.Text_delta { id; text; _ } -> "text_delta:" ^ id ^ ":" ^ text
  | Turn.Text_end { id; text; _ } -> "text_end:" ^ id ^ ":" ^ opt text
  | Turn.Reasoning_start { id; _ } -> "reasoning_start:" ^ id
  | Turn.Reasoning_delta { id; text; _ } ->
      "reasoning_delta:" ^ id ^ ":" ^ text
  | Turn.Reasoning_end { id; text; _ } ->
      "reasoning_end:" ^ id ^ ":" ^ opt text
  | Turn.Tool_call { id; name; input; _ } ->
      "tool_call:" ^ id ^ ":" ^ name ^ ":"
      ^ jtext (CA.json_of_message_json input)
  | Turn.Step_finish { finish; usage; _ } ->
      "step_finish:" ^ finish_reason_text finish.reason ^ ":"
      ^ opt finish.raw ^ ":"
      ^ (match usage with Some u -> usage_text u | None -> "-")
  | Turn.Finish { finish; usage; _ } ->
      "step_finish:" ^ finish_reason_text finish.reason ^ ":"
      ^ opt finish.raw ^ ":"
      ^ (match usage with Some u -> usage_text u | None -> "-")
  | _ -> "other"

let events_text events = String.concat ";" (List.map event_text events)

let rec part_text = function
  | CA.Text text -> "text:" ^ text
  | CA.File { media_type; data; filename } ->
      "file:" ^ media_type ^ ":" ^ data ^ ":" ^ opt filename
  | CA.Tool_call { id; name; input } ->
      "call:" ^ id ^ ":" ^ name ^ ":" ^ jtext input
  | CA.Tool_result { id; name; output; aborted } ->
      let out =
        match output with
        | CA.Text_output text -> "text:" ^ text
        | CA.Json_output json -> "json:" ^ jtext json
        | CA.Content_output parts ->
            "content:[" ^ String.concat ";" (List.map part_text parts) ^ "]"
        | CA.Error_text text -> "error:" ^ text
        | CA.Denied reason -> "denied:" ^ opt reason
      in
      "result:" ^ id ^ ":" ^ name ^ ":" ^ out ^ ":aborted=" ^ b aborted

let prompt_text prompt =
  String.concat "|"
    (List.map
       (fun (m : CA.prompt_message) ->
         m.role ^ ":[" ^ String.concat ";" (List.map part_text m.parts) ^ "]")
       prompt)

let text_msg role text : CA.prompt_message = { role; parts = [ CA.Text text ] }

let groups_text groups =
  String.concat ","
    (List.map
       (fun (g : CA.group) ->
         Printf.sprintf "%s:%d-%d:%s" g.role g.start g.end_
           (String.sub g.hash 0 8))
       groups)

let record_text = function
  | None -> "-"
  | Some (r : CA.record) ->
      Printf.sprintf "%s/%d/%s" r.claude_session_id
        (List.length r.history) (b r.interrupted)

let work = Sys.getenv "CA_WORK"

let getenv_of pairs name = List.assoc_opt name pairs

let section_pre () =
  line "record_key"
    (CA.record_key "ses_1" None ^ "|" ^ CA.record_key "ses_1" (Some "/home/x/.claude"));
  let record : CA.record =
    {
      claude_session_id = "cs_1";
      history = [ { hash = "h1"; claude_message_id = Some "cm_1" } ];
      interrupted = false;
    }
  in
  line "record_json" (jtext (CA.record_to_json record));
  line "record_roundtrip"
    (record_text (CA.record_of_json (CA.record_to_json record)));
  line "canonical_hash"
    (CA.hash_json (Json.Object [ ("b", Json.Number "2"); ("a", Json.Number "1") ]));
  let prompt = [ text_msg "user" "hello"; text_msg "assistant" "hi" ] in
  line "groups" (groups_text (CA.groups prompt));
  line "decide_fresh"
    (match CA.decide prompt None with
     | CA.Fresh, start -> "fresh:" ^ string_of_int start
     | CA.Changed, start -> "changed:" ^ string_of_int start
     | CA.Catch_up, start -> "catch_up:" ^ string_of_int start
     | CA.Continue, start -> "continue:" ^ string_of_int start);
  line "model_name" (CA.model_name "Opus 5.5" ^ "|" ^ CA.model_name "Other");
  line "version"
    (b (CA.version_at_least "2.1.257" "2.1.200")
    ^ b (CA.version_at_least "2.0.0" "2.1.200")
    ^ "/" ^ opt (CA.version_error (Some "2.1.257")));
  line "replace_all" (CA.replace_all "a-b-a" "a" "x")

let mkdir_p path =
  let rec go p =
    if p <> "" && p <> "." && not (Sys.file_exists p) then begin
      go (Filename.dirname p);
      try Unix.mkdir p 0o755 with _ -> ()
    end
  in
  go path

let write_file path content =
  mkdir_p (Filename.dirname path);
  let oc = open_out_bin path in
  output_string oc content;
  close_out oc

let read_file path =
  let ic = open_in_bin path in
  let text = really_input_string ic (in_channel_length ic) in
  close_in ic;
  text

let section_storage () =
  let storage = CA.memory_storage () in
  storage.set "k1" (jparse "{\"a\":1}");
  storage.set "sessions/ses_1:/cfg" (jparse "2");
  line "storage_memory_get"
    (match storage.get "k1" with Some j -> jtext j | None -> "-");
  line "storage_memory_scan" (String.concat "," (storage.scan "sessions/"));
  storage.remove "k1";
  line "storage_memory_removed"
    (match storage.get "k1" with Some j -> jtext j | None -> "-");
  let record : CA.record =
    {
      claude_session_id = "cs_9";
      history =
        [
          { hash = "h1"; claude_message_id = Some "cm_1" };
          { hash = "h2"; claude_message_id = None };
        ];
      interrupted = true;
    }
  in
  CA.record_set storage "ses_9" (Some "/cfg") record;
  CA.record_set storage "ses_9" None record;
  line "record_get" (record_text (CA.record_get storage "ses_9" (Some "/cfg")));
  CA.record_remove storage "ses_9";
  line "record_remove"
    (record_text (CA.record_get storage "ses_9" (Some "/cfg"))
    ^ "|" ^ record_text (CA.record_get storage "ses_9" None));
  let path = Filename.concat work "state/plugin-storage.json" in
  let fstorage = CA.file_storage path in
  fstorage.set "models" (jparse "{\"models\":[]}");
  fstorage.set "other" (jparse "3");
  line "storage_file_get"
    (match fstorage.get "models" with Some j -> jtext j | None -> "-");
  line "storage_file_scan" (String.concat "," (fstorage.scan ""));
  line "storage_file_content" (read_file path);
  line "storage_namespace" CA.storage_namespace;
  (* transcript under cfg/ relative to the work cwd *)
  let getenv = getenv_of [ ("HOME", "/home/oracle") ] in
  write_file "cfg/projects/proj-b/cs_1.jsonl"
    "{\"type\":\"user\",\"uuid\":\"u1\",\"sessionId\":\"cs_1\",\"message\":{\"role\":\"user\",\"content\":\"hi\"}}\n\
     {\"type\":\"assistant\",\"uuid\":\"u2\",\"parentUuid\":\"u1\",\"sessionId\":\"cs_1\",\"message\":{\"role\":\"assistant\",\"content\":\"yo\"}}\n\
     {\"type\":\"user\",\"uuid\":\"u3\",\"parentUuid\":\"u2\",\"sessionId\":\"cs_1\",\"message\":{\"role\":\"user\",\"content\":\"again\"}}\n";
  mkdir_p "cfg/projects/proj-a";
  line "session_exists"
    (b (CA.session_exists getenv "cs_1" (Some "cfg"))
    ^ b (CA.session_exists getenv "nope" (Some "cfg")));
  line "transcript_path" (opt (CA.transcript_path getenv "cs_1" (Some "cfg")));
  let fork_text =
    match
      CA.fork_transcript ~getenv ~config_dir:(Some "cfg") "cs_1" "u2"
    with
    | None -> "0||0|-"
    | Some (new_id, mapping) ->
        let copied =
          read_file ("cfg/projects/proj-b/" ^ new_id ^ ".jsonl")
        in
        let lines =
          String.split_on_char '\n' copied
          |> List.filter (fun l -> l <> "")
        in
        let entries = List.map jparse lines in
        let first_uuid =
          match entries with
          | first :: _ -> opt (Proc.string_field "uuid" first)
          | [] -> "-"
        in
        let parts =
          List.mapi
            (fun i entry ->
              opt (Proc.string_field "type" entry)
              ^ ":"
              ^ b (Proc.string_field "sessionId" entry = Some new_id)
              ^ if i = 1 then
                  ":"
                  ^ b (Proc.string_field "parentUuid" entry = Some first_uuid)
                else "")
            entries
        in
        "1|"
        ^ String.concat "," (List.map fst mapping)
        ^ "|" ^ string_of_int (List.length lines)
        ^ "|" ^ String.concat "|" parts ^ "|-"
  in
  line "fork" fork_text;
  line "fork_missing"
    (match CA.fork_transcript ~getenv ~config_dir:(Some "cfg") "cs_1" "nope" with
     | Some (id, _) -> id
     | None -> "-");
  CA.remove_transcript getenv "cs_1" (Some "cfg");
  line "remove_transcript" (b (CA.session_exists getenv "cs_1" (Some "cfg")))

let base id : Message.base =
  { id; metadata = None; time_created = 0L }

let section_prompt () =
  let j = jparse "{\"a\":[1,2.5,true,null,\"s\"],\"b\":{\"c\":-3}}" in
  line "json_roundtrip" (jtext (CA.json_of_message_json (CA.message_json_of_json j)));
  let user : Message.t =
    Message.User
      {
        base = base "m1";
        text = "look at this";
        files =
          Some
            [
              Message.Object
                [
                  ("type", Message.String "file");
                  ("mime", Message.String "text/plain");
                  ("url", Message.String "data:,hello");
                  ("filename", Message.String "a.txt");
                ];
            ];
        agents = None;
        skills = None;
      }
  in
  let assistant : Message.t =
    Message.Assistant
      {
        base = base "m2";
        agent = "build";
        model = { id = "opus"; providerID = "claude-agent"; variant = None };
        credentialID = None;
        content =
          [
            Message.Text { text = "working"; native = None };
            Message.Tool
              {
                id = "call_1";
                name = "read_file";
                executed = None;
                native = None;
                state =
                  Message.Completed
                    {
                      input = [ ("path", Message.String "/x") ];
                      content = [ Message.ToolText { text = "file body" } ];
                      metadata = None;
                    };
                time_created = 0L;
                time_ran = None;
                time_completed = None;
              };
            Message.Tool
              {
                id = "call_2";
                name = "bash";
                executed = None;
                native = None;
                state =
                  Message.Running
                    {
                      input = [ ("cmd", Message.String "ls") ];
                      metadata = [];
                      data = None;
                    };
                time_created = 0L;
                time_ran = None;
                time_completed = None;
              };
          ];
        snapshot = None;
        finish = None;
        rawFinish = None;
        native = None;
        cost = None;
        tokens = None;
        error = None;
        retry = None;
        time_first_token = None;
        time_streamed = None;
        time_completed = None;
      }
  in
  let system : Message.t =
    Message.System { base = base "m3"; text = "be terse"; description = None }
  in
  let compaction : Message.t =
    Message.Compaction
      {
        base = base "m4";
        reason = "auto";
        status =
          Message.Compaction_completed
            {
              model = None;
              credentialID = None;
              native_messages = None;
              native_extra = [];
              summary = "earlier stuff";
              cost = None;
              tokens = None;
            };
      }
  in
  line "prompt_of_history"
    (prompt_text (CA.prompt_of_history [ user; assistant; system; compaction ]));
  let denied : Message.assistant_content =
    Message.Tool
      {
        id = "c9";
        name = "bash";
        executed = None;
        native = None;
        state =
          Message.Error
            {
              input = [];
              error =
                {
                  type_ = "denied";
                  message = "nope";
                  status = None;
                  retryAfterMs = None;
                  response_body = None;
                };
              content = None;
              metadata = None;
            };
        time_created = 0L;
        time_ran = None;
        time_completed = None;
      }
  in
  line "tool_result_part_denied"
    (match CA.tool_result_part denied with
     | Some part -> part_text part
     | None -> "-");
  line "tool_input_raw"
    (jtext (CA.tool_input_of_state (Message.Streaming { input = "not json" })))

let decide_text prompt record =
  match CA.decide prompt record with
  | CA.Fresh, start -> "fresh:" ^ string_of_int start
  | CA.Changed, start -> "changed:" ^ string_of_int start
  | CA.Catch_up, start -> "catch_up:" ^ string_of_int start
  | CA.Continue, start -> "continue:" ^ string_of_int start

let section_groups () =
  let prompt =
    [
      text_msg "system" "sys";
      text_msg "user" "one";
      text_msg "user" "two";
      text_msg "assistant" "three";
      text_msg "user" "four";
    ]
  in
  let groups = CA.groups prompt in
  line "groups_merge" (groups_text groups);
  let prefix =
    match groups with
    | g :: _ -> [ { CA.hash = g.hash; claude_message_id = None } ]
    | [] -> []
  in
  line "groups_prefix" (groups_text (CA.groups ~prefix prompt));
  let record interrupted : CA.record =
    {
      claude_session_id = "cs_1";
      history =
        List.mapi
          (fun i (g : CA.group) ->
            { CA.hash = g.hash; claude_message_id = Some ("cm" ^ string_of_int i) })
          groups;
      interrupted;
    }
  in
  let full = Some (record false) in
  line "decide_continue" (decide_text prompt full);
  let prompt2 = prompt @ [ text_msg "assistant" "five"; text_msg "user" "six" ] in
  line "decide_catch_up" (decide_text prompt2 full);
  line "decide_changed" (decide_text [ text_msg "user" "different" ] full);
  line "decide_interrupted" (decide_text prompt (Some (record true)));
  line "boundary"
    (match CA.boundary prompt full with
     | Some (message_id, start, history) ->
         "1:" ^ message_id ^ ":" ^ string_of_int start ^ ":"
         ^ string_of_int (List.length history)
     | None -> "0:-:0:0");
  let visible_msg : CA.prompt_message =
    {
      role = "assistant";
      parts =
        [
          CA.Text "hi";
          CA.Tool_call
            { id = "c1"; name = "bash"; input = jparse "{\"cmd\":\"ls\"}" };
        ];
    }
  in
  line "visible_parts"
    (String.concat "|" (List.map jtext (CA.visible_parts visible_msg)));
  line "canonical"
    (CA.canonical (jparse "{\"b\":[3,{\"d\":4,\"c\":5}],\"a\":1}"));
  let prompt4 : CA.prompt_message list =
    [
      text_msg "user" "hello";
      {
        role = "assistant";
        parts =
          [
            CA.Text "answer";
            CA.Tool_call
              { id = "c1"; name = "bash"; input = jparse "{\"cmd\":\"ls\"}" };
            CA.Tool_result
              {
                id = "c1";
                name = "bash";
                output = CA.Text_output "done";
                aborted = false;
              };
          ];
      };
      text_msg "user" "next";
    ]
  in
  line "content_blocks"
    (String.concat "|" (List.map jtext (CA.content_blocks prompt4)));
  line "catch_up"
    (String.concat "|" (List.map jtext (CA.catch_up_content prompt4 2)));
  line "file_block"
    (jtext
       (CA.file_block ~history:false "text/plain" "data:,hello"
          (Some "a.txt")));
  let tool_prompt : CA.prompt_message list =
    [
      {
        role = "tool";
        parts =
          [
            CA.Tool_result
              {
                id = "c1";
                name = "bash";
                output = CA.Text_output "done";
                aborted = false;
              };
          ];
      };
      text_msg "user" "next";
    ]
  in
  let collected, end_, aborted = CA.collect_tool_results tool_prompt 0 in
  line "collect"
    (String.concat "," (List.map fst collected)
    ^ ":" ^ string_of_int end_ ^ ":" ^ b aborted)

(* Fake claude: answers initialize with the harness init frame
   (echoing the request_id), a user message with assistant +
   result frames, or web-search frames when WebSearch is in
   argv. *)
let fake_claude_path =
  let path = Filename.concat work "bin/claude" in
  write_file path
    {|#!/usr/bin/env python3
import sys, json
web = any("WebSearch" in a for a in sys.argv)
init = {"claude_code_version":"2.1.257","account":{"tokenSource":"oauth"},"models":[{"value":"opus","displayName":"Opus 5.5","resolvedModel":"claude-opus","supportedEffortLevels":["low","high"]}]}
import os
log = open(os.path.join(os.environ.get("CA_WORK","."), "sent.log"), "a")
for line in sys.stdin:
    log.write(line); log.flush()
    try:
        frame = json.loads(line)
    except Exception:
        continue
    if frame.get("type") == "control_request":
        req = frame.get("request", {})
        if req.get("subtype") == "initialize":
            print(json.dumps({"type":"control_response","response":{"subtype":"success","request_id":frame.get("request_id"),"response":init}}), flush=True)
        elif req.get("subtype") == "get_context_usage":
            print(json.dumps({"type":"control_response","response":{"subtype":"success","request_id":frame.get("request_id"),"response":{"rawMaxTokens":200000}}}), flush=True)
        else:
            print(json.dumps({"type":"control_response","response":{"subtype":"success","request_id":frame.get("request_id"),"response":{}}}), flush=True)
    elif frame.get("type") == "user":
        if web:
            print(json.dumps({"type":"assistant","parent_tool_use_id":None,"session_id":"cs_live","uuid":"a-uuid","message":{"id":"msg_9","content":[{"type":"tool_use","id":"ws_1","name":"WebSearch","input":{"query":"ocaml"}}],"stop_reason":"tool_use"}}), flush=True)
            print(json.dumps({"type":"user","tool_use_result":{"results":[{"content":[{"title":"OCaml","url":"https://ocaml.org"}]}]}}), flush=True)
            print(json.dumps({"type":"result","subtype":"success","is_error":False,"result":"done"}), flush=True)
        else:
            print(json.dumps({"type":"assistant","parent_tool_use_id":None,"session_id":"cs_live","uuid":"a-uuid","message":{"id":"msg_1","model":"claude","content":[{"type":"text","text":"hello back"}],"stop_reason":"end_turn","usage":{"input_tokens":10,"output_tokens":3}}}), flush=True)
            print(json.dumps({"type":"result","subtype":"success","is_error":False,"result":"hello back","usage":{"input_tokens":10,"output_tokens":3},"total_cost_usd":0.001,"session_id":"cs_live"}), flush=True)
|};
  Unix.chmod path 0o755;
  path

let session_getenv =
  getenv_of
    [
      ("HOME", "/home/oracle");
      ("PATH", Filename.dirname fake_claude_path ^ ":/usr/bin:/bin");
    ]

let section_state () =
  let pending = CA.make_pending () in
  CA.pending_before pending "call_1" "bash";
  line "pending_before" (opt pending.next);
  let deferred =
    CA.pending_call pending ~request_id:"req-1" ~rpc_id:(jparse "7")
      ~name:"bash" ~tool_use_id:(Some "call_1")
  in
  line "pending_call"
    ((match deferred with Some _ -> "some" | None -> "-") ^ ":-");
  let result = CA.convert_tool_result (CA.Text_output "ok") in
  let proc =
    Proc.spawn ~getenv:session_getenv ~executable:fake_claude_path
      ~directory:work ~connection:[] ~max_output_tokens:None ~args:[]
  in
  CA.pending_resolve proc pending "call_1" result;
  Unix.sleepf 0.3;
  Proc.close proc;
  let sent =
    try
      read_file (Filename.concat work "sent.log")
      |> String.split_on_char '\n'
      |> List.filter (fun l -> l <> "")
      |> List.rev |> List.hd |> jparse
    with _ -> Json.Null
  in
  let response =
    match Json.find "response" sent with Some r -> r | None -> Json.Null
  in
  line "pending_resolve"
    (opt (Proc.string_field "request_id" response)
    ^ ":"
    ^ (match Json.find "response" response with
       | Some inner -> jtext inner
       | None -> "-"));
  line "pending_after"
    (match CA.pending_after pending "call_1" with
     | Some _ -> "some"
     | None -> "-");
  let usage = CA.make_usage () in
  CA.usage_update usage "msg_1"
    (jparse
       "{\"input_tokens\":100,\"output_tokens\":20,\"cache_read_input_tokens\":30,\"cache_creation_input_tokens\":10}");
  line "usage_snapshot" (usage_text (CA.usage_snapshot usage));
  CA.usage_result usage
    (jparse
       "{\"input_tokens\":100,\"output_tokens\":25,\"cache_read_input_tokens\":30,\"cache_creation_input_tokens\":10}");
  line "usage_result" (usage_text (CA.usage_snapshot usage));
  let errors = CA.make_error_state () in
  line "error_rate_limit"
    (failure_text
       (CA.error_of_frame errors
          (jparse
             "{\"type\":\"rate_limit_event\",\"rate_limit_info\":{\"status\":\"rejected\",\"rateLimitType\":\"five_hour\",\"resetsAt\":1600000000}}")));
  line "error_assistant"
    (failure_text
       (CA.error_of_frame errors
          (jparse
             "{\"type\":\"assistant\",\"parent_tool_use_id\":null,\"error\":\"rate_limit\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"slow down\"}]}}")));
  line "error_limited"
    (failure_text
       (CA.error_of_frame errors
          (jparse
             "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":true,\"api_error_status\":429,\"result\":\"\"}")));
  line "error_result"
    (failure_text
       (CA.error_of_frame (CA.make_error_state ())
          (jparse
             "{\"type\":\"result\",\"subtype\":\"error_during_execution\",\"is_error\":true,\"errors\":[\"boom\",\"Please run /login\"]}")));
  line "error_529"
    (failure_text
       (CA.error_of_frame (CA.make_error_state ())
          (jparse
             "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":true,\"api_error_status\":529,\"result\":\"overloaded\"}")));
  line "error_none"
    (failure_text
       (CA.error_of_frame (CA.make_error_state ())
          (jparse
             "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"fine\"}")));
  let convert = CA.make_convert [ "bash" ] in
  let frames =
    [
      "{\"type\":\"stream_event\",\"parent_tool_use_id\":null,\"event\":{\"type\":\"message_start\",\"message\":{\"id\":\"msg_1\",\"usage\":{\"input_tokens\":10,\"output_tokens\":1}}}}";
      "{\"type\":\"stream_event\",\"parent_tool_use_id\":null,\"event\":{\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"thinking\",\"thinking\":\"\"}}}";
      "{\"type\":\"stream_event\",\"parent_tool_use_id\":null,\"event\":{\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"thinking_delta\",\"thinking\":\"hmm\"}}}";
      "{\"type\":\"stream_event\",\"parent_tool_use_id\":null,\"event\":{\"type\":\"content_block_stop\",\"index\":0}}";
      "{\"type\":\"stream_event\",\"parent_tool_use_id\":null,\"event\":{\"type\":\"content_block_start\",\"index\":1,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}}";
      "{\"type\":\"stream_event\",\"parent_tool_use_id\":null,\"event\":{\"type\":\"content_block_delta\",\"index\":1,\"delta\":{\"type\":\"text_delta\",\"text\":\"hello\"}}}";
      "{\"type\":\"stream_event\",\"parent_tool_use_id\":null,\"event\":{\"type\":\"content_block_stop\",\"index\":1}}";
      "{\"type\":\"stream_event\",\"parent_tool_use_id\":null,\"event\":{\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\"},\"usage\":{\"output_tokens\":5}}}";
      "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"hello\",\"usage\":{\"input_tokens\":10,\"output_tokens\":5},\"total_cost_usd\":0.001}";
    ]
  in
  let events =
    List.concat_map (fun frame -> CA.convert_frame convert (jparse frame)) frames
  in
  line "convert_stream" (events_text events);
  let convert2 = CA.make_convert [ "bash" ] in
  line "convert_replay"
    (events_text
       (CA.convert_frame convert2
          (jparse
             "{\"type\":\"assistant\",\"parent_tool_use_id\":null,\"session_id\":\"cs_live\",\"uuid\":\"a-uuid\",\"message\":{\"id\":\"msg_2\",\"model\":\"claude\",\"content\":[{\"type\":\"text\",\"text\":\"calling\"},{\"type\":\"tool_use\",\"id\":\"call_1\",\"name\":\"mcp__opencode__bash\",\"input\":{\"cmd\":\"ls\"}}],\"stop_reason\":\"tool_use\",\"usage\":{\"input_tokens\":3,\"output_tokens\":4}}}")));
  let prompt = [ text_msg "user" "hello"; text_msg "assistant" "hi" ] in
  let checkpoints =
    CA.build_checkpoints ~prompt ~previous:None ~user_id:(Some "u-uuid")
      ~reply:[ CA.Text "hi" ] ~message_id:(Some "a-uuid") ~tool_messages:[]
  in
  line "checkpoints"
    (String.concat ","
       (List.map
          (fun (c : CA.checkpoint) ->
            String.sub c.hash 0 8 ^ ":" ^ opt c.claude_message_id)
          checkpoints));
  line "search_results"
    (match
       CA.search_results_of_frame
         (jparse
            "{\"type\":\"user\",\"tool_use_result\":{\"results\":[{\"content\":[{\"title\":\"T\",\"url\":\"https://x\"}]},\"a note\"]}}")
     with
     | None -> "0"
     | Some results ->
         "1"
         ^ String.concat ""
             (List.map
                (fun (r : CA.search_result) ->
                  "|" ^ r.title ^ ":" ^ r.url ^ ":" ^ opt r.content)
                results));
  line "websearch_system" CA.websearch_system

let section_catalog () =
  line "provider" (CA.provider_id ^ "|" ^ CA.package);
  line "version_error_old" (opt (CA.version_error (Some "1.0.0")));
  line "version_error_none" (opt (CA.version_error None));
  line "supports_context"
    (b (CA.supports_context (Some "2.1.257")) ^ b (CA.supports_context None));
  let probe =
    CA.probe_of_init
      (jparse
         "{\"claude_code_version\":\"2.1.257\",\"account\":{\"tokenSource\":\"oauth\",\"email\":\"a@b\"},\"models\":[{\"value\":\"default\",\"displayName\":\"Default\"},{\"value\":\"opus\",\"displayName\":\"Opus 5.5\",\"resolvedModel\":\"claude-opus\",\"supportedEffortLevels\":[\"low\",\"high\"]}]}")
  in
  line "probe_of_init"
    (opt probe.version ^ "|" ^ jtext probe.account
    ^ String.concat ""
        (List.map
           (fun (m : CA.probe_model) ->
             "|" ^ m.value ^ ":" ^ m.display_name ^ ":"
             ^ opt m.resolved_model ^ ":"
             ^ String.concat "," m.efforts)
           probe.models));
  line "is_logged_in"
    (b (CA.is_logged_in (jparse "{\"tokenSource\":\"oauth\"}"))
    ^ b (CA.is_logged_in (jparse "{\"tokenSource\":\"none\"}"))
    ^ b (CA.is_logged_in (jparse "{}")));
  line "login_message"
    (CA.login_message None ^ "|" ^ CA.login_message (Some "/cfg"));
  line "status_missing"
    (match CA.status_problem CA.Missing with
     | Some (message, url) -> "1:" ^ message ^ ":" ^ opt url
     | None -> "0:-:-");
  let models =
    CA.catalog_of_json
      (jparse
         "{\"models\":[{\"id\":\"opus\",\"name\":\"Claude Opus 5.5\",\"efforts\":[\"low\"],\"contextWindow\":200000,\"resolvedModel\":\"claude-opus\",\"hidden\":false}]}")
  in
  line "catalog_roundtrip" (jtext (CA.catalog_to_json models));
  let from_probe = CA.catalog_from_probe probe.models models in
  line "catalog_from_probe"
    (String.concat ","
       (List.map
          (fun (m : CA.catalog_model) ->
            m.id ^ ":" ^ m.name ^ ":" ^ opti m.context_window)
          from_probe));
  line "family_of"
    (opt (CA.family_of "claude-opus-5") ^ "|" ^ opt (CA.family_of "other"));
  line "listed_model"
    (match models with
     | model :: _ -> (
         match CA.listed_model [] model with
         | Some listed -> listed.id
         | None -> "-")
     | [] -> "-");
  line "instructions"
    (CA.instructions_of_system_parts [ "role line"; "do things" ]);
  line "primary_system"
    (match
       CA.primary_system ~role:(Some "You are helpful.")
         ~instructions:"Be terse."
     with
     | Proc.Preset_append append -> "0:" ^ append
     | Proc.Replace blocks -> "1:" ^ String.concat "," blocks);
  line "utility_system"
    (match CA.utility_system [ "Summarize." ] with
     | Proc.Preset_append append -> "0:" ^ append
     | Proc.Replace blocks -> "1:" ^ String.concat "," blocks);
  line "headers"
    (CA.kind_header ^ "|" ^ CA.session_header ^ "|" ^ CA.fork_header);
  line "efforts" (String.concat "," CA.efforts);
  line "parse_effort"
    (opt (CA.parse_effort (Some "high"))
    ^ "|"
    ^ (try
         ignore (CA.parse_effort (Some "turbo"));
         "-"
       with CA.Failure failure -> failure_text (Some failure)));
  let getenv = getenv_of [ ("HOME", "/home/oracle") ] in
  line "home_of" (Proc.home_of getenv);
  line "config_dirs"
    (String.concat ","
       (List.map
          (fun dir ->
            (* relative dirs resolve against cwd; the harness
               injects cwd=/work *)
            let cwd = Sys.getcwd () in
            if
              String.length dir > String.length cwd
              && String.sub dir 0 (String.length cwd) = cwd
            then "/work" ^ String.sub dir (String.length cwd)
                   (String.length dir - String.length cwd)
            else dir)
          (Proc.config_dirs getenv (Some (jparse "[\"~/a\",\"rel\"]")))));
  line "connection_env"
    (String.concat ","
       (List.map
          (fun (k, v) -> k ^ "=" ^ v)
          (Proc.connection_env getenv
             ~settings:
               (Some
                  (jparse
                     "{\"baseURL\":\"https://api.example\",\"apiKey\":\"k1\",\"headerTimeout\":5000,\"configDir\":\"~/cfg\"}"))
             ~headers:None ~body:(Some (jparse "{\"x\":1}")))));
  line "argv"
    (String.concat ","
       (Proc.argv ~model:(Some "opus") ~effort:(Some "high")
          ~include_partial:true ~session_id:(Some "sess-1") ~resume:None
          ~persist:true));
  line "argv_websearch" (String.concat "," Proc.argv_websearch);
  let tools : Proc.tool_def list =
    [
      {
        name = "bash";
        description = "run";
        input_schema = jparse "{\"type\":\"object\"}";
      };
    ]
  in
  line "tool_definitions" (jtext (Proc.tool_definitions tools));
  line "initialize_request"
    (jtext
       (Proc.initialize_request ~hooks:true
          ~system:(Proc.Preset_append "extra") ~tools ()));
  line "tool_names"
    (Provider_plugins.Claude_agent.short_tool_name "bash"
    ^ "|"
    ^ opt
        (Provider_plugins.Claude_agent.original_tool_name
           "mcp__opencode__bash" [ "bash" ])
    ^ "|"
    ^ Provider_plugins.Claude_agent.rewrite_bare_tool_name
        (Provider_plugins.Claude_agent.tool_aliases [ "bash" ])
        "bash");
  line "quota_body"
    (opt
       (Provider_plugins.Claude_agent.quota_body ~limited:true
          ~rejected:(Some (jparse "{\"five_hour\":{\"utilization\":42}}"))))

let section_session () =
  let storage = CA.memory_storage () in
  let emitted = ref [] in
  let request : CA.request =
    {
      session_id = Some "ses_1";
      source_id = None;
      config_dirs = [];
      model = "opus";
      effort = None;
      max_output_tokens = None;
      connection = [];
      system = Proc.Preset_append "";
      prompt = [ text_msg "user" "hello" ];
      tools = [];
      emit = (fun event -> emitted := !emitted @ [ event ]);
      directory = work;
      getenv = session_getenv;
      storage;
      watch = None;
    }
  in
  let failure =
    try
      CA.run_once request;
      None
    with CA.Failure failure -> Some failure
  in
  line "run_once_failure" (failure_text failure);
  line "run_once_events" (events_text !emitted);
  line "run_once_record"
    (match CA.record_get storage "ses_1" None with
     | Some record ->
         Printf.sprintf "%s/%d/%s"
           (b (record.claude_session_id <> ""))
           (List.length record.history) (b record.interrupted)
     | None -> "-");
  let probe_failure, probe =
    try
      ( None,
        Some
          (CA.probe ~getenv:session_getenv ~executable:fake_claude_path
             ~directory:work ~connection:[] ~discover_context:false ()) )
    with CA.Failure failure -> (Some failure, None)
  in
  line "probe"
    (failure_text probe_failure
    ^ (match probe with
       | Some probe ->
           "|" ^ opt probe.version ^ "|"
           ^ string_of_int (List.length probe.models)
       | None -> ""));
  line "refresh_status"
    (match
       CA.refresh_status ~getenv:session_getenv ~directory:work ~connection:[]
     with
     | CA.Checking -> "0:"
     | CA.Missing -> "1:"
     | CA.Failed message -> "2:" ^ message
     | CA.Ready _ -> "3:");
  let search_failure, results =
    try
      ( None,
        CA.web_search ~getenv:session_getenv ~connection:[] ~query:"ocaml" )
    with CA.Failure failure -> (Some failure, [])
  in
  line "web_search"
    (failure_text search_failure
    ^ String.concat ""
        (List.map
           (fun (r : CA.search_result) -> "|" ^ r.title ^ ":" ^ r.url)
           results));
  CA.idle "ses_x";
  CA.retire "ses_x";
  CA.interrupt_session "ses_x";
  CA.remove ~getenv:session_getenv ~storage "ses_x";
  CA.close_all ();
  CA.sweep_once ();
  line "lifecycle_empty" (string_of_int (Hashtbl.length CA.entries))

let () =
  section_pre ();
  section_storage ();
  section_prompt ();
  section_groups ();
  section_state ();
  section_catalog ();
  section_session ()
