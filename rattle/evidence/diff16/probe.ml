let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let p label s = Printf.printf "%s %s\n" label (hex s)
let po label = function None -> Printf.printf "%s None\n" label | Some s -> p label s

let () =
  (* shell_result: %g timeout rendering *)
  List.iter
    (fun ms ->
      let o : Shell_result.output =
        { output = ""; truncated = false; exit = Some 124; signal = None;
          timeout = true; killed = None }
      in
      po (Printf.sprintf "sr_notice_%d" ms)
        (Shell_result.notice ~timeout_ms:ms o))
    [ 0; 1; 500; 999; 1000; 1500; 12345; 100000; 1234567; -1000; -1500;
      100000000; 999999999 ];
  (* utf16_length on invalid / truncated utf8 *)
  List.iter
    (fun s -> Printf.printf "sr_u16 %s %d\n" (hex s) (Shell_result.utf16_length s))
    [ ""; "abc"; "\xc3\xa9"; "\xe4\xb8\xad"; "\xf0\x9f\x98\x80"; "\xff";
      "\xc3"; "\xe4\xb8"; "\xf0\x9f\x98"; "\x80\x80"; "a\xffb";
      "\xed\xa0\x80" ];
  (* signal / exit_code *)
  List.iter
    (fun sg ->
      let o : Shell_result.output =
        { output = ""; truncated = false; exit = None; signal = Some sg;
          timeout = false; killed = None }
      in
      p ("sr_exit_" ^ sg) (Shell_result.exit_code o))
    [ "SIGKILL"; "sigkill"; "SIGRTMIN"; ""; "SIGIOT"; "SIGLOST" ];
  (* auth_models: models_output locale sort *)
  p "am_models"
    (Auth_models.models_output
       [ { provider_id = "b"; id = "2" }; { provider_id = "a"; id = "10" };
         { provider_id = "a"; id = "2" }; { provider_id = "A"; id = "1" };
         { provider_id = "a"; id = "1" } ]);
  p "am_models_empty" (Auth_models.models_output []);
  (* credential method_name + list order *)
  let store = Credential.create_store () in
  let _ =
    Credential.create store ~id:"c1" ~label:"one" ~integration_id:"prov"
      (Credential.Key { key = "k"; metadata = None })
  in
  let _ =
    Credential.create store ~id:"c2" ~label:"two" ~integration_id:"prov"
      (Credential.OAuth
         { method_id = "m"; refresh = "r"; access = "a"; expires = 0;
           metadata = None })
  in
  let _ =
    Credential.create store ~id:"c3" ~label:"three" ~integration_id:"other"
      (Credential.External { method_id = "e"; metadata = None })
  in
  List.iter
    (fun (e : Credential.entry) ->
      Printf.printf "cred %s %s %s active=%b\n" e.id e.label
        (Credential.method_name e.value) e.active)
    (Credential.list store "prov");
  (* ai_media: google outcome edges *)
  let g label modality body =
    match Json.parse body with
    | Error _ -> Printf.printf "%s parse-err\n" label
    | Ok json -> (
        match Ai_media_outcomes.google_media_outcome ~modality json with
        | Ok () -> Printf.printf "%s Ok\n" label
        | Error o ->
            Printf.printf "%s Err %s partial=%s\n" label o.reason
              (match o.partial with None -> "None" | Some s -> hex s))
  in
  g "g_stop" "speech" {|{"candidates":[{"finishReason":"STOP"}]}|};
  g "g_max_speech" "speech"
    {|{"candidates":[{"finishReason":"MAX_TOKENS","content":{"parts":[{"text":"x"}]}}]}|};
  g "g_max_tr" "transcription"
    {|{"candidates":[{"finishReason":"MAX_TOKENS","content":{"parts":[{"audioTranscription":{"text":"hi"}},{"audioTranscription":{"text":"yo"}}]}}]}|};
  g "g_max_tr_none" "transcription"
    {|{"candidates":[{"finishReason":"MAX_TOKENS","content":{"parts":[{"text":"x"}]}}]}|};
  g "g_safety" "transcription"
    {|{"candidates":[{"finishReason":"SAFETY","content":{"parts":[{"audioTranscription":{"text":"hi"}}]}}]}|};
  g "g_unknown" "speech" {|{"candidates":[{"finishReason":"RECITATION"}]}|};
  g "g_nofinish" "speech" {|{"candidates":[{}]}|};
  g "g_nocand" "speech" {|{}|};
  g "g_cand_notarr" "speech" {|{"candidates":{}}|};
  g "g_dup_finish" "speech"
    {|{"candidates":[{"finishReason":"STOP","finishReason":"SAFETY"}]}|};
  (* stream SSE subset semantics via ai_media surface *)
  let sse label body =
    Printf.printf "%s [%s]\n" label
      (String.concat ";"
         (List.map hex (Ai_media_outcomes.sse_payloads_of_chunks [ body ])))
  in
  sse "sse_basic" "data: {\"a\":1}\n\ndata: [DONE]\n\ndata: after\n\n";
  sse "sse_term" "data: {\"type\":\"response.completed\"}\n\ndata: after\n\n";
  sse "sse_term_dup"
    "data: {\"type\":\"x\",\"type\":\"response.completed\"}\n\ndata: after\n\n";
  sse "sse_term_jsonc"
    "data: {\"type\":\"response.completed\",}\n\ndata: after\n\n";
  sse "sse_term_comment"
    "data: {/*c*/\"type\":\"response.completed\"}\n\ndata: after\n\n";
  sse "sse_null_keep" "data: null\n\ndata: : keepalive\n\ndata:\n\ndata: x\n\n";
  sse "sse_crlf" "data: a\r\n\r\ndata: b\r\rdata: c\n\n";
  sse "sse_bom" "\xef\xbb\xbfdata: a\n\n";
  sse "sse_noflush" "data: a\n";
  sse "sse_multiline" "data: line1\ndata: line2\n\n";
  sse "sse_event" "event: foo\ndata: x\n\ndata: y\n\n";
  sse "sse_comment" ": ping\ndata: x\n\n";
  sse "sse_fieldonly" "data\n\ndata: y\n\n";
  sse "sse_spaces" "data:  two\ndata:\t tab\n\n";
  sse "sse_done_named" "event: done\ndata: [DONE]\n\n";
  (* chunk invariance incl split CRLF/BOM *)
  let body = "\xef\xbb\xbfdata: {\"type\":\"error\"}\r\n\r\ndata: after\r\n\r\n" in
  List.iter
    (fun size ->
      Printf.printf "sse_chunk%d [%s]\n" size
        (String.concat ";"
           (List.map hex
              (Ai_media_outcomes.sse_payloads_of_chunks
                 (Ai_media_outcomes.chunk_bytes body size)))))
    [ 0; 1; 2; 3; 5; 100 ];
  Printf.printf "chunk0 [%s]\n"
    (String.concat ";" (List.map hex (Ai_media_outcomes.chunk_bytes "abc" 0)));
  Printf.printf "chunk_neg [%s]\n"
    (String.concat ";" (List.map hex (Ai_media_outcomes.chunk_bytes "abc" (-2))));
  Printf.printf "chunk_empty [%s]\n"
    (String.concat ";" (List.map hex (Ai_media_outcomes.chunk_bytes "" 3)));
  (* is_sse_body *)
  List.iter
    (fun s ->
      Printf.printf "is_sse %s %b\n" (hex s) (Ai_media_outcomes.is_sse_body s))
    [ "data: x"; "event: x"; ": ping"; "x\ndata: y"; "xdata: y"; "";
      "\ndata:"; "data"; "DATA: x" ];
  (* collect image/transcription edges *)
  let ev body =
    match Json.parse body with Ok j -> j | Error _ -> Json.Null
  in
  (match
     Ai_media_outcomes.collect_image_events ~route_name:"img"
       [ ev {|{"type":"image_generation.completed","b64_json":"AAA"}|};
         ev {|{"type":"image_edit.completed"}|};
         ev {|{"type":"image_edit.completed","b64_json":"BBB","output_format":"webp","usage":{"n":1}}|};
         ev {|{"type":"error","error":{"message":"boom"}}|} ]
   with
  | Ok c -> Printf.printf "img Ok %d\n" (List.length c.images)
  | Error e -> Printf.printf "img Err %s %s %b\n" e.reason (hex e.problem) e.retryable);
  (match
     Ai_media_outcomes.collect_transcription_events ~route_name:"tr"
       [ ev {|{"type":"transcript.text.done","text":"hi","language":"EN-US","duration":"5"}|};
         ev {|{"type":"transcript.text.done","text":"bye","durationSeconds":2.5,"duration":9}|} ]
   with
  | Ok c ->
      Printf.printf "tr Ok %s lang=%s dur=%s\n" (hex c.text)
        (match c.language with None -> "None" | Some s -> s)
        (match c.duration with None -> "None" | Some f -> string_of_float f)
  | Error e -> Printf.printf "tr Err %s\n" e.problem)
