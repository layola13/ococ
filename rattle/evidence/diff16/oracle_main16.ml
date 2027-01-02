let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let p label s = Printf.printf "%s %s\n" label (hex s)
let po label = function
  | None -> Printf.printf "%s None\n" label
  | Some s -> p label s
let pj label j = p label (Json.to_string j)
let parse s = match Json.parse s with Ok j -> j | Error _ -> Json.Null

let info ?(status = "completed") ?exit ?signal id : Shell_result.info =
  { id; status; command = "ls -la"; cwd = "/tmp"; shell = "/bin/bash";
    file = "/tmp/out.txt"; exit; signal }

let out ?(output = "") ?(truncated = false) ?exit ?signal ?(timeout = false)
    ?killed () : Shell_result.output =
  { output; truncated; exit; signal; timeout; killed }

let () =
  (* shell_result *)
  po "sr_no0" (Some (Shell_result.no_output (Some 0)));
  p "sr_no1" (Shell_result.no_output (Some 1));
  p "sr_nonone" (Shell_result.no_output None);
  p "sr_missing" Shell_result.missing;
  let u = Shell_result.unavailable in
  Printf.printf "sr_unavail %s %d %d %b\n" (hex u.unavailable_output) u.cursor
    u.size u.unavailable_truncated;
  let show_output label (o : Shell_result.output) =
    Printf.printf "%s %s trunc=%b exit=%s sig=%s timeout=%b killed=%s\n" label
      (hex o.output) o.truncated
      (match o.exit with None -> "None" | Some i -> string_of_int i)
      (match o.signal with None -> "None" | Some s -> hex s)
      o.timeout
      (match o.killed with None -> "None" | Some s -> hex s)
  in
  show_output "sr_out_none"
    (Shell_result.output { info = info "s1"; capture = None });
  show_output "sr_out_cap"
    (Shell_result.output
       { info = info ~status:"timeout" ~exit:124 "s2";
         capture = Some { output = "hi\n"; truncated = true; killed = Some "oom" } });
  let show_int label result =
    let r = Shell_result.interrupted result in
    Printf.printf "%s out=%s notice=%s msg=%s\n" label (hex r.output)
      (hex r.notice) (hex r.message)
  in
  show_int "sr_int_none" { info = info ~status:"running" "s3"; capture = None };
  show_int "sr_int_trunc"
    { info = info "s4";
      capture = Some { output = "part"; truncated = true; killed = None } };
  show_int "sr_int_empty"
    { info = info ~status:"running" "s5";
      capture = Some { output = ""; truncated = false; killed = None } };
  show_int "sr_int_text"
    { info = info "s6";
      capture = Some { output = "hello\n"; truncated = false; killed = None } };
  show_int "sr_int_text2"
    { info = info "s7";
      capture = Some { output = "hello\n\n"; truncated = false; killed = None } };
  show_int "sr_int_nl"
    { info = info "s8";
      capture = Some { output = "\n"; truncated = false; killed = None } };
  List.iter
    (fun sg ->
      Printf.printf "sr_signum %s %s\n" (hex sg)
        (match Shell_result.signal_number sg with
         | None -> "None"
         | Some n -> string_of_int n))
    [ "SIGHUP"; "SIGINT"; "SIGABRT"; "SIGIOT"; "SIGKILL"; "SIGUSR1"; "SIGUSR2";
      "SIGIO"; "SIGPOLL"; "SIGLOST"; "SIGSYS"; "SIGUNUSED"; "SIGRTMIN";
      "sigkill"; ""; "SIG" ];
  List.iter
    (fun (label, o) -> p ("sr_exit_" ^ label) (Shell_result.exit_code o))
    [ ("code", out ~exit:3 ()); ("zero", out ~exit:0 ());
      ("neg", out ~exit:(-1) ()); ("sig", out ~signal:"SIGTERM" ());
      ("sigbad", out ~signal:"WHAT" ()); ("none", out ()) ];
  List.iter
    (fun ms ->
      po
        (Printf.sprintf "sr_notice_ms%d" ms)
        (Shell_result.notice ~timeout_ms:ms
           (out ~exit:124 ~timeout:true ())))
    [ 0; 1; 10; 100; 500; 999; 1000; 1500; 12345; 60000; 100000; 1234567;
      -1000; -1; 999999999; 123456789000; 999999999999 ];
  po "sr_notice_notimeout"
    (Shell_result.notice (out ~exit:124 ~timeout:true ()));
  po "sr_notice_killed"
    (Shell_result.notice ~timeout_ms:5000
       (out ~exit:137 ~timeout:true ~killed:"killed by oom" ()));
  po "sr_notice_sig" (Shell_result.notice (out ~signal:"SIGKILL" ()));
  po "sr_notice_fail" (Shell_result.notice (out ~exit:2 ()));
  po "sr_notice_ok" (Shell_result.notice (out ~exit:0 ()));
  po "sr_notice_none" (Shell_result.notice (out ()));
  pj "sr_meta_full"
    (Json.Object
       (Shell_result.metadata
          (out ~output:"x" ~truncated:true ~exit:1 ~signal:"SIGINT"
             ~timeout:true ~killed:"k" ())));
  pj "sr_meta_min" (Json.Object (Shell_result.metadata (out ())));
  List.iter
    (fun s ->
      Printf.printf "sr_u16 %s %d\n" (hex s) (Shell_result.utf16_length s))
    [ ""; "abc"; "\xc3\xa9"; "\xe4\xb8\xad\xe6\x96\x87"; "\xf0\x9f\x98\x80";
      "\xff"; "\xc3"; "\xe4\xb8"; "\xf0\x9f\x98"; "\x80\x80"; "a\xffb";
      "\xed\xa0\x80"; "(no output)" ];
  pj "sr_bgmeta"
    (Json.Object (Shell_result.background_metadata (out ~output:"hi" ())));
  pj "sr_bgmeta_empty0"
    (Json.Object (Shell_result.background_metadata (out ~exit:0 ())));
  pj "sr_bgmeta_empty"
    (Json.Object (Shell_result.background_metadata (out ~exit:1 ())));
  p "sr_bgrender" (Shell_result.background_render "a=\"b\"" "body\nline");
  let show_notif label (n : Shell_result.notification) =
    Printf.printf "%s text=%s meta=%s\n" label (hex n.text)
      (hex (Json.to_string (Json.Object n.metadata)))
  in
  show_notif "sr_notif_job"
    (Shell_result.notification ~shell_id:"sh1" ~job_id:"job9" ~command:"make"
       ~state:"completed" ~text:"done"
       ~output:(out ~output:"out" ~exit:0 ()) ());
  show_notif "sr_notif_plain"
    (Shell_result.notification ~shell_id:"sh2" ~command:"make" ~state:"failed"
       ~text:"" ());
  show_notif "sr_user_ok"
    (Shell_result.user_notification
       { info = info ~exit:0 "u1";
         capture = Some { output = "hello"; truncated = false; killed = None } });
  show_notif "sr_user_empty0"
    (Shell_result.user_notification
       { info = info ~exit:0 "u2";
         capture = Some { output = ""; truncated = false; killed = None } });
  show_notif "sr_user_fail"
    (Shell_result.user_notification
       { info = info ~exit:2 "u3";
         capture = Some { output = "err"; truncated = false; killed = None } });
  show_notif "sr_user_killed"
    (Shell_result.user_notification
       { info = info ~status:"killed" "u4";
         capture = Some { output = ""; truncated = false; killed = None } });
  show_notif "sr_user_none"
    (Shell_result.user_notification { info = info "u5"; capture = None });
  show_notif "sr_user_sig"
    (Shell_result.user_notification
       { info = info ~signal:"SIGSEGV" "u6";
         capture = Some { output = ""; truncated = false; killed = None } });

  (* auth_models *)
  List.iter
    (fun s ->
      Printf.printf "am_format %s %s\n" (hex s)
        (match Auth_models.format_of_string s with
         | Ok Auth_models.Default -> "default"
         | Ok Auth_models.Json -> "json"
         | Error e -> "err:" ^ hex e))
    [ "default"; "json"; "JSON"; ""; "yaml" ];
  let store = Credential.create_store () in
  let add id label integration value =
    ignore
      (Credential.create store ~id ~label ~integration_id:integration value)
  in
  add "c1" "one" "prov" (Credential.Key { key = "k"; metadata = None });
  add "c2" "two" "prov"
    (Credential.OAuth
       { method_id = "m"; refresh = "r"; access = "a"; expires = 0;
         metadata = None });
  add "c3" "three" "shared" (Credential.External { method_id = "e"; metadata = None });
  add "c4" "four" "shared" (Credential.Key { key = "k2"; metadata = None });
  let getenv = function
    | "API_KEY" -> Some "secret"
    | "EMPTY" -> Some ""
    | _ -> None
  in
  let shared : Auth_models.shared_group list =
    [ { identity_name = "team";
        shared_integration_id = "shared";
        status_of =
          (fun value ->
            match value with
            | Credential.External _ ->
                Some { Auth_models.message = "sign in"; url = Some "https://x" }
            | _ -> None) } ]
  in
  let conns =
    Auth_models.connections ~store ~integration_id:"prov"
      ~env_names:[ "API_KEY"; "EMPTY"; "MISSING" ] ~getenv ~shared ()
  in
  pj "am_conns" (Json.Array (List.map Auth_models.connection_to_json conns));
  let integration =
    Auth_models.integration_of_store ~store ~id:"prov" ~name:"Provider"
      ~env_names:[ "API_KEY" ] ~getenv ()
  in
  pj "am_integration"
    (Json.Object
       [ ("id", Json.String integration.id);
         ("name", Json.String integration.name);
         ( "connections",
           Json.Array
             (List.map Auth_models.connection_to_json integration.connections) )
       ]);
  pj "am_status"
    (Auth_models.status_to_json { message = "m"; url = None });
  pj "am_status_url"
    (Auth_models.status_to_json { message = "m"; url = Some "u" });
  p "am_pad" (Auth_models.pad_end 5 "ab");
  p "am_pad_long" (Auth_models.pad_end 2 "abcd");
  p "am_pad_exact" (Auth_models.pad_end 4 "abcd");
  let integrations : Auth_models.integration list =
    [ { id = "prov"; name = "Provider"; connections = conns };
      { id = "empty"; name = "Empty"; connections = [] };
      { id = "long"; name = "A Very Long Integration Name Here";
        connections =
          [ Auth_models.Env_connection
              { name = "SOME_ENV"; status = Some { message = "auth"; url = None } } ] } ]
  in
  p "am_list_default"
    (Auth_models.auth_list_output ~format:Auth_models.Default integrations);
  p "am_list_json"
    (Auth_models.auth_list_output ~format:Auth_models.Json integrations);
  p "am_list_empty_default"
    (Auth_models.auth_list_output ~format:Auth_models.Default []);
  p "am_list_empty_json"
    (Auth_models.auth_list_output ~format:Auth_models.Json []);
  p "am_list_only_empty"
    (Auth_models.auth_list_output ~format:Auth_models.Default
       [ { id = "e"; name = "E"; connections = [] } ]);
  let model provider_id id : Auth_models.model = { provider_id; id } in
  p "am_models"
    (Auth_models.models_output
       [ model "b" "2"; model "a" "10"; model "a" "2"; model "A" "1";
         model "a" "1"; model "a" "1" ]);
  p "am_models_empty" (Auth_models.models_output []);
  p "am_models_unicode"
    (Auth_models.models_output
       [ model "z" "\xc3\xa9"; model "z" "e"; model "z" "\xe4\xb8\xad";
         model "" "x"; model "a/b" "c" ]);

  (* ai_media_outcomes *)
  let g label modality body =
    match Ai_media_outcomes.google_media_outcome ~modality (parse body) with
    | Ok () -> Printf.printf "%s Ok\n" label
    | Error o ->
        Printf.printf "%s Err %s partial=%s\n" label (hex o.reason)
          (match o.partial with None -> "None" | Some s -> hex s)
  in
  g "ai_g_stop" "speech" {|{"candidates":[{"finishReason":"STOP"}]}|};
  g "ai_g_unspec" "speech"
    {|{"candidates":[{"finishReason":"FINISH_REASON_UNSPECIFIED"}]}|};
  g "ai_g_max_speech" "speech"
    {|{"candidates":[{"finishReason":"MAX_TOKENS","content":{"parts":[{"text":"x"}]}}]}|};
  g "ai_g_max_tr" "transcription"
    {|{"candidates":[{"finishReason":"MAX_TOKENS","content":{"parts":[{"audioTranscription":{"text":"hi"}},{"audioTranscription":{"text":"yo"}}]}}]}|};
  g "ai_g_max_tr_none" "transcription"
    {|{"candidates":[{"finishReason":"MAX_TOKENS","content":{"parts":[{"text":"x"}]}}]}|};
  g "ai_g_max_tr_skip" "transcription"
    {|{"candidates":[{"finishReason":"MAX_TOKENS","content":{"parts":[{"audioTranscription":{}},{"audioTranscription":{"text":"late"}}]}}]}|};
  List.iter
    (fun reason ->
      g ("ai_g_" ^ reason) "transcription"
        (Printf.sprintf
           {|{"candidates":[{"finishReason":"%s","content":{"parts":[{"audioTranscription":{"text":"hi"}}]}}]}|}
           reason))
    [ "SAFETY"; "PROHIBITED_CONTENT"; "BLOCKLIST"; "SPII"; "RECITATION";
      "stop"; "" ];
  g "ai_g_nofinish" "speech" {|{"candidates":[{}]}|};
  g "ai_g_nocand" "speech" {|{}|};
  g "ai_g_cand_empty" "speech" {|{"candidates":[]}|};
  g "ai_g_cand_notarr" "speech" {|{"candidates":{}}|};
  g "ai_g_dup" "speech"
    {|{"candidates":[{"finishReason":"STOP","finishReason":"SAFETY"}]}|};
  g "ai_g_second" "speech"
    {|{"candidates":[{"finishReason":"SAFETY"},{"finishReason":"STOP"}]}|};
  let collect label result =
    match result with
    | Ok events ->
        Printf.printf "%s Ok [%s]\n" label
          (String.concat ";" (List.map hex events))
    | Error (e : Ai_media_outcomes.collect_error) ->
        Printf.printf "%s Err %s %s %b\n" label (hex e.reason) (hex e.problem)
          e.retryable
  in
  collect "ai_collect_ok"
    (Ai_media_outcomes.collect_media_response [ "a"; "finish"; "b" ]);
  collect "ai_collect_no"
    (Ai_media_outcomes.collect_media_response [ "a"; "Finish" ]);
  collect "ai_collect_empty" (Ai_media_outcomes.collect_media_response []);
  collect "ai_collect_resp"
    (Ai_media_outcomes.collect_response ~modality:"image" [ "x" ]);
  collect "ai_collect_resp_ok"
    (Ai_media_outcomes.collect_response ~modality:"speech" [ "finish" ]);
  (match
     Ai_media_outcomes.compaction_checkpoint
       (parse {|{"output":[{"type":"compaction","id":"c1"},{"type":"x"}]}|})
   with
  | None -> Printf.printf "ai_checkpoint None\n"
  | Some j -> pj "ai_checkpoint" j);
  (match Ai_media_outcomes.compaction_checkpoint (parse {|{"output":[]}|}) with
  | None -> Printf.printf "ai_checkpoint_empty None\n"
  | Some j -> pj "ai_checkpoint_empty" j);
  pj "ai_replay"
    (Json.Array
       (Ai_media_outcomes.replay_input (parse {|{"type":"compaction"}|})
          [ parse {|{"type":"message"}|}; Json.Null ]));
  pj "ai_tool_result"
    (Ai_media_outcomes.tool_result_item ~id:"call1" ~output:"done");
  let chunks label bytes size =
    Printf.printf "%s [%s]\n" label
      (String.concat ";"
         (List.map hex (Ai_media_outcomes.chunk_bytes bytes size)))
  in
  chunks "ai_chunk3" "abcdefg" 3;
  chunks "ai_chunk0" "abc" 0;
  chunks "ai_chunk_neg" "abc" (-2);
  chunks "ai_chunk_empty" "" 3;
  chunks "ai_chunk_big" "abc" 100;
  let sse label body =
    Printf.printf "%s [%s]\n" label
      (String.concat ";"
         (List.map hex (Ai_media_outcomes.sse_payloads_of_chunks [ body ])))
  in
  sse "ai_sse_basic" "data: {\"a\":1}\n\ndata: [DONE]\n\ndata: after\n\n";
  sse "ai_sse_term" "data: {\"type\":\"response.completed\"}\n\ndata: after\n\n";
  sse "ai_sse_term_dup"
    "data: {\"type\":\"x\",\"type\":\"response.completed\"}\n\ndata: after\n\n";
  sse "ai_sse_term_jsonc"
    "data: {\"type\":\"response.completed\",}\n\ndata: after\n\n";
  sse "ai_sse_term_unicode"
    "data: {\"type\":\"\\u0072esponse.completed\"}\n\ndata: after\n\n";
  sse "ai_sse_google"
    "data: {\"event_type\":\"interaction.completed\",\"interaction\":{\"status\":\"requires_continuation\"}}\n\ndata: after\n\n";
  sse "ai_sse_google_term"
    "data: {\"event_type\":\"interaction.completed\",\"interaction\":{\"status\":\"done\"}}\n\ndata: after\n\n";
  sse "ai_sse_cohere" "data: {\"type\":\"message-end\"}\n\ndata: after\n\n";
  sse "ai_sse_null_keep" "data: null\n\ndata: : keepalive\n\ndata:\n\ndata: x\n\n";
  sse "ai_sse_crlf" "data: a\r\n\r\ndata: b\r\rdata: c\n\n";
  sse "ai_sse_bom" "\xef\xbb\xbfdata: a\n\n";
  sse "ai_sse_noflush" "data: a\n";
  sse "ai_sse_multiline" "data: line1\ndata: line2\n\n";
  sse "ai_sse_event" "event: foo\ndata: x\n\ndata: y\n\n";
  sse "ai_sse_comment" ": ping\ndata: x\n\n";
  sse "ai_sse_fieldonly" "data\n\ndata: y\n\n";
  sse "ai_sse_spaces" "data:  two\ndata:\t tab\n\n";
  sse "ai_sse_done_named" "event: done\ndata: [DONE]\n\n";
  sse "ai_sse_retry" "retry: 100\ndata: x\n\n";
  sse "ai_sse_empty" "";
  let body = "\xef\xbb\xbfdata: {\"type\":\"error\"}\r\n\r\ndata: after\r\n\r\n" in
  List.iter
    (fun size ->
      Printf.printf "ai_sse_chunk%d [%s]\n" size
        (String.concat ";"
           (List.map hex
              (Ai_media_outcomes.sse_payloads_of_chunks
                 (Ai_media_outcomes.chunk_bytes body size)))))
    [ 0; 1; 2; 3; 5; 100 ];
  (* stream_sse direct surface *)
  let direct label payloads =
    Printf.printf "%s [%s]\n" label (String.concat ";" (List.map hex payloads))
  in
  direct "st_no_done" (Stream.parse_all "data: [DONE]\n\ndata: x\n\n");
  direct "st_include_done"
    (Stream.parse_all ~include_done:true "data: [DONE]\n\ndata: x\n\n");
  direct "st_events"
    (Stream.parse_all ~events:[ "foo" ]
       "event: foo\ndata: x\n\ndata: y\n\nevent: bar\ndata: z\n\n");
  direct "st_events_done"
    (Stream.parse_all ~events:[ "done" ] "event: done\ndata: [DONE]\n\n");
  direct "st_never"
    (Stream.parse_all ~terminal:Stream.never_terminal
       "data: {\"type\":\"error\"}\n\ndata: after\n\n");
  direct "st_responses"
    (Stream.parse_all ~terminal:Stream.responses_terminal
       "data: {\"type\":\"message-end\"}\n\ndata: after\n\n");
  direct "st_cohere"
    (Stream.parse_all ~terminal:Stream.cohere_terminal
       "data: {\"type\":\"message-end\"}\n\ndata: after\n\n");
  let parser = Stream.create () in
  direct "st_feed1" (Stream.feed parser "data: par");
  direct "st_feed2" (Stream.feed parser "tial\n\ndata: next\n");
  direct "st_feed3" (Stream.feed parser "\n");
  direct "st_finish" (Stream.finish parser);
  let parser2 = Stream.create () in
  direct "st_feed_term" (Stream.feed parser2 "data: [DONE]\n\n");
  Printf.printf "st_stopped %b\n" (Stream.stopped parser2);
  direct "st_feed_after_stop" (Stream.feed parser2 "data: x\n\n");
  (match Stream.parse_all_result "data: x\n\n" with
  | Ok payloads -> direct "st_result_ok" payloads
  | Error e -> p "st_result_ok_err" e);
  pj "ai_sse_events"
    (Json.Array
       (Ai_media_outcomes.sse_events
          "data: {\"type\":\"a\"}\n\ndata: notjson\n\ndata: {\"type\":\"error\"}\n\ndata: {\"type\":\"b\"}\n\n"));
  List.iter
    (fun s ->
      Printf.printf "ai_is_sse %s %b\n" (hex s) (Ai_media_outcomes.is_sse_body s))
    [ "data: x"; "event: x"; ": ping"; "x\ndata: y"; "xdata: y"; "";
      "\ndata:"; "data"; "DATA: x"; "x\r\ndata: y" ];
  let img label route events =
    match Ai_media_outcomes.collect_image_events ~route_name:route events with
    | Ok c ->
        Printf.printf "%s Ok [%s] usage=%s\n" label
          (String.concat ";"
             (List.map (fun (b, f) -> hex b ^ "/" ^ hex f) c.images))
          (match c.usage with
           | None -> "None"
           | Some j -> hex (Json.to_string j))
    | Error e ->
        Printf.printf "%s Err %s %s %b\n" label (hex e.reason) (hex e.problem)
          e.retryable
  in
  img "ai_img" "img"
    [ parse {|{"type":"partial","b64_json":"IGN"}|};
      parse {|{"type":"image_generation.completed","b64_json":"AAA","usage":{"n":1}}|};
      parse {|{"type":"image_edit.completed"}|};
      parse {|{"type":"image_edit.completed","b64_json":"BBB","output_format":"webp"}|};
      Json.Null; parse {|{"no":"type"}|} ];
  img "ai_img_err" "img-route"
    [ parse {|{"type":"image_generation.completed","b64_json":"AAA"}|};
      parse {|{"type":"error","error":{"message":"boom"}}|} ];
  img "ai_img_err_unknown" "r" [ parse {|{"type":"error"}|} ];
  img "ai_img_err_shape" "r"
    [ parse {|{"type":"error","error":"oops"}|} ];
  img "ai_img_empty" "r" [ parse {|{"type":"partial"}|} ];
  let tr label route events =
    match
      Ai_media_outcomes.collect_transcription_events ~route_name:route events
    with
    | Ok c ->
        Printf.printf "%s Ok text=%s lang=%s dur=%s usage=%s\n" label
          (hex c.text)
          (match c.language with None -> "None" | Some s -> hex s)
          (match c.duration with
           | None -> "None"
           | Some f -> Printf.sprintf "%.17g" f)
          (match c.usage with
           | None -> "None"
           | Some j -> hex (Json.to_string j))
    | Error e ->
        Printf.printf "%s Err %s %s %b\n" label (hex e.reason) (hex e.problem)
          e.retryable
  in
  tr "ai_tr" "tr"
    [ parse {|{"type":"transcript.text.delta","text":"he"}|};
      parse {|{"type":"transcript.text.done","text":"hi","language":"EN-US","duration":"5"}|} ];
  tr "ai_tr_last" "tr"
    [ parse {|{"type":"transcript.text.done","text":"hi","language":"EN"}|};
      parse {|{"type":"transcript.text.done","text":"bye","durationSeconds":2.5,"duration":9,"usage":{"s":1}}|} ];
  tr "ai_tr_dur_fallback" "tr"
    [ parse {|{"type":"transcript.text.done","durationSeconds":"x","duration":3}|} ];
  tr "ai_tr_err" "tr-route"
    [ parse {|{"type":"transcript.text.done","text":"hi"}|};
      parse {|{"type":"error","error":{"message":"bad audio"}}|} ];
  tr "ai_tr_empty" "tr" []
