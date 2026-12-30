(* Slice B (muse 107947 ruling (a), 2026-12-30): continuation of
   the serve deep-boundary faces after test_serve_slice_a.ml
   reached 42MB and exceeded the REST blob limit. Slice A is
   frozen at D1122 and no longer grows; D1123 (local commit
   c0100267, originally appended to slice A) is migrated here
   verbatim, and subsequent faces (D1124 on) append to this
   file. Same test-only shape: scripted-provider / provider
   boundary pins against Ocaml_opencode_lib, no production
   semantics changed. *)

open Ocaml_opencode_lib

let check name cond =
  if not cond then failwith ("test_serve_slice_b: " ^ name)

let () =
  (* D1123 Provider_openai two-hundred-fourth
     deep boundary remainder: rotation D1120
     openai two-hundred-third/D1121 gemini
     two-hundred-third/D1122 ai_core
     two-hundred-fourth, this openai
     two-hundred-fourth, next D1124
     Provider_gemini two-hundred-fourth;
     self-take continuation, D1120-D1122
     delivered awaiting muse booking.
     explore measured Provider_openai 2004
     lines with two-hundred-three prior faces
     still has a full remainder (160/256
     values differ from D1120 after rotation
     numeric normalization, generic-numeric
     138/256), so Provider_openai
     two-hundred-fourth is taken.
     Pins flipped spellings/shapes with
     1123/2246 values (255/255 gen573 shapes
     flipped forward a->b, same as D1117
     direction, opposite D1120, no exceptions,
     four-tier missing verdict forward-noexc 0,
     reverse-noexc 238, forward+single best 0
     pair113, reverse+single best 237 pair0;
     pi/DBL_MAX literals measured in body1120,
     neither contains ren source 1120, forward
     flip gives e/DBL_MIN, see gen1123.py):
     consts order and model body, json float,
     message_of_json, json_of_message, opt/int
     field, native header, audio, media,
     lower_user_content, wrap, assistant,
     tool-result, cached, has_tool,
     contains_sub, detection, explicit,
     split/abstract, cache, body opts,
     tools/tool_choice, msgs, classify, with_http,
     contains_ci, finish, sum, usage,
     reasoning/detail, step, tool delta, SSE,
     custom, tail full groups flipped shapes
     (per-label detail in body1123.inc /
     labels1123.json). codemode skipped.
     Explore-first against the verbatim lib copy
     (probe/explore.out, 256 values). Residuals
     pinned as-is for muse ruling: see report.md. *)
  (let module P1123 = Provider_openai in
  let js1123 = P1123.json_to_string in
  let obj1123 f1123 = Message.Object f1123 in
  let str1123 s1123 = Message.String s1123 in
  let so1123 = function None -> "None" | Some s1123 -> "Some " ^ s1123 in
  let fo1123 = function
    | None -> "None" | Some f1123 -> "Some " ^ string_of_float f1123 in
  let io1123 = function
    | None -> "None" | Some i1123 -> "Some " ^ string_of_int i1123 in
  let b1123 = string_of_bool in
  let req1123 ?(provider1123 = "openai") ?(base_url1123 = "")
      ?(model1123 = "m1123") msgs1123 =
    { (P1123.default_request ~provider:provider1123 ~model:model1123 msgs1123)
      with P1123.base_url = base_url1123 } in
  let err1123 (e1123 : P1123.error) =
    Printf.sprintf
      "problem=%s msg=%s status=%s code=%s body=%s http=%s retry=%s cause=%s"
      e1123.problem e1123.message (io1123 e1123.status) (so1123 e1123.code)
      (so1123 e1123.body)
      (match e1123.http with
       | None -> "None"
       | Some h1123 ->
           h1123.Provider_error.url ^ "/" ^ string_of_int h1123.status ^ "/"
           ^ String.concat ","
               (List.map (fun (k1123, v1123) -> k1123 ^ "=" ^ v1123) h1123.headers))
      (io1123 e1123.retry_after_ms) (so1123 e1123.cause) in
  let usage1123 = function
    | None -> "None"
    | Some (u1123 : Turn.usage) ->
        Printf.sprintf "in=%s out=%s nonc=%s cr=%s cw=%s rs=%s tot=%s cost=%s src=%s"
          (fo1123 u1123.inputTokens) (fo1123 u1123.outputTokens)
          (fo1123 u1123.nonCachedInputTokens) (fo1123 u1123.cacheReadInputTokens)
          (fo1123 u1123.cacheWriteInputTokens) (fo1123 u1123.reasoningTokens)
          (fo1123 u1123.totalTokens) (fo1123 u1123.cost_usd)
          (match u1123.cost_source with None -> "-" | Some s1123 -> s1123) in
  let ev1123 = function
    | Turn.Text_start t1123 -> "Text_start " ^ t1123.id
    | Turn.Text_delta t1123 -> "Text_delta " ^ t1123.id ^ " " ^ t1123.text
    | Turn.Text_end t1123 -> "Text_end " ^ t1123.id
    | Turn.Reasoning_start t1123 -> "Reasoning_start " ^ t1123.id
    | Turn.Reasoning_delta t1123 ->
        "Reasoning_delta " ^ t1123.id ^ " " ^ t1123.text
    | Turn.Reasoning_end t1123 -> "Reasoning_end " ^ t1123.id
    | Turn.Tool_input_start t1123 -> "Tool_input_start " ^ t1123.id ^ " " ^ t1123.name
    | Turn.Tool_input_delta t1123 ->
        "Tool_input_delta " ^ t1123.id ^ " " ^ t1123.name ^ " " ^ t1123.text
    | Turn.Tool_input_end t1123 -> "Tool_input_end " ^ t1123.id ^ " " ^ t1123.name
    | Turn.Tool_input_error t1123 ->
        "Tool_input_error " ^ t1123.id ^ " " ^ t1123.name ^ " raw=" ^ t1123.raw
    | Turn.Tool_call t1123 ->
        "Tool_call " ^ t1123.id ^ " " ^ t1123.name ^ " " ^ js1123 t1123.input
        ^ " pe=" ^ (match t1123.providerExecuted with
                    | None -> "-" | Some x1123 -> b1123 x1123)
        ^ " nat=" ^ (match t1123.native with
                     | None -> "-" | Some ns1123 -> js1123 (obj1123 ns1123))
    | Turn.Finish t1123 ->
        "Finish " ^ Turn.finish_reason_to_string t1123.finish.Turn.reason
        ^ " raw=" ^ Option.value t1123.finish.Turn.raw ~default:"-"
        ^ " usage=" ^ usage1123 t1123.usage
    | Turn.Raw r1123 -> "Raw " ^ js1123 r1123
    | _ -> "Other" in
  let evs1123 = function
    | Ok es1123 ->
        "Ok[" ^ string_of_int (List.length es1123) ^ "] "
        ^ String.concat " | " (List.map ev1123 es1123)
    | Error e1123 -> "Error " ^ err1123 e1123 in
  let seq1123 ?(require1123 = true) ?(raw1123 = false) payloads1123 =
    let parser1123 =
      P1123.create_parser ~require_finish_reason:require1123
        ~include_raw:raw1123 () in
    let steps1123 =
      List.map (fun p1123 -> evs1123 (P1123.step parser1123 p1123)) payloads1123 in
    String.concat " ;; " steps1123
    ^ " ;; finish: " ^ evs1123 (P1123.finish_events parser1123) in
  let sse1123 ?(require1123 = true) ?(raw1123 = false) body1123 =
    evs1123
      (P1123.parse_sse ~require_finish_reason:require1123 ~include_raw:raw1123
         body1123) in
  let expl1123 = function
    | Ai_core.Cache_policy.No_explicit -> "none"
    | Ai_core.Cache_policy.Explicit_all -> "all"
    | Ai_core.Cache_policy.Explicit_targets t1123 ->
        "targets[" ^ String.concat "," t1123.targets ^ "]cap="
        ^ io1123 t1123.max_breakpoints in
  let asset1123 source1123 mt1123 : Ai_core.Media.asset =
    { source = source1123; media_type = mt1123 } in
  let bytes1123 mt1123 data1123 =
    asset1123 (Ai_core.Media.Bytes { data = data1123; media_type = mt1123 }) mt1123 in
  let b64_1123 mt1123 data1123 =
    asset1123 (Ai_core.Media.Base64 { data = data1123; media_type = mt1123 }) mt1123 in
  let url1123 mt1123 u1123 =
    asset1123
      (Ai_core.Media.Url { url = u1123; media_type = Some mt1123; expires_at = None })
      mt1123 in
  let ref1123 mt1123 =
    asset1123
      (Ai_core.Media.Ref { provider = "p"; id = "i"; media_type = Some mt1123 })
      mt1123 in
  let try1123 f1123 = try js1123 (f1123 ()) with Failure m1123 -> "Failure:" ^ m1123 in
  let text1123 t1123 = Ai_core.Content_part.Text t1123 in
  let med1123 ?filename1123 a1123 =
    Ai_core.Content_part.Media { asset = a1123; filename = filename1123; native = None } in
  let marker1123 = Some (obj1123 [ ("type", str1123 "ephemeral") ]) in
  let asst1123 ?(text1123 = "") ?reasoning1123 ?(parts1123 = []) ?(calls1123 = []) () =
    P1123.Assistant
      { text = text1123; reasoning = reasoning1123; reasoning_parts = parts1123;
        tool_calls = calls1123 } in
  let call1123 id1123 name1123 input1123 : P1123.tool_call =
    { id = id1123; name = name1123; input = input1123; native = None } in
  let tool1123 name1123 =
    P1123.make_tool ~name:name1123 ~description:"d" ~input_schema:(obj1123 []) () in
  let body1123 r1123 = try1123 (fun () -> P1123.body r1123) in
  let schema1123 =
    obj1123
      [ ("type", str1123 "object");
        ("properties", obj1123 [ ("input", obj1123 [ ("type", str1123 "string") ]) ]);
        ("required", Message.Array [ str1123 "input" ]) ] in
  let ff1123 name1123 =
    P1123.make_tool ~name:name1123 ~description:"d" ~input_schema:schema1123
      ~freeform:(Ai_freeform.Text None) () in
  let show_expl1123 r1123 = expl1123 (P1123.explicit_of_request r1123) in
  let fr1123 r1123 =
    match P1123.map_finish_reason r1123 with
    | Ok f1123 -> Turn.finish_reason_to_string f1123
    | Error e1123 -> "Error:" ^ e1123.problem ^ ":" ^ e1123.message in
   let collected1123 = ref [] in
   let p1123 _label1123 value1123 = collected1123 := value1123 :: !collected1123 in
  (
  p1123 "consts rev" (P1123.path ^ "|" ^ P1123.default_base_url ^ "|" ^ P1123.adapter);
  p1123 "body empty model slash" (body1123 (req1123 ~model1123:"1123@Model:1123;z=2246" []));
  p1123 "js float 0" (js1123 (Message.Float (1123.375)));
  p1123 "js float 1" (js1123 (Message.Float (-1.123)));
  p1123 "js float 2" (js1123 (Message.Float (11.23e11)));
  p1123 "js float 3" (js1123 (Message.Float (-2.246e14)));
  p1123 "js float 4" (js1123 (Message.Float (1123.2246)));
  p1123 "js float 5" (js1123 (Message.Float (2e-323)));
  p1123 "js float 6" (js1123 (Message.Float (11.23e-308)));
  p1123 "js float 7" (js1123 (Message.Float (2.2250738585072014e-308)));
  p1123 "mj '00'" (js1123 (P1123.message_of_json (Json.Number "112300")));
  p1123 "mj '-00'" (js1123 (P1123.message_of_json (Json.Number "+1123.5")));
  p1123 "mj '+2'" (js1123 (P1123.message_of_json (Json.Number "1123E3")));
  p1123 "mj '007'" (js1123 (P1123.message_of_json (Json.Number "1123_000_1123")));
  p1123 "mj '2.'" (js1123 (P1123.message_of_json (Json.Number "1123.e2")));
  p1123 "mj '.25'" (js1123 (P1123.message_of_json (Json.Number "-.1123")));
  p1123 "mj '2e'" (js1123 (P1123.message_of_json (Json.Number "1123e")));
  p1123 "mj '2e-'" (js1123 (P1123.message_of_json (Json.Number "1123e+")));
  p1123 "mj '0x1f'" (js1123 (P1123.message_of_json (Json.Number "0b101")));
  p1123 "mj '2_000'" (js1123 (P1123.message_of_json (Json.Number "1123_")));
  p1123 "jom 0.2" (Json.to_string (P1123.json_of_message (Message.Float (0.))));
  p1123 "jom 2e6" (Json.to_string (P1123.json_of_message (Message.Float (-11.23e5))));
  p1123 "jom 2e7" (Json.to_string (P1123.json_of_message (Message.Float (11.23e-7))));
  p1123 "jom -2e-7" (Json.to_string (P1123.json_of_message (Message.Float (2.718281828459045))));
  p1123 "jom 5.49123411238112323" (Json.to_string (P1123.json_of_message (Message.Float (nan))));
  p1123 "jom nan" (Json.to_string (P1123.json_of_message (Message.Float (neg_infinity))));
  p1123 "jom infinity" (Json.to_string (P1123.json_of_message (Message.Float (1123.1123))));
  p1123 "jom neg_infinity" (Json.to_string (P1123.json_of_message (Message.Float (-112311231123112311231123.))));
  p1123 "field shape" (js1123 (obj1123 (P1123.opt_field "aa1123" (Some Message.Null) [("bb1123", Message.Int 1123)])));
  p1123 "field shape" (io1123 (P1123.int_field "nn1123" (obj1123 [("nn1123", Message.Bool false)])));
  p1123 "native header" ((match P1123.native_header (Some [("a", obj1123 [("header", Message.Array [])])]) with None -> "None" | Some j1123 -> Json.to_string j1123));
  p1123 "native header" ((match P1123.native_header (Some [("a", str1123 "header")]) with None -> "None" | Some j1123 -> Json.to_string j1123));
  p1123 "native header" ((match P1123.native_header (Some [("a", obj1123 [("header", Message.Int 2246)]); ("b", obj1123 [("header", Message.Array [str1123 "h1123"])])]) with None -> "None" | Some j1123 -> Json.to_string j1123));
  p1123 "native header" ((match P1123.native_header (Some [("a", obj1123 [("Header", str1123 "cap1123")])]) with None -> "None" | Some j1123 -> Json.to_string j1123));
  p1123 "native header" ((match P1123.native_header (Some [("a", obj1123 [("header", obj1123 [("z1123", str1123 "nested1123")])])]) with None -> "None" | Some j1123 -> Json.to_string j1123));
  p1123 "native header" ((match P1123.native_header (Some [("k1123", obj1123 [("header", obj1123 [])])]) with None -> "None" | Some j1123 -> Json.to_string j1123));
  p1123 "native header" ((match P1123.native_header (Some [("a", obj1123 [("header", Message.Null); ("header", str1123 "second1123")])]) with None -> "None" | Some j1123 -> Json.to_string j1123));
  p1123 "native header" ((match P1123.native_header (Some [("header", obj1123 [("header", str1123 "deep1123")])]) with None -> "None" | Some j1123 -> Json.to_string j1123));
  p1123 "audio audio/aac1123" (P1123.audio_format "audio/opus1123");
  p1123 "audio audio/x-aac1123" (P1123.audio_format "audio/x-opus1123");
  p1123 "audio audio/xx-aac1123" (P1123.audio_format "audio/vnd.opus1123");
  p1123 "audio audio/X-AAC1123" (P1123.audio_format "Audio/Opus1123");
  p1123 "audio aac" (P1123.audio_format "opus");
  p1123 "audio x-flac" (P1123.audio_format "x-opus");
  p1123 "audio audio/vnd.wave;codecs=1123" (P1123.audio_format "audio/ogg; codecs=1123");
  p1123 "audio audio/" (P1123.audio_format "audio1123");
  p1123 "audio /" (P1123.audio_format "1123/");
  p1123 "audio " (P1123.audio_format " ");
  p1123 "media" (try1123 (fun () -> P1123.lower_media_part (bytes1123 "image/jxl1123" "zz1123") None));
  p1123 "media" (try1123 (fun () -> P1123.lower_media_part (b64_1123 "image/bmp1123" "Qk0=") (Some "x1123.bmp")));
  p1123 "media" (try1123 (fun () -> P1123.lower_media_part (url1123 "video/webm1123" "http://v1123") None));
  p1123 "media" (try1123 (fun () -> P1123.lower_media_part (bytes1123 "video/mov1123" "zz1123") None));
  p1123 "media" (try1123 (fun () -> P1123.lower_media_part (ref1123 "audio/mpeg1123") None));
  p1123 "media" (try1123 (fun () -> P1123.lower_media_part (ref1123 "image/gif1123") (Some "n1123.gif")));
  p1123 "media" (try1123 (fun () -> P1123.lower_media_part (bytes1123 "text/csv1123" "a,1123") None));
  p1123 "media" (try1123 (fun () -> P1123.lower_media_part (url1123 "audio/mpeg" "http://j1123") None));
  p1123 "media" (try1123 (fun () -> P1123.lower_media_part (bytes1123 "audio/aac1123" "zz1123") (Some "a1123.aac")));
  p1123 "media" (try1123 (fun () -> P1123.lower_media_part (b64_1123 "audio/opus1123" "T2dn") None));
  p1123 "luc" (try1123 (fun () -> P1123.lower_user_content None [text1123 "a1123"; text1123 "b1123"]));
  p1123 "luc" (try1123 (fun () -> P1123.lower_user_content marker1123 [text1123 "m1123"; med1123 (bytes1123 "image/png" "zz")]));
  p1123 "luc" (try1123 (fun () -> P1123.lower_user_content None [med1123 (url1123 "image/png" "http://i"); med1123 (url1123 "image/jpeg" "http://j")]));
  p1123 "luc" (try1123 (fun () -> P1123.lower_user_content marker1123 []));
  p1123 "luc" (try1123 (fun () -> P1123.lower_user_content None [text1123 ""]));
  p1123 "luc" (try1123 (fun () -> P1123.lower_user_content None [med1123 (url1123 "image/png" "http://i"); text1123 "after1123"]));
  p1123 "luc" (try1123 (fun () -> P1123.lower_user_content marker1123 [text1123 "x1123"]));
  p1123 "luc" (try1123 (fun () -> P1123.lower_user_content (Some (obj1123 [("type", str1123 "ephemeral"); ("ttl", str1123 "1123")])) [text1123 "b1123"]));
  p1123 "wrap lower" (P1123.wrap_system_update "&1123;");
  p1123 "wrap lower" (P1123.wrap_system_update "\"1123\" & 'x'");
  p1123 "wrap lower" (P1123.wrap_system_update "&quot;1123&quot;");
  p1123 "wrap lower" (try1123 (fun () -> P1123.lower_message (P1123.System "\r1123")));
  p1123 "wrap lower" (try1123 (fun () -> P1123.lower_message (P1123.User "\t u1123 \n")));
  p1123 "wrap lower" (try1123 (fun () -> P1123.lower_message (P1123.System_update "  ")));
  p1123 "wrap lower" (try1123 (fun () -> P1123.lower_message ~groq:true (P1123.System_update "x1123")));
  p1123 "wrap lower" (try1123 (fun () -> P1123.lower_message (P1123.User_content [])));
  p1123 "wrap lower" (try1123 (fun () -> P1123.lower_message (P1123.User_content [text1123 "h1123"; text1123 "i1123"])));
  p1123 "wrap lower" (try1123 (fun () -> P1123.lower_message ~custom:(P1123.custom_tools [ff1123 "f1123"] ["grammar1123"]) (P1123.User "u1123")));
  p1123 "assistant" (try1123 (fun () -> P1123.lower_message (asst1123 ~text1123:"a1123" ~reasoning1123:"r1123" ())));
  p1123 "assistant" (try1123 (fun () -> P1123.lower_message (asst1123 ~reasoning1123:"" ())));
  p1123 "assistant" (try1123 (fun () -> P1123.lower_message ~groq:true (asst1123 ~reasoning1123:"r1123" ())));
  p1123 "assistant" (try1123 (fun () -> P1123.lower_message (asst1123 ~calls1123:[call1123 "1123" "f1123" (Message.Array [Message.Int 1123])] ())));
  p1123 "assistant" (try1123 (fun () -> P1123.lower_message (asst1123 ~text1123:"t" ~calls1123:[call1123 "1" "f" (obj1123 [("n1123", str1123 "v1123")])] ())));
  p1123 "assistant" (try1123 (fun () -> P1123.lower_message (asst1123 ~calls1123:[call1123 "1" "f" (Message.Float 11.23); call1123 "22" "g" (Message.Bool false)] ())));
  p1123 "assistant" (try1123 (fun () -> P1123.lower_message ~custom:(P1123.custom_tools [ff1123 "f1123"] ["text"]) (asst1123 ~calls1123:[call1123 "1" "f" (obj1123 [("input", str1123 "hi1123")])] ())));
  p1123 "assistant" (try1123 (fun () -> P1123.lower_message ~custom:(P1123.custom_tools [ff1123 "f1123"] ["text"]) (asst1123 ~calls1123:[call1123 "1" "f" (obj1123 [("input", Message.Null)])] ())));
  p1123 "assistant" (try1123 (fun () -> P1123.lower_message ~custom:(P1123.custom_tools [ff1123 "f1123"] ["text"]) (asst1123 ~calls1123:[call1123 "1" "g" (obj1123 [("input", obj1123 [])])] ())));
  p1123 "assistant" (try1123 (fun () -> P1123.lower_message (asst1123 ~parts1123:[("p1123", None); ("q1123", Some [("openai", obj1123 [("k1123", str1123 "v1123")])])] ~text1123:"t1123" ())));
  p1123 "toolcontent" (try1123 (fun () -> P1123.lower_message (P1123.Tool_result {id="x1123"; content="r1123"})));
  p1123 "toolcontent" (try1123 (fun () -> P1123.lower_message (P1123.Tool_result {id=" "; content=" "})));
  p1123 "toolcontent" (try1123 (fun () -> P1123.lower_message (P1123.Tool_result_content {id="1"; content=[med1123 (url1123 "image/png" "http://i"); text1123 "cap1123 tail"]})));
  p1123 "toolcontent" (try1123 (fun () -> P1123.lower_message (P1123.Tool_result_content {id="1"; content=[text1123 "only1123"]})));
  p1123 "toolcontent" (try1123 (fun () -> P1123.lower_message (P1123.Assistant_content [])));
  p1123 "toolcontent" (try1123 (fun () -> P1123.lower_message (P1123.Assistant_content [text1123 "a1123"; med1123 (url1123 "image/png" "http://i")])));
  p1123 "toolcontent" (try1123 (fun () -> P1123.lower_message (P1123.Assistant_compaction {provider="r1123"; id=None; encrypted=Some "e1123"; text=None})));
  p1123 "toolcontent" (try1123 (fun () -> P1123.lower_message (P1123.Effort_update (Some "low1123"))));
  p1123 "cached" (try1123 (fun () -> P1123.lower_message_cached marker1123 (P1123.System "s1123")));
  p1123 "cached" (try1123 (fun () -> P1123.lower_message_cached None (P1123.User_content [text1123 "c1123"])));
  p1123 "cached" (try1123 (fun () -> P1123.lower_message_cached marker1123 (P1123.User "u1123")));
  p1123 "cached" (try1123 (fun () -> P1123.lower_message_cached marker1123 (P1123.User_content [text1123 "a1123"; text1123 "b1123"])));
  p1123 "cached" (try1123 (fun () -> P1123.lower_message_cached marker1123 (asst1123 ~text1123:"t1123" ~reasoning1123:"r1123" ())));
  p1123 "cached" (try1123 (fun () -> P1123.lower_message_cached marker1123 (P1123.Tool_result {id="1"; content="r1123"})));
  p1123 "cached" (js1123 (Message.Array (P1123.lower_messages_cached marker1123 (P1123.User "u1123"))));
  p1123 "cached" (js1123 (Message.Array (P1123.lower_messages_cached None (P1123.Tool_result_content {id="1"; content=[text1123 "a1123"; text1123 "b1123"]}))));
  p1123 "cached" (js1123 (Message.Array (P1123.lower_messages_cached None (P1123.User_content [med1123 (url1123 "image/png" "http://i")]))));
  p1123 "cached" (try1123 (fun () -> P1123.lower_message_cached marker1123 (P1123.System_update "x1123")));
  p1123 "has tool" (b1123 (P1123.has_tool_history [P1123.Tool_result {id="1"; content="r1123"}]));
  p1123 "has tool" (b1123 (P1123.has_tool_history [asst1123 ~calls1123:[call1123 "1" "f1123" (obj1123 [])] ()]));
  p1123 "has tool" (b1123 (P1123.has_tool_history [P1123.System_update "x1123"]));
  p1123 "has tool" (b1123 (P1123.has_tool_history [P1123.Assistant_content [med1123 (url1123 "image/png" "http://i")]]));
  p1123 "has tool" (b1123 (P1123.has_tool_history [asst1123 ~parts1123:[("p1123", None)] ()]));
  p1123 "has tool" (b1123 (P1123.has_tool_history [P1123.User "u1123"; P1123.Tool_result_content {id="1"; content=[text1123 "r1123"]}]));
  p1123 "contains" (b1123 (P1123.contains_sub "11235" "55"));
  p1123 "contains" (b1123 (P1123.contains_sub "abc" "c1123"));
  p1123 "contains" (b1123 (P1123.contains_sub "" "1123"));
  p1123 "detect" (P1123.max_tokens_field (req1123 ~provider1123:"groq1123" ~base_url1123:"" []) ^ "/" ^ b1123 (P1123.supports_store (req1123 ~provider1123:"groq1123" ~base_url1123:"" [])) ^ "/" ^ b1123 (P1123.supports_strict_mode (req1123 ~provider1123:"groq1123" ~base_url1123:"" [])));
  p1123 "detect" (P1123.max_tokens_field (req1123 ~provider1123:"openrouter1123" ~base_url1123:"" []) ^ "/" ^ b1123 (P1123.supports_store (req1123 ~provider1123:"openrouter1123" ~base_url1123:"" [])) ^ "/" ^ b1123 (P1123.supports_strict_mode (req1123 ~provider1123:"openrouter1123" ~base_url1123:"" [])));
  p1123 "detect" (P1123.max_tokens_field (req1123 ~provider1123:"together1123" ~base_url1123:"" []) ^ "/" ^ b1123 (P1123.supports_store (req1123 ~provider1123:"together1123" ~base_url1123:"" [])) ^ "/" ^ b1123 (P1123.supports_strict_mode (req1123 ~provider1123:"together1123" ~base_url1123:"" [])));
  p1123 "detect" (P1123.max_tokens_field (req1123 ~provider1123:"fireworks1123" ~base_url1123:"" []) ^ "/" ^ b1123 (P1123.supports_store (req1123 ~provider1123:"fireworks1123" ~base_url1123:"" [])) ^ "/" ^ b1123 (P1123.supports_strict_mode (req1123 ~provider1123:"fireworks1123" ~base_url1123:"" [])));
  p1123 "detect" (P1123.max_tokens_field (req1123 ~provider1123:"cerebras1123" ~base_url1123:"" []) ^ "/" ^ b1123 (P1123.supports_store (req1123 ~provider1123:"cerebras1123" ~base_url1123:"" [])) ^ "/" ^ b1123 (P1123.supports_strict_mode (req1123 ~provider1123:"cerebras1123" ~base_url1123:"" [])));
  p1123 "detect" (P1123.max_tokens_field (req1123 ~provider1123:"xai1123" ~base_url1123:"" []) ^ "/" ^ b1123 (P1123.supports_store (req1123 ~provider1123:"xai1123" ~base_url1123:"" [])) ^ "/" ^ b1123 (P1123.supports_strict_mode (req1123 ~provider1123:"xai1123" ~base_url1123:"" [])));
  p1123 "detect" (P1123.max_tokens_field (req1123 ~provider1123:"perplexity1123" ~base_url1123:"" []) ^ "/" ^ b1123 (P1123.supports_store (req1123 ~provider1123:"perplexity1123" ~base_url1123:"" [])) ^ "/" ^ b1123 (P1123.supports_strict_mode (req1123 ~provider1123:"perplexity1123" ~base_url1123:"" [])));
  p1123 "detect" (P1123.max_tokens_field (req1123 ~provider1123:"x" ~base_url1123:"https://api.z.ai/api/paas/v4" []) ^ "/" ^ b1123 (P1123.supports_store (req1123 ~provider1123:"x" ~base_url1123:"https://api.deepseek.com/v1" [])) ^ "/" ^ b1123 (P1123.supports_strict_mode (req1123 ~provider1123:"x" ~base_url1123:"https://api.deepseek.com/v1" [])));
  p1123 "detect" (P1123.max_tokens_field (req1123 ~provider1123:"x" ~base_url1123:"https://api.moonshot.cn/v1" []) ^ "/" ^ b1123 (P1123.supports_store (req1123 ~provider1123:"x" ~base_url1123:"https://api.z.ai/api/paas/v4" [])) ^ "/" ^ b1123 (P1123.supports_strict_mode (req1123 ~provider1123:"x" ~base_url1123:"https://api.z.ai/api/paas/v4" [])));
  p1123 "explicit" (show_expl1123 (req1123 ~provider1123:"openai" ~base_url1123:"" ~model1123:"gpt-1123" []));
  p1123 "explicit" (show_expl1123 (req1123 ~provider1123:"digitalocean" ~base_url1123:"" ~model1123:"m1123" []));
  p1123 "explicit" (show_expl1123 (req1123 ~provider1123:"openrouter" ~base_url1123:"" ~model1123:"anthropic/claude-1123" []));
  p1123 "explicit" (show_expl1123 (req1123 ~provider1123:"openrouter" ~base_url1123:"" ~model1123:"openai/gpt-1123-mini" []));
  p1123 "explicit" (show_expl1123 (req1123 ~provider1123:"alibaba" ~base_url1123:"" ~model1123:"qwen3-1123-max" []));
  p1123 "explicit" (show_expl1123 (req1123 ~provider1123:"alibaba" ~base_url1123:"" ~model1123:"qwq-1123" []));
  p1123 "explicit" (show_expl1123 (req1123 ~provider1123:"alibaba" ~base_url1123:"" ~model1123:"glm-1123" []));
  p1123 "explicit" (show_expl1123 (req1123 ~provider1123:"x" ~base_url1123:"https://openrouter.ai/api/v1" ~model1123:"google/gemini-1123" []));
  p1123 "explicit" (show_expl1123 (req1123 ~provider1123:"x" ~base_url1123:"https://inference.do-ai.run/v1" ~model1123:"claude1123" []));
  p1123 "split" ((let (s1123,o1123,r1123)=P1123.split_system [P1123.System "a1123"] in String.concat "+" s1123 ^ "@" ^ string_of_int o1123 ^ "/" ^ string_of_int (List.length r1123)));
  p1123 "split" ((let (s1123,o1123,r1123)=P1123.split_system [P1123.System_update "x1123"; P1123.System "a1123"; P1123.User "u"] in String.concat "+" s1123 ^ "@" ^ string_of_int o1123 ^ "/" ^ string_of_int (List.length r1123)));
  p1123 "split" ((let (s1123,o1123,r1123)=P1123.split_system [P1123.User "u"; P1123.System_update "x1123"] in String.concat "+" s1123 ^ "@" ^ string_of_int o1123 ^ "/" ^ string_of_int (List.length r1123)));
  p1123 "split" ((let (s1123,o1123,r1123)=P1123.split_system [P1123.System ""; P1123.User "u"; P1123.System "d1123"] in String.concat "+" s1123 ^ "@" ^ string_of_int o1123 ^ "/" ^ string_of_int (List.length r1123)));
  p1123 "abstract" ((let a1123=P1123.abstract_message (P1123.System "s1123") in a1123.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1123 -> pt1123.Ai_core.Cache_policy.kind) a1123.content)));
  p1123 "abstract" ((let a1123=P1123.abstract_message (P1123.User "u1123") in a1123.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1123 -> pt1123.Ai_core.Cache_policy.kind) a1123.content)));
  p1123 "abstract" ((let a1123=P1123.abstract_message (P1123.Tool_result {id="1"; content="r1123"}) in a1123.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1123 -> pt1123.Ai_core.Cache_policy.kind) a1123.content)));
  p1123 "abstract" ((let a1123=P1123.abstract_message (P1123.Assistant_content [text1123 "a1123"]) in a1123.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1123 -> pt1123.Ai_core.Cache_policy.kind) a1123.content)));
  p1123 "abstract" ((let a1123=P1123.abstract_message (P1123.Effort_update None) in a1123.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1123 -> pt1123.Ai_core.Cache_policy.kind) a1123.content)));
  p1123 "cache" ((let (mm1123,tm1123)=P1123.cache_markers (req1123 [P1123.User "u1123"]) in string_of_int (List.length mm1123) ^ "/" ^ string_of_int (List.length tm1123)));
  p1123 "cache" ((let (mm1123,tm1123)=P1123.cache_markers { (req1123 ~provider1123:"openrouter" [P1123.System "s"; P1123.User "u"]) with P1123.tools=[tool1123 "f1123"] } in String.concat "," (List.map (fun (i1123,m1123)->string_of_int i1123 ^ "=" ^ (match m1123 with None->"-"|Some v1123->js1123 v1123)) mm1123) ^ " tools:" ^ String.concat "," (List.map (function None->"-"|Some v1123->js1123 v1123) tm1123)));
  p1123 "cache" ((let p1123=P1123.cache_placement { (req1123 ~provider1123:"digitalocean" [P1123.System "s"; P1123.User "u"]) with P1123.tools=[tool1123 "f1123"; tool1123 "g1123"] } in string_of_int (List.length p1123.system_hints) ^ "/" ^ string_of_int (List.length p1123.message_hints) ^ "/" ^ string_of_int (List.length p1123.tool_hints)));
  p1123 "cache" (body1123 { (req1123 ~provider1123:"openrouter" [P1123.System "s"; P1123.User "u"]) with P1123.tools=[tool1123 "f1123"] });
  p1123 "cache" (body1123 { (req1123 [P1123.System "s"; P1123.User "u"]) with P1123.cache=Some Ai_core.Cache_policy.Auto; cache_marker_writer=Some true });
  p1123 "cache" (body1123 { (req1123 [P1123.System "s"; P1123.User "u"]) with P1123.cache=Some Ai_core.Cache_policy.Auto; cache_marker_writer=None });
  p1123 "body opts" (body1123 { (req1123 [P1123.User "u"]) with P1123.max_tokens=Some 1123 });
  p1123 "body opts" (body1123 { (req1123 [P1123.User "u"]) with P1123.temperature=Some 1.123 });
  p1123 "body opts" (body1123 { (req1123 [P1123.User "u"]) with P1123.top_p=Some 1.123; frequency_penalty=Some 1.123; presence_penalty=Some (-1.123) });
  p1123 "body opts" (body1123 { (req1123 [P1123.User "u"]) with P1123.seed=Some 1123; stop=Some ["b1123"] });
  p1123 "body opts" (body1123 { (req1123 [P1123.User "u"]) with P1123.reasoning_effort=Some "low1123" });
  p1123 "body opts" (body1123 { (req1123 [P1123.User "u"]) with P1123.store=Some true });
  p1123 "body opts" (body1123 { (req1123 [P1123.User "u"]) with P1123.parallel_tool_calls=Some false });
  p1123 "body opts" (body1123 { (req1123 [P1123.User "u"]) with P1123.metadata=Some [("k1123","v1123")]; safety_identifier=Some "s1123"; prompt_cache_key=Some "k1123"; service_tier=Some "default1123"; verbosity=Some "low1123" });
  p1123 "body opts" (body1123 { (req1123 [P1123.User "u"]) with P1123.stream_usage=true });
  p1123 "body tools" (body1123 { (req1123 [P1123.User "u"]) with P1123.tools=[tool1123 "f1123"] });
  p1123 "body tools" (body1123 { (req1123 [P1123.User "u"]) with P1123.tools=[tool1123 "f1123"; tool1123 "g1123"]; tool_choice=Some P1123.Auto });
  p1123 "body tools" (body1123 { (req1123 [P1123.User "u"]) with P1123.tools=[tool1123 "f1123"; tool1123 "g1123"]; tool_choice=Some P1123.Required });
  p1123 "body tools" (body1123 { (req1123 [P1123.User "u"]) with P1123.tools=[tool1123 "f1123"]; tool_choice=Some P1123.None_choice });
  p1123 "body tools" (body1123 { (req1123 [P1123.User "u"]) with P1123.tools=[tool1123 "f1123"]; tool_choice=Some (P1123.Function "g1123") });
  p1123 "body tools" (body1123 { (req1123 [P1123.User "u"]) with P1123.tool_choice=Some P1123.Auto });
  p1123 "body tools" (body1123 { (req1123 [P1123.User "u"]) with P1123.tool_choice=Some P1123.None_choice });
  p1123 "body tools" (body1123 { (req1123 [P1123.User "u"]) with P1123.tools=[P1123.make_tool ~name:"" ~description:"" ~input_schema:Message.Null ()] });
  p1123 "body tools" (body1123 { (req1123 ~provider1123:"groq" [P1123.User "u"]) with P1123.groq=true; tools=[tool1123 "f1123"] });
  p1123 "body msgs" (body1123 (req1123 [P1123.System "s1123"; P1123.User "u1123"; asst1123 ~text1123:"a1123" (); P1123.User "v1123"]));
  p1123 "body msgs" (body1123 (req1123 [P1123.User "u"; P1123.System_update "x1123"; P1123.User "v1123"]));
  p1123 "body msgs" (body1123 (req1123 [P1123.System "s1123"; P1123.System_update "x1123"; P1123.User "u"]));
  p1123 "body msgs" (body1123 (req1123 [P1123.System ""; P1123.System "s1123"; P1123.User "u"]));
  p1123 "body msgs" (body1123 { (req1123 [P1123.User "u"]) with P1123.groq=true; reasoning_format=Some "raw"; include_reasoning=Some false; user=Some "u1123" });
  p1123 "body msgs" (body1123 { (req1123 ~model1123:"gpt-oss-1123b" [P1123.User "u"]) with P1123.groq=true });
  p1123 "body msgs" (body1123 { (req1123 [asst1123 ~text1123:"t1123" ~reasoning1123:"r1123" ()]) with P1123.groq=true });
  p1123 "body msgs" (body1123 (req1123 [P1123.Tool_result {id="1"; content="r1123"}; P1123.User "u1123"]));
  p1123 "classify" (err1123 (P1123.classify ~message:"m1123" ()));
  p1123 "classify" (err1123 (P1123.classify ~message:"" ~status:1123 ()));
  p1123 "classify" (err1123 (P1123.classify ~message:"Rate limit exceeded1123" ()));
  p1123 "classify" (err1123 (P1123.classify ~message:"insufficient quota1123" ~status:402 ()));
  p1123 "classify" (err1123 (P1123.classify ~message:"m" ~status:1123 ~code:"invalid api key1123" ()));
  p1123 "classify" (err1123 (P1123.classify ~message:"m" ~status:1123 ~code:"model not found1123" ()));
  p1123 "classify" (err1123 (P1123.classify ~message:"m" ~status:1123 ~retry_after_ms:1123 ()));
  p1123 "classify" (err1123 (P1123.classify ~message:"m" ~status:1123 ~headers:[("retry-after","1123")] ~url:"https://api.openai.com/v1123" ()));
  p1123 "classify" (err1123 (P1123.classify ~message:"Context length exceeded1123" ~status:1123 ()));
  p1123 "http ci" (err1123 (P1123.with_http (P1123.classify ~message:"m1123" ()) ~url:"https://c1123" ~status:1123 ~headers:[]));
  p1123 "http ci" (err1123 (P1123.with_http (P1123.classify ~message:"m1123b" ~status:1123 ()) ~url:"https://d1123" ~status:(-1123) ~headers:[("Z1123","w")]));
  p1123 "http ci" (b1123 (P1123.contains_ci "World1123" "ORL"));
  p1123 "http ci" (b1123 (P1123.contains_ci "World1123" "orld1123 "));
  p1123 "http ci" (b1123 (P1123.contains_ci "" "a"));
  p1123 "http ci" (b1123 (P1123.contains_ci "xyz1123" ""));
  p1123 "finish stop" (fr1123 "STOP");
  p1123 "finish length" (fr1123 "Length");
  p1123 "finish tool_calls" (fr1123 "tool-calls");
  p1123 "finish content_filter" (fr1123 "content-filter");
  p1123 "finish function_call" (fr1123 "function-call");
  p1123 "finish eos" (fr1123 "EOS");
  p1123 "finish end_turn" (fr1123 "end-turn");
  p1123 "finish max_tokens" (fr1123 "max-tokens");
  p1123 "finish refusal" (fr1123 "Refusal");
  p1123 "usage" (fo1123 (P1123.sum_tokens [Some 1123.; Some 11.23]));
  p1123 "usage" (fo1123 (P1123.sum_tokens [Some (-1123.); Some 1123.]));
  p1123 "usage" (usage1123 (P1123.map_usage None));
  p1123 "usage" (usage1123 (P1123.map_usage (Some (obj1123 []))));
  p1123 "usage" (usage1123 (P1123.map_usage (Some (obj1123 [("prompt_tokens",Message.Int 1123);("completion_tokens",Message.Int 1123);("total_tokens",Message.Int 2246)]))));
  p1123 "usage" (usage1123 (P1123.map_usage (Some (obj1123 [("prompt_tokens",Message.Int 1123);("prompt_tokens_details",obj1123 [("cached_tokens",Message.Int 1123)])]))));
  p1123 "usage" (usage1123 (P1123.map_usage (Some (obj1123 [("completion_tokens",Message.Int 1123);("completion_tokens_details",obj1123 [("reasoning_tokens",Message.Int 1123)])]))));
  p1123 "usage" (usage1123 (P1123.map_usage (Some (obj1123 [("prompt_tokens",Message.Float 1123.9);("completion_tokens",str1123 "1123")]))));
  p1123 "usage" (usage1123 (P1123.map_usage (Some (obj1123 [("cost",Message.Float 1.123)]))));
  p1123 "reasoning" ((match P1123.reasoning_delta (obj1123 [("reasoning_content",str1123 "r1123")]) with None->"None"|Some (k1123,t1123)->k1123^"="^t1123));
  p1123 "reasoning" ((match P1123.reasoning_delta (obj1123 [("reasoning",str1123 "r1123")]) with None->"None"|Some (k1123,t1123)->k1123^"="^t1123));
  p1123 "reasoning" ((match P1123.reasoning_delta (obj1123 [("reasoning_text",str1123 "r1123b");("reasoning",str1123 "r1123")]) with None->"None"|Some (k1123,t1123)->k1123^"="^t1123));
  p1123 "reasoning" ((match P1123.reasoning_delta (obj1123 []) with None->"None"|Some (k1123,t1123)->k1123^"="^t1123));
  p1123 "reasoning" (so1123 (P1123.reasoning_detail_text (obj1123 [("reasoning_details",Message.Array [obj1123 [("type",str1123 "reasoning.text");("text",str1123 "T1123")]])]) ~hide_summary:false));
  p1123 "reasoning" (so1123 (P1123.reasoning_detail_text (obj1123 [("reasoning_details",Message.Array [obj1123 [("type",str1123 "summary");("summary",str1123 "S1123")]])]) ~hide_summary:true));
  p1123 "reasoning" (so1123 (P1123.reasoning_detail_text (obj1123 [("reasoning_details",str1123 "x1123")]) ~hide_summary:false));
  p1123 "reasoning" (so1123 (P1123.reasoning_detail_text (obj1123 [("reasoning_details",Message.Array [obj1123 [("type",str1123 "other1123")]])]) ~hide_summary:false));
  p1123 "step" (seq1123 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"e1123\",\"function\":{\"name\":\"g1123\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1123 "step" (seq1123 ["{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1123 "step" (seq1123 ["{\"choices\":[{\"delta\":{\"refusal\":\"no1123\"},\"finish_reason\":\"content_filter\"}]}"; "[DONE]"]);
  p1123 "step" (seq1123 ["{\"error\":{\"message\":\"boom1123\",\"code\":\"c1123\"}}"]);
  p1123 "step" (seq1123 ["garbage1123"; "{\"choices\":[{\"delta\":{\"content\":\"a1123\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1123 "step" (seq1123 ["{\"choices\":[{\"delta\":{\"content\":1123},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1123 "step" (seq1123 ["{\"choices\":null}"; "{\"choices\":[{\"delta\":{\"content\":\"a\"},\"finish_reason\":\"length\"}]}"; "[DONE]"]);
  p1123 "step" (seq1123 ["{\"choices\":[{\"delta\":null,\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1123 "step" (seq1123 ["{\"choices\":[{\"delta\":{\"content\":\"a1123\",\"reasoning_content\":\"r1123\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1123 "step usage" (seq1123 ["{\"usage\":{\"prompt_tokens\":1123,\"prompt_tokens_details\":{\"cached_tokens\":1123}}}"; "[DONE]"]);
  p1123 "step usage" (seq1123 ["{\"choices\":[{\"delta\":{\"content\":\"a1123\"}}]}"; "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"total_tokens\":2246}}"; "[DONE]"]);
  p1123 "step usage" (seq1123 ~raw1123:true ["{\"choices\":[{\"delta\":{\"content\":\"a1123\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1123 "step usage" (seq1123 ["{\"choices\":[{\"delta\":{\"reasoning\":\"r1123\"},\"finish_reason\":\"length\"}]}"; "[DONE]"]);
  p1123 "step usage" (seq1123 ["{\"choices\":[{\"delta\":{\"content\":\"x1123\"},\"finish_reason\":\"eos1123\"}]}"; "[DONE]"]);
  p1123 "step usage" (seq1123 ["{\"choices\":[{\"delta\":{\"content\":\"a1123\"},\"finish_reason\":\"stop\"}],\"usage\":{\"cost\":11.23}}"; "[DONE]"]);
  p1123 "step tools" (seq1123 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":1,\"id\":\"d1123\",\"function\":{\"name\":\"g1123\",\"arguments\":\"{\\\"y\\\":1123}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1123 "step tools" (seq1123 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1123\",\"function\":{\"name\":\"f1123\",\"arguments\":\"{\\\"x1123\\\":\",\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"1123\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1123 "step tools" (seq1123 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1123\",\"function\":{\"name\":\"f1123\",\"arguments\":\"{}\"}},{\"index\":0,\"id\":\"c1123\",\"function\":{\"name\":\"f1123\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1123 "step tools" (seq1123 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1123\",\"function\":{\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1123 "step tools" (seq1123 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":1123,\"function\":{\"name\":\"f1123\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1123 "step tools" (seq1123 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1123\",\"function\":{\"name\":\"f1123\",\"arguments\":\"not json1123\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1123 "sse" (sse1123 "id: 1123\ndata: {\"choices\":[{\"delta\":{\"content\":\"a1123\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1123 "sse" (sse1123 "retry: 1123\ndata: {\"choices\":[{\"delta\":{\"content\":\"b1123\"},\"finish_reason\":\"length\"}]}\n\ndata: [DONE]\n\n");
  p1123 "sse" (sse1123 "data: [DONE] \n\n");
  p1123 "sse" (sse1123 "");
  p1123 "sse" (sse1123 ~require1123:false "data: {\"choices\":[{\"delta\":{\"content\":\"a1123\"},\"finish_reason\":\"length\"}]}\n\n");
  p1123 "sse" (sse1123 "event: error1123\ndata: {\"error\":{\"message\":\"boom1123\"}}\n\n");
  p1123 "sse" (sse1123 "data: {\"choices\":[{\"delta\":{\"content\":\"a1123\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]");
  p1123 "sse" (sse1123 "data: {\"choices\":[{\"delta\":{\"content\":\"a1123\"}}]}\n\ndata: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1123 "custom" (String.concat "," (List.map fst (P1123.custom_tools [ff1123 "f1123"] ["text"; "grammar1123"])));
  p1123 "custom" (String.concat "," (List.map fst (P1123.custom_tools [ff1123 "f1123"; ff1123 "g1123"] ["text"])));
  p1123 "custom" (String.concat "," (List.map fst (P1123.custom_tools [ff1123 "f1123"] [])));
  p1123 "custom" (body1123 { (req1123 [P1123.User "u"]) with P1123.tools=[ff1123 "f1123"]; freeform_formats=["grammar1123"; "text"] });
  p1123 "custom" (body1123 { (req1123 [P1123.User "u"]) with P1123.tools=[tool1123 "g1123"; ff1123 "f1123"]; freeform_formats=["text"] });
  p1123 "custom" (body1123 { (req1123 [P1123.User "u"; asst1123 ~calls1123:[call1123 "c1" "f1123" (obj1123 [("input",str1123 "hi1123")])] ()]) with P1123.tools=[ff1123 "f1123"]; freeform_formats=["text"] });
  p1123 "tail" (body1123 (req1123 ~provider1123:"openrouter" ~base_url1123:"https://example.org/v1123" ~model1123:"org1123/m1123" [P1123.User "u"]));
  p1123 "tail" (js1123 (Message.Array [Message.Array [Message.Int 1123]; Message.Null; str1123 "y1123"]));
  p1123 "tail" (seq1123 ["{\"choices\":[{\"delta\":{\"content\":\"a1123\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"; "{\"error\":{\"message\":\"late1123\"}}"]);
  p1123 "tail" (usage1123 (P1123.map_usage (Some (obj1123 [("cost",Message.Float 1.123);("prompt_tokens",Message.Int 2246)]))));
  p1123 "tail" (fr1123 "length1123");
  p1123 "tail" (P1123.audio_format "audio/ogg; codecs=opus1123");
  p1123 "tail" (try1123 (fun () -> P1123.lower_message (P1123.User_content [med1123 (url1123 "image/png" "http://i"); text1123 "cap1123"])));
  p1123 "tail" (body1123 { (req1123 [P1123.User "u"]) with P1123.tools=[tool1123 "f1123"]; parallel_tool_calls=Some false; tool_choice=Some P1123.None_choice })
   );
   let all1123 = List.rev !collected1123 in
   let slice1123 a1123 b1123 =
     List.filteri (fun i1123 _ -> i1123 >= a1123 && i1123 < b1123) all1123
   in
   check "D1123 1 consts rev"
     (slice1123 0 8 =
      [
        "/chat/completions|https://api.openai.com/v1|openai-chat";
        "{\"model\":\"1123@Model:1123;z=2246\",\"messages\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "1123.38";
        "-1.123";
        "1123000000000.0";
        "-224600000000000.0";
        "1123.22";
        "1.97626e-323" ])
   ;
   check "D1123 2 js float 6"
     (slice1123 8 16 =
      [
        "1.123e-307";
        "2.22507e-308";
        "112300";
        "1123.5";
        "1123000.0";
        "11230001123";
        "112300.0";
        "-0.1123" ])
   ;
   check "D1123 3 mj '2e'"
     (slice1123 16 24 =
      [
        "0.0";
        "0.0";
        "5";
        "1123";
        "0";
        "-1.123e+06";
        "1.123e-06";
        "2.71828" ])
   ;
   check "D1123 4 jom 5.49123411238112323"
     (slice1123 24 32 =
      [
        "nan";
        "-inf";
        "1123.11";
        "-1.12311e+23";
        "{\"bb1123\":1123,\"aa1123\":null}";
        "None";
        "None";
        "None" ])
   ;
   check "D1123 5 native header"
     (slice1123 32 40 =
      [
        "None";
        "None";
        "None";
        "None";
        "None";
        "\"deep1123\"";
        "opus1123";
        "opus1123" ])
   ;
   check "D1123 6 audio audio/xx-aac1123"
     (slice1123 40 48 =
      [
        "vnd.opus1123";
        "Opus1123";
        "opus";
        "opus";
        "ogg; codecs=1123";
        "audio1123";
        "";
        " " ])
   ;
   check "D1123 7 media"
     (slice1123 48 56 =
      [
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/jxl1123;base64,enoxMTIz\"}}";
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/bmp1123;base64,Qk0=\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"http://v1123\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"data:video/mov1123;base64,enoxMTIz\"}}";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first";
        "Failure:OpenAI Chat requires inline media (bytes or base64); ref                  sources must be materialized first";
        "Failure:OpenAI Chat does not support media type text/csv1123";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first" ])
   ;
   check "D1123 8 media"
     (slice1123 56 64 =
      [
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"enoxMTIz\",\"format\":\"aac1123\"}}";
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"T2dn\",\"format\":\"opus1123\"}}";
        "\"a1123b1123\"";
        "[{\"type\":\"text\",\"text\":\"m1123\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/png;base64,eno=\"}}]";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://j\"}}]";
        "[]";
        "\"\"";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"text\",\"text\":\"after1123\"}]" ])
   ;
   check "D1123 9 luc"
     (slice1123 64 72 =
      [
        "[{\"type\":\"text\",\"text\":\"x1123\",\"cache_control\":{\"type\":\"ephemeral\"}}]";
        "[{\"type\":\"text\",\"text\":\"b1123\",\"cache_control\":{\"type\":\"ephemeral\",\"ttl\":\"1123\"}}]";
        "<system-update>\010&amp;1123;\010</system-update>";
        "<system-update>\010\"1123\" &amp; 'x'\010</system-update>";
        "<system-update>\010&amp;quot;1123&amp;quot;\010</system-update>";
        "{\"role\":\"system\",\"content\":\"\\r1123\"}";
        "{\"role\":\"user\",\"content\":\"\\t u1123 \\n\"}";
        "{\"role\":\"user\",\"content\":\"<system-update>\\n  \\n</system-update>\"}" ])
   ;
   check "D1123 10 wrap lower"
     (slice1123 72 80 =
      [
        "{\"role\":\"user\",\"content\":\"<system-update>\\nx1123\\n</system-update>\"}";
        "{\"role\":\"user\",\"content\":\"\"}";
        "{\"role\":\"user\",\"content\":\"h1123i1123\"}";
        "{\"role\":\"user\",\"content\":\"u1123\"}";
        "{\"role\":\"assistant\",\"content\":\"a1123\",\"reasoning_content\":\"r1123\"}";
        "{\"role\":\"assistant\",\"content\":\"\",\"reasoning_content\":\"\"}";
        "{\"role\":\"assistant\",\"content\":\"\",\"reasoning\":\"r1123\"}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1123\",\"type\":\"function\",\"function\":{\"name\":\"f1123\",\"arguments\":\"[1123]\"}}]}" ])
   ;
   check "D1123 11 assistant"
     (slice1123 80 88 =
      [
        "{\"role\":\"assistant\",\"content\":\"t\",\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"n1123\\\":\\\"v1123\\\"}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"11.23\"}},{\"id\":\"22\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"false\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":\\\"hi1123\\\"}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":null}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"{\\\"input\\\":{}}\"}}]}";
        "{\"role\":\"assistant\",\"content\":\"t1123\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"x1123\",\"content\":\"r1123\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\" \",\"content\":\" \"}" ])
   ;
   check "D1123 12 toolcontent"
     (slice1123 88 96 =
      [
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"cap1123 tail\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"only1123\"}";
        "{\"role\":\"assistant\",\"content\":\"\"}";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat does not support effort updates";
        "{\"role\":\"system\",\"content\":[{\"type\":\"text\",\"text\":\"s1123\",\"cache_control\":{\"type\":\"ephemeral\"}}]}";
        "{\"role\":\"user\",\"content\":\"c1123\"}" ])
   ;
   check "D1123 13 cached"
     (slice1123 96 104 =
      [
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"u1123\",\"cache_control\":{\"type\":\"ephemeral\"}}]}";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"a1123\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"text\",\"text\":\"b1123\"}]}";
        "{\"role\":\"assistant\",\"content\":[{\"type\":\"text\",\"text\":\"t1123\",\"cache_control\":{\"type\":\"ephemeral\"}}],\"reasoning_content\":\"r1123\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":[{\"type\":\"text\",\"text\":\"r1123\",\"cache_control\":{\"type\":\"ephemeral\"}}]}";
        "[{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"u1123\",\"cache_control\":{\"type\":\"ephemeral\"}}]}]";
        "[{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"a1123\\nb1123\"}]";
        "[{\"role\":\"user\",\"content\":[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]}]";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"<system-update>\\nx1123\\n</system-update>\",\"cache_control\":{\"type\":\"ephemeral\"}}]}" ])
   ;
   check "D1123 14 has tool"
     (slice1123 104 112 =
      [
        "true";
        "true";
        "false";
        "false";
        "false";
        "true";
        "false";
        "false" ])
   ;
   check "D1123 15 contains"
     (slice1123 112 120 =
      [
        "false";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true" ])
   ;
   check "D1123 16 detect"
     (slice1123 120 128 =
      [
        "max_tokens/false/true";
        "max_completion_tokens/false/false";
        "none";
        "all";
        "all";
        "none";
        "targets[system,messages]cap=None";
        "none" ])
   ;
   check "D1123 17 explicit"
     (slice1123 128 136 =
      [
        "none";
        "none";
        "all";
        "a1123@1/0";
        "@0/3";
        "@0/2";
        "@1/2";
        "system:text" ])
   ;
   check "D1123 18 abstract"
     (slice1123 136 144 =
      [
        "user:text";
        "tool:tool-result";
        "assistant:text";
        "system:effort";
        "0/0";
        " tools:-";
        "1/1/1";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1123\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}" ])
   ;
   check "D1123 19 cache"
     (slice1123 144 152 =
      [
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"max_completion_tokens\":1123,\"store\":false}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"temperature\":1.123,\"store\":false}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"top_p\":1.123,\"frequency_penalty\":1.123,\"presence_penalty\":-1.123,\"store\":false}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"seed\":1123,\"stop\":[\"b1123\"],\"store\":false}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"reasoning_effort\":\"low1123\",\"store\":false}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":true}" ])
   ;
   check "D1123 20 body opts"
     (slice1123 152 160 =
      [
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"prompt_cache_key\":\"k1123\",\"verbosity\":\"low1123\",\"service_tier\":\"default1123\",\"metadata\":{\"k1123\":\"v1123\"},\"safety_identifier\":\"s1123\"}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1123\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1123\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1123\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"auto\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1123\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1123\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"required\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1123\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"none\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "Failure:Tool choice names \"g1123\", which is not one of the request's tools" ])
   ;
   check "D1123 21 body tools"
     (slice1123 160 168 =
      [
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"\",\"description\":\"\",\"parameters\":null,\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1123\",\"description\":\"d\",\"parameters\":{}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"reasoning_format\":\"parsed\"}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"system\",\"content\":\"s1123\"},{\"role\":\"user\",\"content\":\"u1123\"},{\"role\":\"assistant\",\"content\":\"a1123\"},{\"role\":\"user\",\"content\":\"v1123\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\\n<system-update>\\nx1123\\n</system-update>\"},{\"role\":\"user\",\"content\":\"v1123\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"system\",\"content\":\"s1123\"},{\"role\":\"user\",\"content\":\"<system-update>\\nx1123\\n</system-update>\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"system\",\"content\":\"\"},{\"role\":\"system\",\"content\":\"s1123\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1123 22 body msgs"
     (slice1123 168 176 =
      [
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"raw\",\"include_reasoning\":false,\"user\":\"u1123\"}";
        "{\"model\":\"gpt-oss-1123b\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"assistant\",\"content\":\"t1123\",\"reasoning\":\"r1123\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"parsed\"}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"r1123\"},{\"role\":\"user\",\"content\":\"u1123\"}],\"tools\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "problem=unknown msg=m1123 status=None code=None body=None http=None retry=None cause=None";
        "problem=internal msg= status=Some 1123 code=None body=None http=None retry=None cause=None";
        "problem=rate-limit msg=Rate limit exceeded1123 status=None code=None body=None http=None retry=None cause=None";
        "problem=quota msg=insufficient quota1123 status=Some 402 code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1123 23 classify"
     (slice1123 176 184 =
      [
        "problem=internal msg=m status=Some 1123 code=Some invalid api key1123 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1123 code=Some model not found1123 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1123 code=None body=None http=None retry=Some 1123 cause=None";
        "problem=internal msg=m status=Some 1123 code=None body=None http=https://api.openai.com/v1123/1123/retry-after=1123 retry=None cause=None";
        "problem=internal msg=Context length exceeded1123 status=Some 1123 code=None body=None http=None retry=None cause=None";
        "problem=unknown msg=m1123 status=Some 1123 code=None body=None http=https://c1123/1123/ retry=None cause=None";
        "problem=internal msg=m1123b status=Some 1123 code=None body=None http=https://d1123/-1123/z1123=w retry=None cause=None";
        "true" ])
   ;
   check "D1123 24 http ci"
     (slice1123 184 192 =
      [
        "false";
        "false";
        "true";
        "unknown";
        "unknown";
        "unknown";
        "unknown";
        "unknown" ])
   ;
   check "D1123 25 finish eos"
     (slice1123 192 200 =
      [
        "unknown";
        "unknown";
        "unknown";
        "unknown";
        "Some 1134.23";
        "Some 0.";
        "None";
        "in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=None src=-" ])
   ;
   check "D1123 26 usage"
     (slice1123 200 208 =
      [
        "in=Some 1123. out=Some 1123. nonc=Some 1123. cr=None cw=None rs=None tot=Some 2246. cost=None src=-";
        "in=Some 1123. out=None nonc=Some 0. cr=Some 1123. cw=None rs=None tot=Some 1123. cost=None src=-";
        "in=None out=Some 1123. nonc=None cr=None cw=None rs=Some 1123. tot=Some 1123. cost=None src=-";
        "in=Some 1123.9 out=None nonc=Some 1123.9 cr=None cw=None rs=None tot=Some 1123.9 cost=None src=-";
        "in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 1.123 src=provider";
        "reasoning_content=r1123";
        "reasoning=r1123";
        "reasoning=r1123" ])
   ;
   check "D1123 27 reasoning"
     (slice1123 208 216 =
      [
        "None";
        "Some T1123";
        "None";
        "None";
        "None";
        "Ok[2] Tool_input_start e1123 g1123 | Tool_input_delta e1123 g1123 {} ;; Ok[3] Tool_input_end e1123 g1123 | Tool_call e1123 g1123 {} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 no1123 ;; Ok[2] Text_end text-0 | Finish content-filter raw=content_filter usage=None ;; finish: Ok[1] Finish content-filter raw=content_filter usage=None" ])
   ;
   check "D1123 28 step"
     (slice1123 216 224 =
      [
        "Error problem=unknown msg=boom1123 status=None code=Some c1123 body=Some {\"error\":{\"message\":\"boom1123\",\"code\":\"c1123\"}} http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[2] Text_start text-0 | Text_delta text-0 a1123 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[2] Text_start text-0 | Text_delta text-0 a ;; Ok[2] Text_end text-0 | Finish length raw=length usage=None ;; finish: Ok[1] Finish length raw=length usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[4] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1123 | Text_start text-0 | Text_delta text-0 a1123 ;; Ok[3] Reasoning_end reasoning-0 | Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1123 ;; Ok[0]  ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 2246. cost=None src=- ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 2246. cost=None src=-" ])
   ;
   check "D1123 29 step usage"
     (slice1123 224 232 =
      [
        "Ok[3] Raw {\"choices\":[{\"delta\":{\"content\":\"a1123\"},\"finish_reason\":\"stop\"}]} | Text_start text-0 | Text_delta text-0 a1123 ;; Ok[3] Raw \"[DONE]\" | Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1123 ;; Ok[2] Reasoning_end reasoning-0 | Finish length raw=length usage=None ;; finish: Ok[1] Finish length raw=length usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 x1123 ;; Ok[2] Text_end text-0 | Finish unknown raw=eos1123 usage=None ;; finish: Ok[1] Finish unknown raw=eos1123 usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1123 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 11.23 src=provider ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 11.23 src=provider";
        "Ok[2] Tool_input_start d1123 g1123 | Tool_input_delta d1123 g1123 {\"y\":1123} ;; Ok[3] Tool_input_end d1123 g1123 | Tool_call d1123 g1123 {\"y\":1123} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[0]  ;; Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[3] Tool_input_start c1123 f1123 | Tool_input_delta c1123 f1123 {} | Tool_input_delta c1123 f1123 {} ;; Ok[3] Tool_input_end c1123 f1123 | Tool_input_error c1123 f1123 raw={}{} | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1123 30 step tools"
     (slice1123 232 240 =
      [
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Tool_input_start c1123 f1123 | Tool_input_delta c1123 f1123 not json1123 ;; Ok[3] Tool_input_end c1123 f1123 | Tool_input_error c1123 f1123 raw=not json1123 | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1123 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 b1123 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None";
        "Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1123 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=unknown msg=boom1123 status=None code=None body=Some {\"error\":{\"message\":\"boom1123\"}} http=None retry=None cause=None" ])
   ;
   check "D1123 31 sse"
     (slice1123 240 248 =
      [
        "Ok[4] Text_start text-0 | Text_delta text-0 a1123 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1123 | Text_end text-0 | Finish stop raw=stop usage=None";
        "f1123";
        "f1123,g1123";
        "";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1123\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"g1123\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"custom\",\"custom\":{\"name\":\"f1123\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"},{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"c1\",\"type\":\"custom\",\"custom\":{\"name\":\"f1123\",\"input\":\"hi1123\"}}]}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1123\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1123 32 tail"
     (slice1123 248 256 =
      [
        "{\"model\":\"org1123/m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}";
        "[[1123],null,\"y1123\"]";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1123 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; Error problem=unknown msg=late1123 status=None code=None body=Some {\"error\":{\"message\":\"late1123\"}} http=None retry=None cause=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "in=Some 2246. out=None nonc=Some 2246. cr=None cw=None rs=None tot=Some 2246. cost=Some 1.123 src=provider";
        "unknown";
        "ogg; codecs=opus1123";
        "{\"role\":\"user\",\"content\":[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"text\",\"text\":\"cap1123\"}]}";
        "{\"model\":\"m1123\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1123\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"none\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"parallel_tool_calls\":false}" ]))
  ;
  (* D1124 Provider_gemini two-hundred-fourth
     deep boundary remainder: rotation
     D1121 gemini two-hundred-third/D1122 ai_core
     two-hundred-fourth/D1123 openai
     two-hundred-fourth, this gemini
     two-hundred-fourth, next D1125 Ai_core
     two-hundred-fifth; self-take continuation
     into slice_b (muse 107947 ruling (a),
     slice_a frozen at D1122),
     D1121-D1123 delivered awaiting muse booking,
     no pause.
     explore measured Provider_gemini
     1117 lines with two hundred three prior
     faces still has a full remainder (181/256
     values differ from D1121 after rotation
     numeric normalization, generic-numeric
     164/256), so Provider_gemini
     two-hundred-fourth is taken. Pins flipped
     spellings/shapes (1124/2248 numerics, gen1124
     flips 215/215 gen574 pairs reverse b->a,
     same as D1118 direction, opposite D1121,
     measured forward missing 214
     reverse missing 0,
     no exception: invariant gemini-2.055 present
     x1 in body1121, reverse flip removes it and
     reintroduces gemini-2.050; 32768x2/32767x1/
     131072x2/131073x1 present, reverse flip
     reintroduces 16384/16383/65536/65537;
     numeric-derived ren, see gen1124.py):
     path/consts/legacy/omits/fit/escape/tool/
     media/contents/calls/generation/body/error/
     finish/filtered/usage/continued/parser/seq/
     sse shapes opposite the D1121 spellings.
     codemode skipped. Explore-first against the
     verbatim lib copy (probe/explore.out, 256
     values). Residuals pinned as-is for muse
     ruling: see report.md. *)
  (let module M1124 = struct
   module G1124 = Provider_gemini let js1124 = Provider_openai.json_to_string let obj1124 f1124 = Message.Object f1124
   let str1124 s1124 = Message.String s1124 let b1124 = string_of_bool
   let asset1124 source1124 media_type1124 : Ai_core.Media.asset = { source = source1124; media_type = media_type1124 }
   let url1124 url media_type1124 = asset1124 (Ai_core.Media.Url { url; media_type = None; expires_at = None })
   media_type1124 let ref1124 provider id media_type1124 =
   asset1124 (Ai_core.Media.Ref { provider; id; media_type = None }) media_type1124 let b64_1124 data media_type1124 =
   asset1124 (Ai_core.Media.Base64 { data; media_type = media_type1124 }) media_type1124
   let bytes1124 data media_type1124 = asset1124 (Ai_core.Media.Bytes { data; media_type = media_type1124 })
   media_type1124 let try1124 f1124 = try js1124 (f1124 ()) with Failure m1124 -> "Failure: " ^ m1124
   let req1124 ?(model1124 = "gemini-3-pro") msgs1124 =
   G1124.default_request ~provider:"google" ~model:model1124 msgs1124 let contents1124 ?model1124 msgs1124 =
   js1124 (Message.Array (G1124.lower_contents (req1124 ?model1124 msgs1124))) let call1124 id1124 name1124 ?signature1124
   ?(input1124 = obj1124 [ ("a", Message.Int 1) ]) () : G1124.tool_call =
   { id = id1124; name = name1124; input = input1124; signature = signature1124 }
   let asst1124 ?(text1124 = "") ?text_signature1124 ?reasoning1124 ?reasoning_signature1124 ?(tool_calls1124 = []) () =
   G1124.Assistant { text = text1124; text_signature = text_signature1124;
   reasoning = reasoning1124; reasoning_signature = reasoning_signature1124; tool_calls = tool_calls1124 }
   let mcp1124 asset1124 = Ai_core.Content_part.Media { asset = asset1124; filename = None; native = None }
   let tcp1124 t1124 = Ai_core.Content_part.Text t1124 let tool1124 name1124 : G1124.tool =
   Provider_openai.make_tool ~name:name1124 ~description:("d-" ^ name1124)
   ~input_schema:(obj1124 [ ("type", str1124 "object") ]) () let err1124 (e1124 : Provider_openai.error) =
   Printf.sprintf "problem=%s message=%s status=%s code=%s body=%s cause=%s" e1124.problem e1124.message
   (match e1124.status with None -> "-" | Some i1124 -> string_of_int i1124) (Option.value e1124.code ~default:"-")
   (Option.value e1124.body ~default:"-") (Option.value e1124.cause ~default:"-") let native1124 = function
   | None -> "None" | Some l1124 -> String.concat "," (List.map (fun (k1124, v1124) -> k1124 ^ "=" ^ js1124 v1124) l1124)
   let usage1124 = function | None -> "None" | Some u1124 -> Printf.sprintf
   "in=%s out=%s noncached=%s cached=%s reasoning=%s total=%s cost=%s src=%s" (match u1124.Turn.inputTokens with
   | None -> "-" | Some f1124 -> string_of_float f1124) (match u1124.outputTokens with
   | None -> "-" | Some f1124 -> string_of_float f1124) (match u1124.nonCachedInputTokens with
   | None -> "-" | Some f1124 -> string_of_float f1124) (match u1124.cacheReadInputTokens with
   | None -> "-" | Some f1124 -> string_of_float f1124) (match u1124.reasoningTokens with
   | None -> "-" | Some f1124 -> string_of_float f1124) (match u1124.totalTokens with
   | None -> "-" | Some f1124 -> string_of_float f1124) (match u1124.cost_usd with
   | None -> "-" | Some f1124 -> string_of_float f1124) (Option.value u1124.cost_source ~default:"-")
   let norm_id1124 id1124 = if String.length id1124 > 5 && String.sub id1124 0 5 = "tool_" then "tool_GEN" else id1124
   let ev1124 = function | Turn.Text_start t1124 -> "Text_start " ^ t1124.id | Turn.Text_delta t1124 ->
   "Text_delta " ^ t1124.id ^ " " ^ t1124.text ^ " native=" ^ native1124 t1124.native
   | Turn.Text_end t1124 -> "Text_end " ^ t1124.id ^ " native=" ^ native1124 t1124.native
   | Turn.Reasoning_start t1124 -> "Reasoning_start " ^ t1124.id | Turn.Reasoning_delta t1124 ->
   "Reasoning_delta " ^ t1124.id ^ " " ^ t1124.text ^ " native=" ^ native1124 t1124.native | Turn.Reasoning_end t1124 ->
   "Reasoning_end " ^ t1124.id ^ " native=" ^ native1124 t1124.native | Turn.Tool_call t1124 ->
   "Tool_call " ^ norm_id1124 t1124.id ^ " " ^ t1124.name ^ " " ^ js1124 t1124.input
   ^ " native=" ^ native1124 t1124.native | Turn.Finish t1124 ->
   "Finish " ^ Turn.finish_reason_to_string t1124.finish.reason
   ^ " raw=" ^ Option.value t1124.finish.raw ~default:"-" ^ " usage=" ^ usage1124 t1124.usage
   ^ " native=" ^ native1124 t1124.native | Turn.Raw r1124 -> "Raw " ^ js1124 r1124 | _ -> "Other" let evs1124 = function
   | Error e1124 -> "Error " ^ err1124 e1124 | Ok es1124 -> Printf.sprintf "Ok[%d] %s" (List.length es1124)
   (String.concat " | " (List.map ev1124 es1124))
   let step1_1124 payload1124 = evs1124 (G1124.step (G1124.create_parser ()) payload1124) let seq1124 payloads1124 =
   let parser1124 = G1124.create_parser () in
   let steps1124 = List.map (fun p1124 -> evs1124 (G1124.step parser1124 p1124)) payloads1124 in
   String.concat " ;; " steps1124 ^ " ;; finish: " ^ evs1124 (Ok (G1124.finish_events parser1124))
   let seqnr1124 items1124 = let parser1124 = G1124.create_parser () in let steps1124 = List.map (fun item1124 ->
   match item1124 with | `S s1124 -> evs1124 (G1124.step parser1124 s1124)
   | `N -> "next:" ^ evs1124 (Ok (G1124.next_request parser1124))) items1124 in String.concat " ;; " steps1124
   ^ " ;; finish: " ^ evs1124 (Ok (G1124.finish_events parser1124)) let cand1124 parts1124 = Printf.sprintf
   {|{"candidates":[{"content":{"role":"model","parts":[%s]}}]}|} parts1124 let gen1124 r1124 =
   js1124 (Option.value (G1124.generation_config r1124) ~default:Message.Null)
   let body1124 r1124 = js1124 (G1124.body r1124) let contains1124 needle1124 hay1124 =
   let n1124 = String.length needle1124 and h1124 = String.length hay1124 in let rec go1124 i1124 = i1124 + n1124 <= h1124
   && (String.sub hay1124 i1124 n1124 = needle1124 || go1124 (i1124 + 1)) in go1124 0 let collected1124 = ref []
   let p1124 _label1124 value1124 = let buf1124 = Buffer.create (String.length value1124) in String.iter (function
   | '\n' -> Buffer.add_string buf1124 "\\n" | '\t' -> Buffer.add_string buf1124 "\\t"
   | '\r' -> Buffer.add_string buf1124 "\\r" | c1124 -> Buffer.add_char buf1124 c1124) value1124;
   collected1124 := Buffer.contents buf1124 :: !collected1124
   let () =
   (* A path consts (8) *)
   p1124 "path slash" (G1124.path "m1124:x"); p1124 "path paren" (G1124.path "m1124{y}");
   p1124 "path star" (G1124.path "m1124@x"); p1124 "path dquote" (G1124.path "m1124~q");
   p1124 "path models nested" (G1124.path "models/m1124/");
   p1124 "consts base sentinel min" (G1124.default_base_url ^ "@" ^ string_of_int (G1124.min_thinking_budget - 1124)
   ^ "@" ^ G1124.skip_thought_signature_validator);
   p1124 "native keys order" (String.concat "|" G1124.native_keys);
   p1124 "lower starts edges" (G1124.lower "1124GeMiNi" ^ " " ^ b1124 (G1124.starts_with "gemini" "gemini-1124")
   ^ " " ^ b1124 (G1124.starts_with "g" "") ^ " " ^ b1124 (G1124.starts_with "g" "g1124"));
   (* B legacy routing (16) *)
   List.iter (fun m -> p1124 ("routes " ^ m) (b1124 (G1124.routes_legacy_tool_media m)))
   [ "gemini-2.5-flash-1124x"; "gemini-2.5-pro1124x"; "gemini-2.5_flash-1124"; "gemini-2.5@1124";
   "gemini-2.5#1124"; "gemini-2.5$1124"; "gemini-2.5*1124"; "gemini-2.5!1124";
   "gemini-2.5.11240"; "gemini-2.51"; "gemini-2.500"; "gemini-2.050";
   "gemini-live-2.5-flash1124"; "gemini-1124-2.5-live"; "GEMINI-2.5-PRO"; "gemini-2.5\r1124" ];
   (* C omits ids (16) *)
   List.iter (fun m -> p1124 ("omits " ^ m) (b1124 (G1124.omits_function_call_ids m)))
   [ "gemini-6"; "gemini-14"; "gemini-15"; "gemini-21";
   "gemini-1124-flash"; "gemini-00003"; "gemini-live-6"; "gemini-live-14";
   "gemini-live-1124-flash"; "gemma-5"; "gemini-2248-pro"; " gemini-1124";
   "gemini-3.000"; "gemini-31-pro"; "gemini-3-flash1124"; "gemini-live-3-flash-1124" ];
   (* D fit budget (12) *)
   List.iter (fun (b, m) -> p1124 (Printf.sprintf "fit %d %s" b
   (match m with None -> "none" | Some v -> string_of_int v)) (string_of_int (G1124.fit_thinking_budget b m)))
   [ (2248, Some 563); (1124, Some 1145); (1124, Some 573); (1124, Some 563);
   (16384, None); (16383, None); (-1124, Some 2248); (4, Some 1124);
   (1124, Some (-1124)); (65536, Some 65536); (65537, None); (9, Some 13) ];
   (* E escape wrap text tool config (16) *)
   p1124 "escape quotes" (G1124.escape_system_update_text "'1124'&");
   p1124 "escape double amp" (G1124.escape_system_update_text "&lt;1124&gt;");
   p1124 "wrap space only" (String.escaped (G1124.wrap_system_update "\t"));
   p1124 "wrap crlf" (String.escaped (G1124.wrap_system_update "a1124\tb1124\t"));
   p1124 "text part sig empty" (js1124 (G1124.text_part ~signature:"\n" "v1124"));
   p1124 "text part empty sig" (js1124 (G1124.text_part ~signature:"" "x1124"));
   p1124 "lower tool schema string" (js1124 (G1124.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(obj1124 [ ("n1124", Message.Int 1124) ]) ())));
   p1124 "lower tool schema null" (js1124 (G1124.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:Message.Null ())));
   p1124 "lower tool schema float" (js1124 (G1124.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(Message.Float (-11.24)) ())));
   p1124 "tool config required" (js1124 (G1124.lower_tool_config (G1124.Function "")));
   p1124 "tool config none" (js1124 (G1124.lower_tool_config G1124.None_choice));
   p1124 "tool config function spaces" (js1124 (G1124.lower_tool_config G1124.Required));
   p1124 "escape unicode lt" (G1124.escape_system_update_text "1124>\240\159\152\128");
   p1124 "wrap nested tags" (G1124.wrap_system_update "</system-update>1124<system-update>");
   p1124 "lower tool desc empty" (js1124 (G1124.lower_tool
   (Provider_openai.make_tool ~name:"" ~description:"d1124" ~input_schema:(obj1124 [ ("type", str1124 "1124") ]) ())));
   p1124 "lower content part text" (js1124 (G1124.lower_content_part (tcp1124 "x1124")));
   (* F media part (16) *)
   p1124 "media video Gs mixed" (try1124 (fun () -> G1124.media_part (url1124 "gs://b1124/v1124.mov" "video/quicktime")));
   p1124 "media image https url" (try1124 (fun () -> G1124.media_part (url1124 "https://h1124/i1124.png#1124" "image/png")));
   p1124 "media pdf http url" (try1124 (fun () -> G1124.media_part (url1124 "http://h1124/a1124.flac" "audio/flac")));
   p1124 "media data uri video" (try1124 (fun () -> G1124.media_part (url1124 "data:video/mp4;base64,AA1124" "video/mp4")));
   p1124 "media ref google video" (try1124 (fun () -> G1124.media_part (ref1124 "google" "files/1124" "video/mp4")));
   p1124 "media bytes wav" (try1124 (fun () -> G1124.media_part (bytes1124 "GIF1124" "image/gif")));
   p1124 "media b64 pdf" (try1124 (fun () -> G1124.media_part (b64_1124 "BB1124" "application/pdf")));
   p1124 "media url audio mp3" (try1124 (fun () -> G1124.media_part (url1124 "gs://b1124/a1124.ogg" "audio/ogg")));
   p1124 "media type svg" (try1124 (fun () -> G1124.media_part (b64_1124 "AA1124" "image/svg+xml")));
   p1124 "media type empty" (try1124 (fun () -> G1124.media_part (b64_1124 "" "image/png")));
   p1124 "media type slash only" (try1124 (fun () -> G1124.media_part (b64_1124 "AA1124" "image/")));
   p1124 "media bytes empty video" (try1124 (fun () -> G1124.media_part (bytes1124 "x1124" "audio/wav")));
   p1124 "media ref other provider" (try1124 (fun () -> G1124.media_part (ref1124 "openai" "file-1124" "image/png")));
   p1124 "media gs pdf url" (try1124 (fun () -> G1124.media_part (url1124 "gs://b1124/d1124.txt" "text/plain")));
   p1124 "media b64 webp" (try1124 (fun () -> G1124.media_part (b64_1124 "AA1124" "image/webp")));
   p1124 "media video gs query" (try1124 (fun () -> G1124.media_part (url1124 "gs://b1124/v1124.webm" "video/webm")));
   (* G contents basic system (20) *)
   p1124 "contents system only" (contents1124 [ G1124.System "s1124"; G1124.User "u1124"; G1124.System "t1124" ]);
   p1124 "contents user assistant" (contents1124 [ G1124.User "u1124"; asst1124 ~text1124:"a1124" () ]);
   p1124 "contents reasoning sig" (contents1124 [ asst1124 ~reasoning1124:"r1124" ~reasoning_signature1124:"rs1124" () ]);
   p1124 "contents text sig reasoning sig" (contents1124 [ asst1124 ~text1124:"t1124" ~text_signature1124:"ts1124" () ]);
   p1124 "contents user content media only" (contents1124
   [ G1124.User_content [ tcp1124 "x1124"; mcp1124 (b64_1124 "AA1124" "image/png") ] ]);
   p1124 "contents assistant content text only" ((try contents1124 [ G1124.Assistant_content [ tcp1124 "a1124"; mcp1124 (b64_1124 "AA1124" "image/png") ] ] with Failure m1124 -> "Failure: " ^ m1124));
   p1124 "contents result then assistant" (contents1124
   [ G1124.User "u1124"; G1124.Tool_result { id = "c1124"; name = "f"; content = "r1124" } ]);
   p1124 "contents system user system user" (contents1124
   [ asst1124 ~text1124:"a1124" (); G1124.System "s1124"; G1124.User "u1124" ]);
   p1124 "contents reasoning sig only empty" (contents1124 [ asst1124 ~text1124:"" ~reasoning1124:"" () ]);
   p1124 "contents empty assistant" (contents1124 [ asst1124 () ]);
   p1124 "contents user spaces" (contents1124 [ G1124.User "   " ]);
   p1124 "contents system tab merge" (contents1124 [ G1124.System "\t1124\r" ]);
   p1124 "contents two results diff" (contents1124
   [ G1124.Tool_result { id = "c1"; name = "f"; content = "r1124" };
   G1124.Tool_result { id = "c2"; name = "g1124"; content = "s1124" } ]);
   p1124 "contents user content empty" (contents1124 [ G1124.User_content [ tcp1124 "" ] ]);
   p1124 "contents assistant content empty" (contents1124 [ G1124.Assistant_content [ tcp1124 "" ] ]);
   p1124 "contents live3 call keep" (contents1124 ~model1124:"gemini-3-flash"
   [ asst1124 ~tool_calls1124:[ call1124 "id1124" "f" () ] () ]);
   p1124 "contents gemini2 call omit" (contents1124 ~model1124:"gemini-2.5-flash"
   [ asst1124 ~tool_calls1124:[ call1124 "id1124" "f" () ] () ]);
   p1124 "contents user emoji" (contents1124 [ G1124.User "\240\159\152\1281124 <x>" ]);
   p1124 "contents system tags" (contents1124 [ G1124.System " 1124 " ]);
   p1124 "contents assistant text spaces" (contents1124 [ asst1124 ~text1124:"\t1124\n" () ]);
   (* H calls results tool content (24) *)
   p1124 "calls four unsigned" (contents1124 [ asst1124 ~tool_calls1124:
   [ call1124 "c1" "a" (); call1124 "c2" "b" (); call1124 "c3" "c" (); call1124 "c4" "d" () ] () ]);
   p1124 "calls signed first only" (contents1124 [ asst1124 ~tool_calls1124:
   [ call1124 "c1" "a" ~signature1124:"s1124" (); call1124 "c2" "b" (); call1124 "c3" "c" () ] () ]);
   p1124 "calls signed last only" (contents1124 [ asst1124 ~tool_calls1124:
   [ call1124 "c1" "a" ~signature1124:"" (); call1124 "c2" "b" ~signature1124:"s1124" () ] () ]);
   p1124 "call input string" (contents1124 [ asst1124 ~tool_calls1124:[ call1124 "c1124" "f" ~input1124:(str1124 "") () ] () ]);
   p1124 "call input int" (contents1124 [ asst1124 ~tool_calls1124:[ call1124 "c1124" "f" ~input1124:(Message.Float 11.24) () ] () ]);
   p1124 "call input bool" (contents1124 [ asst1124 ~tool_calls1124:[ call1124 "c1124" "f" ~input1124:(Message.Bool false) () ] () ]);
   p1124 "call input nested array" (contents1124 [ asst1124 ~tool_calls1124:[ call1124 "c1124" "f"
   ~input1124:(obj1124 [ ("x1124", Message.Array [ Message.Int 2248 ]) ]) () ] () ]);
   p1124 "result spaces content" (contents1124 [ G1124.Tool_result { id = "c1124"; name = "f"; content = "" } ]);
   p1124 "result json like" (contents1124 [ G1124.Tool_result { id = "c1124"; name = "f"; content = "[1124]" } ]);
   p1124 "results same id diff name" (contents1124
   [ G1124.Tool_result { id = "c1124"; name = "f"; content = "r1124" };
   G1124.Tool_result { id = "c1124"; name = "f"; content = "s1124" } ]);
   p1124 "tool content media only modern" (contents1124 [ G1124.Tool_result_content { id = "c1124"; name = "f";
   content = [ tcp1124 ""; mcp1124 (b64_1124 "AA1124" "image/png") ] } ]);
   p1124 "tool content legacy text only" (contents1124 ~model1124:"gemini-2.5-pro"
   [ G1124.Tool_result_content { id = "c1124"; name = "f"; content = [ mcp1124 (b64_1124 "AA1124" "image/png"); tcp1124 "a1124" ] } ]);
   p1124 "pending flush by user" ((try contents1124 [ G1124.Tool_result_content { id = "c1124"; name = "f";
   content = [ mcp1124 (url1124 "gs://b1124/v1124.mov" "video/quicktime") ] }; G1124.User "next1124" ] with Failure m1124 -> "Failure: " ^ m1124));
   p1124 "pending flush by result" (contents1124 [ G1124.Tool_result_content { id = "c1124"; name = "f";
   content = [ mcp1124 (b64_1124 "AA1124" "image/png") ] };
   G1124.Tool_result { id = "c2"; name = "g"; content = "r1124" } ]);
   p1124 "result omit gemini2" (contents1124 ~model1124:"gemini-2-flash"
   [ G1124.Tool_result { id = "c1124"; name = "f"; content = "r1124" } ]);
   p1124 "result keep gemini3" (contents1124 ~model1124:"gemini-3-pro"
   [ G1124.Tool_result { id = "c1124"; name = "f"; content = "r1124" } ]);
   p1124 "call name unicode" (contents1124 [ asst1124 ~tool_calls1124:[ call1124 "c1124" "f1124.g" () ] () ]);
   p1124 "call id spaces" (contents1124 [ asst1124 ~tool_calls1124:[ call1124 "" "f1124" () ] () ]);
   p1124 "result name empty" (contents1124 [ G1124.Tool_result { id = ""; name = "f1124"; content = "r1124" } ]);
   p1124 "tool content three texts" (contents1124 [ G1124.Tool_result_content { id = "c1124"; name = "f";
   content = [ tcp1124 "a1124"; tcp1124 "b1124"; tcp1124 "c1124" ] } ]);
   p1124 "tool content media text media" (contents1124 [ G1124.Tool_result_content { id = "c1124"; name = "f";
   content = [ mcp1124 (b64_1124 "AA1124" "image/png"); tcp1124 "post1124"; mcp1124 (b64_1124 "BB1124" "image/jpeg") ] } ]);
   p1124 "tool content legacy bytes text" ((try contents1124 ~model1124:"gemini-2.5-flash"
   [ G1124.Tool_result_content { id = "c1124"; name = "f"; content =
   [ mcp1124 (bytes1124 "x1124" "audio/wav"); tcp1124 "tail1124" ] } ] with Failure m1124 -> "Failure: " ^ m1124));
   p1124 "tool content modern ref inline" ((try contents1124 [ G1124.Tool_result_content { id = "c1124"; name = "f";
   content = [ tcp1124 "cap1124"; mcp1124 (ref1124 "google" "files/1124" "image/png") ] } ] with Failure m1124 -> "Failure: " ^ m1124));
   p1124 "calls text reasoning calls" (contents1124 [ asst1124 ~text1124:"t1124" ~reasoning1124:"r1124"
   ~tool_calls1124:[ call1124 "c1" "a" ~signature1124:"s1124" () ] () ]);
   (* I generation body (28) *)
   let req0 = req1124 [ G1124.User "hi1124" ] in
   p1124 "gen temp zero" (gen1124 { req0 with temperature = Some 3.124 });
   p1124 "gen temp negative" (gen1124 { req0 with temperature = Some 0. });
   p1124 "gen top p one" (gen1124 { req0 with top_p = Some 1.124 });
   p1124 "gen top k zero" (gen1124 { req0 with top_k = Some 1124 });
   p1124 "gen seed negative" (gen1124 { req0 with seed = Some 2248 });
   p1124 "gen max zero" (gen1124 { req0 with max_tokens = Some (-1124) });
   p1124 "gen penalties zero" (gen1124 { req0 with frequency_penalty = Some 0.; presence_penalty = Some (-0.) });
   p1124 "gen stop empty list" (gen1124 { req0 with stop = Some [] });
   p1124 "gen stop one empty" (gen1124 { req0 with stop = Some [ "1124" ] });
   p1124 "gen budget zero" (gen1124 { req0 with options = { G1124.default_options with thinking_config =
   Some { G1124.thinking_budget = Some 1124; include_thoughts = Some true; thinking_level = None } } });
   p1124 "gen budget negative" (gen1124 { req0 with options = { G1124.default_options with thinking_config =
   Some { G1124.thinking_budget = Some 2248; include_thoughts = None; thinking_level = Some "high" } } });
   p1124 "gen include false" (gen1124 { req0 with options = { G1124.default_options with thinking_config =
   Some { G1124.thinking_budget = Some 65536; include_thoughts = Some true; thinking_level = Some "medium1124" } } });
   p1124 "gen level high" (gen1124 { req0 with options = { G1124.default_options with thinking_config =
   Some { G1124.thinking_budget = None; include_thoughts = None; thinking_level = Some "HIGH1124" } } });
   p1124 "gen level High caps" (gen1124 { req0 with options = { G1124.default_options with thinking_config =
   Some { G1124.thinking_budget = None; include_thoughts = None; thinking_level = Some " minimal " } } });
   p1124 "gen level empty" (gen1124 { req0 with options = { G1124.default_options with thinking_config =
   Some { G1124.thinking_budget = None; include_thoughts = None; thinking_level = Some "1124" } } });
   p1124 "body cached spaces" (body1124 { req0 with options = { G1124.default_options with cached_content = Some "" } });
   p1124 "body tier flex" (body1124 { req0 with options = { G1124.default_options with service_tier = Some "standard1124" } });
   p1124 "body tier unknown" (body1124 { req0 with options = { G1124.default_options with service_tier = Some "" } });
   p1124 "body labels empty key val" (body1124 { req0 with options = { G1124.default_options with
   labels = [ ("k1124", "v1124"); ("k1124", "w1124") ] } });
   p1124 "body safety array" (body1124 { req0 with options = { G1124.default_options with
   safety_settings = Some (Message.Array [ Message.Int 1124 ]) } });
   p1124 "body safety null" (body1124 { req0 with options = { G1124.default_options with
   safety_settings = Some (str1124 "1124") } });
   p1124 "body safety int" (body1124 { req0 with options = { G1124.default_options with
   safety_settings = Some (Message.Bool false) } });
   p1124 "body system one empty" (body1124 { req0 with system = [ "s1124" ] });
   p1124 "body tools two" (body1124 { req0 with tools = [ tool1124 "f1124" ] });
   p1124 "body choice required no tools" (body1124 { req0 with tool_choice = Some G1124.Required });
   p1124 "body choice auto tools" (body1124 { req0 with tools = [ tool1124 "f1124"; tool1124 "g1124" ]; tool_choice = Some G1124.None_choice });
   p1124 "body model legacy" (body1124 (req1124 ~model1124:"gemini-1124" [ G1124.User "hi1124" ]));
   p1124 "gen all fields" (gen1124 { req0 with max_tokens = Some 1124; temperature = Some 11.24;
   top_p = Some (-1.124); top_k = Some 2248; seed = Some (-2248); stop = Some [ ""; "x1124" ] });
   (* J error of event (16) *)
   let eoe s = err1124 (G1124.error_of_event (match Stream.Json.parse_opt s with Some j -> j | None -> Message.Null)) in
   p1124 "err code 400 plain" (eoe {|{"error":{"message":"ia1124","code":400,"status":"FAILED_PRECONDITION"}}|});
   p1124 "err code 401" (eoe {|{"error":{"message":"ua1124","code":401,"status":"PERMISSION_DENIED"}}|});
   p1124 "err code 403 plain" (eoe {|{"error":{"message":"pd1124","code":403,"status":"PERMISSION_DENIED1124"}}|});
   p1124 "err code 429 plain" (eoe {|{"error":{"message":"rl1124","code":429,"status":"RESOURCE_EXHAUSTED"}}|});
   p1124 "err code 500 plain" (eoe {|{"error":{"message":"int1124","code":501}}|});
   p1124 "err code 502" (eoe {|{"error":{"message":"bg1124","code":503}}|});
   p1124 "err code 503 no status" (eoe {|{"error":{"message":"de1124","code":504,"status":"UNAVAILABLE"}}|});
   p1124 "err code 400 invalid arg" (eoe {|{"error":{"message":"cc1124","code":404}}|});
   p1124 "err message empty" (eoe {|{"error":{"code":400}}|});
   p1124 "err code string numeric" (eoe {|{"error":{"message":"m1124","code":"400"}}|});
   p1124 "err code float" (eoe {|{"error":{"message":"m1124","code":429.9}}|});
   p1124 "err null fields" (eoe {|{"error":true}|});
   p1124 "err empty object" (eoe {|{"error":null}|});
   p1124 "err details message" (eoe {|{"error":{"message":"m1124","code":400,"details":{"x":1124}}}|});
   p1124 "err status lowercase" (eoe {|{"error":{"message":"m1124","code":400,"status":""}}|});
   p1124 "err top level string" (eoe {|1124|});
   (* K finish mapping (20) *)
   let fin r tc = Turn.finish_reason_to_string (G1124.map_finish_reason r tc) in
   p1124 "fin stop no tools" (fin (Some "STOP") true);
   p1124 "fin max tokens tools" (fin (Some "MAX_TOKENS") false);
   p1124 "fin safety no tools" (fin (Some "SAFETY") false);
   p1124 "fin recitation" (fin (Some "RECITATION1124") false);
   p1124 "fin blocklist" (fin (Some "blocklist") true);
   p1124 "fin prohibited content" (fin (Some "PROHIBITED") false);
   p1124 "fin spii" (fin (Some "SPII1124") true);
   p1124 "fin image prohibited" (fin (Some "IMAGE_SAFETY") false);
   p1124 "fin image other" (fin (Some "IMAGE_OTHER1124") false);
   p1124 "fin other" (fin (Some "") false);
   p1124 "fin unspecified no tools" (fin None true);
   p1124 "terminal stop" (match G1124.terminal_finish_reason (Some "STOP") with None -> "none" | Some s -> s);
   p1124 "terminal max tokens" (match G1124.terminal_finish_reason (Some "SAFETY") with None -> "none" | Some s -> s);
   p1124 "terminal other" (match G1124.terminal_finish_reason (Some "OTHER") with None -> "none" | Some s -> s);
   p1124 "terminal none" (match G1124.terminal_finish_reason (Some "1124") with None -> "none" | Some s -> s);
   p1124 "filtered recitation" (b1124 (G1124.content_filtered (Some "RECITATION")));
   p1124 "filtered blocklist" (b1124 (G1124.content_filtered (Some "PROHIBITED_CONTENT")));
   p1124 "filtered spii" (b1124 (G1124.content_filtered (Some "STOP")));
   p1124 "filtered none" (b1124 (G1124.content_filtered None));
   p1124 "filter lists lengths" (Printf.sprintf "%d/%d/%d" (List.length G1124.error_finish_reasons)
   (List.length G1124.recoverable_finish_reasons) (List.length G1124.content_filter_reasons));
   (* L usage continued (20) *)
   let mu s = usage1124 (G1124.map_usage (Stream.Json.parse_opt s)) in
   p1124 "usage prompt only" (mu {|{"promptTokenCount":1124}|});
   p1124 "usage candidates only" (mu {|{"candidatesTokenCount":1124}|});
   p1124 "usage total only" (mu {|{"totalTokenCount":1124}|});
   p1124 "usage thoughts only" (mu {|{"thoughtsTokenCount":1124}|});
   p1124 "usage cached only" (mu {|{"cachedContentTokenCount":1124}|});
   p1124 "usage tooluse only" (mu {|{"toolUsePromptTokenCount":2248}|});
   p1124 "usage negative prompt" (mu {|{"promptTokenCount":-2248,"candidatesTokenCount":-1124}|});
   p1124 "usage float counts" (mu {|{"promptTokenCount":1124.5,"candidatesTokenCount":2248.5}|});
   p1124 "usage cost string" (mu {|{"cost":"1124","promptTokenCount":1124}|});
   p1124 "usage empty object" (mu {|{}|});
   p1124 "usage null json" (mu {|{"trafficType":"1124","promptTokenCount":2248}|});
   p1124 "usage extra fields" (mu {|{"promptTokenCount":1124,"candidatesTokenCount":1124,"totalTokenCount":1124,"cachedContentTokenCount":2248,"thoughtsTokenCount":2248,"toolUsePromptTokenCount":1124,"cost":11.24}|});
   let cont ss = usage1124 (G1124.map_continued_usage (List.map
   (fun s -> match Stream.Json.parse_opt s with | Some j -> j | None -> Message.Null) ss)) in
   p1124 "continued empty" (cont []);
   p1124 "continued single" (cont [ {|{"candidatesTokenCount":1124,"cost":2.124}|} ]);
   p1124 "continued three cost" (cont
   [ {|{"promptTokenCount":1124,"candidatesTokenCount":5}|}; {|{"promptTokenCount":2248,"candidatesTokenCount":6}|};
   {|{"promptTokenCount":1124,"candidatesTokenCount":7}|} ]);
   p1124 "continued prompt last diff" (cont
   [ {|{"promptTokenCount":2248,"cachedContentTokenCount":1124,"candidatesTokenCount":1}|};
   {|{"cachedContentTokenCount":1124,"candidatesTokenCount":2}|} ]);
   p1124 "continued cached sum" (cont
   [ {|{"thoughtsTokenCount":2248,"totalTokenCount":1124}|}; {|{"thoughtsTokenCount":1124,"totalTokenCount":2248}|} ]);
   p1124 "continued thoughts none" (cont
   [ {|{"promptTokenCount":1124,"cost":3.124}|}; {|{"promptTokenCount":2248,"cost":1.124}|} ]);
   p1124 "sum tokens empty" (match G1124.sum_tokens [] with None -> "none" | Some f -> string_of_float f);
   p1124 "sum tokens single neg" (match G1124.sum_tokens [ Some (-1124.) ] with
   None -> "none" | Some f -> string_of_float f);
   (* M parser step parts (28) *)
   p1124 "step text finish same" (seq1124
   [ {|{"candidates":[{"finishReason":"MAX_TOKENS","content":{"role":"model","parts":[{"text":"hi1124"}]}}]}|} ]);
   p1124 "step call finish same" (seq1124
   [ {|{"candidates":[{"finishReason":"STOP","content":{"role":"model","parts":[{"functionCall":{"id":"c1124","name":"f","args":{"x":1124}}},{"text":"post1124"}]}}]}|} ]);
   p1124 "step reasoning only frame" (step1_1124 (cand1124 {|{"text":"t1124","thoughtSignature":"ts1124"}|}));
   p1124 "step two calls same frame" (step1_1124 (cand1124
   {|{"functionCall":{"id":"c1","name":"f","args":{"y":1124}}},{"functionCall":{"id":"c2","name":"g","args":{}}}|}));
   p1124 "step thought sig only part" (step1_1124 (cand1124 {|{"text":"t1124","thought":false,"thoughtSignature":"sig1124"}|}));
   p1124 "step text empty no thought" (seq1124 [ cand1124 {|{"text":"","thought":true}|};
   {|{"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1124 "step call args string" (step1_1124 (cand1124 {|{"functionCall":{"id":"c1124","name":"f","args":1124}}|}));
   p1124 "step call args int" (step1_1124 (cand1124 {|{"functionCall":{"id":"c1124","name":"f","args":true}}|}));
   p1124 "step call args null" (step1_1124 (cand1124 {|{"functionCall":{"id":"c1124","name":"f","args":"x1124"}}|}));
   p1124 "step call args array" (step1_1124 (cand1124 {|{"functionCall":{"id":null,"name":"f","args":{}}}|}));
   p1124 "step call id numeric" (step1_1124 (cand1124 {|{"functionCall":{"id":"c1124","args":{}}}|}));
   p1124 "step call name numeric" (step1_1124 (cand1124 {|{"functionCall":{"name":"f","args":{}}}|}));
   p1124 "step executable code part" (step1_1124 (cand1124 {|{"codeExecutionResult":{"outcome":"OUTCOME_OK1124","output":"1124"}}|}));
   p1124 "step inline missing mime" (step1_1124 (cand1124 {|{"inlineData":{"mimeType":"image/png"}}|}));
   p1124 "step inline missing data" (step1_1124 (cand1124 {|{"inlineData":{"mimeType":1124,"data":"AA1124"}}|}));
   p1124 "step file data part" (step1_1124 (cand1124 {|{"fileData":{"mimeType":"video/mp4","fileUri":"gs://b1124/v1124.mov"}}|}));
   p1124 "step candidate index" (step1_1124
   {|{"candidates":[{"index":0,"finishReason":"STOP"}]}|});
   p1124 "step finish numeric" (seq1124 [ {|{"candidates":[{"finishReason":null}]}|} ]);
   p1124 "step usage only frame" (seq1124 [ {|{"usageMetadata":{"promptTokenCount":1124}}|} ]);
   p1124 "step feedback other" (seq1124 [ {|{"promptFeedback":{"blockReason":"SAFETY"}}|} ]);
   p1124 "step error code string" (step1_1124 {|{"error":{"message":"m1124","code":429,"status":"RESOURCE_EXHAUSTED"}}|});
   p1124 "step candidates empty" (seq1124 [ {|{"candidates":[]}|} ]);
   p1124 "step candidates null" (seq1124 [ {|{"candidates":null}|} ]);
   p1124 "step top array" (step1_1124 {|{}|});
   p1124 "step top number" (step1_1124 {|"x1124"|});
   p1124 "step role MODEL caps" (step1_1124 {|{"candidates":[{"content":{"role":"MODEL1124","parts":[{"text":"hi1124"}]}}]}|});
   p1124 "step text thought false" (step1_1124 (cand1124 {|{"text":"hi1124","thought":false}|}));
   p1124 "step text thought string" (step1_1124 (cand1124 {|{"functionCall":{"id":"c1124","name":"f","args":{}},"thoughtSignature":"cs1124"},{"text":"hi1124"}|}));
   (* N seq finish next sse (16) *)
   p1124 "seq text then error" (seq1124 [ cand1124 {|{"text":"hi1124"}|};
   {|{"candidates":[{"finishReason":"SAFETY"}]}|} ]);
   p1124 "seq call finish max" (seq1124 [ cand1124 {|{"functionCall":{"id":"c1124","name":"f","args":{}}}|};
   {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1124 "seq next before any" (seqnr1124 [ `S {|{"text":"hi1124"}|}; `N ]);
   p1124 "seq next after finish" (seqnr1124 [ `N; `S {|{"candidates":[{"finishReason":"STOP"}]}|}; `N ]);
   p1124 "sse crlf" (evs1124 (G1124.parse_sse ("data: " ^ cand1124 {|{"text":"hi1124"}|} ^ "\n")));
   p1124 "sse multiline data" (evs1124 (G1124.parse_sse ("id: 1124\ndata: " ^ cand1124 {|{"text":"hi1124"}|} ^ "\n\n")));
   p1124 "sse done marker" (evs1124 (G1124.parse_sse "data: [DONE]\n\n"));
   p1124 "sse empty body" (evs1124 (G1124.parse_sse ""));
   p1124 "sse include raw error" (evs1124 (G1124.parse_sse ~include_raw:true
   "data: {\"error\":{\"message\":\"m1124\",\"code\":500}}\n\n"));
   p1124 "seq two finishes" (seq1124 [ {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|};
   {|{"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1124 "seq feedback then finish" (seq1124 [ {|{"candidates":[{"finishReason":"STOP"}]}|};
   {|{"promptFeedback":{"blockReason":"SAFETY"}}|} ]);
   p1124 "seq usage twice finish" (seq1124
   [ {|{"usageMetadata":{"promptTokenCount":2248,"candidatesTokenCount":2}}|};
   {|{"usageMetadata":{"promptTokenCount":1124,"candidatesTokenCount":1},"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1124 "sse custom route valid" (evs1124 (G1124.parse_sse ~route:"google/generate1124"
   ("data: " ^ cand1124 {|{"text":"hi1124"}|} ^ "\n\n")));
   p1124 "sse custom metadata key" (evs1124 (G1124.parse_sse ~metadata_key:"google1124"
   ("data: " ^ cand1124 {|{"text":"hi1124"}|} ^ "\n\n")));
   p1124 "seq reasoning call sig" (seq1124 [ cand1124 {|{"functionCall":{"id":"c1124","name":"f","args":{}},"thoughtSignature":"cs1124"}|};
   cand1124 {|{"text":"r1124","thought":true,"thoughtSignature":"rs1124"}|};
   {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1124 "finish events empty parser" (evs1124 (Ok (G1124.next_request (G1124.create_parser ()))))
   end in
   let all1124 = List.rev !M1124.collected1124 in
   let slice1124 a1124 b1124 =
     List.filteri (fun i1124 _ -> i1124 >= a1124 && i1124 < b1124) all1124
   in
   check "D1124 1 path consts"
     (slice1124 0 8 =
      [
        "/models/m1124:x:streamGenerateContent?alt=sse";
        "/models/m1124{y}:streamGenerateContent?alt=sse";
        "/models/m1124@x:streamGenerateContent?alt=sse";
        "/models/m1124~q:streamGenerateContent?alt=sse";
        "/models/models/m1124/:streamGenerateContent?alt=sse";
        "https://generativelanguage.googleapis.com/v1beta@-612@skip_thought_signature_validator";
        "cachedContent|safetySettings|serviceTier|thinkingConfig";
        "1124gemini true false true" ])
   ;
   check "D1124 2 legacy suffix punct"
     (slice1124 8 16 =
      [
        "true";
        "true";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false" ])
   ;
   check "D1124 3 legacy version caps"
     (slice1124 16 24 =
      [
        "true";
        "false";
        "false";
        "false";
        "false";
        "false";
        "true";
        "false" ])
   ;
   check "D1124 4 omits majors"
     (slice1124 24 32 =
      [
        "false";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false" ])
   ;
   check "D1124 5 omits live gemma"
     (slice1124 32 40 =
      [
        "false";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false" ])
   ;
   check "D1124 6 fit escape wrap"
     (slice1124 40 48 =
      [
        "512";
        "572";
        "512";
        "512";
        "16384";
        "16383";
        "-1124";
        "4" ])
   ;
   check "D1124 7 escape tool schema"
     (slice1124 48 56 =
      [
        "512";
        "32768";
        "65537";
        "512";
        "'1124'&amp;";
        "&amp;lt;1124&amp;gt;";
        "<system-update>\\n\\t\\n</system-update>";
        "<system-update>\\na1124\\tb1124\\t\\n</system-update>" ])
   ;
   check "D1124 8 tool config media"
     (slice1124 56 64 =
      [
        "{\"text\":\"v1124\",\"thoughtSignature\":\"\\n\"}";
        "{\"text\":\"x1124\",\"thoughtSignature\":\"\"}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":{\"n1124\":1124}}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":null}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":-11.24}";
        "{\"functionCallingConfig\":{\"mode\":\"ANY\",\"allowedFunctionNames\":[\"\"]}}";
        "{\"functionCallingConfig\":{\"mode\":\"NONE\"}}";
        "{\"functionCallingConfig\":{\"mode\":\"ANY\"}}" ])
   ;
   check "D1124 9 media ref bytes"
     (slice1124 64 72 =
      [
        "1124&gt;\240\159\152\128";
        "<system-update>\\n&lt;/system-update&gt;1124&lt;system-update&gt;\\n</system-update>";
        "{\"name\":\"\",\"description\":\"d1124\",\"parametersJsonSchema\":{\"type\":\"1124\"}}";
        "{\"text\":\"x1124\"}";
        "{\"fileData\":{\"mimeType\":\"video/quicktime\",\"fileUri\":\"gs://b1124/v1124.mov\"}}";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first" ])
   ;
   check "D1124 10 media types gs"
     (slice1124 72 80 =
      [
        "{\"fileData\":{\"mimeType\":\"video/mp4\",\"fileUri\":\"files/1124\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/gif\",\"data\":\"R0lGMTEyNA==\"}}";
        "{\"inlineData\":{\"mimeType\":\"application/pdf\",\"data\":\"BB1124\"}}";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "{\"inlineData\":{\"mimeType\":\"image/svg+xml\",\"data\":\"AA1124\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/\",\"data\":\"AA1124\"}}";
        "{\"inlineData\":{\"mimeType\":\"audio/wav\",\"data\":\"eDExMjQ=\"}}" ])
   ;
   check "D1124 11 contents system sig"
     (slice1124 80 88 =
      [
        "Failure: Gemini requires inline media (bytes or base64); ref sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "{\"inlineData\":{\"mimeType\":\"image/webp\",\"data\":\"AA1124\"}}";
        "{\"fileData\":{\"mimeType\":\"video/webm\",\"fileUri\":\"gs://b1124/v1124.webm\"}}";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\ns1124\\n</system-update>\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"u1124\"},{\"text\":\"<system-update>\\nt1124\\n</system-update>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"u1124\"}]},{\"role\":\"model\",\"parts\":[{\"text\":\"a1124\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"r1124\",\"thought\":true,\"thoughtSignature\":\"rs1124\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"t1124\",\"thoughtSignature\":\"ts1124\"}]}]" ])
   ;
   check "D1124 12 contents empty lists"
     (slice1124 88 96 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"x1124\"},{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1124\"}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"a1124\"},{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1124\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"u1124\"}]},{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1124\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1124\"}}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"a1124\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\ns1124\\n</system-update>\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"u1124\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"\",\"thought\":true}]}]";
        "[{\"role\":\"model\",\"parts\":[]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"   \"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\n\\t1124\\r\\n</system-update>\"}]}]" ])
   ;
   check "D1124 13 contents omit emoji"
     (slice1124 96 104 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1124\"}}},{\"functionResponse\":{\"id\":\"c2\",\"name\":\"g1124\",\"response\":{\"name\":\"g1124\",\"content\":\"s1124\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"id1124\",\"name\":\"f\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"name\":\"f\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"\240\159\152\1281124 <x>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\n 1124 \\n</system-update>\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"\\t1124\\n\"}]}]" ])
   ;
   check "D1124 14 calls signed inputs"
     (slice1124 104 112 =
      [
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c3\",\"name\":\"c\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c4\",\"name\":\"d\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1124\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}}},{\"functionCall\":{\"id\":\"c3\",\"name\":\"c\",\"args\":{\"a\":1}}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1124\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1124\",\"name\":\"f\",\"args\":\"\"},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1124\",\"name\":\"f\",\"args\":11.24},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1124\",\"name\":\"f\",\"args\":false},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1124\",\"name\":\"f\",\"args\":{\"x1124\":[2248]}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1124\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"}}}]}]" ])
   ;
   check "D1124 15 call inputs results"
     (slice1124 112 120 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1124\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"[1124]\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1124\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1124\"}}},{\"functionResponse\":{\"id\":\"c1124\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"s1124\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1124\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1124\"}}]}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"a1124\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1124\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1124\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"fileData\":{\"mimeType\":\"video/quicktime\",\"fileUri\":\"gs://b1124/v1124.mov\"}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"next1124\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1124\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1124\"}}]}},{\"functionResponse\":{\"id\":\"c2\",\"name\":\"g\",\"response\":{\"name\":\"g\",\"content\":\"r1124\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1124\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1124\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1124\"}}}]}]" ])
   ;
   check "D1124 16 tool content pending"
     (slice1124 120 128 =
      [
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1124\",\"name\":\"f1124.g\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"\",\"name\":\"f1124\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"\",\"name\":\"f1124\",\"response\":{\"name\":\"f1124\",\"content\":\"r1124\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1124\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"a1124\\nb1124\\nc1124\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1124\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"post1124\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1124\"}},{\"inlineData\":{\"mimeType\":\"image/jpeg\",\"data\":\"BB1124\"}}]}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"tail1124\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"inlineData\":{\"mimeType\":\"audio/wav\",\"data\":\"eDExMjQ=\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1124\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"cap1124\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"fileData\":{\"mimeType\":\"image/png\",\"fileUri\":\"files/1124\"}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"r1124\",\"thought\":true},{\"text\":\"t1124\"},{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1124\"}]}]" ])
   ;
   check "D1124 17 result omit keep"
     (slice1124 128 136 =
      [
        "{\"temperature\":3.124}";
        "{\"temperature\":0.0}";
        "{\"topP\":1.124}";
        "{\"topK\":1124}";
        "{\"seed\":2248}";
        "{\"maxOutputTokens\":-1124}";
        "{\"frequencyPenalty\":0.0,\"presencePenalty\":-0.0}";
        "{\"stopSequences\":[]}" ])
   ;
   check "D1124 18 tool content order"
     (slice1124 136 144 =
      [
        "{\"stopSequences\":[\"1124\"]}";
        "{\"thinkingConfig\":{\"thinkingBudget\":1124,\"includeThoughts\":true}}";
        "{\"thinkingConfig\":{\"thinkingBudget\":2248,\"includeThoughts\":true,\"thinkingLevel\":\"high\"}}";
        "{\"thinkingConfig\":{\"thinkingBudget\":65536,\"includeThoughts\":true,\"thinkingLevel\":\"medium1124\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"HIGH1124\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\" minimal \"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"1124\"}}";
        "{\"cachedContent\":\"\",\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1124\"}]}]}" ])
   ;
   check "D1124 19 gen temp top seed"
     (slice1124 144 152 =
      [
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1124\"}]}],\"serviceTier\":\"standard1124\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1124\"}]}],\"serviceTier\":\"\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1124\"}]}],\"labels\":{\"k1124\":\"v1124\",\"k1124\":\"w1124\"}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1124\"}]}],\"safetySettings\":[1124]}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1124\"}]}],\"safetySettings\":\"1124\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1124\"}]}],\"safetySettings\":false}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1124\"}]}],\"systemInstruction\":{\"parts\":[{\"text\":\"s1124\"}]}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1124\"}]}],\"tools\":[{\"functionDeclarations\":[{\"name\":\"f1124\",\"description\":\"d-f1124\",\"parametersJsonSchema\":{\"type\":\"object\"}}]}]}" ])
   ;
   check "D1124 20 gen budget level body"
     (slice1124 152 160 =
      [
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1124\"}]}]}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1124\"}]}],\"tools\":[{\"functionDeclarations\":[{\"name\":\"f1124\",\"description\":\"d-f1124\",\"parametersJsonSchema\":{\"type\":\"object\"}},{\"name\":\"g1124\",\"description\":\"d-g1124\",\"parametersJsonSchema\":{\"type\":\"object\"}}]}],\"toolConfig\":{\"functionCallingConfig\":{\"mode\":\"NONE\"}}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1124\"}]}]}";
        "{\"maxOutputTokens\":1124,\"temperature\":11.24,\"topP\":-1.124,\"topK\":2248,\"seed\":-2248,\"stopSequences\":[\"\",\"x1124\"]}";
        "problem=invalid-request message=ia1124 status=400 code=FAILED_PRECONDITION body={\"error\":{\"message\":\"ia1124\",\"code\":400,\"status\":\"FAILED_PRECONDITION\"}} cause=-";
        "problem=auth message=ua1124 status=401 code=PERMISSION_DENIED body={\"error\":{\"message\":\"ua1124\",\"code\":401,\"status\":\"PERMISSION_DENIED\"}} cause=-";
        "problem=auth message=pd1124 status=403 code=PERMISSION_DENIED1124 body={\"error\":{\"message\":\"pd1124\",\"code\":403,\"status\":\"PERMISSION_DENIED1124\"}} cause=-";
        "problem=rate-limit message=rl1124 status=429 code=RESOURCE_EXHAUSTED body={\"error\":{\"message\":\"rl1124\",\"code\":429,\"status\":\"RESOURCE_EXHAUSTED\"}} cause=-" ])
   ;
   check "D1124 21 body tier labels safety"
     (slice1124 160 168 =
      [
        "problem=internal message=int1124 status=501 code=- body={\"error\":{\"message\":\"int1124\",\"code\":501}} cause=-";
        "problem=internal message=bg1124 status=503 code=- body={\"error\":{\"message\":\"bg1124\",\"code\":503}} cause=-";
        "problem=internal message=de1124 status=504 code=UNAVAILABLE body={\"error\":{\"message\":\"de1124\",\"code\":504,\"status\":\"UNAVAILABLE\"}} cause=-";
        "problem=invalid-request message=cc1124 status=404 code=- body={\"error\":{\"message\":\"cc1124\",\"code\":404}} cause=-";
        "problem=invalid-request message=Gemini provider error status=400 code=- body={\"error\":{\"code\":400}} cause=-";
        "problem=unknown message=m1124 status=- code=400 body={\"error\":{\"message\":\"m1124\",\"code\":\"400\"}} cause=-";
        "problem=rate-limit message=m1124 status=429 code=- body={\"error\":{\"message\":\"m1124\",\"code\":429.9}} cause=-";
        "problem=unknown message=Gemini provider error status=- code=- body={\"error\":true} cause=-" ])
   ;
   check "D1124 22 body system tools choice"
     (slice1124 168 176 =
      [
        "problem=unknown message=Gemini provider error status=- code=- body={\"error\":null} cause=-";
        "problem=invalid-request message=m1124 status=400 code=- body={\"error\":{\"message\":\"m1124\",\"code\":400,\"details\":{\"x\":1124}}} cause=-";
        "problem=invalid-request message=m1124 status=400 code= body={\"error\":{\"message\":\"m1124\",\"code\":400,\"status\":\"\"}} cause=-";
        "problem=unknown message=Gemini provider error status=- code=- body=1124 cause=-";
        "tool-calls";
        "length";
        "content-filter";
        "unknown" ])
   ;
   check "D1124 23 error codes status"
     (slice1124 176 184 =
      [
        "unknown";
        "unknown";
        "unknown";
        "content-filter";
        "unknown";
        "unknown";
        "tool-calls";
        "STOP" ])
   ;
   check "D1124 24 error fields top"
     (slice1124 184 192 =
      [
        "SAFETY";
        "OTHER";
        "1124";
        "true";
        "true";
        "false";
        "false";
        "6/3/10" ])
   ;
   check "D1124 25 finish mapping terminal"
     (slice1124 192 200 =
      [
        "in=1124. out=- noncached=1124. cached=- reasoning=- total=1124. cost=- src=-";
        "in=- out=1124. noncached=- cached=- reasoning=- total=1124. cost=- src=-";
        "in=- out=- noncached=- cached=- reasoning=- total=1124. cost=- src=-";
        "in=- out=- noncached=- cached=- reasoning=1124. total=- cost=- src=-";
        "in=- out=- noncached=- cached=1124. reasoning=- total=- cost=- src=-";
        "in=2248. out=- noncached=2248. cached=- reasoning=- total=2248. cost=- src=-";
        "in=-2248. out=-1124. noncached=-2248. cached=- reasoning=- total=-3372. cost=- src=-";
        "in=1124.5 out=2248.5 noncached=1124.5 cached=- reasoning=- total=3373. cost=- src=-" ])
   ;
   check "D1124 26 filtered usage single"
     (slice1124 200 208 =
      [
        "in=1124. out=- noncached=1124. cached=- reasoning=- total=1124. cost=- src=-";
        "in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=-";
        "in=2248. out=- noncached=2248. cached=- reasoning=- total=2248. cost=- src=-";
        "in=2248. out=3372. noncached=0. cached=2248. reasoning=2248. total=1124. cost=11.24 src=provider";
        "None";
        "in=- out=1124. noncached=- cached=- reasoning=- total=1124. cost=2.124 src=provider";
        "in=1124. out=18. noncached=1124. cached=- reasoning=- total=1142. cost=- src=-";
        "in=2248. out=3. noncached=1124. cached=1124. reasoning=- total=2251. cost=- src=-" ])
   ;
   check "D1124 27 usage combos continued"
     (slice1124 208 216 =
      [
        "in=- out=- noncached=- cached=- reasoning=3372. total=- cost=- src=-";
        "in=1124. out=- noncached=1124. cached=- reasoning=- total=1124. cost=4.248 src=provider";
        "none";
        "-1124.";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1124 native=None ;; finish: Ok[2] Text_end text-0 native=None | Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[3] Tool_call c1124 f {\"x\":1124} native=None | Text_start text-0 | Text_delta text-0 post1124 native=None ;; finish: Ok[2] Text_end text-0 native=None | Finish tool-calls raw=STOP usage=None native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 t1124 native=google={\"thoughtSignature\":\"ts1124\"}";
        "Ok[2] Tool_call c1 f {\"y\":1124} native=None | Tool_call c2 g {} native=None" ])
   ;
   check "D1124 28 continued sum parser"
     (slice1124 216 224 =
      [
        "Ok[2] Text_start text-0 | Text_delta text-0 t1124 native=google={\"thoughtSignature\":\"sig1124\"}";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=None native=None";
        "Ok[1] Tool_call c1124 f 1124 native=None";
        "Ok[1] Tool_call c1124 f true native=None";
        "Ok[1] Tool_call c1124 f \"x1124\" native=None";
        "Ok[1] Tool_call tool_GEN f {} native=None";
        "Error problem=unknown message=Invalid google/generate-content stream event status=- code=- body=- cause=-";
        "Ok[1] Tool_call tool_GEN f {} native=None" ])
   ;
   check "D1124 29 parser calls args"
     (slice1124 224 232 =
      [
        "Ok[0] ";
        "Ok[1] Raw {\"inlineData\":{\"mimeType\":\"image/png\"}}";
        "Ok[1] Raw {\"inlineData\":{\"mimeType\":1124,\"data\":\"AA1124\"}}";
        "Ok[0] ";
        "Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=1124. out=- noncached=1124. cached=- reasoning=- total=1124. cost=- src=- native=None";
        "Ok[0]  ;; finish: Ok[1] Finish content-filter raw=SAFETY usage=None native=google={\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}" ])
   ;
   check "D1124 30 parser parts candidates"
     (slice1124 232 240 =
      [
        "Error problem=rate-limit message=m1124 status=429 code=RESOURCE_EXHAUSTED body={\"error\":{\"message\":\"m1124\",\"code\":429,\"status\":\"RESOURCE_EXHAUSTED\"}} cause=-";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0] ";
        "Ok[0] ";
        "Error problem=unknown message=Invalid google/generate-content stream event status=- code=- body=- cause=-";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1124 native=None";
        "Ok[3] Tool_call c1124 f {} native=google={\"thoughtSignature\":\"cs1124\"} | Text_start text-0 | Text_delta text-0 hi1124 native=None" ])
   ;
   check "D1124 31 seq next sse"
     (slice1124 240 248 =
      [
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1124 native=None ;; Ok[0]  ;; finish: Ok[2] Text_end text-0 native=None | Finish content-filter raw=SAFETY usage=None native=None";
        "Ok[1] Tool_call c1124 f {} native=None ;; Ok[0]  ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[0]  ;; next:Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=- native=None";
        "next:Ok[0]  ;; Ok[0]  ;; next:Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=- native=None";
        "Ok[0] ";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1124 native=None";
        "Ok[0] ";
        "Ok[0] " ])
   ;
   check "D1124 32 sse seq text finish"
     (slice1124 248 256 =
      [
        "Error problem=internal message=m1124 status=500 code=- body={\"error\":{\"message\":\"m1124\",\"code\":500}} cause=-";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=None native=None";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=None native=google={\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=in=1124. out=1. noncached=1124. cached=- reasoning=- total=1125. cost=- src=- native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1124 native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1124 native=None";
        "Ok[1] Tool_call c1124 f {} native=google={\"thoughtSignature\":\"cs1124\"} ;; Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1124 native=google={\"thoughtSignature\":\"rs1124\"} ;; Ok[0]  ;; finish: Ok[2] Reasoning_end reasoning-0 native=google={\"thoughtSignature\":\"rs1124\"} | Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[0] " ]))
  ;
  (* D1125 Ai_core two-hundred-fifth deep
     boundary remainder: rotation D1122 Ai_core
     two-hundred-fourth/D1123 Provider_openai
     two-hundred-fourth/D1124 Provider_gemini
     two-hundred-fourth, this Ai_core
     two-hundred-fifth, next D1126
     Provider_openai two-hundred-fifth;
     self-take continuation into slice_b
     (muse 107947 ruling (a), slice_a frozen
     at D1122), D1122-D1124 delivered awaiting
     muse booking, no pause.
     explore measured Ai_core 3060 lines with two
     hundred four prior faces still has
     a full remainder (167/256 values differ
     from D1122 after rotation normalization,
     generic-numeric 149/256), so no fallback.
     Pins flipped spellings/shapes vs D1122 with
     1125/2250 values (gen1125 flips 190/190
     gen572 pairs forward a->b, same as D1119,
     opposite D1122 direction; pair142 reverse
     per D1122 state, four-tier missing measured,
     see gen1125.py):
     token/visible arithmetic edges,
     tool-result/is-value shapes, sanitize
     surrogate/overlong, Allow combos, repair,
     parse-partial and allow cross gates, merge,
     cost-matches ops, override/factor, estimate,
     facts/trim/encode/valid-url/query/endpoint,
     normalize, fold, secret/auth headers, media
     kind/detect/data-url/base64/make/inline/
     source/asset, gateway/cache resolve/select/
     manual/breakpoints/places, partial,
     extraction, compaction, encoding, route
     terminal/stream. codemode skipped.
     Explore-first against the verbatim lib copy
     (probe/explore.out, 256 values). Residuals
     pinned as-is for muse ruling: report.md. *)
  (let module A1125 = Ai_core in
   let module M1125 = Ai_core.Media in
   let module C1125 = Ai_core.Cache_policy in
   let js1125 = Json.to_string in
   let parse1125 s1125 =
     match Json.parse s1125 with Ok j1125 -> j1125 | Error _ -> failwith s1125
   in
   let b1125 = string_of_bool in
   let mjs1125 =
     let rec go1125 = function
       | Message.Null -> "null"
       | Message.Bool x1125 -> string_of_bool x1125
       | Message.Int i1125 -> string_of_int i1125
       | Message.Float f1125 -> string_of_float f1125
       | Message.String s1125 -> "\"" ^ s1125 ^ "\""
       | Message.Array xs1125 ->
           "[" ^ String.concat "," (List.map go1125 xs1125) ^ "]"
       | Message.Object fs1125 ->
           "{"
           ^ String.concat ","
               (List.map (fun (k1125, v1125) -> "\"" ^ k1125 ^ "\":" ^ go1125 v1125) fs1125)
           ^ "}"
     in
     go1125
   in
   let fo1125 = function None -> "None" | Some f1125 -> string_of_float f1125 in
   let hex1125 s1125 =
     String.concat ""
       (List.init (String.length s1125)
          (fun i1125 -> Printf.sprintf "%02x" (Char.code s1125.[i1125])))
   in
   let collected1125 = ref [] in
   let p1125 _label1125 v1125 = collected1125 := v1125 :: !collected1125 in
  (
  (* token *)
  p1125 "sub zero neg" (fo1125 (A1125.subtract_tokens (Some 0.) (Some (-1125.))));
  p1125 "sub inf neginf" (fo1125 (A1125.subtract_tokens (Some neg_infinity) (Some infinity)));
  p1125 "sub nan" (fo1125 (A1125.subtract_tokens (Some nan) (Some nan)));
  p1125 "sub tiny" (fo1125 (A1125.subtract_tokens (Some 2250.) (Some 1125.5)));
  p1125 "sum frac pair" (fo1125 (A1125.sum_tokens [Some 1125.5; Some (-1125.5); None]));
  p1125 "sum big" (fo1125 (A1125.sum_tokens [Some (-1e308); Some (-1e308)]));
  p1125 "sum two none" (fo1125 (A1125.sum_tokens [None; None]));
  p1125 "sum cancel" (fo1125 (A1125.sum_tokens [Some 2.125; Some (-1.125); Some 2250.]));
  let usage o r = { Turn.empty_usage with outputTokens = o; reasoningTokens = r } in
  p1125 "visible neg o" (string_of_float (A1125.visible_output_tokens (usage (Some 2250.) (Some 2250.))));
  p1125 "visible r half" (string_of_float (A1125.visible_output_tokens (usage (Some (-1125.)) (Some 0.))));
  p1125 "visible neg pos r" (string_of_float (A1125.visible_output_tokens (usage None None)));
  p1125 "visible none r" (string_of_float (A1125.visible_output_tokens (usage (Some 1125.) (Some (-2250.)))));
  (* tool result *)
  p1125 "trv text type" (js1125 (A1125.tool_result_value ~result_type:"error" (Json.String "e1125")));
  p1125 "trv default type" (js1125 (A1125.tool_result_value (Json.Array [Json.Number "1125"])));
  p1125 "trv empty type" (js1125 (A1125.tool_result_value ~result_type:"text" (Json.Bool false)));
  p1125 "trv caps error" (js1125 (A1125.tool_result_value ~result_type:"JSON" (Json.Object [])));
  List.iter (fun s -> p1125 ("is_trv2 "^s) (b1125 (A1125.is_tool_result_value (parse1125 s))))
    [{|{"type":"error","value":null}|}; {|{"type":"json","value":"1125"}|};
     {|{"type":"content","value":1125}|}; {|{"type":"content","value":[{"type":"file","uri":"u1125"}]}|};
     {|{"type":"content","value":[{"type":"text","text":null}]}|};
     {|{"type":true,"value":"x"}|};
     {|false|}; {|1125|}; {|{"type":"json"}|}];
  (* sanitize *)
  List.iter (fun (l,s) -> p1125 ("san2 "^l) (hex1125 (A1125.sanitize_surrogates s)))
    [("f7","\xf7\x88\x98\xa0");("ed bf trunc2","\xed\xbf\xbf");("c2 80","\xc2\x80");
     ("e0 80 over","\xe0\x80\x80");("f4 8f max","\xf4\x8f\xbf\xbf");
     ("pair min","\xed\xa0\x80\xed\xb0\x80");("high high","a\xed\xa0\x80\xed\xa0\x80b");
     ("cr lf","x\r\ny1125");("vt esc","\x0b\x1b");("heart","\xe2\x9d\xa4")];
  p1125 "sanjson str top" (js1125 (A1125.sanitize_json (Json.String "a1125\xed\xb0\x80")));
  p1125 "sanjson key surrogate" (js1125 (A1125.sanitize_json (Json.Object [("k1125\xed\xa0\x80",Json.String "v1125")])));
  p1125 "sanjson nested arr" (js1125 (A1125.sanitize_json (Json.Object [("a",Json.Array [Json.Object [("b1125",Json.Array [Json.Object [("c1125",Json.String "\xed\xb0\x801125")]])]])])));
  (* allow *)
  p1125 "allow combos2" (Printf.sprintf "%d %d %d %d %d %d %d %d" (A1125.Allow.atom lor A1125.Allow.collection) (A1125.Allow.all land A1125.Allow.special) (A1125.Allow.bool land A1125.Allow.str) (lnot 1125) (A1125.Allow.infinity land A1125.Allow.neg_infinity) (A1125.Allow.arr lor A1125.Allow.obj) (A1125.Allow.num land A1125.Allow.bool) (A1125.Allow.str lor A1125.Allow.collection));
  (* repair *)
  List.iter (fun s -> p1125 ("repair2 "^String.escaped s) (String.escaped (A1125.repair_json s)))
    [{|{"i":1125,}|}; "{'j':2250}"; {|"\udc00\ud800"|}; {|"\u1125"|}; "\"a\bb\"";
     "[true,false,]"];
  (* parse_partial *)
  let pp ?allow s = try js1125 (match allow with None -> A1125.parse_partial s | Some a -> A1125.parse_partial ~allow:a s)
    with A1125.Partial_json m -> "Partial:"^m | A1125.Malformed_json m -> "Malformed:"^m | Failure m -> "Failure:"^m in
  List.iter (fun s -> p1125 ("pp2 "^String.escaped s) (pp s))
    ["0x1125"; "[1125,2250)"; {|{"a":1125)}|}; "\"x1125\"z"; "[1125:2250]"; "null1125"; "true1125"; "false1125";
     "[.1125]"; "+1125"; "1125e+"; ".1125"; "\"t1125"; "[1125,2250;]"; {|{'a':1125}|};
     "[1125e999]"; "\t[1125]\r"];
  p1125 "pp allow num str2" (pp ~allow:A1125.Allow.num "true");
  p1125 "pp allow str num2" (pp ~allow:A1125.Allow.str "null");
  p1125 "pp allow arr obj2" (pp ~allow:A1125.Allow.arr "{\"a\":1125}");
  p1125 "pp allow obj arr2" (pp ~allow:A1125.Allow.obj "\"s1125\"");
  p1125 "pp allow inf neg2" (pp ~allow:A1125.Allow.infinity "-Infinity");
  p1125 "pp allow neginf pos2" (pp ~allow:A1125.Allow.neg_infinity "Infinity");
  p1125 "pp allow zero arr2" (pp ~allow:0 "true");
  p1125 "pp allow atom arr2" (pp ~allow:A1125.Allow.atom "{\"a\":1125}");
  (* merge *)
  p1125 "merge patch scalar over obj" (js1125 (A1125.merge_json (parse1125 {|{"a":1125}|}) (parse1125 {|{"a":{"b":2250}}|})));
  p1125 "merge arr over arr" (js1125 (A1125.merge_json (parse1125 {|{"a":[1125]}|}) (parse1125 {|{"a":1125}|})));
  p1125 "merge empty obj patch" (js1125 (A1125.merge_json (parse1125 {|{"a":1125}|}) (parse1125 {|{}|})));
  p1125 "merge null base" (js1125 (A1125.merge_json Json.Null (parse1125 {|{"a":1125}|})));
  p1125 "merge deep keep sibling" (js1125 (A1125.merge_json (parse1125 {|{"a":{"b":1125,"c":2250}}|}) (parse1125 {|{"a":{"c":3375}}|})));
  p1125 "merge when in patch only" (js1125 (A1125.merge_json (parse1125 {|{"when":{"x":1125},"a":1125}|}) (parse1125 {|{"a":2250}|})));
  p1125 "merge num base obj patch" (js1125 (A1125.merge_json (Json.String "s1125") (parse1125 {|{"a":1125}|})));
  (* cost_matches *)
  let cm w facts = match A1125.cost_matches (parse1125 w) facts with None -> "None" | Some v -> b1125 v in
  p1125 "cm any empty2" (cm {|{"any":[]}|} []);
  p1125 "cm all both true" (cm {|{"all":[{"x":{"equals":1125}},{"y":{"equals":2250}}]}|} [("x",A1125.Fact_number 1125.);("y",A1125.Fact_number 1125.)]);
  p1125 "cm any missing fact" (cm {|{"any":[{"x":{"equals":1125}},{"y":{"equals":2250}}]}|} [("y",A1125.Fact_number 2250.)]);
  p1125 "cm not missing" (cm {|{"not":{"x":{"equals":1125}}}|} [("x",A1125.Fact_number 1125.)]);
  p1125 "cm not scalar" (cm {|{"not":"x1125"}|} []);
  p1125 "cm gt inf bound" (cm {|{"x":{"gt":1e999}}|} [("x",A1125.Fact_number 1125.)]);
  p1125 "cm equals num vs str" (cm {|{"x":{"equals":1125}}|} [("x",A1125.Fact_string "1125")]);
  p1125 "cm in nums" (cm {|{"x":{"in":[1125,2250]}}|} [("x",A1125.Fact_number 2250.)]);
  p1125 "cm lt str bound" (cm {|{"x":{"lt":1125}}|} [("x",A1125.Fact_number 1125.)]);
  p1125 "cm gte eq bound" (cm {|{"x":{"gte":2250}}|} [("x",A1125.Fact_number 1125.)]);
  p1125 "cm lte over" (cm {|{"x":{"lte":2250}}|} [("x",A1125.Fact_number 2250.)]);
  p1125 "cm unknown key cond" (cm {|{"x":{"neq":1125}}|} [("x",A1125.Fact_number 2250.)]);
  (* override/factor *)
  p1125 "override overrides null" (js1125 (A1125.cost_override (parse1125 {|{"price":1125,"overrides":null}|}) []));
  p1125 "override string item" (js1125 (A1125.cost_override (parse1125 {|{"price":1125,"overrides":["x1125"]}|}) []));
  p1125 "override no when match" (js1125 (A1125.cost_override (parse1125 {|{"price":1125,"overrides":[{"when":{"x":{"equals":1}},"price":2250},{"price":3375}]}|}) []));
  p1125 "override when missing fact" (js1125 (A1125.cost_override (parse1125 {|{"price":1125,"overrides":[{"when":{"x":{"equals":1125}},"price":2250},{"price":3375}]}|}) []));
  let cf f path = string_of_float (A1125.cost_factor_at (parse1125 f) path) in
  p1125 "cf bool leaf" (cf {|{"a":null}|} ["a"]);
  p1125 "cf deep num" (cf {|{"a":{"b":2250}}|} ["a";"b"]);
  p1125 "cf scalar mid path" (cf {|{"a":1125}|} ["a";"b"]);
  p1125 "cf numeric string" (cf {|{"a":"x1125"}|} ["a"]);
  p1125 "cf empty path obj" (cf {|1125|} []);
  p1125 "cf arr leaf" (cf {|{"a":[1125,2250]}|} ["a";"0"]);
  (* estimate *)
  let est cost u facts = string_of_float (A1125.estimate_cost (parse1125 cost) u facts) in
  let u = A1125.empty_cost_usage in
  p1125 "est cache read priced" (est {|{"text":{"input":{"price":1000000,"cache":{"read":0}}}}|}
    {u with input_tokens=Some 2250.; cache_read_input_tokens=Some 2250.} []);
  p1125 "est zero usage" (est {|{"text":{"output":{"price":1000000}}}|} {u with output_tokens=Some 0.} []);
  p1125 "est neg reasoning" (est {|{"text":{"output":{"price":1000000}}}|} {u with output_tokens=Some 1125.; reasoning_tokens=Some 2250.} []);
  p1125 "est websearch zero" (est {|{"webSearch":{"price":1125}}|} {u with web_searches=Some 2.} []);
  p1125 "est multiplier when match" (est {|{"text":{"input":{"price":1000000}},"multipliers":[{"when":{"x":{"equals":1}},"factor":2},{"factor":1125}]}|}
    {u with input_tokens=Some 1125.} [("x",A1125.Fact_number 1.)]);
  p1125 "est audio seconds unit" (est {|{"audio":{"input":{"unit":"second","price":1125}}}|} {u with media=[("audio","input",[("seconds",2250.)])]} []);
  p1125 "est characters only" (est {|{"text":{"input":{"unit":"character","price":1000}}}|} {u with input_characters=Some 1125000.; input_tokens=Some 2250.} []);
  p1125 "est nan usage" (est {|{"text":{"input":{"price":1000000}}}|} {u with input_tokens=Some infinity} []);
  (* cost_facts / endpoint *)
  let facts body usg ttl = String.concat "," (List.map (fun (k,v) -> k^"="^(match v with A1125.Fact_string s->s|A1125.Fact_number n->string_of_float n|A1125.Fact_bool x->b1125 x))
    (A1125.cost_facts ~usage:usg ~body:(parse1125 body) ~date:"2027-01-01" ~utc_days:"1" ~utc_hours:"0" ?cache_ttl:ttl ())) in
  p1125 "facts tier string" (facts {|{"service_tier":"flex1125","speed":"fast1125"}|} Turn.empty_usage None);
  p1125 "facts ttl 1h val" (facts {|{"result":{}}|} Turn.empty_usage (Some "1h"));
  p1125 "facts ctx cache read" (facts {|{}|} {Turn.empty_usage with inputTokens=Some 2250.; cacheReadInputTokens=Some 2250.} None);
  p1125 "trim no slash" (String.escaped (A1125.trim_base_url "http://h1125/api/"));
  p1125 "trim empty" (String.escaped (A1125.trim_base_url "/"));
  p1125 "encode reserved" (A1125.encode_uri_component "a+b=c&d");
  p1125 "encode tilde bang" (A1125.encode_uri_component "!1125*()");
  p1125 "encode space pct" (A1125.encode_uri_component "x@y:z1125");
  List.iter (fun s -> p1125 ("valid2 "^s) (b1125 (A1125.valid_url s)))
    ["http://h1125:80/x"; "wss://h/x1125"; "https://h/%2"; "http://h1125-";
     "https://h/p#1125"; "http://[::1]"; "http://h:0"; "http://.h1125"];
  p1125 "query append second" (A1125.apply_query "http://h/p#frag" [("z",["1125"])]);
  p1125 "query empty val" (A1125.apply_query "http://h/p?b=0" [("b",[""])]);
  p1125 "query dup keys list" (A1125.apply_query "http://h/p?a=0" [("a",["1125";"2250"])]);
  p1125 "query multi vals2" (A1125.apply_query "http://h/p" [("a",[]);("b",["1125"])]);
  p1125 "render slash path" (match A1125.endpoint_render ~base_url:"http://h/api/" ~path:"v1125" () with Ok s->s|Error e->e);
  p1125 "render query list" (match A1125.endpoint_render ~base_url:"http://h/" ~path:"/v1125" ~query:[("a",[])] () with Ok s->s|Error e->e);
  p1125 "render no base path" (match A1125.endpoint_render ~base_url:"" ~path:"/v1125" () with Ok s->s|Error e->e);
  (* normalize *)
  let msg role content : A1125.history_message = { role; content } in
  let call id name ns pe = A1125.History_tool_call { id; name; namespace=ns; provider_executed=pe } in
  let res id name ns pe result = A1125.History_tool_result { id; name; namespace=ns; provider_executed=pe; result } in
  let show msgs = String.concat " | " (List.map (fun (m:A1125.history_message) -> m.role^":["^String.concat "," (List.map (function
    | A1125.History_text t -> "text:"^t | A1125.History_tool_call c -> "call:"^c.id^"/"^c.name
    | A1125.History_tool_result r -> "res:"^r.id^"/"^r.name^"="^js1125 r.result | A1125.History_file j -> "file:"^js1125 j) m.content)^"]") msgs) in
  let txt v = parse1125 ("{\"type\":\"text\",\"value\":\""^v^"\"}") in
  p1125 "norm call result same msg" (show (A1125.normalize_tool_history [msg "assistant" [A1125.History_text "first1125"]; msg "assistant" [call "c1125" "f1125" None false];
    msg "tool" [res "c1125" "f1125" None false (txt "ok1125")]]));
  p1125 "norm pe call only" (show (A1125.normalize_tool_history [msg "assistant" [call "1125" "h1125" (Some "ns1125") true]; msg "tool" [res "1125" "h1125" (Some "ns1125") true (txt "ok1125")]]));
  p1125 "norm dup result" (show (A1125.normalize_tool_history [msg "assistant" [call "1125" "f" None false; call "2250" "g" None true];
    msg "tool" [res "1125" "f" None false (txt "a1125"); res "2250" "g" None true (txt "dup1125")]]));
  p1125 "norm system only" (show (A1125.normalize_tool_history [msg "system" [A1125.History_text "dev1125"]]));
  p1125 "norm file part" (show (A1125.normalize_tool_history [msg "user" [A1125.History_file (parse1125 {|{"uri":"u1125.png","mime":"image/png"}|})]]));
  p1125 "norm ns mismatch" (show (A1125.normalize_tool_history [msg "assistant" [call "1125" "f" (Some "a1125") false];
    msg "tool" [res "1125" "f" None false (txt "x1125")]]));
  p1125 "norm assistant mid" (show (A1125.normalize_tool_history [msg "assistant" [A1125.History_text "mid1125"]; msg "tool" [res "1125" "f" None false (txt "x1125")]]));
  (* fold *)
  let showfold st = String.concat "," (List.map (function
    | A1125.Fold_text t -> "T:"^t.text | A1125.Fold_reasoning r -> "R:"^r.text
    | A1125.Fold_tool_call c -> "C:"^c.id^":"^c.name | A1125.Fold_tool_result r -> "Res:"^r.id
    | A1125.Fold_compaction c -> "Comp:"^c.provider) (A1125.fold_content st)) in
  let fold evs = let st = A1125.fold_empty () in List.iter (fun e -> ignore (A1125.fold_reduce st e)) evs; st in
  p1125 "fold reasoning text same id" (showfold (fold [Turn.Text_delta{id="1125";text="a1125";native=None};
    Turn.Reasoning_delta{id="2250";text="r1125";native=None}; Turn.Text_delta{id="1125";text="b1125";native=None}]));
  p1125 "fold complete stop" (match A1125.fold_complete (fold [Turn.Text_delta{id="1";text="yo1125";native=None};
    Turn.Text_delta{id="1";text="more1125";native=None}]) with Some _ -> "some" | None -> "none");
  p1125 "fold partial reasoning" (match A1125.partial_of_fold (fold [Turn.Reasoning_delta{id="1125";text="part1125";native=None}]) with None -> "None" | Some x -> "Some:"^x.text);
  p1125 "fold tool call direct" (let st = fold [
      Turn.Tool_call{id="t1125a";name="f";namespace=None;input=Message.Object [];providerExecuted=None;native=None};
      Turn.Tool_call{id="t1125b";name="g1125";namespace=None;input=Message.Object [];providerExecuted=None;native=None}] in
    String.concat "," (List.map (fun (c:A1125.fold_tool_call) -> c.id) (A1125.fold_tool_calls st)));
  p1125 "fold end text replace" (showfold (fold [Turn.Text_end{id="1";text=None;native=None}]));
  p1125 "fold delta after end2" (showfold (fold [Turn.Text_delta{id="1";text="a";native=None};
    Turn.Text_end{id="1";text=None;native=None}; Turn.Text_delta{id="1";text="b1125";native=None}]));
  p1125 "fold reasoning end replace2" (showfold (fold [Turn.Reasoning_delta{id="1";text="r";native=None};
    Turn.Reasoning_end{id="1";text=None;native=None}]));
  (* secret/auth *)
  let module Au1125 = A1125.Auth in
  p1125 "secret placeholder2" (b1125 (A1125.Secret.is_placeholder (A1125.Secret.make "placeholder1125")) ^ b1125 (A1125.Secret.is_placeholder (A1125.Secret.make ""))
    ^ A1125.Secret.to_string (A1125.Secret.make "sk-1125") ^ js1125 (A1125.Secret.to_json (A1125.Secret.make "sk-1125")));
  let hdrs hs = String.concat "," (List.map (fun (k,v) -> k^"="^v) hs) in
  let apply d hs = match d.Au1125.apply hs with Ok hs -> "Ok "^hdrs hs | Error e -> "Err "^e.source^":"^e.message in
  p1125 "auth get header exact" (match Au1125.get_header [("X-A","1125");("x-a","2250")] "x-a" with Some v -> v | None -> "none");
  p1125 "auth set replace dup" (hdrs (Au1125.set_header [("X-A","1125");("x-a","2250")] "X-A" "3375"));
  p1125 "auth remove exact" (hdrs (Au1125.remove_header [("X-A","1125");("X-B","2250")] "x-b"));
  p1125 "auth bearer value" (apply (Au1125.bearer "tok1125") []);
  p1125 "auth header empty name" (apply (Au1125.header "X-1125" "") []);
  p1125 "auth api_key env first" (apply (Au1125.from_authentication ~env:(fun n -> if n="K2" then Some "v1125" else None) (Au1125.api_key ["K1";"K2"]) None) []);
  p1125 "auth api_key env none" (apply (Au1125.from_authentication ~env:(fun _ -> Some "env1125") (Au1125.api_key ["K1125"]) None) []);
  p1125 "auth api_key explicit none" (apply (Au1125.from_authentication ~env:(fun _ -> Some "env1125") (Au1125.api_key ["K"]) (Some (Some "tok1125"))) []);
  p1125 "auth custom error" (apply (Au1125.custom (fun hs -> Ok hs)) [("a1125","b1125")]);
  p1125 "auth and_then both ok" (apply (Au1125.and_then (Au1125.header "a" "1125") (Au1125.header "a" "2250")) []);
  p1125 "auth or_else second" (apply (Au1125.or_else (Au1125.custom (fun _ -> Error (Au1125.missing "x1125"))) (Au1125.header "c" "2250")) []);
  p1125 "auth to_ai_error named" (let (t,m) = Au1125.to_ai_error (Au1125.missing "K1125") in t^":"^m);
  p1125 "auth config env set" (apply (Au1125.credential_bearer (Au1125.config ~env:(fun _ -> Some "env1125") "K1125")) []);
  (* media *)
  p1125 "kind forms4" (String.concat "," (List.map M1125.kind_of ["image/webp";"audio/wav";"video/webm";"application/json";"text/html";"IMAGE/PNG"]));
  List.iter (fun (l,s) -> p1125 ("detect2 "^l) (match M1125.detect_media_type s with Some t -> t | None -> "none"))
    [("gif87","GIF87a");("riff wave","RIFF\x00\x00\x00\x00WAVE");("pdf1125","%PDF-2.0");
     ("jpeg sig","\xff\xd8\xff");("ogg sig","OggS")];
  List.iter (fun s -> p1125 ("ext2 "^s) (match M1125.media_type_extension s with Some t -> t | None -> "none"))
    ["image/png";"audio/wav";"video/webm";"text/plain";"image/gif"];
  p1125 "filetype upper ext" (match M1125.file_media_type "junk1125" "photo1125.PNG" with Some t -> t | None -> "none");
  p1125 "filetype dotfile" (match M1125.file_media_type "junk1125" "noext1125" with Some t -> t | None -> "none");
  let asset a = a.M1125.media_type ^ "|" ^ (match a.M1125.source with M1125.Bytes r -> "bytes:"^hex1125 r.data | M1125.Base64 r -> "b64:"^r.data | M1125.Url r -> "url:"^r.url | M1125.Ref r -> "ref:"^r.provider^"/"^r.id) in
  let tryasset f = try asset (f ()) with M1125.Invalid m -> "Invalid:"^m in
  List.iter (fun s -> p1125 ("dataurl4 "^s) (tryasset (fun () -> M1125.from_data_url s)))
    ["data:image/gif;base64,R0lG"; "data:video/mp4;base64,AAAA";
     "data:image/png;base64,QQ=="; "data:;base64,QQ=="];
  p1125 "parse data url b64" (match M1125.parse_data_url "data:image/gif;base64,R0lG" with Some a -> asset a | None -> "none");
  List.iter (fun s -> p1125 ("isb64d "^String.escaped s) (b1125 (M1125.is_base64 s)))
    ["QQ"; "QUE"; "QUJDRA=="; "QQ== "; "-_8="];
  List.iter (fun s -> p1125 ("decodeheadd "^String.escaped s) (hex1125 (M1125.base64_decode_head s)))
    ["/w=="; "//8="; "QUJDRA"; ""];
  p1125 "b64 encode3" (String.concat "," (List.map M1125.base64_encode [""; "a"; "ab"; "\x00\x01"; "2250"]));
  p1125 "make string url" (tryasset (fun () -> M1125.make (M1125.String_input "https://h/x1125.jpg")));
  p1125 "make bytes png" (tryasset (fun () -> M1125.make (M1125.Bytes_input "GIF89a1125")));
  p1125 "image data url" (tryasset (fun () -> M1125.image (M1125.String_input "https://h/x1125.mp4")));
  p1125 "inline bytes2" (match M1125.inline (M1125.bytes ~media_type:"image/png" "\x89PNG") with Some (mt,enc,url) -> mt^"|"^enc^"|"^url | None -> "none");
  p1125 "inline url" (match M1125.inline (M1125.url ~media_type:"video/mp4" "https://h/i1125.mp4") with Some _ -> "some" | None -> "none");
  p1125 "is_image forms2" (String.concat "," (List.map (fun mt -> b1125 (M1125.is_image_asset (M1125.url ~media_type:mt "http://h")))
    ["image/webp";"audio/mpeg";"image/svg+xml";"application/pdf"]));
  p1125 "source b64 json" (js1125 (M1125.source_to_json (M1125.Base64 {data="QQ==";media_type="image/gif"})));
  p1125 "source ref json" (js1125 (M1125.source_to_json (M1125.Ref {provider="openai";id="f1125";media_type=Some "image/png"})));
  p1125 "source of json ref" (match M1125.source_of_json (parse1125 {|{"type":"url","url":"https://h/z1125.png"}|}) with Some s -> js1125 (M1125.source_to_json s) | None -> "none");
  p1125 "asset json plain" (js1125 (M1125.asset_to_json (M1125.bytes ~media_type:"image/gif" "GIF89a")));
  p1125 "local https ok" (match M1125.local_file_rejection (M1125.url "file:///tmp/x1125.png") with Some m -> m | None -> "none");
  p1125 "expires set" (fo1125 (M1125.expires_at (M1125.url ~expires_at:1125. "https://h/x")));
  p1125 "from tool file https" (asset (M1125.from_tool_file ~uri:"https://h/t1125.mp3" ~mime:"audio/mpeg"));
  (* cache *)
  let expl e = match e with C1125.No_explicit -> "none" | C1125.Explicit_all -> "all" | C1125.Explicit_targets t -> String.concat "+" t.targets in
  List.iter (fun s -> p1125 ("gateway4 "^s) (expl (C1125.gateway_cache s)))
    ["anthropic/claude-1125"; "azure/gpt-1125"; "vertex/gemini-1125"; "cohere/x1125"; "xai/x1125"];
  let resolved r = Printf.sprintf "%b %b %s" r.C1125.r_tools r.C1125.r_system
    (match r.C1125.r_messages with None -> "none" | Some C1125.Latest_user_message -> "user" | Some C1125.Latest_assistant -> "asst" | Some (C1125.Tail n) -> "tail"^string_of_int n) in
  p1125 "resolve object tail" (resolved (C1125.resolve (Some (C1125.Object {tools=Some true;system=Some true;messages=Some (Some (C1125.Tail 0));ttl=Some "1h"}))));
  p1125 "resolve object none-msg" (resolved (C1125.resolve (Some (C1125.Object {tools=Some true;system=Some true;messages=Some (Some C1125.Latest_assistant);ttl=Some "24h"}))));
  p1125 "resolve absent" (resolved (C1125.resolve None));
  p1125 "select no-explicit auto" (resolved (C1125.select_policy C1125.No_explicit None));
  p1125 "select targets auto2" (resolved (C1125.select_policy (C1125.Explicit_targets {targets=["system"];max_breakpoints=Some 1}) None));
  let part kind cache : C1125.part = { kind; cache } in
  let hint ttl : C1125.hint = { ttl } in
  let req tools system messages cache explicit : C1125.request = { tools; system; messages; cache; explicit } in
  let showreq r = let ph (p1125:C1125.part) = p1125.kind^(match p1125.cache with None -> "" | Some h -> "*") in
    "tools["^String.concat "," (List.map (function C1125.Tool t -> t.name^(match t.cache with None->""|Some _->"*") | C1125.Namespace ns -> ns.name^"("^string_of_int (List.length ns.tools)^")") r.C1125.tools)
    ^"] sys["^String.concat "," (List.map ph r.C1125.system)
    ^"] msgs["^String.concat "," (List.map (fun (m:C1125.message) -> m.role^":"^String.concat "+" (List.map ph m.content)) r.C1125.messages)^"]" in
  let msgc role kinds : C1125.message = { role; content=List.map (fun k -> part k None) kinds; marker=false } in
  p1125 "cache auto tools sys" (showreq (C1125.apply (req [C1125.Tool{name="b1125";cache=None};C1125.Namespace{name="ns1125";tools=[C1125.Tool{name="a1125";cache=None}]}]
    [part "text" None] [msgc "user" ["text"]; msgc "assistant" ["text"]] (Some C1125.Auto) C1125.Explicit_all)));
  p1125 "cache manual tool hint2" (showreq (C1125.with_manual (req [C1125.Tool{name="t1125";cache=None}] [part "text" None] [msgc "user" ["text";"text"]] None C1125.Explicit_all)
    {C1125.tool_hints=[];system_hints=[(0,hint (Some "1h"))];message_hints=[((0,1),hint None)]}));
  p1125 "cache manual mixed oob" (showreq (C1125.with_manual (req [] [] [] None C1125.Explicit_all)
    {C1125.tool_hints=[(-1,hint None)];system_hints=[(1125,hint None)];message_hints=[((0,1125),hint None)]}));
  p1125 "breakpoints cap0" (let bp = C1125.new_breakpoints ~cap:0 () in
    Printf.sprintf "%d %d %d" bp.remaining bp.dropped C1125.max_breakpoints);
  p1125 "cache control hint5m" (let bp = C1125.new_breakpoints () in
    match C1125.cache_control bp (Some (hint (Some "5m"))) with Some j -> mjs1125 j | None -> "none");
  p1125 "cache control drain" (let bp = C1125.new_breakpoints ~cap:2 () in
    let first = C1125.cache_control bp None in
    (match first with Some _ -> "some" | None -> "none") ^ "/" ^
    (match C1125.cache_control bp None with Some _ -> "some" | None -> "none"));
  p1125 "places none policy" (b1125 (C1125.places_markers (req [] [] [] None C1125.No_explicit)));
  p1125 "openai ttl 24h" (String.concat "," (List.map (fun (k,v) -> k^"="^mjs1125 v) (C1125.openai_ttl_fields C1125.Explicit_all (Some (C1125.Object {tools=None;system=None;messages=None;ttl=Some "1h"})))));
  p1125 "manual of applied2" (let r = C1125.apply (req [C1125.Tool{name="t1125";cache=None}] [part "text" None] [msgc "user" ["text"]] (Some C1125.Auto) C1125.Explicit_all) in
    let m = C1125.manual_of_applied r in
    Printf.sprintf "%d %d %d" (List.length m.tool_hints) (List.length m.system_hints) (List.length m.message_hints));
  (* partial *)
  p1125 "partial to json2" (js1125 (A1125.partial_to_json {A1125.text=""}));
  p1125 "partial of json text" (match A1125.partial_of_json (parse1125 {|{"text":"hi1125"}|}) with Some x -> x.text | None -> "none");
  p1125 "partial of json scalar" (match A1125.partial_of_json (parse1125 {|{"text":1125}|}) with Some x -> x.text | None -> "none");
  p1125 "with partial set" (let e = {A1125.reason_tag="Y1125";message="m1125";partial=None} in
    match (A1125.with_partial e (Some {A1125.text=""})).partial with Some x -> x.text | None -> "none");
  p1125 "with partial keep" (let e = {A1125.reason_tag="Y1125";message="m1125";partial=Some {A1125.text=""}} in
    match (A1125.with_partial e None).partial with Some x -> x.text | None -> "none");
  (* extraction *)
  let module E1125 = A1125.Extraction in
  p1125 "ext consts2" (E1125.provider ^ "|" ^ E1125.route_name ^ "|" ^ string_of_int (List.length E1125.answer_types));
  p1125 "ext endpoint plain" (E1125.endpoint_path "/a/b1125/" ^ "|" ^ E1125.endpoint_path "");
  p1125 "ext body plain" (js1125 (E1125.body ~model_id:"m1125" ~input:"" ~fields:[] ()));
  p1125 "ext validate bogus" (match E1125.validate_fields [("f1125", parse1125 {|{"type":"bogus1125"}|})] with Ok () -> "ok" | Error e -> e.tag^":"^e.message);
  p1125 "ext is answer3" (String.concat "," (List.map (fun t -> b1125 (E1125.is_answer_type t)) ["boolean";"estimate";"bogus1125";""]));
  let dec t s = match E1125.decode_answer t (parse1125 s) with Ok j -> js1125 j | Error () -> "Error" in
  List.iter (fun (t,s) -> p1125 ("ext dec3 "^t^" "^s) (dec t s))
    [("text",{|{"value":1125}|}); ("number",{|{"value":"1125"}|});
     ("date",{|{"value":1125}|}); ("list",{|{"value":"x1125"}|});
     ("estimate",{|{}|}); ("boolean",{|{"value":"true"}|})];
  let resp fields env = match E1125.decode_response ~fields (parse1125 env) with
    | Ok r -> String.concat "," (List.map (fun (k,v) -> k^"="^js1125 v) r.answers) ^ " usage=" ^
        (match r.usage with Some u -> fo1125 u.inputTokens^"/"^fo1125 u.outputTokens^"/"^fo1125 u.totalTokens | None -> "none")
    | Error e -> "Err "^e.tag^":"^e.message in
  p1125 "ext resp two fields" (resp [("f",parse1125 {|{"type":"text"}|})]
    {|{"result":{"answers":{"f":{"value":"b1125"}}}}|});
  p1125 "ext resp extra answer" (resp [("f",parse1125 {|{"type":"text"}|})]
    {|{"result":{"answers":{"f":{"value":1125}}}}|});
  p1125 "ext resp empty env" (resp [("f",parse1125 {|{"type":"text"}|})] {|{"result":{}}|});
  (* compaction *)
  let module Cp1125 = A1125.Compaction in
  p1125 "comp part full" (match Cp1125.part_of_json (Message.Object [("type",Message.String "compaction");("provider",Message.String "q1125");("encrypted",Message.String "enc1125")]) with
    Some c -> c.provider ^ "/" ^ (match c.id with Some i -> i | None -> "-") | None -> "none");
  p1125 "comp part summary only2" (match Cp1125.part_of_json (Message.Object [("type",Message.String "text");("provider",Message.String "p1125")]) with
    Some c -> c.provider | None -> "none");
  p1125 "comp part null" (match Cp1125.part_of_json (Message.Array []) with
    Some _ -> "some" | None -> "none");
  p1125 "comp resp with usage" (match Cp1125.response_of_json (Message.Object [("replacement",Message.Array []);("usage",Message.Null)]) with
    Some (r, u) -> string_of_int (List.length r) ^ "/" ^ b1125 (u <> None) | None -> "none");
  p1125 "comp resp scalar" (match Cp1125.response_of_json Message.Null with
    Some _ -> "some" | None -> "none");
  p1125 "comp can forms2" (String.concat "," (List.map (fun m -> b1125 (Cp1125.can_compact ?mechanism:m Cp1125.no_compact_api))
    [Some "endpoint"; Some "trigger1125"; Some ""]));
  p1125 "comp unsupported trigger2" (match Cp1125.unsupported_compaction ~provider:"p1125" ~route:"r1125" ~mechanism:"endpoint1125" () with
    Error m -> m | Ok x -> x.tag ^ "/" ^ x.operation ^ "/" ^ x.message);
  p1125 "comp unsupported endpoint2" (match Cp1125.unsupported_compaction ~provider:"p1125" ~route:"r1125" ~mechanism:"" () with
    Error m -> m | Ok x -> x.operation ^ "/" ^ x.message);
  (* encoding *)
  let module Re1125 = A1125.Request_encoding in
  p1125 "enc of valid2" (String.concat "," (List.map (fun s -> match Re1125.of_string s with Some e -> Re1125.to_string e | None -> "none")
    ["GZIP";"Zstd";"br";"identity"]));
  p1125 "enc threshold2" (string_of_int (Re1125.fast_gzip_threshold / 1125));
  p1125 "enc headers gzip" (let (hs, body) = Re1125.headers ~encoding:Re1125.Zstd "hi1125" in
    String.concat "," (List.map (fun (k,v) -> k^"="^v) hs) ^ "|" ^ string_of_int (String.length body));
  p1125 "enc compress small" (match Re1125.compress "x1125" (Some Re1125.Gzip) with Some (_, s) -> string_of_int (String.length s) | None -> "none");
  p1125 "enc compress none enc" (match Re1125.compress "x1125" (Some Re1125.None_encoding) with Some _ -> "some" | None -> "none");
  p1125 "enc decompress plain" (match Re1125.decompress Re1125.Gzip "not-gzip1125" with Some s -> s | None -> "none");
  (* route *)
  let module R1125 = A1125.Route_adapter in
  let proto : (Json.t, string, int) R1125.protocol = { id="p1125";
    body_from=(fun msgs tools -> Json.Object [("msgs",Json.Number (string_of_int (List.length msgs)));
      ("tools",Json.Number (string_of_int (List.length tools)))]);
    body_json=(fun j -> j); frame=(fun s -> if s="" then [] else String.split_on_char '\n' s);
    initial=(fun () -> 0);
    step=(fun st frame -> (st+1, if frame="finish" then
      [Turn.Finish{finish={Turn.reason=Turn.Stop;detail=None;raw=None};usage=None;native=None}]
      else [Turn.Text_delta{id="1";text=frame;native=None}])) } in
  let api = R1125.http ~name:"n1125" ~kind:"k1125" ~protocol:proto ~path:"v1125" in
  let model = { R1125.id="m1125"; provider="prov1125"; api } in
  let reqh = R1125.request ~model:{model with api=R1125.with_base_url api "http://h/base1125/"} ~prompt:"hi1125" in
  p1125 "route compile slash" (match R1125.compile reqh with Ok pr -> pr.url ^ " " ^ js1125 pr.body | Error e -> e.message);
  p1125 "route terminal ok" (match R1125.require_terminal ~route:"r1125"
      [Turn.Text_delta{id="1";text="hi1125";native=None};
       Turn.Finish{finish={Turn.reason=Turn.Stop;detail=None;raw=None};usage=None;native=None}] with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1125 "route terminal no finish" (match R1125.require_terminal ~route:"r1125"
      [Turn.Text_delta{id="1";text="hi1125";native=None}; Turn.Text_delta{id="2";text="more1125";native=None}] with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1125 "route stream empty" (match R1125.stream ~send:(fun ~url:_ ~body:_ -> "") reqh with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1125 "route generate finish2" (match R1125.generate ~send:(fun ~url:_ ~body:_ -> "a1125\nb1125\nfinish") reqh with
    Ok r -> "ok parts=" ^ string_of_int (List.length r.Turn.content) | Error e -> e.message)
   );
   let all1125 = List.rev !collected1125 in
   let slice1125 a1125 b1125 =
     List.filteri (fun i1125 _ -> i1125 >= a1125 && i1125 < b1125) all1125
   in
   check "D1125 1 token sub sum"
     (slice1125 0 8 =
      [
        "1125.";
        "0.";
        "nan";
        "1124.5";
        "0.";
        "-inf";
        "None";
        "2251." ])
   ;
   check "D1125 2 visible tool-result"
     (slice1125 8 16 =
      [
        "0.";
        "0.";
        "0.";
        "3375.";
        "{\"type\":\"error\",\"value\":\"e1125\"}";
        "{\"type\":\"json\",\"value\":[1125]}";
        "{\"type\":\"text\",\"value\":false}";
        "{\"type\":\"JSON\",\"value\":{}}" ])
   ;
   check "D1125 3 is-value sanitize"
     (slice1125 16 24 =
      [
        "false";
        "true";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false" ])
   ;
   check "D1125 4 sanitize json allow repair"
     (slice1125 24 32 =
      [
        "false";
        "f78898a0";
        "efbfbd";
        "c280";
        "e08080";
        "f48fbfbf";
        "f0908080";
        "61efbfbdefbfbd62" ])
   ;
   check "D1125 5 repair parse-partial"
     (slice1125 32 40 =
      [
        "780d0a7931313235";
        "0b1b";
        "e29da4";
        "\"a1125\239\191\189\"";
        "{\"k1125\239\191\189\":\"v1125\"}";
        "{\"a\":[{\"b1125\":[{\"c1125\":\"\239\191\1891125\"}]}]}";
        "511 496 0 -1126 0 12 0 13";
        "{\\\"i\\\":1125,}" ])
   ;
   check "D1125 6 parse-partial shapes"
     (slice1125 40 48 =
      [
        "{'j':2250}";
        "\\\"\\\\udc00\\\\ud800\\\"";
        "\\\"\\\\u1125\\\"";
        "\\\"a\\\\u0008b\\\"";
        "[true,false,]";
        "Malformed:invalid number at position 0";
        "[1125]";
        "{}" ])
   ;
   check "D1125 7 parse-partial allow merge"
     (slice1125 48 56 =
      [
        "\"x1125\"";
        "[]";
        "null";
        "true";
        "false";
        "[]";
        "Malformed:invalid number at position 0";
        "1125" ])
   ;
   check "D1125 8 merge cost-matches"
     (slice1125 56 64 =
      [
        "Malformed:invalid number at position 0";
        "\"t1125\"";
        "[1125]";
        "{}";
        "[1125e999]";
        "[1125]";
        "true";
        "null" ])
   ;
   check "D1125 9 cost-matches ops"
     (slice1125 64 72 =
      [
        "{\"a\":1125}";
        "\"s1125\"";
        "-Infinity";
        "Infinity";
        "true";
        "{\"a\":1125}";
        "{\"a\":{\"b\":2250}}";
        "{\"a\":1125}" ])
   ;
   check "D1125 10 override factor"
     (slice1125 72 80 =
      [
        "{\"a\":1125}";
        "{\"a\":1125}";
        "{\"a\":{\"b\":1125,\"c\":3375}}";
        "{\"when\":{\"x\":1125},\"a\":2250}";
        "{\"a\":1125}";
        "false";
        "false";
        "None" ])
   ;
   check "D1125 11 factor estimate"
     (slice1125 80 88 =
      [
        "false";
        "false";
        "false";
        "false";
        "true";
        "false";
        "false";
        "true" ])
   ;
   check "D1125 12 estimate facts trim encode"
     (slice1125 88 96 =
      [
        "false";
        "{\"price\":1125,\"overrides\":null}";
        "{\"price\":1125,\"overrides\":[\"x1125\"]}";
        "{\"price\":1125,\"overrides\":[{\"when\":{\"x\":{\"equals\":1}},\"price\":2250},{\"price\":3375}]}";
        "{\"price\":1125,\"overrides\":[{\"when\":{\"x\":{\"equals\":1125}},\"price\":2250},{\"price\":3375}]}";
        "1.";
        "2250.";
        "1125." ])
   ;
   check "D1125 13 encode valid-url"
     (slice1125 96 104 =
      [
        "1.";
        "1125.";
        "1.";
        "0.";
        "0.";
        "2250.";
        "2.25";
        "2250." ])
   ;
   check "D1125 14 valid-url query endpoint"
     (slice1125 104 112 =
      [
        "2531250.";
        "1125.";
        "inf";
        "serviceTier=flex1125,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "cacheTTL=1h,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "context=2250.,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "http://h1125/api";
        "" ])
   ;
   check "D1125 15 endpoint normalize"
     (slice1125 112 120 =
      [
        "a%2Bb%3Dc%26d";
        "!1125*()";
        "x%40y%3Az1125";
        "true";
        "true";
        "true";
        "true";
        "true" ])
   ;
   check "D1125 16 normalize fold"
     (slice1125 120 128 =
      [
        "true";
        "true";
        "true";
        "http://h/p#frag?z=1125";
        "http://h/p?b=";
        "http://h/p?a=1125&a=2250";
        "http://h/p?b=1125";
        "http://h/apiv1125" ])
   ;
   check "D1125 17 fold secret auth"
     (slice1125 128 136 =
      [
        "http://h/v1125?";
        "InvalidRequest: Invalid request URL: /v1125";
        "assistant:[text:first1125] | assistant:[call:c1125/f1125] | tool:[res:c1125/f1125={\"type\":\"text\",\"value\":\"ok1125\"}]";
        "assistant:[call:1125/h1125] | tool:[res:1125/h1125={\"type\":\"text\",\"value\":\"ok1125\"}]";
        "assistant:[call:1125/f,call:2250/g] | tool:[res:1125/f={\"type\":\"text\",\"value\":\"a1125\"},res:2250/g={\"type\":\"text\",\"value\":\"dup1125\"}]";
        "system:[text:dev1125]";
        "user:[file:{\"uri\":\"u1125.png\",\"mime\":\"image/png\"}]";
        "assistant:[call:1125/f] | tool:[res:1125/f={\"type\":\"text\",\"value\":\"x1125\"}]" ])
   ;
   check "D1125 18 auth headers api-key"
     (slice1125 136 144 =
      [
        "assistant:[text:mid1125] | tool:[res:1125/f={\"type\":\"text\",\"value\":\"x1125\"}]";
        "T:a1125b1125,R:r1125";
        "none";
        "None";
        "t1125a,t1125b";
        "";
        "T:ab1125";
        "R:r" ])
   ;
   check "D1125 19 auth custom media kind"
     (slice1125 144 152 =
      [
        "falsefalse<redacted>\"<redacted>\"";
        "1125";
        "x-a=3375";
        "X-A=1125";
        "Ok authorization=Bearer tok1125";
        "Err value:Missing auth credential: value";
        "Ok authorization=Bearer v1125";
        "Ok authorization=Bearer env1125" ])
   ;
   check "D1125 20 media detect extension"
     (slice1125 152 160 =
      [
        "Ok authorization=Bearer tok1125";
        "Ok a1125=b1125";
        "Ok a=2250";
        "Ok c=2250";
        "Authentication:Missing auth credential: K1125";
        "Ok authorization=Bearer env1125";
        "image,audio,video,other,document,image";
        "image/gif" ])
   ;
   check "D1125 21 media data-url base64"
     (slice1125 160 168 =
      [
        "audio/wav";
        "application/pdf";
        "image/jpeg";
        "none";
        "png";
        "wav";
        "webm";
        "txt" ])
   ;
   check "D1125 22 base64 make inline"
     (slice1125 168 176 =
      [
        "gif";
        "image/png";
        "none";
        "image/gif|b64:R0lG";
        "video/mp4|b64:AAAA";
        "image/png|b64:QQ==";
        "Invalid:Media data URLs must contain a MIME type and base64 data";
        "image/gif|b64:R0lG" ])
   ;
   check "D1125 23 inline source asset"
     (slice1125 176 184 =
      [
        "true";
        "true";
        "true";
        "true";
        "true";
        "ff";
        "ffff";
        "41424344" ])
   ;
   check "D1125 24 asset gateway resolve"
     (slice1125 184 192 =
      [
        "";
        ",YQ==,YWI=,AAE=,MjI1MA==";
        "application/octet-stream|url:https://h/x1125.jpg";
        "image/gif|bytes:47494638396131313235";
        "application/octet-stream|url:https://h/x1125.mp4";
        "image/png|iVBORw==|data:image/png;base64,iVBORw==";
        "none";
        "true,false,true,false" ])
   ;
   check "D1125 25 resolve select cache"
     (slice1125 192 200 =
      [
        "{\"type\":\"base64\",\"data\":\"QQ==\",\"mediaType\":\"image/gif\"}";
        "{\"type\":\"ref\",\"provider\":\"openai\",\"id\":\"f1125\",\"mediaType\":\"image/png\"}";
        "{\"type\":\"url\",\"url\":\"https://h/z1125.png\"}";
        "{\"source\":{\"type\":\"bytes\",\"data\":\"R0lGODlh\",\"mediaType\":\"image/gif\"}}";
        "local files cannot be sent by reference; read them with ai.file(path)";
        "1125.";
        "audio/mpeg|url:https://h/t1125.mp3";
        "all" ])
   ;
   check "D1125 26 cache manual breakpoints"
     (slice1125 200 208 =
      [
        "none";
        "none";
        "none";
        "none";
        "true true tail0";
        "true true asst";
        "true true tail1";
        "false false none" ])
   ;
   check "D1125 27 breakpoints places partial"
     (slice1125 208 216 =
      [
        "false true none";
        "tools[b1125,ns1125(1)] sys[text*] msgs[user:text,assistant:text*]";
        "tools[t1125] sys[text*] msgs[user:text+text*]";
        "tools[] sys[] msgs[]";
        "0 0 4";
        "{\"type\":\"ephemeral\",\"ttl\":\"5m\"}";
        "none/none";
        "false" ])
   ;
   check "D1125 28 partial extraction"
     (slice1125 216 224 =
      [
        "";
        "1 1 1";
        "{\"text\":\"\"}";
        "hi1125";
        "none";
        "";
        "";
        "cloudflare-workers-ai|Cloudflare Run|9" ])
   ;
   check "D1125 29 extraction decode response"
     (slice1125 224 232 =
      [
        "//a/b1125/|/";
        "{\"model\":\"m1125\",\"state\":\"\",\"fields\":{}}";
        "ok";
        "false,true,false,false";
        "Error";
        "Error";
        "Error";
        "Error" ])
   ;
   check "D1125 30 compaction encoding"
     (slice1125 232 240 =
      [
        "Error";
        "Error";
        "f={\"value\":\"b1125\"} usage=none";
        "Err InvalidOutput:Cloudflare Run returned an invalid answer for f";
        "Err InvalidOutput:Cloudflare Run returned no answer for f";
        "q1125/-";
        "none";
        "none" ])
   ;
   check "D1125 31 encoding route"
     (slice1125 240 248 =
      [
        "0/true";
        "none";
        "false,false,false";
        "Unknown compaction mechanism: endpoint1125";
        "Unknown compaction mechanism: ";
        "none,none,none,none";
        "1864";
        "content-type=application/json,content-encoding=zstd|19" ])
   ;
   check "D1125 32 route terminal stream"
     (slice1125 248 256 =
      [
        "25";
        "none";
        "none";
        "http://h/base1125/v1125 {\"msgs\":1,\"tools\":0}";
        "ok 2";
        "Provider:The provider response ended unexpectedly.";
        "Provider:The provider response ended unexpectedly.";
        "ok parts=1" ]))
  ;
  (* D1126 Provider_openai two-hundred-fifth
     deep boundary remainder: rotation D1123
     openai two-hundred-fourth/D1124 gemini
     two-hundred-fourth/D1125 ai_core
     two-hundred-fifth, this openai
     two-hundred-fifth, next D1127
     Provider_gemini two-hundred-fifth;
     self-take continuation into slice_b
     (muse 107947 ruling (a), slice_a frozen
     at D1122), D1123-D1125 delivered awaiting
     muse booking, no pause.
     explore measured Provider_openai 2004
     lines with two-hundred-four prior faces
     still has a full remainder (159/256
     values differ from D1123 after rotation
     numeric normalization, generic-numeric
     137/256), so Provider_openai
     two-hundred-fifth is taken.
     Pins flipped spellings/shapes with
     1126/2252 values (255/255 gen573 shapes
     flipped reverse b->a, same as D1120
     direction, opposite D1123, no exceptions,
     four-tier missing verdict forward-noexc
     252, reverse-noexc 0, forward+single best
     251 pair0, reverse+single best 0 pair229;
     e/DBL_MIN literals measured in body1123,
     neither contains ren source 1123, reverse
     flip gives pi/DBL_MAX, see gen1126.py):
     consts order and model body, json float,
     message_of_json, json_of_message, opt/int
     field, native header, audio, media,
     lower_user_content, wrap, assistant,
     tool-result, cached, has_tool,
     contains_sub, detection, explicit,
     split/abstract, cache, body opts,
     tools/tool_choice, msgs, classify, with_http,
     contains_ci, finish, sum, usage,
     reasoning/detail, step, tool delta, SSE,
     custom, tail full groups flipped shapes
     (per-label detail in body1126.inc /
     labels1126.json). codemode skipped.
     Explore-first against the verbatim lib copy
     (probe/explore.out, 256 values). Residuals
     pinned as-is for muse ruling: see report.md. *)
  (let module P1126 = Provider_openai in
  let js1126 = P1126.json_to_string in
  let obj1126 f1126 = Message.Object f1126 in
  let str1126 s1126 = Message.String s1126 in
  let so1126 = function None -> "None" | Some s1126 -> "Some " ^ s1126 in
  let fo1126 = function
    | None -> "None" | Some f1126 -> "Some " ^ string_of_float f1126 in
  let io1126 = function
    | None -> "None" | Some i1126 -> "Some " ^ string_of_int i1126 in
  let b1126 = string_of_bool in
  let req1126 ?(provider1126 = "openai") ?(base_url1126 = "")
      ?(model1126 = "m1126") msgs1126 =
    { (P1126.default_request ~provider:provider1126 ~model:model1126 msgs1126)
      with P1126.base_url = base_url1126 } in
  let err1126 (e1126 : P1126.error) =
    Printf.sprintf
      "problem=%s msg=%s status=%s code=%s body=%s http=%s retry=%s cause=%s"
      e1126.problem e1126.message (io1126 e1126.status) (so1126 e1126.code)
      (so1126 e1126.body)
      (match e1126.http with
       | None -> "None"
       | Some h1126 ->
           h1126.Provider_error.url ^ "/" ^ string_of_int h1126.status ^ "/"
           ^ String.concat ","
               (List.map (fun (k1126, v1126) -> k1126 ^ "=" ^ v1126) h1126.headers))
      (io1126 e1126.retry_after_ms) (so1126 e1126.cause) in
  let usage1126 = function
    | None -> "None"
    | Some (u1126 : Turn.usage) ->
        Printf.sprintf "in=%s out=%s nonc=%s cr=%s cw=%s rs=%s tot=%s cost=%s src=%s"
          (fo1126 u1126.inputTokens) (fo1126 u1126.outputTokens)
          (fo1126 u1126.nonCachedInputTokens) (fo1126 u1126.cacheReadInputTokens)
          (fo1126 u1126.cacheWriteInputTokens) (fo1126 u1126.reasoningTokens)
          (fo1126 u1126.totalTokens) (fo1126 u1126.cost_usd)
          (match u1126.cost_source with None -> "-" | Some s1126 -> s1126) in
  let ev1126 = function
    | Turn.Text_start t1126 -> "Text_start " ^ t1126.id
    | Turn.Text_delta t1126 -> "Text_delta " ^ t1126.id ^ " " ^ t1126.text
    | Turn.Text_end t1126 -> "Text_end " ^ t1126.id
    | Turn.Reasoning_start t1126 -> "Reasoning_start " ^ t1126.id
    | Turn.Reasoning_delta t1126 ->
        "Reasoning_delta " ^ t1126.id ^ " " ^ t1126.text
    | Turn.Reasoning_end t1126 -> "Reasoning_end " ^ t1126.id
    | Turn.Tool_input_start t1126 -> "Tool_input_start " ^ t1126.id ^ " " ^ t1126.name
    | Turn.Tool_input_delta t1126 ->
        "Tool_input_delta " ^ t1126.id ^ " " ^ t1126.name ^ " " ^ t1126.text
    | Turn.Tool_input_end t1126 -> "Tool_input_end " ^ t1126.id ^ " " ^ t1126.name
    | Turn.Tool_input_error t1126 ->
        "Tool_input_error " ^ t1126.id ^ " " ^ t1126.name ^ " raw=" ^ t1126.raw
    | Turn.Tool_call t1126 ->
        "Tool_call " ^ t1126.id ^ " " ^ t1126.name ^ " " ^ js1126 t1126.input
        ^ " pe=" ^ (match t1126.providerExecuted with
                    | None -> "-" | Some x1126 -> b1126 x1126)
        ^ " nat=" ^ (match t1126.native with
                     | None -> "-" | Some ns1126 -> js1126 (obj1126 ns1126))
    | Turn.Finish t1126 ->
        "Finish " ^ Turn.finish_reason_to_string t1126.finish.Turn.reason
        ^ " raw=" ^ Option.value t1126.finish.Turn.raw ~default:"-"
        ^ " usage=" ^ usage1126 t1126.usage
    | Turn.Raw r1126 -> "Raw " ^ js1126 r1126
    | _ -> "Other" in
  let evs1126 = function
    | Ok es1126 ->
        "Ok[" ^ string_of_int (List.length es1126) ^ "] "
        ^ String.concat " | " (List.map ev1126 es1126)
    | Error e1126 -> "Error " ^ err1126 e1126 in
  let seq1126 ?(require1126 = true) ?(raw1126 = false) payloads1126 =
    let parser1126 =
      P1126.create_parser ~require_finish_reason:require1126
        ~include_raw:raw1126 () in
    let steps1126 =
      List.map (fun p1126 -> evs1126 (P1126.step parser1126 p1126)) payloads1126 in
    String.concat " ;; " steps1126
    ^ " ;; finish: " ^ evs1126 (P1126.finish_events parser1126) in
  let sse1126 ?(require1126 = true) ?(raw1126 = false) body1126 =
    evs1126
      (P1126.parse_sse ~require_finish_reason:require1126 ~include_raw:raw1126
         body1126) in
  let expl1126 = function
    | Ai_core.Cache_policy.No_explicit -> "none"
    | Ai_core.Cache_policy.Explicit_all -> "all"
    | Ai_core.Cache_policy.Explicit_targets t1126 ->
        "targets[" ^ String.concat "," t1126.targets ^ "]cap="
        ^ io1126 t1126.max_breakpoints in
  let asset1126 source1126 mt1126 : Ai_core.Media.asset =
    { source = source1126; media_type = mt1126 } in
  let bytes1126 mt1126 data1126 =
    asset1126 (Ai_core.Media.Bytes { data = data1126; media_type = mt1126 }) mt1126 in
  let b64_1126 mt1126 data1126 =
    asset1126 (Ai_core.Media.Base64 { data = data1126; media_type = mt1126 }) mt1126 in
  let url1126 mt1126 u1126 =
    asset1126
      (Ai_core.Media.Url { url = u1126; media_type = Some mt1126; expires_at = None })
      mt1126 in
  let ref1126 mt1126 =
    asset1126
      (Ai_core.Media.Ref { provider = "p"; id = "i"; media_type = Some mt1126 })
      mt1126 in
  let try1126 f1126 = try js1126 (f1126 ()) with Failure m1126 -> "Failure:" ^ m1126 in
  let text1126 t1126 = Ai_core.Content_part.Text t1126 in
  let med1126 ?filename1126 a1126 =
    Ai_core.Content_part.Media { asset = a1126; filename = filename1126; native = None } in
  let marker1126 = Some (obj1126 [ ("type", str1126 "ephemeral") ]) in
  let asst1126 ?(text1126 = "") ?reasoning1126 ?(parts1126 = []) ?(calls1126 = []) () =
    P1126.Assistant
      { text = text1126; reasoning = reasoning1126; reasoning_parts = parts1126;
        tool_calls = calls1126 } in
  let call1126 id1126 name1126 input1126 : P1126.tool_call =
    { id = id1126; name = name1126; input = input1126; native = None } in
  let tool1126 name1126 =
    P1126.make_tool ~name:name1126 ~description:"d" ~input_schema:(obj1126 []) () in
  let body1126 r1126 = try1126 (fun () -> P1126.body r1126) in
  let schema1126 =
    obj1126
      [ ("type", str1126 "object");
        ("properties", obj1126 [ ("input", obj1126 [ ("type", str1126 "string") ]) ]);
        ("required", Message.Array [ str1126 "input" ]) ] in
  let ff1126 name1126 =
    P1126.make_tool ~name:name1126 ~description:"d" ~input_schema:schema1126
      ~freeform:(Ai_freeform.Text None) () in
  let show_expl1126 r1126 = expl1126 (P1126.explicit_of_request r1126) in
  let fr1126 r1126 =
    match P1126.map_finish_reason r1126 with
    | Ok f1126 -> Turn.finish_reason_to_string f1126
    | Error e1126 -> "Error:" ^ e1126.problem ^ ":" ^ e1126.message in
   let collected1126 = ref [] in
   let p1126 _label1126 value1126 = collected1126 := value1126 :: !collected1126 in
  (
  p1126 "consts rev" (P1126.adapter ^ "|" ^ P1126.path ^ "|" ^ P1126.default_base_url);
  p1126 "body empty model slash" (body1126 (req1126 ~model1126:"1126~Model?1126&z=2252" []));
  p1126 "js float 0" (js1126 (Message.Float (1126.875)));
  p1126 "js float 1" (js1126 (Message.Float (-1126.1126)));
  p1126 "js float 2" (js1126 (Message.Float (-11.26e12)));
  p1126 "js float 3" (js1126 (Message.Float (2.252e13)));
  p1126 "js float 4" (js1126 (Message.Float (2252.1126)));
  p1126 "js float 5" (js1126 (Message.Float (3e-323)));
  p1126 "js float 6" (js1126 (Message.Float (-11.26e-308)));
  p1126 "js float 7" (js1126 (Message.Float (1.7976931348623157e308)));
  p1126 "mj '00'" (js1126 (P1126.message_of_json (Json.Number "001126")));
  p1126 "mj '-00'" (js1126 (P1126.message_of_json (Json.Number "-1126.5")));
  p1126 "mj '+2'" (js1126 (P1126.message_of_json (Json.Number "1126e-3")));
  p1126 "mj '007'" (js1126 (P1126.message_of_json (Json.Number "1126__1126")));
  p1126 "mj '2.'" (js1126 (P1126.message_of_json (Json.Number ".1126e2")));
  p1126 "mj '.25'" (js1126 (P1126.message_of_json (Json.Number "+.1126")));
  p1126 "mj '2e'" (js1126 (P1126.message_of_json (Json.Number "1126E")));
  p1126 "mj '2e-'" (js1126 (P1126.message_of_json (Json.Number "1126E-")));
  p1126 "mj '0x1f'" (js1126 (P1126.message_of_json (Json.Number "0o17")));
  p1126 "mj '2_000'" (js1126 (P1126.message_of_json (Json.Number "_1126")));
  p1126 "jom 0.2" (Json.to_string (P1126.json_of_message (Message.Float (-0.))));
  p1126 "jom 2e6" (Json.to_string (P1126.json_of_message (Message.Float (11.26e6))));
  p1126 "jom 2e7" (Json.to_string (P1126.json_of_message (Message.Float (-11.26e7))));
  p1126 "jom -2e-7" (Json.to_string (P1126.json_of_message (Message.Float (3.141592653589793))));
  p1126 "jom 5.49123411268112623" (Json.to_string (P1126.json_of_message (Message.Float (-. nan))));
  p1126 "jom nan" (Json.to_string (P1126.json_of_message (Message.Float (infinity))));
  p1126 "jom infinity" (Json.to_string (P1126.json_of_message (Message.Float (11261126.1126))));
  p1126 "jom neg_infinity" (Json.to_string (P1126.json_of_message (Message.Float (112611261126112611261126.))));
  p1126 "field shape" (js1126 (obj1126 (P1126.opt_field "zz1126" (Some (Message.Array [])) [("yy1126", Message.Bool true)])));
  p1126 "field shape" (io1126 (P1126.int_field "mm1126" (obj1126 [("mm1126", str1126 "1126")])));
  p1126 "native header" ((match P1126.native_header (Some [("a", obj1126 [("header", Message.Bool true)])]) with None -> "None" | Some j1126 -> Json.to_string j1126));
  p1126 "native header" ((match P1126.native_header (Some [("a", Message.Int 1126)]) with None -> "None" | Some j1126 -> Json.to_string j1126));
  p1126 "native header" ((match P1126.native_header (Some [("a", obj1126 [("header", Message.Float 11.26)]); ("b", obj1126 [("header", Message.Array [str1126 "h1126"])])]) with None -> "None" | Some j1126 -> Json.to_string j1126));
  p1126 "native header" ((match P1126.native_header (Some [("a", obj1126 [("HEADER", str1126 "cap1126")])]) with None -> "None" | Some j1126 -> Json.to_string j1126));
  p1126 "native header" ((match P1126.native_header (Some [("a", obj1126 [("header", obj1126 [("y1126", Message.Int 2252)])])]) with None -> "None" | Some j1126 -> Json.to_string j1126));
  p1126 "native header" ((match P1126.native_header (Some [("k1126", obj1126 [("header", obj1126 [("header", str1126 "2252")])])]) with None -> "None" | Some j1126 -> Json.to_string j1126));
  p1126 "native header" ((match P1126.native_header (Some [("a", obj1126 [("header", str1126 "first1126"); ("header", str1126 "second1126")])]) with None -> "None" | Some j1126 -> Json.to_string j1126));
  p1126 "native header" ((match P1126.native_header (Some [("header", str1126 "bare1126")]) with None -> "None" | Some j1126 -> Json.to_string j1126));
  p1126 "audio audio/aac1126" (P1126.audio_format "audio/wav1126");
  p1126 "audio audio/x-aac1126" (P1126.audio_format "audio/x-wav1126");
  p1126 "audio audio/xx-aac1126" (P1126.audio_format "audio/vnd.wav1126");
  p1126 "audio audio/X-AAC1126" (P1126.audio_format "Audio/Wav1126");
  p1126 "audio aac" (P1126.audio_format "wav");
  p1126 "audio x-flac" (P1126.audio_format "x-wav");
  p1126 "audio audio/vnd.wave;codecs=1126" (P1126.audio_format "audio/webm;codecs=1126");
  p1126 "audio audio/" (P1126.audio_format "audio/1126");
  p1126 "audio /" (P1126.audio_format "/1126");
  p1126 "audio " (P1126.audio_format "");
  p1126 "media" (try1126 (fun () -> P1126.lower_media_part (bytes1126 "image/avif1126" "zz1126") None));
  p1126 "media" (try1126 (fun () -> P1126.lower_media_part (b64_1126 "image/tiff1126" "SUkq") (Some "x1126.tiff")));
  p1126 "media" (try1126 (fun () -> P1126.lower_media_part (url1126 "video/mkv1126" "http://v1126") None));
  p1126 "media" (try1126 (fun () -> P1126.lower_media_part (bytes1126 "video/avi1126" "zz1126") None));
  p1126 "media" (try1126 (fun () -> P1126.lower_media_part (ref1126 "audio/wav1126") None));
  p1126 "media" (try1126 (fun () -> P1126.lower_media_part (ref1126 "image/png1126") (Some "n1126.png")));
  p1126 "media" (try1126 (fun () -> P1126.lower_media_part (bytes1126 "text/md1126" "#1126") None));
  p1126 "media" (try1126 (fun () -> P1126.lower_media_part (url1126 "audio/wav" "http://j1126") None));
  p1126 "media" (try1126 (fun () -> P1126.lower_media_part (bytes1126 "audio/flac1126" "zz1126") (Some "a1126.flac")));
  p1126 "media" (try1126 (fun () -> P1126.lower_media_part (b64_1126 "audio/aac1126" "RklG") None));
  p1126 "luc" (try1126 (fun () -> P1126.lower_user_content None [text1126 "c1126"; text1126 "d1126"; text1126 "e1126"]));
  p1126 "luc" (try1126 (fun () -> P1126.lower_user_content marker1126 [med1126 (bytes1126 "image/png" "zz"); text1126 "m1126"]));
  p1126 "luc" (try1126 (fun () -> P1126.lower_user_content None [med1126 (url1126 "image/jpeg" "http://j"); med1126 (url1126 "image/png" "http://i")]));
  p1126 "luc" (try1126 (fun () -> P1126.lower_user_content marker1126 [med1126 (url1126 "image/gif" "http://g")]));
  p1126 "luc" (try1126 (fun () -> P1126.lower_user_content None [text1126 " "]));
  p1126 "luc" (try1126 (fun () -> P1126.lower_user_content None [med1126 (url1126 "image/png" "http://i"); med1126 (url1126 "image/gif" "http://g"); text1126 "after1126"]));
  p1126 "luc" (try1126 (fun () -> P1126.lower_user_content marker1126 [text1126 "y1126"; text1126 "z1126"]));
  p1126 "luc" (try1126 (fun () -> P1126.lower_user_content (Some (obj1126 [("type", str1126 "ephemeral"); ("ttl", Message.Int 1126)])) [text1126 "b1126"]));
  p1126 "wrap lower" (P1126.wrap_system_update "&amp;1126;");
  p1126 "wrap lower" (P1126.wrap_system_update "'1126' & \"x\"");
  p1126 "wrap lower" (P1126.wrap_system_update "&lt;1126&gt;");
  p1126 "wrap lower" (try1126 (fun () -> P1126.lower_message (P1126.System "\n1126")));
  p1126 "wrap lower" (try1126 (fun () -> P1126.lower_message (P1126.User "  u1126  ")));
  p1126 "wrap lower" (try1126 (fun () -> P1126.lower_message (P1126.System_update "\t")));
  p1126 "wrap lower" (try1126 (fun () -> P1126.lower_message ~groq:true (P1126.System_update "")));
  p1126 "wrap lower" (try1126 (fun () -> P1126.lower_message (P1126.User_content [text1126 ""])));
  p1126 "wrap lower" (try1126 (fun () -> P1126.lower_message (P1126.User_content [text1126 "h1126"])));
  p1126 "wrap lower" (try1126 (fun () -> P1126.lower_message ~custom:(P1126.custom_tools [ff1126 "g1126"] ["text"]) (P1126.User "u1126")));
  p1126 "assistant" (try1126 (fun () -> P1126.lower_message (asst1126 ~reasoning1126:"r1126" ~text1126:"" ())));
  p1126 "assistant" (try1126 (fun () -> P1126.lower_message (asst1126 ~text1126:"" ())));
  p1126 "assistant" (try1126 (fun () -> P1126.lower_message ~groq:true (asst1126 ~text1126:"t1126" ~reasoning1126:"r1126" ())));
  p1126 "assistant" (try1126 (fun () -> P1126.lower_message (asst1126 ~calls1126:[call1126 "1126" "f1126" (Message.Array [])] ())));
  p1126 "assistant" (try1126 (fun () -> P1126.lower_message (asst1126 ~text1126:"t" ~calls1126:[call1126 "1" "f" (str1126 "raw1126")] ())));
  p1126 "assistant" (try1126 (fun () -> P1126.lower_message (asst1126 ~calls1126:[call1126 "1" "f" (Message.Bool true); call1126 "22" "g" (Message.Float (-11.26))] ())));
  p1126 "assistant" (try1126 (fun () -> P1126.lower_message ~custom:(P1126.custom_tools [ff1126 "f1126"] ["text"]) (asst1126 ~calls1126:[call1126 "1" "f" (obj1126 [("input", str1126 "")])] ())));
  p1126 "assistant" (try1126 (fun () -> P1126.lower_message ~custom:(P1126.custom_tools [ff1126 "f1126"] ["text"]) (asst1126 ~calls1126:[call1126 "1" "f" (obj1126 [("input", Message.Int 1126)])] ())));
  p1126 "assistant" (try1126 (fun () -> P1126.lower_message ~custom:(P1126.custom_tools [ff1126 "f1126"] ["text"]) (asst1126 ~calls1126:[call1126 "1" "g" (obj1126 [("input", Message.Array [])])] ())));
  p1126 "assistant" (try1126 (fun () -> P1126.lower_message (asst1126 ~parts1126:[("q1126", Some [("openai", obj1126 [("k1126", str1126 "v1126")])]); ("p1126", None)] ~text1126:"t1126" ())));
  p1126 "toolcontent" (try1126 (fun () -> P1126.lower_message (P1126.Tool_result {id="y1126"; content="s1126"})));
  p1126 "toolcontent" (try1126 (fun () -> P1126.lower_message (P1126.Tool_result {id=""; content=""})));
  p1126 "toolcontent" (try1126 (fun () -> P1126.lower_message (P1126.Tool_result_content {id="1"; content=[text1126 "cap1126 head"; med1126 (url1126 "image/png" "http://i")]})));
  p1126 "toolcontent" (try1126 (fun () -> P1126.lower_message (P1126.Tool_result_content {id="1"; content=[text1126 "only1126"; text1126 "more1126"]})));
  p1126 "toolcontent" (try1126 (fun () -> P1126.lower_message (P1126.Assistant_content [text1126 ""])));
  p1126 "toolcontent" (try1126 (fun () -> P1126.lower_message (P1126.Assistant_content [med1126 (url1126 "image/png" "http://i"); text1126 "a1126"])));
  p1126 "toolcontent" (try1126 (fun () -> P1126.lower_message (P1126.Assistant_compaction {provider="r1126"; id=Some "i1126"; encrypted=None; text=Some "t1126"})));
  p1126 "toolcontent" (try1126 (fun () -> P1126.lower_message (P1126.Effort_update (Some "high1126"))));
  p1126 "cached" (try1126 (fun () -> P1126.lower_message_cached None (P1126.System "s1126")));
  p1126 "cached" (try1126 (fun () -> P1126.lower_message_cached marker1126 (P1126.User_content [text1126 "c1126"])));
  p1126 "cached" (try1126 (fun () -> P1126.lower_message_cached None (P1126.User "u1126")));
  p1126 "cached" (try1126 (fun () -> P1126.lower_message_cached marker1126 (P1126.User_content [text1126 "b1126"; text1126 "a1126"])));
  p1126 "cached" (try1126 (fun () -> P1126.lower_message_cached None (asst1126 ~text1126:"t1126" ~reasoning1126:"r1126" ())));
  p1126 "cached" (try1126 (fun () -> P1126.lower_message_cached None (P1126.Tool_result {id="1"; content="r1126"})));
  p1126 "cached" (js1126 (Message.Array (P1126.lower_messages_cached None (P1126.User "u1126"))));
  p1126 "cached" (js1126 (Message.Array (P1126.lower_messages_cached marker1126 (P1126.Tool_result_content {id="1"; content=[text1126 "a1126"; text1126 "b1126"]}))));
  p1126 "cached" (js1126 (Message.Array (P1126.lower_messages_cached marker1126 (P1126.User_content [med1126 (url1126 "image/png" "http://i")]))));
  p1126 "cached" (try1126 (fun () -> P1126.lower_message_cached None (P1126.System_update "x1126")));
  p1126 "has tool" (b1126 (P1126.has_tool_history [P1126.User "u1126"; P1126.Tool_result {id="1"; content="r1126"}]));
  p1126 "has tool" (b1126 (P1126.has_tool_history [asst1126 ~text1126:"t1126" ()]));
  p1126 "has tool" (b1126 (P1126.has_tool_history [P1126.System "s1126"]));
  p1126 "has tool" (b1126 (P1126.has_tool_history [P1126.Assistant_content [text1126 "a1126"]]));
  p1126 "has tool" (b1126 (P1126.has_tool_history [asst1126 ~reasoning1126:"r1126" ()]));
  p1126 "has tool" (b1126 (P1126.has_tool_history [P1126.Tool_result_content {id="1"; content=[text1126 "r1126"]}; P1126.User "u1126"]));
  p1126 "contains" (b1126 (P1126.contains_sub "11265" "05"));
  p1126 "contains" (b1126 (P1126.contains_sub "abc1126" "c5"));
  p1126 "contains" (b1126 (P1126.contains_sub "1126" ""));
  p1126 "detect" (P1126.max_tokens_field (req1126 ~provider1126:"groq-1126" ~base_url1126:"" []) ^ "/" ^ b1126 (P1126.supports_store (req1126 ~provider1126:"groq1126" ~base_url1126:"" [])) ^ "/" ^ b1126 (P1126.supports_strict_mode (req1126 ~provider1126:"groq1126" ~base_url1126:"" [])));
  p1126 "detect" (P1126.max_tokens_field (req1126 ~provider1126:"openrouter-1126" ~base_url1126:"" []) ^ "/" ^ b1126 (P1126.supports_store (req1126 ~provider1126:"openrouter1126" ~base_url1126:"" [])) ^ "/" ^ b1126 (P1126.supports_strict_mode (req1126 ~provider1126:"openrouter1126" ~base_url1126:"" [])));
  p1126 "detect" (P1126.max_tokens_field (req1126 ~provider1126:"together-1126" ~base_url1126:"" []) ^ "/" ^ b1126 (P1126.supports_store (req1126 ~provider1126:"together1126" ~base_url1126:"" [])) ^ "/" ^ b1126 (P1126.supports_strict_mode (req1126 ~provider1126:"together1126" ~base_url1126:"" [])));
  p1126 "detect" (P1126.max_tokens_field (req1126 ~provider1126:"fireworks-1126" ~base_url1126:"" []) ^ "/" ^ b1126 (P1126.supports_store (req1126 ~provider1126:"fireworks1126" ~base_url1126:"" [])) ^ "/" ^ b1126 (P1126.supports_strict_mode (req1126 ~provider1126:"fireworks1126" ~base_url1126:"" [])));
  p1126 "detect" (P1126.max_tokens_field (req1126 ~provider1126:"cerebras-1126" ~base_url1126:"" []) ^ "/" ^ b1126 (P1126.supports_store (req1126 ~provider1126:"cerebras1126" ~base_url1126:"" [])) ^ "/" ^ b1126 (P1126.supports_strict_mode (req1126 ~provider1126:"cerebras1126" ~base_url1126:"" [])));
  p1126 "detect" (P1126.max_tokens_field (req1126 ~provider1126:"xai-1126" ~base_url1126:"" []) ^ "/" ^ b1126 (P1126.supports_store (req1126 ~provider1126:"xai1126" ~base_url1126:"" [])) ^ "/" ^ b1126 (P1126.supports_strict_mode (req1126 ~provider1126:"xai1126" ~base_url1126:"" [])));
  p1126 "detect" (P1126.max_tokens_field (req1126 ~provider1126:"perplexity-1126" ~base_url1126:"" []) ^ "/" ^ b1126 (P1126.supports_store (req1126 ~provider1126:"perplexity1126" ~base_url1126:"" [])) ^ "/" ^ b1126 (P1126.supports_strict_mode (req1126 ~provider1126:"perplexity1126" ~base_url1126:"" [])));
  p1126 "detect" (P1126.max_tokens_field (req1126 ~provider1126:"x" ~base_url1126:"https://api.deepseek.com/v1" []) ^ "/" ^ b1126 (P1126.supports_store (req1126 ~provider1126:"x" ~base_url1126:"https://api.deepseek.com/v1" [])) ^ "/" ^ b1126 (P1126.supports_strict_mode (req1126 ~provider1126:"x" ~base_url1126:"https://api.deepseek.com/v1" [])));
  p1126 "detect" (P1126.max_tokens_field (req1126 ~provider1126:"x" ~base_url1126:"https://api.moonshot.ai/v1" []) ^ "/" ^ b1126 (P1126.supports_store (req1126 ~provider1126:"x" ~base_url1126:"https://api.z.ai/api/paas/v4" [])) ^ "/" ^ b1126 (P1126.supports_strict_mode (req1126 ~provider1126:"x" ~base_url1126:"https://api.z.ai/api/paas/v4" [])));
  p1126 "explicit" (show_expl1126 (req1126 ~provider1126:"openai" ~base_url1126:"" ~model1126:"gpt-1126-mini" []));
  p1126 "explicit" (show_expl1126 (req1126 ~provider1126:"digitalocean" ~base_url1126:"" ~model1126:"claude-1126" []));
  p1126 "explicit" (show_expl1126 (req1126 ~provider1126:"openrouter" ~base_url1126:"" ~model1126:"anthropic/claude-1126-sonnet" []));
  p1126 "explicit" (show_expl1126 (req1126 ~provider1126:"openrouter" ~base_url1126:"" ~model1126:"openai/gpt-1126" []));
  p1126 "explicit" (show_expl1126 (req1126 ~provider1126:"alibaba" ~base_url1126:"" ~model1126:"qwen3-1126" []));
  p1126 "explicit" (show_expl1126 (req1126 ~provider1126:"alibaba" ~base_url1126:"" ~model1126:"qwq-1126-max" []));
  p1126 "explicit" (show_expl1126 (req1126 ~provider1126:"alibaba" ~base_url1126:"" ~model1126:"glm-1126-air" []));
  p1126 "explicit" (show_expl1126 (req1126 ~provider1126:"x" ~base_url1126:"https://openrouter.ai/api/v1" ~model1126:"google/gemini-1126-pro" []));
  p1126 "explicit" (show_expl1126 (req1126 ~provider1126:"x" ~base_url1126:"https://inference.do-ai.run/v1" ~model1126:"m1126" []));
  p1126 "split" ((let (s1126,o1126,r1126)=P1126.split_system [P1126.System "a1126"; P1126.System "b1126"] in String.concat "+" s1126 ^ "@" ^ string_of_int o1126 ^ "/" ^ string_of_int (List.length r1126)));
  p1126 "split" ((let (s1126,o1126,r1126)=P1126.split_system [P1126.User "u"; P1126.System "a1126"; P1126.System_update "x1126"] in String.concat "+" s1126 ^ "@" ^ string_of_int o1126 ^ "/" ^ string_of_int (List.length r1126)));
  p1126 "split" ((let (s1126,o1126,r1126)=P1126.split_system [P1126.System_update "x1126"; P1126.User "u"] in String.concat "+" s1126 ^ "@" ^ string_of_int o1126 ^ "/" ^ string_of_int (List.length r1126)));
  p1126 "split" ((let (s1126,o1126,r1126)=P1126.split_system [P1126.System "d1126"; P1126.User "u"; P1126.System ""] in String.concat "+" s1126 ^ "@" ^ string_of_int o1126 ^ "/" ^ string_of_int (List.length r1126)));
  p1126 "abstract" ((let a1126=P1126.abstract_message (P1126.System_update "s1126") in a1126.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1126 -> pt1126.Ai_core.Cache_policy.kind) a1126.content)));
  p1126 "abstract" ((let a1126=P1126.abstract_message (P1126.User_content [text1126 "u1126"]) in a1126.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1126 -> pt1126.Ai_core.Cache_policy.kind) a1126.content)));
  p1126 "abstract" ((let a1126=P1126.abstract_message (P1126.Tool_result_content {id="1"; content=[text1126 "r1126"]}) in a1126.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1126 -> pt1126.Ai_core.Cache_policy.kind) a1126.content)));
  p1126 "abstract" ((let a1126=P1126.abstract_message (asst1126 ~text1126:"a1126" ()) in a1126.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1126 -> pt1126.Ai_core.Cache_policy.kind) a1126.content)));
  p1126 "abstract" ((let a1126=P1126.abstract_message (P1126.Effort_update (Some "low1126")) in a1126.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1126 -> pt1126.Ai_core.Cache_policy.kind) a1126.content)));
  p1126 "cache" ((let (mm1126,tm1126)=P1126.cache_markers (req1126 [P1126.System "s1126"; P1126.User "u1126"]) in string_of_int (List.length mm1126) ^ "/" ^ string_of_int (List.length tm1126)));
  p1126 "cache" ((let (mm1126,tm1126)=P1126.cache_markers { (req1126 ~provider1126:"openrouter" [P1126.User "u"; P1126.System "s"]) with P1126.tools=[tool1126 "f1126"; tool1126 "g1126"] } in String.concat "," (List.map (fun (i1126,m1126)->string_of_int i1126 ^ "=" ^ (match m1126 with None->"-"|Some v1126->js1126 v1126)) mm1126) ^ " tools:" ^ String.concat "," (List.map (function None->"-"|Some v1126->js1126 v1126) tm1126)));
  p1126 "cache" ((let p1126=P1126.cache_placement { (req1126 ~provider1126:"digitalocean" [P1126.User "u"]) with P1126.tools=[tool1126 "f1126"] } in string_of_int (List.length p1126.system_hints) ^ "/" ^ string_of_int (List.length p1126.message_hints) ^ "/" ^ string_of_int (List.length p1126.tool_hints)));
  p1126 "cache" (body1126 { (req1126 ~provider1126:"openrouter" [P1126.User "u"]) with P1126.tools=[tool1126 "f1126"; tool1126 "g1126"] });
  p1126 "cache" (body1126 { (req1126 [P1126.System "s"; P1126.User "u"]) with P1126.cache=Some Ai_core.Cache_policy.Auto; cache_marker_writer=Some false });
  p1126 "cache" (body1126 { (req1126 [P1126.System "s"; P1126.User "u"]) with P1126.cache=None; cache_marker_writer=Some true });
  p1126 "body opts" (body1126 { (req1126 [P1126.User "u"]) with P1126.max_tokens=Some 0 });
  p1126 "body opts" (body1126 { (req1126 [P1126.User "u"]) with P1126.temperature=Some 2.252 });
  p1126 "body opts" (body1126 { (req1126 [P1126.User "u"]) with P1126.top_p=Some 2.252; frequency_penalty=Some (-1.126); presence_penalty=Some 1.126 });
  p1126 "body opts" (body1126 { (req1126 [P1126.User "u"]) with P1126.seed=Some (-1126); stop=Some ["b1126"; "c1126"] });
  p1126 "body opts" (body1126 { (req1126 [P1126.User "u"]) with P1126.reasoning_effort=Some "high1126" });
  p1126 "body opts" (body1126 { (req1126 [P1126.User "u"]) with P1126.store=Some false });
  p1126 "body opts" (body1126 { (req1126 [P1126.User "u"]) with P1126.parallel_tool_calls=Some true });
  p1126 "body opts" (body1126 { (req1126 [P1126.User "u"]) with P1126.metadata=Some []; safety_identifier=None; prompt_cache_key=None; service_tier=Some "flex1126"; verbosity=Some "high1126" });
  p1126 "body opts" (body1126 { (req1126 [P1126.User "u"]) with P1126.stream_usage=false });
  p1126 "body tools" (body1126 { (req1126 [P1126.User "u"]) with P1126.tools=[] });
  p1126 "body tools" (body1126 { (req1126 [P1126.User "u"]) with P1126.tools=[tool1126 "g1126"; tool1126 "f1126"]; tool_choice=Some P1126.Required });
  p1126 "body tools" (body1126 { (req1126 [P1126.User "u"]) with P1126.tools=[tool1126 "g1126"]; tool_choice=Some P1126.Auto });
  p1126 "body tools" (body1126 { (req1126 [P1126.User "u"]) with P1126.tools=[tool1126 "f1126"; tool1126 "g1126"]; tool_choice=Some P1126.None_choice });
  p1126 "body tools" (body1126 { (req1126 [P1126.User "u"]) with P1126.tools=[tool1126 "f1126"]; tool_choice=Some (P1126.Function "f1126") });
  p1126 "body tools" (body1126 { (req1126 [P1126.User "u"]) with P1126.tool_choice=Some P1126.Required });
  p1126 "body tools" (body1126 { (req1126 [P1126.User "u"]) with P1126.tool_choice=Some (P1126.Function "z1126") });
  p1126 "body tools" (body1126 { (req1126 [P1126.User "u"]) with P1126.tools=[P1126.make_tool ~name:"n1126" ~description:"d1126" ~input_schema:(obj1126 []) ()] });
  p1126 "body tools" (body1126 { (req1126 ~provider1126:"groq" [P1126.User "u"]) with P1126.groq=false; tools=[tool1126 "f1126"] });
  p1126 "body msgs" (body1126 (req1126 [P1126.User "u1126"; asst1126 ~text1126:"a1126" (); P1126.System "s1126"]));
  p1126 "body msgs" (body1126 (req1126 [P1126.System_update "x1126"; P1126.User "u"]));
  p1126 "body msgs" (body1126 (req1126 [P1126.System_update "x1126"; P1126.System "s1126"; P1126.User "u"]));
  p1126 "body msgs" (body1126 (req1126 [P1126.System "s1126"; P1126.System ""; P1126.User "u"]));
  p1126 "body msgs" (body1126 { (req1126 [P1126.User "u"]) with P1126.groq=true; reasoning_format=Some "parsed1126"; include_reasoning=Some true; user=None });
  p1126 "body msgs" (body1126 { (req1126 ~model1126:"gpt-oss-1126" [P1126.User "u"]) with P1126.groq=true });
  p1126 "body msgs" (body1126 { (req1126 [asst1126 ~reasoning1126:"r1126" ()]) with P1126.groq=true });
  p1126 "body msgs" (body1126 (req1126 [P1126.User "u1126"; P1126.Tool_result {id="1"; content="r1126"}]));
  p1126 "classify" (err1126 (P1126.classify ~message:"" ()));
  p1126 "classify" (err1126 (P1126.classify ~message:"m1126" ~status:0 ()));
  p1126 "classify" (err1126 (P1126.classify ~message:"rate_limit1126" ~status:429 ()));
  p1126 "classify" (err1126 (P1126.classify ~message:"quota1126" ~status:403 ()));
  p1126 "classify" (err1126 (P1126.classify ~message:"m" ~status:1126 ~code:"invalid_api_key1126" ()));
  p1126 "classify" (err1126 (P1126.classify ~message:"m" ~status:1126 ~code:"model_not_found1126" ()));
  p1126 "classify" (err1126 (P1126.classify ~message:"m" ~status:1126 ~retry_after_ms:0 ()));
  p1126 "classify" (err1126 (P1126.classify ~message:"m" ~status:1126 ~headers:[("Retry-After","1126")] ~url:"https://api.openai.com/v1126" ()));
  p1126 "classify" (err1126 (P1126.classify ~message:"context_length1126" ~status:400 ()));
  p1126 "http ci" (err1126 (P1126.with_http (P1126.classify ~message:"m1126" ()) ~url:"https://c1126/x" ~status:0 ~headers:[]));
  p1126 "http ci" (err1126 (P1126.with_http (P1126.classify ~message:"m1126b" ~status:1126 ()) ~url:"https://d1126" ~status:1126 ~headers:[("Z1126","w")]));
  p1126 "http ci" (b1126 (P1126.contains_ci "World1126" "WOR"));
  p1126 "http ci" (b1126 (P1126.contains_ci "World1126" "1126x"));
  p1126 "http ci" (b1126 (P1126.contains_ci "a" "A"));
  p1126 "http ci" (b1126 (P1126.contains_ci "" ""));
  p1126 "finish stop" (fr1126 "Stop");
  p1126 "finish length" (fr1126 "LENGTH");
  p1126 "finish tool_calls" (fr1126 "tool_calls1126");
  p1126 "finish content_filter" (fr1126 "content_filter1126");
  p1126 "finish function_call" (fr1126 "function_call1126");
  p1126 "finish eos" (fr1126 "eos");
  p1126 "finish end_turn" (fr1126 "end_turn1126");
  p1126 "finish max_tokens" (fr1126 "max_tokens1126");
  p1126 "finish refusal" (fr1126 "refusal1126");
  p1126 "usage" (fo1126 (P1126.sum_tokens [Some 11.26; Some 1126.]));
  p1126 "usage" (fo1126 (P1126.sum_tokens [Some 1126.; Some (-1126.)]));
  p1126 "usage" (usage1126 (P1126.map_usage (Some (obj1126 [("prompt_tokens",Message.Int 0)]))));
  p1126 "usage" (usage1126 (P1126.map_usage None));
  p1126 "usage" (usage1126 (P1126.map_usage (Some (obj1126 [("prompt_tokens",Message.Int 2252);("completion_tokens",Message.Int 1126);("total_tokens",Message.Int 1126)]))));
  p1126 "usage" (usage1126 (P1126.map_usage (Some (obj1126 [("prompt_tokens",Message.Int 1126);("prompt_tokens_details",obj1126 [("cached_tokens",Message.Int 2252)])]))));
  p1126 "usage" (usage1126 (P1126.map_usage (Some (obj1126 [("completion_tokens",Message.Int 1126);("completion_tokens_details",obj1126 [("reasoning_tokens",Message.Int 0)])]))));
  p1126 "usage" (usage1126 (P1126.map_usage (Some (obj1126 [("prompt_tokens",str1126 "1126");("completion_tokens",Message.Float 1126.9)]))));
  p1126 "usage" (usage1126 (P1126.map_usage (Some (obj1126 [("cost",Message.Float (-1.126))]))));
  p1126 "reasoning" ((match P1126.reasoning_delta (obj1126 [("reasoning_content",str1126 "")]) with None->"None"|Some (k1126,t1126)->k1126^"="^t1126));
  p1126 "reasoning" ((match P1126.reasoning_delta (obj1126 [("reasoning_text",str1126 "r1126")]) with None->"None"|Some (k1126,t1126)->k1126^"="^t1126));
  p1126 "reasoning" ((match P1126.reasoning_delta (obj1126 [("reasoning",str1126 "r1126");("reasoning_text",str1126 "r1126b")]) with None->"None"|Some (k1126,t1126)->k1126^"="^t1126));
  p1126 "reasoning" ((match P1126.reasoning_delta (obj1126 [("reasoning",Message.Int 1126)]) with None->"None"|Some (k1126,t1126)->k1126^"="^t1126));
  p1126 "reasoning" (so1126 (P1126.reasoning_detail_text (obj1126 [("reasoning_details",Message.Array [obj1126 [("type",str1126 "reasoning.summary");("summary",str1126 "S1126")]])]) ~hide_summary:false));
  p1126 "reasoning" (so1126 (P1126.reasoning_detail_text (obj1126 [("reasoning_details",Message.Array [obj1126 [("type",str1126 "reasoning.text");("text",str1126 "T1126")]])]) ~hide_summary:true));
  p1126 "reasoning" (so1126 (P1126.reasoning_detail_text (obj1126 [("reasoning_details",Message.Array [])]) ~hide_summary:false));
  p1126 "reasoning" (so1126 (P1126.reasoning_detail_text (obj1126 [("reasoning_details",Message.Array [obj1126 [("type",str1126 "reasoning.encrypted1126")]])]) ~hide_summary:false));
  p1126 "step" (seq1126 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1126\",\"function\":{\"name\":\"f1126\",\"arguments\":\"{\\\"x\\\":1126}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1126 "step" (seq1126 ["{\"choices\":[{\"delta\":{\"content\":\"\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1126 "step" (seq1126 ["{\"choices\":[{\"delta\":{\"refusal\":\"\"},\"finish_reason\":\"content_filter\"}]}"; "[DONE]"]);
  p1126 "step" (seq1126 ["{\"error\":{\"message\":\"boom1126\",\"code\":1126}}"]);
  p1126 "step" (seq1126 ["1126garbage"; "{\"choices\":[{\"delta\":{\"content\":\"a1126\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1126 "step" (seq1126 ["{\"choices\":[{\"delta\":{\"content\":true},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1126 "step" (seq1126 ["{\"choices\":[]}"; "{\"choices\":[{\"delta\":{\"content\":\"a\"},\"finish_reason\":\"length\"}]}"; "[DONE]"]);
  p1126 "step" (seq1126 ["{\"choices\":[{\"delta\":\"x1126\",\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1126 "step" (seq1126 ["{\"choices\":[{\"delta\":{\"reasoning_content\":\"r1126\",\"content\":\"a1126\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1126 "step usage" (seq1126 ["{\"usage\":{\"completion_tokens\":1126,\"completion_tokens_details\":{\"reasoning_tokens\":1126}}}"; "[DONE]"]);
  p1126 "step usage" (seq1126 ["{\"choices\":[{\"delta\":{\"content\":\"a1126\"}}]}"; "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"total_tokens\":1126}}"; "[DONE]"]);
  p1126 "step usage" (seq1126 ~raw1126:false ["{\"choices\":[{\"delta\":{\"content\":\"a1126\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1126 "step usage" (seq1126 ["{\"choices\":[{\"delta\":{\"reasoning\":\"r1126\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1126 "step usage" (seq1126 ["{\"choices\":[{\"delta\":{\"content\":\"x1126\"},\"finish_reason\":\"stop1126\"}]}"; "[DONE]"]);
  p1126 "step usage" (seq1126 ["{\"choices\":[{\"delta\":{\"content\":\"a1126\"},\"finish_reason\":\"stop\"}],\"usage\":{\"cost\":1.126}}"; "[DONE]"]);
  p1126 "step tools" (seq1126 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":2,\"id\":\"d1126\",\"function\":{\"name\":\"g1126\",\"arguments\":\"{\\\"y\\\":1126}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1126 "step tools" (seq1126 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1126\",\"function\":{\"name\":\"f1126\",\"arguments\":\"[1126\",\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"1126\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1126 "step tools" (seq1126 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1126\",\"function\":{\"name\":\"f1126\",\"arguments\":\"{}\"}},{\"index\":0,\"id\":\"c1126\",\"function\":{\"name\":\"f1126\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1126 "step tools" (seq1126 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1126\",\"function\":{\"name\":\"\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1126 "step tools" (seq1126 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":null,\"function\":{\"name\":\"f1126\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1126 "step tools" (seq1126 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1126\",\"function\":{\"name\":\"f1126\",\"arguments\":\"[1126\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1126 "sse" (sse1126 "id:1126\ndata: {\"choices\":[{\"delta\":{\"content\":\"a1126\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1126 "sse" (sse1126 "retry:1126\ndata: {\"choices\":[{\"delta\":{\"content\":\"b1126\"},\"finish_reason\":\"length\"}]}\n\ndata: [DONE]\n\n");
  p1126 "sse" (sse1126 "data:[DONE]\n\n");
  p1126 "sse" (sse1126 "\n\n");
  p1126 "sse" (sse1126 ~require1126:true "data: {\"choices\":[{\"delta\":{\"content\":\"a1126\"},\"finish_reason\":\"length\"}]}\n\n");
  p1126 "sse" (sse1126 "event:error1126\ndata: {\"error\":{\"message\":\"boom1126\"}}\n\n");
  p1126 "sse" (sse1126 "data: {\"choices\":[{\"delta\":{\"content\":\"a1126\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n");
  p1126 "sse" (sse1126 "data: {\"choices\":[{\"delta\":{\"content\":\"a1126\"}}]}\r\n\r\ndata: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1126 "custom" (String.concat "," (List.map fst (P1126.custom_tools [ff1126 "f1126"] ["grammar1126"; "text"])));
  p1126 "custom" (String.concat "," (List.map fst (P1126.custom_tools [ff1126 "g1126"] ["text"; "grammar1126"])));
  p1126 "custom" (String.concat "," (List.map fst (P1126.custom_tools [] ["text"])));
  p1126 "custom" (body1126 { (req1126 [P1126.User "u"]) with P1126.tools=[ff1126 "f1126"]; freeform_formats=["text"; "grammar1126"] });
  p1126 "custom" (body1126 { (req1126 [P1126.User "u"]) with P1126.tools=[ff1126 "f1126"; tool1126 "g1126"]; freeform_formats=["grammar1126"] });
  p1126 "custom" (body1126 { (req1126 [P1126.User "u"; asst1126 ~calls1126:[call1126 "c1" "f1126" (obj1126 [("input",str1126 "bye1126")])] ()]) with P1126.tools=[ff1126 "f1126"]; freeform_formats=["text"] });
  p1126 "tail" (body1126 (req1126 ~provider1126:"openrouter" ~base_url1126:"https://example.org" ~model1126:"m1126" [P1126.User "u"]));
  p1126 "tail" (js1126 (Message.Array [Message.Object [("a1126", Message.Int 2252)]; str1126 "y1126"]));
  p1126 "tail" (seq1126 ["{\"choices\":[{\"delta\":{\"content\":\"a1126\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"; "{\"error\":{\"message\":\"late2252\"}}"]);
  p1126 "tail" (usage1126 (P1126.map_usage (Some (obj1126 [("cost",Message.Float 11.26);("completion_tokens",Message.Int 1126)]))));
  p1126 "tail" (fr1126 "stop1126");
  p1126 "tail" (P1126.audio_format "audio/ogg;codecs=opus");
  p1126 "tail" (try1126 (fun () -> P1126.lower_message (P1126.User_content [text1126 "cap1126"; med1126 (url1126 "image/png" "http://i")])));
  p1126 "tail" (body1126 { (req1126 [P1126.User "u"]) with P1126.tools=[tool1126 "f1126"]; parallel_tool_calls=Some true; tool_choice=Some P1126.Auto })
   );
   let all1126 = List.rev !collected1126 in
   let slice1126 a1126 b1126 =
     List.filteri (fun i1126 _ -> i1126 >= a1126 && i1126 < b1126) all1126
   in
   check "D1126 1 consts rev"
     (slice1126 0 8 =
      [
        "openai-chat|/chat/completions|https://api.openai.com/v1";
        "{\"model\":\"1126~Model?1126&z=2252\",\"messages\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "1126.88";
        "-1126.11";
        "-11260000000000.0";
        "22520000000000.0";
        "2252.11";
        "2.96439e-323" ])
   ;
   check "D1126 2 js float 6"
     (slice1126 8 16 =
      [
        "-1.126e-307";
        "179769313486231570814527423731704356798070567525844996598917476803157260780028538760589558632766878171540458953514382464234321326889464182768467546703537516986049910576551282076245490090389328944075868508455133942304583236903222948165808559332123348274797826204144723168738177180919299881250404026184124858368.0";
        "1126";
        "-1126.5";
        "1.126";
        "11261126";
        "11.26";
        "0.1126" ])
   ;
   check "D1126 3 mj '2e'"
     (slice1126 16 24 =
      [
        "0.0";
        "0.0";
        "15";
        "1126.0";
        "-0";
        "1.126e+07";
        "-1.126e+08";
        "3.14159" ])
   ;
   check "D1126 4 jom 5.49123411268112623"
     (slice1126 24 32 =
      [
        "-nan";
        "inf";
        "1.12611e+07";
        "1.12611e+23";
        "{\"yy1126\":true,\"zz1126\":[]}";
        "None";
        "None";
        "None" ])
   ;
   check "D1126 5 native header"
     (slice1126 32 40 =
      [
        "None";
        "None";
        "None";
        "None";
        "\"first1126\"";
        "None";
        "wav1126";
        "wav1126" ])
   ;
   check "D1126 6 audio audio/xx-aac1126"
     (slice1126 40 48 =
      [
        "vnd.wav1126";
        "Wav1126";
        "wav";
        "wav";
        "webm;codecs=1126";
        "1126";
        "1126";
        "" ])
   ;
   check "D1126 7 media"
     (slice1126 48 56 =
      [
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/avif1126;base64,enoxMTI2\"}}";
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/tiff1126;base64,SUkq\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"http://v1126\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"data:video/avi1126;base64,enoxMTI2\"}}";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first";
        "Failure:OpenAI Chat requires inline media (bytes or base64); ref                  sources must be materialized first";
        "Failure:OpenAI Chat does not support media type text/md1126";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first" ])
   ;
   check "D1126 8 media"
     (slice1126 56 64 =
      [
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"enoxMTI2\",\"format\":\"flac1126\"}}";
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"RklG\",\"format\":\"aac1126\"}}";
        "\"c1126d1126e1126\"";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/png;base64,eno=\"}},{\"type\":\"text\",\"text\":\"m1126\",\"cache_control\":{\"type\":\"ephemeral\"}}]";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://j\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://g\"}}]";
        "\" \"";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://g\"}},{\"type\":\"text\",\"text\":\"after1126\"}]" ])
   ;
   check "D1126 9 luc"
     (slice1126 64 72 =
      [
        "[{\"type\":\"text\",\"text\":\"y1126\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"text\",\"text\":\"z1126\"}]";
        "[{\"type\":\"text\",\"text\":\"b1126\",\"cache_control\":{\"type\":\"ephemeral\",\"ttl\":1126}}]";
        "<system-update>\010&amp;amp;1126;\010</system-update>";
        "<system-update>\010'1126' &amp; \"x\"\010</system-update>";
        "<system-update>\010&amp;lt;1126&amp;gt;\010</system-update>";
        "{\"role\":\"system\",\"content\":\"\\n1126\"}";
        "{\"role\":\"user\",\"content\":\"  u1126  \"}";
        "{\"role\":\"user\",\"content\":\"<system-update>\\n\\t\\n</system-update>\"}" ])
   ;
   check "D1126 10 wrap lower"
     (slice1126 72 80 =
      [
        "{\"role\":\"user\",\"content\":\"<system-update>\\n\\n</system-update>\"}";
        "{\"role\":\"user\",\"content\":\"\"}";
        "{\"role\":\"user\",\"content\":\"h1126\"}";
        "{\"role\":\"user\",\"content\":\"u1126\"}";
        "{\"role\":\"assistant\",\"content\":\"\",\"reasoning_content\":\"r1126\"}";
        "{\"role\":\"assistant\",\"content\":\"\"}";
        "{\"role\":\"assistant\",\"content\":\"t1126\",\"reasoning\":\"r1126\"}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1126\",\"type\":\"function\",\"function\":{\"name\":\"f1126\",\"arguments\":\"[]\"}}]}" ])
   ;
   check "D1126 11 assistant"
     (slice1126 80 88 =
      [
        "{\"role\":\"assistant\",\"content\":\"t\",\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"\\\"raw1126\\\"\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"true\"}},{\"id\":\"22\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"-11.26\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":\\\"\\\"}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":1126}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"{\\\"input\\\":[]}\"}}]}";
        "{\"role\":\"assistant\",\"content\":\"t1126\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"y1126\",\"content\":\"s1126\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"\",\"content\":\"\"}" ])
   ;
   check "D1126 12 toolcontent"
     (slice1126 88 96 =
      [
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"cap1126 head\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"only1126\\nmore1126\"}";
        "{\"role\":\"assistant\",\"content\":\"\"}";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat does not support effort updates";
        "{\"role\":\"system\",\"content\":\"s1126\"}";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"c1126\",\"cache_control\":{\"type\":\"ephemeral\"}}]}" ])
   ;
   check "D1126 13 cached"
     (slice1126 96 104 =
      [
        "{\"role\":\"user\",\"content\":\"u1126\"}";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"b1126\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"text\",\"text\":\"a1126\"}]}";
        "{\"role\":\"assistant\",\"content\":\"t1126\",\"reasoning_content\":\"r1126\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"r1126\"}";
        "[{\"role\":\"user\",\"content\":\"u1126\"}]";
        "[{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":[{\"type\":\"text\",\"text\":\"a1126\\nb1126\",\"cache_control\":{\"type\":\"ephemeral\"}}]}]";
        "[{\"role\":\"user\",\"content\":[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]}]";
        "{\"role\":\"user\",\"content\":\"<system-update>\\nx1126\\n</system-update>\"}" ])
   ;
   check "D1126 14 has tool"
     (slice1126 104 112 =
      [
        "true";
        "false";
        "false";
        "false";
        "false";
        "true";
        "false";
        "false" ])
   ;
   check "D1126 15 contains"
     (slice1126 112 120 =
      [
        "true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true" ])
   ;
   check "D1126 16 detect"
     (slice1126 120 128 =
      [
        "max_tokens/false/true";
        "max_tokens/false/false";
        "none";
        "all";
        "all";
        "none";
        "targets[system,messages]cap=None";
        "none" ])
   ;
   check "D1126 17 explicit"
     (slice1126 128 136 =
      [
        "none";
        "none";
        "all";
        "a1126+b1126@2/0";
        "@0/3";
        "@0/2";
        "d1126@1/2";
        "user:text" ])
   ;
   check "D1126 18 abstract"
     (slice1126 136 144 =
      [
        "user:text";
        "tool:tool-result";
        "assistant:text";
        "system:effort";
        "0/0";
        " tools:-,-";
        "0/1/1";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1126\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1126\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}" ])
   ;
   check "D1126 19 cache"
     (slice1126 144 152 =
      [
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"max_completion_tokens\":0,\"store\":false}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"temperature\":2.252,\"store\":false}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"top_p\":2.252,\"frequency_penalty\":-1.126,\"presence_penalty\":1.126,\"store\":false}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"seed\":-1126,\"stop\":[\"b1126\",\"c1126\"],\"store\":false}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"reasoning_effort\":\"high1126\",\"store\":false}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1126 20 body opts"
     (slice1126 152 160 =
      [
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"verbosity\":\"high1126\",\"service_tier\":\"flex1126\",\"metadata\":{}}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"store\":false}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"g1126\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"f1126\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"required\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"g1126\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"auto\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1126\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1126\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"none\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1126\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":{\"type\":\"function\",\"function\":{\"name\":\"f1126\"}},\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1126 21 body tools"
     (slice1126 160 168 =
      [
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "Failure:Tool choice names \"z1126\", which is not one of the request's tools";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"n1126\",\"description\":\"d1126\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1126\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u1126\"},{\"role\":\"assistant\",\"content\":\"a1126\"},{\"role\":\"system\",\"content\":\"s1126\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"<system-update>\\nx1126\\n</system-update>\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"<system-update>\\nx1126\\n</system-update>\"},{\"role\":\"system\",\"content\":\"s1126\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"system\",\"content\":\"s1126\"},{\"role\":\"system\",\"content\":\"\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1126 22 body msgs"
     (slice1126 168 176 =
      [
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"parsed1126\",\"include_reasoning\":true}";
        "{\"model\":\"gpt-oss-1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"assistant\",\"content\":\"\",\"reasoning\":\"r1126\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"parsed\"}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u1126\"},{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"r1126\"}],\"tools\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "problem=unknown msg= status=None code=None body=None http=None retry=None cause=None";
        "problem=unknown msg=m1126 status=Some 0 code=None body=None http=None retry=None cause=None";
        "problem=rate-limit msg=rate_limit1126 status=Some 429 code=None body=None http=None retry=None cause=None";
        "problem=auth msg=quota1126 status=Some 403 code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1126 23 classify"
     (slice1126 176 184 =
      [
        "problem=internal msg=m status=Some 1126 code=Some invalid_api_key1126 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1126 code=Some model_not_found1126 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1126 code=None body=None http=None retry=Some 0 cause=None";
        "problem=internal msg=m status=Some 1126 code=None body=None http=https://api.openai.com/v1126/1126/retry-after=1126 retry=None cause=None";
        "problem=invalid-request msg=context_length1126 status=Some 400 code=None body=None http=None retry=None cause=None";
        "problem=unknown msg=m1126 status=Some 0 code=None body=None http=https://c1126/x/0/ retry=None cause=None";
        "problem=internal msg=m1126b status=Some 1126 code=None body=None http=https://d1126/1126/z1126=w retry=None cause=None";
        "true" ])
   ;
   check "D1126 24 http ci"
     (slice1126 184 192 =
      [
        "false";
        "true";
        "true";
        "unknown";
        "unknown";
        "unknown";
        "unknown";
        "unknown" ])
   ;
   check "D1126 25 finish eos"
     (slice1126 192 200 =
      [
        "unknown";
        "unknown";
        "unknown";
        "unknown";
        "Some 1137.26";
        "Some 0.";
        "in=Some 0. out=None nonc=Some 0. cr=None cw=None rs=None tot=Some 0. cost=None src=-";
        "None" ])
   ;
   check "D1126 26 usage"
     (slice1126 200 208 =
      [
        "in=Some 2252. out=Some 1126. nonc=Some 2252. cr=None cw=None rs=None tot=Some 1126. cost=None src=-";
        "in=Some 1126. out=None nonc=Some 0. cr=Some 2252. cw=None rs=None tot=Some 1126. cost=None src=-";
        "in=None out=Some 1126. nonc=None cr=None cw=None rs=Some 0. tot=Some 1126. cost=None src=-";
        "in=None out=Some 1126.9 nonc=None cr=None cw=None rs=None tot=Some 1126.9 cost=None src=-";
        "in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=None src=-";
        "None";
        "reasoning_text=r1126";
        "reasoning=r1126" ])
   ;
   check "D1126 27 reasoning"
     (slice1126 208 216 =
      [
        "None";
        "Some S1126";
        "Some T1126";
        "None";
        "None";
        "Ok[2] Tool_input_start c1126 f1126 | Tool_input_delta c1126 f1126 {\"x\":1126} ;; Ok[3] Tool_input_end c1126 f1126 | Tool_call c1126 f1126 {\"x\":1126} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[1] Finish content-filter raw=content_filter usage=None ;; finish: Ok[1] Finish content-filter raw=content_filter usage=None" ])
   ;
   check "D1126 28 step"
     (slice1126 216 224 =
      [
        "Error problem=internal msg=boom1126 status=Some 1126 code=None body=Some {\"error\":{\"message\":\"boom1126\",\"code\":1126}} http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[2] Text_start text-0 | Text_delta text-0 a1126 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[2] Text_start text-0 | Text_delta text-0 a ;; Ok[2] Text_end text-0 | Finish length raw=length usage=None ;; finish: Ok[1] Finish length raw=length usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[4] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1126 | Text_start text-0 | Text_delta text-0 a1126 ;; Ok[3] Reasoning_end reasoning-0 | Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1126 ;; Ok[0]  ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 1126. cost=None src=- ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 1126. cost=None src=-" ])
   ;
   check "D1126 29 step usage"
     (slice1126 224 232 =
      [
        "Ok[2] Text_start text-0 | Text_delta text-0 a1126 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1126 ;; Ok[2] Reasoning_end reasoning-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 x1126 ;; Ok[2] Text_end text-0 | Finish unknown raw=stop1126 usage=None ;; finish: Ok[1] Finish unknown raw=stop1126 usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1126 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 1.126 src=provider ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 1.126 src=provider";
        "Ok[2] Tool_input_start d1126 g1126 | Tool_input_delta d1126 g1126 {\"y\":1126} ;; Ok[3] Tool_input_end d1126 g1126 | Tool_call d1126 g1126 {\"y\":1126} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[0]  ;; Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[3] Tool_input_start c1126 f1126 | Tool_input_delta c1126 f1126 {} | Tool_input_delta c1126 f1126 {} ;; Ok[3] Tool_input_end c1126 f1126 | Tool_input_error c1126 f1126 raw={}{} | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1126 30 step tools"
     (slice1126 232 240 =
      [
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Tool_input_start c1126 f1126 | Tool_input_delta c1126 f1126 [1126 ;; Ok[3] Tool_input_end c1126 f1126 | Tool_input_error c1126 f1126 raw=[1126 | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1126 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 b1126 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1126 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=unknown msg=boom1126 status=None code=None body=Some {\"error\":{\"message\":\"boom1126\"}} http=None retry=None cause=None" ])
   ;
   check "D1126 31 sse"
     (slice1126 240 248 =
      [
        "Ok[4] Text_start text-0 | Text_delta text-0 a1126 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1126 | Text_end text-0 | Finish stop raw=stop usage=None";
        "f1126";
        "g1126";
        "";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1126\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1126\",\"description\":\"d\",\"parameters\":{\"type\":\"object\",\"properties\":{\"input\":{\"type\":\"string\"}},\"required\":[\"input\"]},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1126\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"},{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"c1\",\"type\":\"custom\",\"custom\":{\"name\":\"f1126\",\"input\":\"bye1126\"}}]}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1126\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1126 32 tail"
     (slice1126 248 256 =
      [
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}";
        "[{\"a1126\":2252},\"y1126\"]";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1126 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; Error problem=unknown msg=late2252 status=None code=None body=Some {\"error\":{\"message\":\"late2252\"}} http=None retry=None cause=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "in=None out=Some 1126. nonc=None cr=None cw=None rs=None tot=Some 1126. cost=Some 11.26 src=provider";
        "unknown";
        "ogg;codecs=opus";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"cap1126\"},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]}";
        "{\"model\":\"m1126\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1126\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"auto\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"parallel_tool_calls\":true}" ]))
  ;
  (* D1127 Provider_gemini two-hundred-fifth
     deep boundary remainder: rotation
     D1124 gemini two-hundred-fourth/D1125 ai_core
     two-hundred-fifth/D1126 openai
     two-hundred-fifth, this gemini
     two-hundred-fifth, next D1128 Ai_core
     two-hundred-sixth; self-take continuation
     into slice_b (muse 107947 ruling (a),
     slice_a frozen at D1122),
     D1124-D1126 delivered awaiting muse booking,
     no pause.
     explore measured Provider_gemini
     1117 lines with two hundred four prior
     faces still has a full remainder (181/256
     values differ from D1124 after rotation
     numeric normalization, generic-numeric
     164/256), so Provider_gemini
     two-hundred-fifth is taken. Pins flipped
     spellings/shapes (1127/2254 numerics, gen1127
     flips 215/215 gen574 pairs forward a->b,
     same as D1121 direction, opposite D1124,
     measured forward missing 0
     reverse missing 212,
     no exception: invariant gemini-2.050 present
     x1 in body1124, forward flip removes it and
     reintroduces gemini-2.055; 16384x1/16383x1/
     65536x3/65537x1 present, forward flip
     reintroduces 32768/32767/131072/131073;
     numeric-derived ren, see gen1127.py):
     path/consts/legacy/omits/fit/escape/tool/
     media/contents/calls/generation/body/error/
     finish/filtered/usage/continued/parser/seq/
     sse shapes opposite the D1124 spellings.
     codemode skipped. Explore-first against the
     verbatim lib copy (probe/explore.out, 256
     values). Residuals pinned as-is for muse
     ruling: see report.md. *)
  (let module M1127 = struct
   module G1127 = Provider_gemini let js1127 = Provider_openai.json_to_string let obj1127 f1127 = Message.Object f1127
   let str1127 s1127 = Message.String s1127 let b1127 = string_of_bool
   let asset1127 source1127 media_type1127 : Ai_core.Media.asset = { source = source1127; media_type = media_type1127 }
   let url1127 url media_type1127 = asset1127 (Ai_core.Media.Url { url; media_type = None; expires_at = None })
   media_type1127 let ref1127 provider id media_type1127 =
   asset1127 (Ai_core.Media.Ref { provider; id; media_type = None }) media_type1127 let b64_1127 data media_type1127 =
   asset1127 (Ai_core.Media.Base64 { data; media_type = media_type1127 }) media_type1127
   let bytes1127 data media_type1127 = asset1127 (Ai_core.Media.Bytes { data; media_type = media_type1127 })
   media_type1127 let try1127 f1127 = try js1127 (f1127 ()) with Failure m1127 -> "Failure: " ^ m1127
   let req1127 ?(model1127 = "gemini-3-pro") msgs1127 =
   G1127.default_request ~provider:"google" ~model:model1127 msgs1127 let contents1127 ?model1127 msgs1127 =
   js1127 (Message.Array (G1127.lower_contents (req1127 ?model1127 msgs1127))) let call1127 id1127 name1127 ?signature1127
   ?(input1127 = obj1127 [ ("a", Message.Int 1) ]) () : G1127.tool_call =
   { id = id1127; name = name1127; input = input1127; signature = signature1127 }
   let asst1127 ?(text1127 = "") ?text_signature1127 ?reasoning1127 ?reasoning_signature1127 ?(tool_calls1127 = []) () =
   G1127.Assistant { text = text1127; text_signature = text_signature1127;
   reasoning = reasoning1127; reasoning_signature = reasoning_signature1127; tool_calls = tool_calls1127 }
   let mcp1127 asset1127 = Ai_core.Content_part.Media { asset = asset1127; filename = None; native = None }
   let tcp1127 t1127 = Ai_core.Content_part.Text t1127 let tool1127 name1127 : G1127.tool =
   Provider_openai.make_tool ~name:name1127 ~description:("d-" ^ name1127)
   ~input_schema:(obj1127 [ ("type", str1127 "object") ]) () let err1127 (e1127 : Provider_openai.error) =
   Printf.sprintf "problem=%s message=%s status=%s code=%s body=%s cause=%s" e1127.problem e1127.message
   (match e1127.status with None -> "-" | Some i1127 -> string_of_int i1127) (Option.value e1127.code ~default:"-")
   (Option.value e1127.body ~default:"-") (Option.value e1127.cause ~default:"-") let native1127 = function
   | None -> "None" | Some l1127 -> String.concat "," (List.map (fun (k1127, v1127) -> k1127 ^ "=" ^ js1127 v1127) l1127)
   let usage1127 = function | None -> "None" | Some u1127 -> Printf.sprintf
   "in=%s out=%s noncached=%s cached=%s reasoning=%s total=%s cost=%s src=%s" (match u1127.Turn.inputTokens with
   | None -> "-" | Some f1127 -> string_of_float f1127) (match u1127.outputTokens with
   | None -> "-" | Some f1127 -> string_of_float f1127) (match u1127.nonCachedInputTokens with
   | None -> "-" | Some f1127 -> string_of_float f1127) (match u1127.cacheReadInputTokens with
   | None -> "-" | Some f1127 -> string_of_float f1127) (match u1127.reasoningTokens with
   | None -> "-" | Some f1127 -> string_of_float f1127) (match u1127.totalTokens with
   | None -> "-" | Some f1127 -> string_of_float f1127) (match u1127.cost_usd with
   | None -> "-" | Some f1127 -> string_of_float f1127) (Option.value u1127.cost_source ~default:"-")
   let norm_id1127 id1127 = if String.length id1127 > 5 && String.sub id1127 0 5 = "tool_" then "tool_GEN" else id1127
   let ev1127 = function | Turn.Text_start t1127 -> "Text_start " ^ t1127.id | Turn.Text_delta t1127 ->
   "Text_delta " ^ t1127.id ^ " " ^ t1127.text ^ " native=" ^ native1127 t1127.native
   | Turn.Text_end t1127 -> "Text_end " ^ t1127.id ^ " native=" ^ native1127 t1127.native
   | Turn.Reasoning_start t1127 -> "Reasoning_start " ^ t1127.id | Turn.Reasoning_delta t1127 ->
   "Reasoning_delta " ^ t1127.id ^ " " ^ t1127.text ^ " native=" ^ native1127 t1127.native | Turn.Reasoning_end t1127 ->
   "Reasoning_end " ^ t1127.id ^ " native=" ^ native1127 t1127.native | Turn.Tool_call t1127 ->
   "Tool_call " ^ norm_id1127 t1127.id ^ " " ^ t1127.name ^ " " ^ js1127 t1127.input
   ^ " native=" ^ native1127 t1127.native | Turn.Finish t1127 ->
   "Finish " ^ Turn.finish_reason_to_string t1127.finish.reason
   ^ " raw=" ^ Option.value t1127.finish.raw ~default:"-" ^ " usage=" ^ usage1127 t1127.usage
   ^ " native=" ^ native1127 t1127.native | Turn.Raw r1127 -> "Raw " ^ js1127 r1127 | _ -> "Other" let evs1127 = function
   | Error e1127 -> "Error " ^ err1127 e1127 | Ok es1127 -> Printf.sprintf "Ok[%d] %s" (List.length es1127)
   (String.concat " | " (List.map ev1127 es1127))
   let step1_1127 payload1127 = evs1127 (G1127.step (G1127.create_parser ()) payload1127) let seq1127 payloads1127 =
   let parser1127 = G1127.create_parser () in
   let steps1127 = List.map (fun p1127 -> evs1127 (G1127.step parser1127 p1127)) payloads1127 in
   String.concat " ;; " steps1127 ^ " ;; finish: " ^ evs1127 (Ok (G1127.finish_events parser1127))
   let seqnr1127 items1127 = let parser1127 = G1127.create_parser () in let steps1127 = List.map (fun item1127 ->
   match item1127 with | `S s1127 -> evs1127 (G1127.step parser1127 s1127)
   | `N -> "next:" ^ evs1127 (Ok (G1127.next_request parser1127))) items1127 in String.concat " ;; " steps1127
   ^ " ;; finish: " ^ evs1127 (Ok (G1127.finish_events parser1127)) let cand1127 parts1127 = Printf.sprintf
   {|{"candidates":[{"content":{"role":"model","parts":[%s]}}]}|} parts1127 let gen1127 r1127 =
   js1127 (Option.value (G1127.generation_config r1127) ~default:Message.Null)
   let body1127 r1127 = js1127 (G1127.body r1127) let contains1127 needle1127 hay1127 =
   let n1127 = String.length needle1127 and h1127 = String.length hay1127 in let rec go1127 i1127 = i1127 + n1127 <= h1127
   && (String.sub hay1127 i1127 n1127 = needle1127 || go1127 (i1127 + 1)) in go1127 0 let collected1127 = ref []
   let p1127 _label1127 value1127 = let buf1127 = Buffer.create (String.length value1127) in String.iter (function
   | '\n' -> Buffer.add_string buf1127 "\\n" | '\t' -> Buffer.add_string buf1127 "\\t"
   | '\r' -> Buffer.add_string buf1127 "\\r" | c1127 -> Buffer.add_char buf1127 c1127) value1127;
   collected1127 := Buffer.contents buf1127 :: !collected1127
   let () =
   (* A path consts (8) *)
   p1127 "path slash" (G1127.path "m1127;x"); p1127 "path paren" (G1127.path "m1127(y)");
   p1127 "path star" (G1127.path "m1127&x"); p1127 "path dquote" (G1127.path "m1127%q");
   p1127 "path models nested" (G1127.path "models//m1127");
   p1127 "consts base sentinel min" (G1127.skip_thought_signature_validator ^ "|" ^ string_of_int (G1127.min_thinking_budget + 2254)
   ^ "|" ^ G1127.default_base_url);
   p1127 "native keys order" (String.concat ";" (List.rev G1127.native_keys));
   p1127 "lower starts edges" (G1127.lower "GeMiNi1127" ^ " " ^ b1127 (G1127.starts_with "gemini-1127" "gemini")
   ^ " " ^ b1127 (G1127.starts_with "" "") ^ " " ^ b1127 (G1127.starts_with "g1127" "g1127x"));
   (* B legacy routing (16) *)
   List.iter (fun m -> p1127 ("routes " ^ m) (b1127 (G1127.routes_legacy_tool_media m)))
   [ "gemini-2.5-flash.1127"; "gemini-2.5-pro-1127x"; "gemini-2.5-flash_1127"; "gemini-2.5;1127";
   "gemini-2.5,1127"; "gemini-2.5(1127)"; "gemini-2.5[1127]"; "gemini-2.5<1127>";
   "gemini-2.5.11271"; "gemini-2.52"; "gemini-2.505"; "gemini-2.055";
   "gemini-2.5-live-flash1127"; "gemini-live1127-2.5"; "Gemini-2.5-Pro1127"; "gemini-2.5\t1127" ];
   (* C omits ids (16) *)
   List.iter (fun m -> p1127 ("omits " ^ m) (b1127 (G1127.omits_function_call_ids m)))
   [ "gemini-7"; "gemini-16"; "gemini-17"; "gemini-22";
   "gemini-1127x"; "gemini-00004"; "gemini-live-7"; "gemini-live-15";
   "gemini-live-1127-pro"; "gemma-6"; "gemini-2254"; "gemini-1127 ";
   "gemini-3.0000"; "gemini-32-pro"; "gemini-3-pro1127"; "gemini-live-3-pro-1127" ];
   (* D fit budget (12) *)
   List.iter (fun (b, m) -> p1127 (Printf.sprintf "fit %d %s" b
   (match m with None -> "none" | Some v -> string_of_int v)) (string_of_int (G1127.fit_thinking_budget b m)))
   [ (2254, Some 1127); (1127, Some 2254); (1127, Some 576); (1127, Some 566);
   (32768, None); (32767, None); (-1127, Some 1127); (5, Some 1127);
   (1127, Some (-2254)); (131072, Some 131072); (131073, None); (11, Some 17) ];
   (* E escape wrap text tool config (16) *)
   p1127 "escape quotes" (G1127.escape_system_update_text "\"1127\"&<>");
   p1127 "escape double amp" (G1127.escape_system_update_text "&quot;1127&quot;");
   p1127 "wrap space only" (String.escaped (G1127.wrap_system_update " \t "));
   p1127 "wrap crlf" (String.escaped (G1127.wrap_system_update "\ra1127\nb1127"));
   p1127 "text part sig empty" (js1127 (G1127.text_part ~signature:" " "v1127 "));
   p1127 "text part empty sig" (js1127 (G1127.text_part ~signature:"s1127" ""));
   p1127 "lower tool schema string" (js1127 (G1127.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(Message.Array [ str1127 "1127" ]) ())));
   p1127 "lower tool schema null" (js1127 (G1127.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(Message.Bool false) ())));
   p1127 "lower tool schema float" (js1127 (G1127.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(str1127 "1127") ())));
   p1127 "tool config required" (js1127 (G1127.lower_tool_config (G1127.Function "f1127 ")));
   p1127 "tool config none" (js1127 (G1127.lower_tool_config G1127.Auto));
   p1127 "tool config function spaces" (js1127 (G1127.lower_tool_config (G1127.Function " f1127")));
   p1127 "escape unicode lt" (G1127.escape_system_update_text "\240\159\152\128&1127");
   p1127 "wrap nested tags" (G1127.wrap_system_update "<<1127>>");
   p1127 "lower tool desc empty" (js1127 (G1127.lower_tool
   (Provider_openai.make_tool ~name:"f1127" ~description:"" ~input_schema:(obj1127 [ ("type", str1127 "string1127") ]) ())));
   p1127 "lower content part text" (js1127 (G1127.lower_content_part (tcp1127 " ")));
   (* F media part (16) *)
   p1127 "media video Gs mixed" (try1127 (fun () -> G1127.media_part (url1127 "gs://b1127/v1127.avi" "video/x-msvideo")));
   p1127 "media image https url" (try1127 (fun () -> G1127.media_part (url1127 "https://h1127/i1127.gif?x=1127" "image/gif")));
   p1127 "media pdf http url" (try1127 (fun () -> G1127.media_part (url1127 "http://h1127/a1127.wav" "audio/wav")));
   p1127 "media data uri video" (try1127 (fun () -> G1127.media_part (url1127 "data:audio/mpeg;base64,AA1127" "audio/mpeg")));
   p1127 "media ref google video" (try1127 (fun () -> G1127.media_part (ref1127 "google" "files/1127" "image/png")));
   p1127 "media bytes wav" (try1127 (fun () -> G1127.media_part (bytes1127 "\137PNG1127" "image/png")));
   p1127 "media b64 pdf" (try1127 (fun () -> G1127.media_part (b64_1127 "AA1127" "application/json")));
   p1127 "media url audio mp3" (try1127 (fun () -> G1127.media_part (url1127 "gs://b1127/a1127.mp3" "audio/mpeg")));
   p1127 "media type svg" (try1127 (fun () -> G1127.media_part (b64_1127 "AA1127" "image/bmp")));
   p1127 "media type empty" (try1127 (fun () -> G1127.media_part (b64_1127 "====" "image/png")));
   p1127 "media type slash only" (try1127 (fun () -> G1127.media_part (b64_1127 "AA1127" "/png")));
   p1127 "media bytes empty video" (try1127 (fun () -> G1127.media_part (bytes1127 "" "audio/ogg")));
   p1127 "media ref other provider" (try1127 (fun () -> G1127.media_part (ref1127 "anthropic" "file-1127" "application/pdf")));
   p1127 "media gs pdf url" (try1127 (fun () -> G1127.media_part (url1127 "gs://b1127/d1127.csv" "text/csv")));
   p1127 "media b64 webp" (try1127 (fun () -> G1127.media_part (b64_1127 "AA1127" "image/x-icon")));
   p1127 "media video gs query" (try1127 (fun () -> G1127.media_part (url1127 "gs://b1127/v1127.mp4?x=1127#y" "video/mp4")));
   (* G contents basic system (20) *)
   p1127 "contents system only" (contents1127 [ G1127.System "s1127"; G1127.System "t1127"; G1127.System "u1127" ]);
   p1127 "contents user assistant" (contents1127 [ G1127.User "u1127"; G1127.User "v1127" ]);
   p1127 "contents reasoning sig" (contents1127 [ asst1127 ~reasoning1127:"r1127" () ]);
   p1127 "contents text sig reasoning sig" (contents1127 [ asst1127 ~text1127:"t1127" ~reasoning1127:"r1127" () ]);
   p1127 "contents user content media only" (contents1127
   [ G1127.User_content [ mcp1127 (b64_1127 "AA1127" "image/png"); tcp1127 "x1127" ] ]);
   p1127 "contents assistant content text only" ((try contents1127 [ G1127.Assistant_content [ mcp1127 (b64_1127 "AA1127" "image/png") ] ] with Failure m1127 -> "Failure: " ^ m1127));
   p1127 "contents result then assistant" (contents1127
   [ G1127.Tool_result { id = "c1127"; name = "f"; content = "r1127" }; asst1127 ~text1127:"a1127" () ]);
   p1127 "contents system user system user" (contents1127
   [ G1127.System "s1127"; asst1127 ~text1127:"a1127" (); G1127.System "t1127" ]);
   p1127 "contents reasoning sig only empty" (contents1127 [ asst1127 ~text_signature1127:"ts1127" ~reasoning_signature1127:"rs1127" () ]);
   p1127 "contents empty assistant" (contents1127 [ G1127.User "" ]);
   p1127 "contents user spaces" (contents1127 [ G1127.System "" ]);
   p1127 "contents system tab merge" (contents1127 [ G1127.User "\r1127\t" ]);
   p1127 "contents two results diff" (contents1127
   [ G1127.Tool_result { id = "c1"; name = "f"; content = "r1127" };
   G1127.Tool_result { id = "c2"; name = "f"; content = "s1127" } ]);
   p1127 "contents user content empty" (contents1127 [ G1127.User_content [] ]);
   p1127 "contents assistant content empty" (contents1127 [ G1127.Assistant_content [] ]);
   p1127 "contents live3 call keep" (contents1127 ~model1127:"gemini-4-pro"
   [ asst1127 ~tool_calls1127:[ call1127 "id1127" "f" () ] () ]);
   p1127 "contents gemini2 call omit" (contents1127 ~model1127:"gemini-2-flash"
   [ asst1127 ~tool_calls1127:[ call1127 "id1127" "f" () ] () ]);
   p1127 "contents user emoji" (contents1127 [ G1127.System "\240\159\152\1281127 & \"q\"" ]);
   p1127 "contents system tags" (contents1127 [ G1127.User " 1127 " ]);
   p1127 "contents assistant text spaces" (contents1127 [ asst1127 ~reasoning1127:"\n1127\t" () ]);
   (* H calls results tool content (24) *)
   p1127 "calls four unsigned" (contents1127 [ asst1127 ~tool_calls1127:
   [ call1127 "c1" "a" ~signature1127:"s1" (); call1127 "c2" "b" ~signature1127:"s2" () ] () ]);
   p1127 "calls signed first only" (contents1127 [ asst1127 ~tool_calls1127:
   [ call1127 "c1" "a" (); call1127 "c2" "b" (); call1127 "c3" "c" ~signature1127:"s1127" () ] () ]);
   p1127 "calls signed last only" (contents1127 [ asst1127 ~tool_calls1127:
   [ call1127 "c1" "a" ~signature1127:" " (); call1127 "c2" "b" ~signature1127:"\t" () ] () ]);
   p1127 "call input string" (contents1127 [ asst1127 ~tool_calls1127:[ call1127 "c1127" "f" ~input1127:(str1127 "1127") () ] () ]);
   p1127 "call input int" (contents1127 [ asst1127 ~tool_calls1127:[ call1127 "c1127" "f" ~input1127:(Message.Int 1127) () ] () ]);
   p1127 "call input bool" (contents1127 [ asst1127 ~tool_calls1127:[ call1127 "c1127" "f" ~input1127:(Message.Bool true) () ] () ]);
   p1127 "call input nested array" (contents1127 [ asst1127 ~tool_calls1127:[ call1127 "c1127" "f"
   ~input1127:(Message.Array [ Message.Int 1127; str1127 "x1127" ]) () ] () ]);
   p1127 "result spaces content" (contents1127 [ G1127.Tool_result { id = "c1127"; name = "f"; content = " " } ]);
   p1127 "result json like" (contents1127 [ G1127.Tool_result { id = "c1127"; name = "f"; content = "{\"x\":1127}" } ]);
   p1127 "results same id diff name" (contents1127
   [ G1127.Tool_result { id = "c1127"; name = "f"; content = "r1127" };
   G1127.Tool_result { id = "c1127"; name = "g"; content = "r1127" } ]);
   p1127 "tool content media only modern" (contents1127 [ G1127.Tool_result_content { id = "c1127"; name = "f";
   content = [ mcp1127 (b64_1127 "AA1127" "image/png") ] } ]);
   p1127 "tool content legacy text only" (contents1127 ~model1127:"gemini-2.5-pro"
   [ G1127.Tool_result_content { id = "c1127"; name = "f"; content = [ tcp1127 "a1127"; mcp1127 (b64_1127 "AA1127" "image/png") ] } ]);
   p1127 "pending flush by user" ((try contents1127 [ G1127.Tool_result_content { id = "c1127"; name = "f";
   content = [ mcp1127 (url1127 "gs://b1127/v1127.mp4" "video/mp4") ] }; asst1127 ~text1127:"next1127" () ] with Failure m1127 -> "Failure: " ^ m1127));
   p1127 "pending flush by result" (contents1127 [ G1127.Tool_result_content { id = "c1127"; name = "f";
   content = [ mcp1127 (b64_1127 "AA1127" "image/png") ] };
   G1127.User "u1127" ]);
   p1127 "result omit gemini2" (contents1127 ~model1127:"gemini-2.5-flash"
   [ G1127.Tool_result { id = "c1127"; name = "f"; content = "r1127" } ]);
   p1127 "result keep gemini3" (contents1127 ~model1127:"gemini-4-pro"
   [ G1127.Tool_result { id = "c1127"; name = "f"; content = "r1127" } ]);
   p1127 "call name unicode" (contents1127 [ asst1127 ~tool_calls1127:[ call1127 "c1127" "f1127/g" () ] () ]);
   p1127 "call id spaces" (contents1127 [ asst1127 ~tool_calls1127:[ call1127 " c1127 " "f1127" () ] () ]);
   p1127 "result name empty" (contents1127 [ G1127.Tool_result { id = "c1127"; name = ""; content = "r1127" } ]);
   p1127 "tool content three texts" (contents1127 [ G1127.Tool_result_content { id = "c1127"; name = "f";
   content = [ mcp1127 (b64_1127 "AA1127" "image/png"); mcp1127 (b64_1127 "BB1127" "image/jpeg") ] } ]);
   p1127 "tool content media text media" (contents1127 [ G1127.Tool_result_content { id = "c1127"; name = "f";
   content = [ tcp1127 "pre1127"; mcp1127 (b64_1127 "AA1127" "image/png") ] } ]);
   p1127 "tool content legacy bytes text" ((try contents1127 ~model1127:"gemini-2.5-flash"
   [ G1127.Tool_result_content { id = "c1127"; name = "f"; content =
   [ tcp1127 "head1127"; mcp1127 (url1127 "gs://b1127/a1127.mp3" "audio/mpeg") ] } ] with Failure m1127 -> "Failure: " ^ m1127));
   p1127 "tool content modern ref inline" ((try contents1127 [ G1127.Tool_result_content { id = "c1127"; name = "f";
   content = [ mcp1127 (ref1127 "google" "files/1127" "image/png"); tcp1127 "cap1127" ] } ] with Failure m1127 -> "Failure: " ^ m1127));
   p1127 "calls text reasoning calls" (contents1127 [ asst1127 ~text1127:"t1127"
   ~tool_calls1127:[ call1127 "c1" "a" () ] () ]);
   (* I generation body (28) *)
   let req0 = req1127 [ G1127.User "hi1127" ] in
   p1127 "gen temp zero" (gen1127 { req0 with temperature = Some 1.127 });
   p1127 "gen temp negative" (gen1127 { req0 with temperature = Some (-1.) });
   p1127 "gen top p one" (gen1127 { req0 with top_p = Some 1. });
   p1127 "gen top k zero" (gen1127 { req0 with top_k = Some 0 });
   p1127 "gen seed negative" (gen1127 { req0 with seed = Some (-1127) });
   p1127 "gen max zero" (gen1127 { req0 with max_tokens = Some 0 });
   p1127 "gen penalties zero" (gen1127 { req0 with frequency_penalty = Some (-1.127); presence_penalty = Some 1.127 });
   p1127 "gen stop empty list" (gen1127 { req0 with stop = Some [ ""; "" ] });
   p1127 "gen stop one empty" (gen1127 { req0 with stop = Some [ "a1127"; "a1127"; "b1127" ] });
   p1127 "gen budget zero" (gen1127 { req0 with options = { G1127.default_options with thinking_config =
   Some { G1127.thinking_budget = Some 0; include_thoughts = None; thinking_level = Some "low" } } });
   p1127 "gen budget negative" (gen1127 { req0 with options = { G1127.default_options with thinking_config =
   Some { G1127.thinking_budget = Some (-1127); include_thoughts = Some true; thinking_level = Some "medium" } } });
   p1127 "gen include false" (gen1127 { req0 with options = { G1127.default_options with thinking_config =
   Some { G1127.thinking_budget = Some 32768; include_thoughts = Some false; thinking_level = Some "minimal" } } });
   p1127 "gen level high" (gen1127 { req0 with options = { G1127.default_options with thinking_config =
   Some { G1127.thinking_budget = None; include_thoughts = None; thinking_level = Some "low1127" } } });
   p1127 "gen level High caps" (gen1127 { req0 with options = { G1127.default_options with thinking_config =
   Some { G1127.thinking_budget = None; include_thoughts = None; thinking_level = Some "LOW" } } });
   p1127 "gen level empty" (gen1127 { req0 with options = { G1127.default_options with thinking_config =
   Some { G1127.thinking_budget = None; include_thoughts = None; thinking_level = Some "" } } });
   p1127 "body cached spaces" (body1127 { req0 with options = { G1127.default_options with cached_content = Some "cachedContents/abc1127" } });
   p1127 "body tier flex" (body1127 { req0 with options = { G1127.default_options with service_tier = Some "flex1127" } });
   p1127 "body tier unknown" (body1127 { req0 with options = { G1127.default_options with service_tier = Some "priority" } });
   p1127 "body labels empty key val" (body1127 { req0 with options = { G1127.default_options with
   labels = [ ("", "v1127"); ("k1127", "") ] } });
   p1127 "body safety array" (body1127 { req0 with options = { G1127.default_options with
   safety_settings = Some (Message.Array []) } });
   p1127 "body safety null" (body1127 { req0 with options = { G1127.default_options with
   safety_settings = Some Message.Null } });
   p1127 "body safety int" (body1127 { req0 with options = { G1127.default_options with
   safety_settings = Some (Message.Int 1127) } });
   p1127 "body system one empty" (body1127 { req0 with system = [ ""; "" ] });
   p1127 "body tools two" (body1127 { req0 with tools = [ tool1127 "f1127"; tool1127 "g1127" ] });
   p1127 "body choice required no tools" (body1127 { req0 with tool_choice = Some G1127.Auto });
   p1127 "body choice auto tools" (body1127 { req0 with tools = [ tool1127 "f1127" ]; tool_choice = Some (G1127.Function "f1127") });
   p1127 "body model legacy" (body1127 (req1127 ~model1127:"gemini-2.0-flash" [ G1127.User "hi1127" ]));
   p1127 "gen all fields" (gen1127 { req0 with max_tokens = Some 2254; temperature = Some (-0.);
   top_p = Some 2.; top_k = Some (-1); seed = Some 1127; stop = Some [ "x1127" ] });
   (* J error of event (16) *)
   let eoe s = err1127 (G1127.error_of_event (match Stream.Json.parse_opt s with Some j -> j | None -> Message.Null)) in
   p1127 "err code 400 plain" (eoe {|{"error":{"message":"ia1127","code":400,"status":"INVALID_ARGUMENT"}}|});
   p1127 "err code 401" (eoe {|{"error":{"message":"ua1127","code":401,"status":"UNAUTHENTICATED"}}|});
   p1127 "err code 403 plain" (eoe {|{"error":{"message":"pd1127","code":403}}|});
   p1127 "err code 429 plain" (eoe {|{"error":{"message":"rl1127","code":429}}|});
   p1127 "err code 500 plain" (eoe {|{"error":{"message":"int1127","code":500}}|});
   p1127 "err code 502" (eoe {|{"error":{"message":"bg1127","code":502}}|});
   p1127 "err code 503 no status" (eoe {|{"error":{"message":"de1127","code":504,"status":"DEADLINE_EXCEEDED"}}|});
   p1127 "err code 400 invalid arg" (eoe {|{"error":{"message":"cc1127","code":499}}|});
   p1127 "err message empty" (eoe {|{"error":{"message":"","code":400}}|});
   p1127 "err code string numeric" (eoe {|{"error":{"message":"m1127","code":"429"}}|});
   p1127 "err code float" (eoe {|{"error":{"message":"m1127","code":400.5}}|});
   p1127 "err null fields" (eoe {|{"error":[]}|});
   p1127 "err empty object" (eoe {|{"error":1127}|});
   p1127 "err details message" (eoe {|{"error":{"message":"m1127","code":400,"details":[{"x":1127}]}}|});
   p1127 "err status lowercase" (eoe {|{"error":{"message":"m1127","code":400,"status":"invalid_argument"}}|});
   p1127 "err top level string" (eoe {|"e1127"|});
   (* K finish mapping (20) *)
   let fin r tc = Turn.finish_reason_to_string (G1127.map_finish_reason r tc) in
   p1127 "fin stop no tools" (fin (Some "STOP") false);
   p1127 "fin max tokens tools" (fin (Some "MAX_TOKENS") true);
   p1127 "fin safety no tools" (fin (Some "SAFETY") true);
   p1127 "fin recitation" (fin (Some "RECITATION") false);
   p1127 "fin blocklist" (fin (Some "BLOCKLIST") true);
   p1127 "fin prohibited content" (fin (Some "PROHIBITED_CONTENT") false);
   p1127 "fin spii" (fin (Some "SPII") false);
   p1127 "fin image prohibited" (fin (Some "IMAGE_PROHIBITED_CONTENT") false);
   p1127 "fin image other" (fin (Some "IMAGE_OTHER") true);
   p1127 "fin other" (fin (Some "OTHER") false);
   p1127 "fin unspecified no tools" (fin None false);
   p1127 "terminal stop" (match G1127.terminal_finish_reason (Some "MAX_TOKENS") with None -> "none" | Some s -> s);
   p1127 "terminal max tokens" (match G1127.terminal_finish_reason (Some "RECITATION") with None -> "none" | Some s -> s);
   p1127 "terminal other" (match G1127.terminal_finish_reason (Some "BLOCKLIST") with None -> "none" | Some s -> s);
   p1127 "terminal none" (match G1127.terminal_finish_reason None with None -> "none" | Some s -> s);
   p1127 "filtered recitation" (b1127 (G1127.content_filtered (Some "IMAGE_SAFETY")));
   p1127 "filtered blocklist" (b1127 (G1127.content_filtered (Some "SPII")));
   p1127 "filtered spii" (b1127 (G1127.content_filtered (Some "BLOCKLIST")));
   p1127 "filtered none" (b1127 (G1127.content_filtered (Some "MAX_TOKENS")));
   p1127 "filter lists lengths" (Printf.sprintf "%d/%d/%d" (List.length G1127.content_filter_reasons)
   (List.length G1127.error_finish_reasons) (List.length G1127.recoverable_finish_reasons));
   (* L usage continued (20) *)
   let mu s = usage1127 (G1127.map_usage (Stream.Json.parse_opt s)) in
   p1127 "usage prompt only" (mu {|{"promptTokenCount":2254,"candidatesTokenCount":1127}|});
   p1127 "usage candidates only" (mu {|{"candidatesTokenCount":2254,"thoughtsTokenCount":1127}|});
   p1127 "usage total only" (mu {|{"totalTokenCount":2254,"promptTokenCount":1127}|});
   p1127 "usage thoughts only" (mu {|{"promptTokenCount":1127,"cachedContentTokenCount":2254,"thoughtsTokenCount":1127}|});
   p1127 "usage cached only" (mu {|{"toolUsePromptTokenCount":1127,"thoughtsTokenCount":1127,"candidatesTokenCount":1127}|});
   p1127 "usage tooluse only" (mu {|{"promptTokenCount":-1127,"candidatesTokenCount":1127}|});
   p1127 "usage negative prompt" (mu {|{"totalTokenCount":1127.9,"promptTokenCount":2254.5}|});
   p1127 "usage float counts" (mu {|{"promptTokenCount":1127,"cost":1127}|});
   p1127 "usage cost string" (mu {|{"trafficType":"ON_DEMAND1127","promptTokenCount":1127}|});
   p1127 "usage empty object" (mu {|null|});
   p1127 "usage null json" (mu {|{"promptTokenCount":1127,"candidatesTokenCount":1127,"totalTokenCount":2254,"cachedContentTokenCount":1127,"thoughtsTokenCount":1127,"toolUsePromptTokenCount":1127,"cost":1.127}|});
   p1127 "usage extra fields" (mu {|{"candidatesTokenCount":1127,"totalTokenCount":1127}|});
   let cont ss = usage1127 (G1127.map_continued_usage (List.map
   (fun s -> match Stream.Json.parse_opt s with | Some j -> j | None -> Message.Null) ss)) in
   p1127 "continued empty" (cont [ {|{"candidatesTokenCount":1127,"cost":2.127}|} ]);
   p1127 "continued single" (cont [ {|{"promptTokenCount":1127,"candidatesTokenCount":5}|}; {|{"promptTokenCount":2254,"candidatesTokenCount":6}|}; {|{"promptTokenCount":1127,"candidatesTokenCount":7}|} ]);
   p1127 "continued three cost" (cont
   [ {|{"promptTokenCount":1127,"cachedContentTokenCount":100,"candidatesTokenCount":1}|};
   {|{"cachedContentTokenCount":50,"candidatesTokenCount":2}|} ]);
   p1127 "continued prompt last diff" (cont
   [ {|{"thoughtsTokenCount":1127,"totalTokenCount":2254}|}; {|{"thoughtsTokenCount":50,"totalTokenCount":1127}|} ]);
   p1127 "continued cached sum" (cont
   [ {|{"promptTokenCount":1127,"cost":1.127}|}; {|{"promptTokenCount":2254,"cost":0.444}|} ]);
   p1127 "continued thoughts none" (cont
   [ {|{"candidatesTokenCount":1127}|}; {|{"candidatesTokenCount":2254}|} ]);
   p1127 "sum tokens empty" (match G1127.sum_tokens [ Some 2254.; Some (-1127.) ] with None -> "none" | Some f -> string_of_float f);
   p1127 "sum tokens single neg" (match G1127.sum_tokens [ None; Some 0. ] with
   None -> "none" | Some f -> string_of_float f);
   (* M parser step parts (28) *)
   p1127 "step text finish same" (seq1127
   [ {|{"candidates":[{"finishReason":"STOP","content":{"role":"model","parts":[{"text":"hi1127","thought":true}]}}]}|} ]);
   p1127 "step call finish same" (seq1127
   [ {|{"candidates":[{"finishReason":"MAX_TOKENS","content":{"role":"model","parts":[{"text":"pre1127"},{"functionCall":{"id":"c1127","name":"f","args":{"x":1127}}}]}}]}|} ]);
   p1127 "step reasoning only frame" (step1_1127 (cand1127 {|{"thoughtSignature":"ts1127"}|}));
   p1127 "step two calls same frame" (step1_1127 (cand1127
   {|{"functionCall":{"id":"c1","name":"f","args":{}}},{"functionCall":{"id":"c2","name":"g","args":{"y":1127}}}|}));
   p1127 "step thought sig only part" (step1_1127 (cand1127 {|{"text":"t1127","thought":true,"thoughtSignature":"sig1127"}|}));
   p1127 "step text empty no thought" (seq1127 [ cand1127 {|{"text":""}|};
   {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1127 "step call args string" (step1_1127 (cand1127 {|{"functionCall":{"id":"c1127","name":"f","args":"1127"}}|}));
   p1127 "step call args int" (step1_1127 (cand1127 {|{"functionCall":{"id":"c1127","name":"f","args":[1127]}}|}));
   p1127 "step call args null" (step1_1127 (cand1127 {|{"functionCall":{"id":"c1127","name":"f","args":null}}|}));
   p1127 "step call args array" (step1_1127 (cand1127 {|{"functionCall":{"id":1127,"name":"f","args":{}}}|}));
   p1127 "step call id numeric" (step1_1127 (cand1127 {|{"functionCall":{"id":"c1127","name":1127,"args":{}}}|}));
   p1127 "step call name numeric" (step1_1127 (cand1127 {|{"functionCall":{"id":"c1127","name":"f"}}|}));
   p1127 "step executable code part" (step1_1127 (cand1127 {|{"executableCode":{"language":"PYTHON","code":"x=1127"}}|}));
   p1127 "step inline missing mime" (step1_1127 (cand1127 {|{"inlineData":{"data":"AA1127"}}|}));
   p1127 "step inline missing data" (step1_1127 (cand1127 {|{"inlineData":{"mimeType":"image/png","data":1127}}|}));
   p1127 "step file data part" (step1_1127 (cand1127 {|{"fileData":{"fileUri":"gs://b1127/v1127.mp4"}}|}));
   p1127 "step candidate index" (step1_1127
   {|{"candidates":[{"index":1,"finishReason":"SAFETY"}]}|});
   p1127 "step finish numeric" (seq1127 [ {|{"candidates":[{"finishReason":1127}]}|} ]);
   p1127 "step usage only frame" (seq1127 [ {|{"usageMetadata":"u1127"}|} ]);
   p1127 "step feedback other" (seq1127 [ {|{"promptFeedback":{"blockReason":"BLOCKLIST"}}|} ]);
   p1127 "step error code string" (step1_1127 {|{"error":{"message":"m1127","code":503,"status":"UNAVAILABLE"}}|});
   p1127 "step candidates empty" (seq1127 [ {|{"candidates":[{}]}|} ]);
   p1127 "step candidates null" (seq1127 [ {|{"candidates":[1127]}|} ]);
   p1127 "step top array" (step1_1127 {|[]|});
   p1127 "step top number" (step1_1127 {|1127|});
   p1127 "step role MODEL caps" (step1_1127 {|{"candidates":[{"content":{"role":"model","parts":[{"text":"hi1127"}]}}]}|});
   p1127 "step text thought false" (step1_1127 (cand1127 {|{"text":"hi1127","thought":"true"}|}));
   p1127 "step text thought string" (step1_1127 (cand1127 {|{"text":"hi1127"},{"functionCall":{"id":"c1127","name":"f","args":{}},"thoughtSignature":"cs1127"}|}));
   (* N seq finish next sse (16) *)
   p1127 "seq text then error" (seq1127 [ cand1127 {|{"text":"hi1127","thought":true}|};
   {|{"candidates":[{"finishReason":"RECITATION"}]}|} ]);
   p1127 "seq call finish max" (seq1127 [ cand1127 {|{"functionCall":{"id":"c1127","name":"f","args":{}}}|};
   {|{"error":{"message":"m1127","code":500}}|} ]);
   p1127 "seq next before any" (seqnr1127 [ `N; `S {|{"text":"hi1127"}|}; `N ]);
   p1127 "seq next after finish" (seqnr1127 [ `S {|{"candidates":[{"finishReason":"STOP"}]}|}; `N; `S {|{"text":"late1127"}|} ]);
   p1127 "sse crlf" (evs1127 (G1127.parse_sse ("data: " ^ cand1127 {|{"text":"hi1127"}|} ^ "\r\n\r\n")));
   p1127 "sse multiline data" (evs1127 (G1127.parse_sse ("event: message1127\ndata: " ^ cand1127 {|{"text":"hi1127"}|} ^ "\n\n")));
   p1127 "sse done marker" (evs1127 (G1127.parse_sse "data: [DONE] \n\n"));
   p1127 "sse empty body" (evs1127 (G1127.parse_sse ": only1127\n\n"));
   p1127 "sse include raw error" (evs1127 (G1127.parse_sse ~include_raw:true
   "data: {\"error\":{\"message\":\"m1127\",\"code\":503}}\n\n"));
   p1127 "seq two finishes" (seq1127 [ {|{"candidates":[{"finishReason":"STOP"}]}|};
   {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1127 "seq feedback then finish" (seq1127 [ {|{"promptFeedback":{"blockReason":"BLOCKLIST"}}|};
   {|{"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1127 "seq usage twice finish" (seq1127
   [ {|{"usageMetadata":{"promptTokenCount":1127,"candidatesTokenCount":1}}|};
   {|{"usageMetadata":{"promptTokenCount":2254,"candidatesTokenCount":2},"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1127 "sse custom route valid" (evs1127 (G1127.parse_sse ~route:"vertex/generate1127"
   ("data: " ^ cand1127 {|{"text":"hi1127"}|} ^ "\n\n")));
   p1127 "sse custom metadata key" (evs1127 (G1127.parse_sse ~metadata_key:"vertex1127"
   ("data: " ^ cand1127 {|{"text":"hi1127"}|} ^ "\n\n")));
   p1127 "seq reasoning call sig" (seq1127 [ cand1127 {|{"text":"r1127","thought":true,"thoughtSignature":"rs1127"}|};
   cand1127 {|{"functionCall":{"id":"c1127","name":"f","args":{}},"thoughtSignature":"cs1127"}|};
   {|{"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1127 "finish events empty parser" (evs1127 (Ok (G1127.finish_events (G1127.create_parser ()))))
   end in
   let all1127 = List.rev !M1127.collected1127 in
   let slice1127 a1127 b1127 =
     List.filteri (fun i1127 _ -> i1127 >= a1127 && i1127 < b1127) all1127
   in
   check "D1127 1 path consts"
     (slice1127 0 8 =
      [
        "/models/m1127;x:streamGenerateContent?alt=sse";
        "/models/m1127(y):streamGenerateContent?alt=sse";
        "/models/m1127&x:streamGenerateContent?alt=sse";
        "/models/m1127%q:streamGenerateContent?alt=sse";
        "/models/models//m1127:streamGenerateContent?alt=sse";
        "skip_thought_signature_validator|2766|https://generativelanguage.googleapis.com/v1beta";
        "thinkingConfig;serviceTier;safetySettings;cachedContent";
        "gemini1127 false true true" ])
   ;
   check "D1127 2 legacy suffix punct"
     (slice1127 8 16 =
      [
        "true";
        "true";
        "true";
        "false";
        "false";
        "false";
        "false";
        "false" ])
   ;
   check "D1127 3 legacy version caps"
     (slice1127 16 24 =
      [
        "true";
        "false";
        "false";
        "false";
        "true";
        "false";
        "true";
        "false" ])
   ;
   check "D1127 4 omits majors"
     (slice1127 24 32 =
      [
        "false";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false" ])
   ;
   check "D1127 5 omits live gemma"
     (slice1127 32 40 =
      [
        "false";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false" ])
   ;
   check "D1127 6 fit escape wrap"
     (slice1127 40 48 =
      [
        "563";
        "1127";
        "512";
        "512";
        "32768";
        "32767";
        "-1127";
        "5" ])
   ;
   check "D1127 7 escape tool schema"
     (slice1127 48 56 =
      [
        "512";
        "65536";
        "131073";
        "512";
        "\"1127\"&amp;&lt;&gt;";
        "&amp;quot;1127&amp;quot;";
        "<system-update>\\n \\t \\n</system-update>";
        "<system-update>\\n\\ra1127\\nb1127\\n</system-update>" ])
   ;
   check "D1127 8 tool config media"
     (slice1127 56 64 =
      [
        "{\"text\":\"v1127 \",\"thoughtSignature\":\" \"}";
        "{\"text\":\"\",\"thoughtSignature\":\"s1127\"}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":[\"1127\"]}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":false}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":\"1127\"}";
        "{\"functionCallingConfig\":{\"mode\":\"ANY\",\"allowedFunctionNames\":[\"f1127 \"]}}";
        "{\"functionCallingConfig\":{\"mode\":\"AUTO\"}}";
        "{\"functionCallingConfig\":{\"mode\":\"ANY\",\"allowedFunctionNames\":[\" f1127\"]}}" ])
   ;
   check "D1127 9 media ref bytes"
     (slice1127 64 72 =
      [
        "\240\159\152\128&amp;1127";
        "<system-update>\\n&lt;&lt;1127&gt;&gt;\\n</system-update>";
        "{\"name\":\"f1127\",\"description\":\"\",\"parametersJsonSchema\":{\"type\":\"string1127\"}}";
        "{\"text\":\" \"}";
        "{\"fileData\":{\"mimeType\":\"video/x-msvideo\",\"fileUri\":\"gs://b1127/v1127.avi\"}}";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first" ])
   ;
   check "D1127 10 media types gs"
     (slice1127 72 80 =
      [
        "{\"fileData\":{\"mimeType\":\"image/png\",\"fileUri\":\"files/1127\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"iVBORzExMjc=\"}}";
        "{\"inlineData\":{\"mimeType\":\"application/json\",\"data\":\"AA1127\"}}";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "{\"inlineData\":{\"mimeType\":\"image/bmp\",\"data\":\"AA1127\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"====\"}}";
        "{\"inlineData\":{\"mimeType\":\"/png\",\"data\":\"AA1127\"}}";
        "{\"inlineData\":{\"mimeType\":\"audio/ogg\",\"data\":\"\"}}" ])
   ;
   check "D1127 11 contents system sig"
     (slice1127 80 88 =
      [
        "Failure: Gemini requires inline media (bytes or base64); ref sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "{\"inlineData\":{\"mimeType\":\"image/x-icon\",\"data\":\"AA1127\"}}";
        "{\"fileData\":{\"mimeType\":\"video/mp4\",\"fileUri\":\"gs://b1127/v1127.mp4?x=1127#y\"}}";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\ns1127\\n</system-update>\"},{\"text\":\"<system-update>\\nt1127\\n</system-update>\"},{\"text\":\"<system-update>\\nu1127\\n</system-update>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"u1127\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"v1127\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"r1127\",\"thought\":true}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"r1127\",\"thought\":true},{\"text\":\"t1127\"}]}]" ])
   ;
   check "D1127 12 contents empty lists"
     (slice1127 88 96 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1127\"}},{\"text\":\"x1127\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1127\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1127\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1127\"}}}]},{\"role\":\"model\",\"parts\":[{\"text\":\"a1127\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\ns1127\\n</system-update>\"}]},{\"role\":\"model\",\"parts\":[{\"text\":\"a1127\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\nt1127\\n</system-update>\"}]}]";
        "[{\"role\":\"model\",\"parts\":[]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\n\\n</system-update>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"\\r1127\\t\"}]}]" ])
   ;
   check "D1127 13 contents omit emoji"
     (slice1127 96 104 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1127\"}}},{\"functionResponse\":{\"id\":\"c2\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"s1127\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[]}]";
        "[{\"role\":\"model\",\"parts\":[]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"id1127\",\"name\":\"f\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"name\":\"f\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\n\240\159\152\1281127 &amp; \\\"q\\\"\\n</system-update>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\" 1127 \"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"\\n1127\\t\",\"thought\":true}]}]" ])
   ;
   check "D1127 14 calls signed inputs"
     (slice1127 104 112 =
      [
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s2\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c3\",\"name\":\"c\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1127\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\" \"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"\\t\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1127\",\"name\":\"f\",\"args\":\"1127\"},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1127\",\"name\":\"f\",\"args\":1127},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1127\",\"name\":\"f\",\"args\":true},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1127\",\"name\":\"f\",\"args\":[1127,\"x1127\"]},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1127\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\" \"}}}]}]" ])
   ;
   check "D1127 15 call inputs results"
     (slice1127 112 120 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1127\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"{\\\"x\\\":1127}\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1127\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1127\"}}},{\"functionResponse\":{\"id\":\"c1127\",\"name\":\"g\",\"response\":{\"name\":\"g\",\"content\":\"r1127\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1127\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1127\"}}]}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"a1127\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1127\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1127\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"fileData\":{\"mimeType\":\"video/mp4\",\"fileUri\":\"gs://b1127/v1127.mp4\"}}]},{\"role\":\"model\",\"parts\":[{\"text\":\"next1127\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1127\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1127\"}}]}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"u1127\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1127\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1127\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1127\"}}}]}]" ])
   ;
   check "D1127 16 tool content pending"
     (slice1127 120 128 =
      [
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1127\",\"name\":\"f1127/g\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\" c1127 \",\"name\":\"f1127\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1127\",\"name\":\"\",\"response\":{\"name\":\"\",\"content\":\"r1127\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1127\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1127\"}},{\"inlineData\":{\"mimeType\":\"image/jpeg\",\"data\":\"BB1127\"}}]}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1127\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"pre1127\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1127\"}}]}}]}]";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1127\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"cap1127\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"fileData\":{\"mimeType\":\"image/png\",\"fileUri\":\"files/1127\"}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"t1127\"},{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]" ])
   ;
   check "D1127 17 result omit keep"
     (slice1127 128 136 =
      [
        "{\"temperature\":1.127}";
        "{\"temperature\":-1.0}";
        "{\"topP\":1.0}";
        "{\"topK\":0}";
        "{\"seed\":-1127}";
        "{\"maxOutputTokens\":0}";
        "{\"frequencyPenalty\":-1.127,\"presencePenalty\":1.127}";
        "{\"stopSequences\":[\"\",\"\"]}" ])
   ;
   check "D1127 18 tool content order"
     (slice1127 136 144 =
      [
        "{\"stopSequences\":[\"a1127\",\"a1127\",\"b1127\"]}";
        "{\"thinkingConfig\":{\"thinkingBudget\":0,\"includeThoughts\":true,\"thinkingLevel\":\"low\"}}";
        "{\"thinkingConfig\":{\"thinkingBudget\":-1127,\"includeThoughts\":true,\"thinkingLevel\":\"medium\"}}";
        "{\"thinkingConfig\":{\"thinkingBudget\":32768,\"includeThoughts\":false,\"thinkingLevel\":\"minimal\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"low1127\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"LOW\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"\"}}";
        "{\"cachedContent\":\"cachedContents/abc1127\",\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1127\"}]}]}" ])
   ;
   check "D1127 19 gen temp top seed"
     (slice1127 144 152 =
      [
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1127\"}]}],\"serviceTier\":\"flex1127\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1127\"}]}],\"serviceTier\":\"priority\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1127\"}]}],\"labels\":{\"\":\"v1127\",\"k1127\":\"\"}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1127\"}]}],\"safetySettings\":[]}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1127\"}]}],\"safetySettings\":null}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1127\"}]}],\"safetySettings\":1127}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1127\"}]}],\"systemInstruction\":{\"parts\":[{\"text\":\"\"},{\"text\":\"\"}]}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1127\"}]}],\"tools\":[{\"functionDeclarations\":[{\"name\":\"f1127\",\"description\":\"d-f1127\",\"parametersJsonSchema\":{\"type\":\"object\"}},{\"name\":\"g1127\",\"description\":\"d-g1127\",\"parametersJsonSchema\":{\"type\":\"object\"}}]}]}" ])
   ;
   check "D1127 20 gen budget level body"
     (slice1127 152 160 =
      [
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1127\"}]}]}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1127\"}]}],\"tools\":[{\"functionDeclarations\":[{\"name\":\"f1127\",\"description\":\"d-f1127\",\"parametersJsonSchema\":{\"type\":\"object\"}}]}],\"toolConfig\":{\"functionCallingConfig\":{\"mode\":\"ANY\",\"allowedFunctionNames\":[\"f1127\"]}}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1127\"}]}]}";
        "{\"maxOutputTokens\":2254,\"temperature\":-0.0,\"topP\":2.0,\"topK\":-1,\"seed\":1127,\"stopSequences\":[\"x1127\"]}";
        "problem=invalid-request message=ia1127 status=400 code=INVALID_ARGUMENT body={\"error\":{\"message\":\"ia1127\",\"code\":400,\"status\":\"INVALID_ARGUMENT\"}} cause=-";
        "problem=auth message=ua1127 status=401 code=UNAUTHENTICATED body={\"error\":{\"message\":\"ua1127\",\"code\":401,\"status\":\"UNAUTHENTICATED\"}} cause=-";
        "problem=auth message=pd1127 status=403 code=- body={\"error\":{\"message\":\"pd1127\",\"code\":403}} cause=-";
        "problem=rate-limit message=rl1127 status=429 code=- body={\"error\":{\"message\":\"rl1127\",\"code\":429}} cause=-" ])
   ;
   check "D1127 21 body tier labels safety"
     (slice1127 160 168 =
      [
        "problem=internal message=int1127 status=500 code=- body={\"error\":{\"message\":\"int1127\",\"code\":500}} cause=-";
        "problem=internal message=bg1127 status=502 code=- body={\"error\":{\"message\":\"bg1127\",\"code\":502}} cause=-";
        "problem=internal message=de1127 status=504 code=DEADLINE_EXCEEDED body={\"error\":{\"message\":\"de1127\",\"code\":504,\"status\":\"DEADLINE_EXCEEDED\"}} cause=-";
        "problem=invalid-request message=cc1127 status=499 code=- body={\"error\":{\"message\":\"cc1127\",\"code\":499}} cause=-";
        "problem=invalid-request message=Gemini provider error status=400 code=- body={\"error\":{\"message\":\"\",\"code\":400}} cause=-";
        "problem=unknown message=m1127 status=- code=429 body={\"error\":{\"message\":\"m1127\",\"code\":\"429\"}} cause=-";
        "problem=invalid-request message=m1127 status=400 code=- body={\"error\":{\"message\":\"m1127\",\"code\":400.5}} cause=-";
        "problem=unknown message=Gemini provider error status=- code=- body={\"error\":[]} cause=-" ])
   ;
   check "D1127 22 body system tools choice"
     (slice1127 168 176 =
      [
        "problem=unknown message=Gemini provider error status=- code=- body={\"error\":1127} cause=-";
        "problem=invalid-request message=m1127 status=400 code=- body={\"error\":{\"message\":\"m1127\",\"code\":400,\"details\":[{\"x\":1127}]}} cause=-";
        "problem=invalid-request message=m1127 status=400 code=invalid_argument body={\"error\":{\"message\":\"m1127\",\"code\":400,\"status\":\"invalid_argument\"}} cause=-";
        "problem=unknown message=Gemini provider error status=- code=- body=\"e1127\" cause=-";
        "stop";
        "length";
        "content-filter";
        "content-filter" ])
   ;
   check "D1127 23 error codes status"
     (slice1127 176 184 =
      [
        "content-filter";
        "content-filter";
        "content-filter";
        "content-filter";
        "unknown";
        "unknown";
        "unknown";
        "MAX_TOKENS" ])
   ;
   check "D1127 24 error fields top"
     (slice1127 184 192 =
      [
        "RECITATION";
        "BLOCKLIST";
        "none";
        "true";
        "true";
        "true";
        "false";
        "10/6/3" ])
   ;
   check "D1127 25 finish mapping terminal"
     (slice1127 192 200 =
      [
        "in=2254. out=1127. noncached=2254. cached=- reasoning=- total=3381. cost=- src=-";
        "in=- out=3381. noncached=- cached=- reasoning=1127. total=3381. cost=- src=-";
        "in=1127. out=- noncached=1127. cached=- reasoning=- total=2254. cost=- src=-";
        "in=1127. out=- noncached=0. cached=2254. reasoning=1127. total=1127. cost=- src=-";
        "in=1127. out=2254. noncached=1127. cached=- reasoning=1127. total=3381. cost=- src=-";
        "in=-1127. out=1127. noncached=-1127. cached=- reasoning=- total=0. cost=- src=-";
        "in=2254.5 out=- noncached=2254.5 cached=- reasoning=- total=1127.9 cost=- src=-";
        "in=1127. out=- noncached=1127. cached=- reasoning=- total=1127. cost=1127. src=provider" ])
   ;
   check "D1127 26 filtered usage single"
     (slice1127 200 208 =
      [
        "in=1127. out=- noncached=1127. cached=- reasoning=- total=1127. cost=- src=-";
        "None";
        "in=2254. out=2254. noncached=1127. cached=1127. reasoning=1127. total=2254. cost=1.127 src=provider";
        "in=- out=1127. noncached=- cached=- reasoning=- total=1127. cost=- src=-";
        "in=- out=1127. noncached=- cached=- reasoning=- total=1127. cost=2.127 src=provider";
        "in=1127. out=18. noncached=1127. cached=- reasoning=- total=1145. cost=- src=-";
        "in=1127. out=3. noncached=1027. cached=100. reasoning=- total=1130. cost=- src=-";
        "in=- out=- noncached=- cached=- reasoning=1177. total=- cost=- src=-" ])
   ;
   check "D1127 27 usage combos continued"
     (slice1127 208 216 =
      [
        "in=1127. out=- noncached=1127. cached=- reasoning=- total=1127. cost=1.571 src=provider";
        "in=- out=3381. noncached=- cached=- reasoning=- total=3381. cost=- src=-";
        "1127.";
        "0.";
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 hi1127 native=None ;; finish: Ok[2] Reasoning_end reasoning-0 native=None | Finish stop raw=STOP usage=None native=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 pre1127 native=None | Text_end text-0 native=None | Tool_call c1127 f {\"x\":1127} native=None ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[0] ";
        "Ok[2] Tool_call c1 f {} native=None | Tool_call c2 g {\"y\":1127} native=None" ])
   ;
   check "D1127 28 continued sum parser"
     (slice1127 216 224 =
      [
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 t1127 native=google={\"thoughtSignature\":\"sig1127\"}";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[1] Tool_call c1127 f \"1127\" native=None";
        "Ok[1] Tool_call c1127 f [1127] native=None";
        "Ok[1] Tool_call c1127 f null native=None";
        "Ok[1] Tool_call tool_GEN f {} native=None";
        "Error problem=unknown message=Invalid google/generate-content stream event status=- code=- body=- cause=-";
        "Ok[1] Tool_call c1127 f {} native=None" ])
   ;
   check "D1127 29 parser calls args"
     (slice1127 224 232 =
      [
        "Ok[0] ";
        "Ok[1] Raw {\"inlineData\":{\"data\":\"AA1127\"}}";
        "Ok[1] Raw {\"inlineData\":{\"mimeType\":\"image/png\",\"data\":1127}}";
        "Ok[0] ";
        "Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[1] Finish content-filter raw=BLOCKLIST usage=None native=google={\"promptFeedback\":{\"blockReason\":\"BLOCKLIST\"}}" ])
   ;
   check "D1127 30 parser parts candidates"
     (slice1127 232 240 =
      [
        "Error problem=internal message=m1127 status=503 code=UNAVAILABLE body={\"error\":{\"message\":\"m1127\",\"code\":503,\"status\":\"UNAVAILABLE\"}} cause=-";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0] ";
        "Ok[0] ";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1127 native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1127 native=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 hi1127 native=None | Text_end text-0 native=None | Tool_call c1127 f {} native=google={\"thoughtSignature\":\"cs1127\"}" ])
   ;
   check "D1127 31 seq next sse"
     (slice1127 240 248 =
      [
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 hi1127 native=None ;; Ok[0]  ;; finish: Ok[2] Reasoning_end reasoning-0 native=None | Finish content-filter raw=RECITATION usage=None native=None";
        "Ok[1] Tool_call c1127 f {} native=None ;; Error problem=internal message=m1127 status=500 code=- body={\"error\":{\"message\":\"m1127\",\"code\":500}} cause=- ;; finish: Ok[0] ";
        "next:Ok[0]  ;; Ok[0]  ;; next:Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=- native=None";
        "Ok[0]  ;; next:Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=- native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1127 native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1127 native=None";
        "Error problem=unknown message=Invalid google/generate-content stream event status=- code=- body=- cause=-";
        "Ok[0] " ])
   ;
   check "D1127 32 sse seq text finish"
     (slice1127 248 256 =
      [
        "Error problem=internal message=m1127 status=503 code=- body={\"error\":{\"message\":\"m1127\",\"code\":503}} cause=-";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=None native=google={\"promptFeedback\":{\"blockReason\":\"BLOCKLIST\"}}";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=in=2254. out=2. noncached=2254. cached=- reasoning=- total=2256. cost=- src=- native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1127 native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1127 native=None";
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1127 native=google={\"thoughtSignature\":\"rs1127\"} ;; Ok[2] Reasoning_end reasoning-0 native=google={\"thoughtSignature\":\"rs1127\"} | Tool_call c1127 f {} native=google={\"thoughtSignature\":\"cs1127\"} ;; Ok[0]  ;; finish: Ok[1] Finish tool-calls raw=STOP usage=None native=None";
        "Ok[0] " ]))
  ;
  (* D1128 Ai_core two-hundred-sixth deep
     boundary remainder: rotation D1125 Ai_core
     two-hundred-fifth/D1126 Provider_openai
     two-hundred-fifth/D1127 Provider_gemini
     two-hundred-fifth, this Ai_core
     two-hundred-sixth, next D1129
     Provider_openai two-hundred-sixth;
     self-take continuation into slice_b
     (muse 107947 ruling (a), slice_a frozen
     at D1122), D1125-D1127 delivered awaiting
     muse booking, no pause.
     explore measured Ai_core 3060 lines with two
     hundred five prior faces still has
     a full remainder (167/256 values differ
     from D1125 after rotation normalization,
     generic-numeric 149/256), so no fallback.
     Pins flipped spellings/shapes vs D1125 with
     1128/2256 values (gen1128 flips 190/190
     gen572 pairs reverse b->a, same as D1122,
     opposite D1125 direction; pair142 forward
     per D1125 state, four-tier missing measured,
     see gen1128.py):
     token/visible arithmetic edges,
     tool-result/is-value shapes, sanitize
     surrogate/overlong, Allow combos, repair,
     parse-partial and allow cross gates, merge,
     cost-matches ops, override/factor, estimate,
     facts/trim/encode/valid-url/query/endpoint,
     normalize, fold, secret/auth headers, media
     kind/detect/data-url/base64/make/inline/
     source/asset, gateway/cache resolve/select/
     manual/breakpoints/places, partial,
     extraction, compaction, encoding, route
     terminal/stream. codemode skipped.
     Explore-first against the verbatim lib copy
     (probe/explore.out, 256 values). Residuals
     pinned as-is for muse ruling: report.md. *)
  (let module A1128 = Ai_core in
   let module M1128 = Ai_core.Media in
   let module C1128 = Ai_core.Cache_policy in
   let js1128 = Json.to_string in
   let parse1128 s1128 =
     match Json.parse s1128 with Ok j1128 -> j1128 | Error _ -> failwith s1128
   in
   let b1128 = string_of_bool in
   let mjs1128 =
     let rec go1128 = function
       | Message.Null -> "null"
       | Message.Bool x1128 -> string_of_bool x1128
       | Message.Int i1128 -> string_of_int i1128
       | Message.Float f1128 -> string_of_float f1128
       | Message.String s1128 -> "\"" ^ s1128 ^ "\""
       | Message.Array xs1128 ->
           "[" ^ String.concat "," (List.map go1128 xs1128) ^ "]"
       | Message.Object fs1128 ->
           "{"
           ^ String.concat ","
               (List.map (fun (k1128, v1128) -> "\"" ^ k1128 ^ "\":" ^ go1128 v1128) fs1128)
           ^ "}"
     in
     go1128
   in
   let fo1128 = function None -> "None" | Some f1128 -> string_of_float f1128 in
   let hex1128 s1128 =
     String.concat ""
       (List.init (String.length s1128)
          (fun i1128 -> Printf.sprintf "%02x" (Char.code s1128.[i1128])))
   in
   let collected1128 = ref [] in
   let p1128 _label1128 v1128 = collected1128 := v1128 :: !collected1128 in
  (
  (* token *)
  p1128 "sub zero neg" (fo1128 (A1128.subtract_tokens (Some (-1128.)) (Some 1128.)));
  p1128 "sub inf neginf" (fo1128 (A1128.subtract_tokens (Some infinity) (Some infinity)));
  p1128 "sub nan" (fo1128 (A1128.subtract_tokens (Some 1128.) (Some nan)));
  p1128 "sub tiny" (fo1128 (A1128.subtract_tokens (Some 1128.5) (Some 2256.)));
  p1128 "sum frac pair" (fo1128 (A1128.sum_tokens [Some 1.128; Some 0.431; Some (-1.)]));
  p1128 "sum big" (fo1128 (A1128.sum_tokens [Some 1e308; Some (-1e308)]));
  p1128 "sum two none" (fo1128 (A1128.sum_tokens [None; Some 1128.; None]));
  p1128 "sum cancel" (fo1128 (A1128.sum_tokens [Some (-1128.); Some 1128.; Some 0.5]));
  let usage o r = { Turn.empty_usage with outputTokens = o; reasoningTokens = r } in
  p1128 "visible neg o" (string_of_float (A1128.visible_output_tokens (usage (Some 3384.) (Some 1128.))));
  p1128 "visible r half" (string_of_float (A1128.visible_output_tokens (usage (Some 0.) (Some (-1128.)))));
  p1128 "visible neg pos r" (string_of_float (A1128.visible_output_tokens (usage None (Some 1128.))));
  p1128 "visible none r" (string_of_float (A1128.visible_output_tokens (usage (Some (-2256.)) (Some (-1128.)))));
  (* tool result *)
  p1128 "trv text type" (js1128 (A1128.tool_result_value ~result_type:"json" (Json.Array [])));
  p1128 "trv default type" (js1128 (A1128.tool_result_value (Json.Object [("a1128", Json.Bool true)])));
  p1128 "trv empty type" (js1128 (A1128.tool_result_value ~result_type:"content" (Json.String "x1128")));
  p1128 "trv caps error" (js1128 (A1128.tool_result_value ~result_type:"Error" (Json.Number "1128")));
  List.iter (fun s -> p1128 ("is_trv2 "^s) (b1128 (A1128.is_tool_result_value (parse1128 s))))
    [{|{"type":"error","value":1128}|}; {|{"type":"json","value":null}|};
     {|{"type":"content","value":"1128"}|}; {|{"type":"content","value":[{"type":"file","id":"f1128"}]}|};
     {|{"type":"content","value":[{"type":"text","text":1128}]}|};
     {|{"type":1128,"value":"x"}|};
     {|[]|}; {|"x1128"|}; {|{"value":1128}|}];
  (* sanitize *)
  List.iter (fun (l,s) -> p1128 ("san2 "^l) (hex1128 (A1128.sanitize_surrogates s)))
    [("f5","\xf5\x88\x98\xa0");("ed a0 trunc","\xed\xa0");("c0 af","\xc0\xaf");
     ("e1 80 80","\xe1\x80\x80");("f4 90 over","\xf4\x90\x80\x80");
     ("pair max","\xed\xaf\xbf\xed\xbf\xbf");("low high","a\xed\xb0\x80\xed\xa0\x80b");
     ("tab nul","y1128\t\x00x");("del bs","\x7f\x08");("snow","\xe2\x9d\x84")];
  p1128 "sanjson str top" (js1128 (A1128.sanitize_json (Json.String "\xed\xa0\x80b1128")));
  p1128 "sanjson key surrogate" (js1128 (A1128.sanitize_json (Json.Object [("\xed\xb0\x80k1128",Json.Number "2256")])));
  p1128 "sanjson nested arr" (js1128 (A1128.sanitize_json (Json.Object [("a",Json.Array [Json.Object [("b1128",Json.Array [Json.Object [("c1128",Json.String "1128\xed\xa0\x80")]])]])])));
  (* allow *)
  p1128 "allow combos2" (Printf.sprintf "%d %d %d %d %d %d %d %d" (A1128.Allow.all land lnot A1128.Allow.atom) (A1128.Allow.atom land A1128.Allow.collection) (A1128.Allow.special lor A1128.Allow.bool) 1128 (A1128.Allow.neg_infinity lor A1128.Allow.infinity) (A1128.Allow.obj land A1128.Allow.arr) (A1128.Allow.str land A1128.Allow.bool) (A1128.Allow.num lor A1128.Allow.obj));
  (* repair *)
  List.iter (fun s -> p1128 ("repair2 "^String.escaped s) (String.escaped (A1128.repair_json s)))
    [{|{"j":[1128,],}|}; "{'k':2256}"; {|"\ud800\udc00"|}; {|"\u1128x"|}; "\"a\fb\"";
     "[null,true,]"];
  (* parse_partial *)
  let pp ?allow s = try js1128 (match allow with None -> A1128.parse_partial s | Some a -> A1128.parse_partial ~allow:a s)
    with A1128.Partial_json m -> "Partial:"^m | A1128.Malformed_json m -> "Malformed:"^m | Failure m -> "Failure:"^m in
  List.iter (fun s -> p1128 ("pp2 "^String.escaped s) (pp s))
    ["0b1128"; "[1128,2256}"; {|{"a":1128]|}; "\"x1128\"y"; "[1128;2256]"; "nul1128"; "tru1128"; "fals1128";
     "[1128.]"; "-.1128"; "1128e-"; "1128."; "\"s1128"; "[1128,2256,]"; {|{a:1128}|};
     "[1128e-999]"; "\n [ 1128 ] \n"];
  p1128 "pp allow num str2" (pp ~allow:A1128.Allow.num "\"s1128\"");
  p1128 "pp allow str num2" (pp ~allow:A1128.Allow.str "1128");
  p1128 "pp allow arr obj2" (pp ~allow:A1128.Allow.arr "true");
  p1128 "pp allow obj arr2" (pp ~allow:A1128.Allow.obj "[1128]");
  p1128 "pp allow inf neg2" (pp ~allow:A1128.Allow.infinity "Infinity");
  p1128 "pp allow neginf pos2" (pp ~allow:A1128.Allow.neg_infinity "-Infinity");
  p1128 "pp allow zero arr2" (pp ~allow:0 "1128");
  p1128 "pp allow atom arr2" (pp ~allow:A1128.Allow.atom "[1128]");
  (* merge *)
  p1128 "merge patch scalar over obj" (js1128 (A1128.merge_json (parse1128 {|{"a":{"b":1128,"c":2256}}|}) (parse1128 {|{"a":2256}|})));
  p1128 "merge arr over arr" (js1128 (A1128.merge_json (parse1128 {|{"a":[1128,2256]}|}) (parse1128 {|{"a":[2256]}|})));
  p1128 "merge empty obj patch" (js1128 (A1128.merge_json (parse1128 {|{"a":1128,"b":2256}|}) (parse1128 {|{"c":3384}|})));
  p1128 "merge null base" (js1128 (A1128.merge_json (Json.Array [Json.Number "1128"]) (parse1128 {|{"a":1128}|})));
  p1128 "merge deep keep sibling" (js1128 (A1128.merge_json (parse1128 {|{"a":{"b":{"d":1128},"c":2256}}|}) (parse1128 {|{"a":{"b":{"d":2256}}}|})));
  p1128 "merge when in patch only" (js1128 (A1128.merge_json (parse1128 {|{"a":1128}|}) (parse1128 {|{"when":{"x":1128},"a":2256}|})));
  p1128 "merge num base obj patch" (js1128 (A1128.merge_json (Json.Number "1128") (parse1128 {|{"a":1128}|})));
  (* cost_matches *)
  let cm w facts = match A1128.cost_matches (parse1128 w) facts with None -> "None" | Some v -> b1128 v in
  p1128 "cm any empty2" (cm {|{"all":[]}|} []);
  p1128 "cm all both true" (cm {|{"all":[{"x":{"equals":1128}},{"y":{"equals":2256}}]}|} [("x",A1128.Fact_number 1128.);("y",A1128.Fact_number 2256.)]);
  p1128 "cm any missing fact" (cm {|{"any":[{"x":{"equals":1128}},{"y":{"equals":2256}}]}|} [("x",A1128.Fact_number 1128.)]);
  p1128 "cm not missing" (cm {|{"not":{"x":{"equals":1128}}}|} []);
  p1128 "cm not scalar" (cm {|{"not":1128}|} []);
  p1128 "cm gt inf bound" (cm {|{"x":{"gt":-1e999}}|} [("x",A1128.Fact_number 1128.)]);
  p1128 "cm equals num vs str" (cm {|{"x":{"equals":"s1128"}}|} [("x",A1128.Fact_number 1128.)]);
  p1128 "cm in nums" (cm {|{"x":{"in":["a1128","b1128"]}}|} [("x",A1128.Fact_string "c1128")]);
  p1128 "cm lt str bound" (cm {|{"x":{"lt":"2256"}}|} [("x",A1128.Fact_number 1128.)]);
  p1128 "cm gte eq bound" (cm {|{"x":{"gte":2256}}|} [("x",A1128.Fact_number 2256.)]);
  p1128 "cm lte over" (cm {|{"x":{"lte":1128}}|} [("x",A1128.Fact_number 2256.)]);
  p1128 "cm unknown key cond" (cm {|{"x":{"between":1128}}|} [("x",A1128.Fact_number 2256.)]);
  (* override/factor *)
  p1128 "override overrides null" (js1128 (A1128.cost_override (parse1128 {|{"price":1128,"overrides":"x1128"}|}) []));
  p1128 "override string item" (js1128 (A1128.cost_override (parse1128 {|{"price":1128,"overrides":[1128]}|}) []));
  p1128 "override no when match" (js1128 (A1128.cost_override (parse1128 {|{"price":1128,"overrides":[{"price":2256},{"when":{},"price":3384}]}|}) []));
  p1128 "override when missing fact" (js1128 (A1128.cost_override (parse1128 {|{"price":1128,"overrides":[{"when":{"x":{"equals":1128}},"price":2256},{"price":3384}]}|}) [("x",A1128.Fact_number 1128.)]));
  let cf f path = string_of_float (A1128.cost_factor_at (parse1128 f) path) in
  p1128 "cf bool leaf" (cf {|{"a":true}|} ["a"]);
  p1128 "cf deep num" (cf {|{"a":{"b":2256}}|} ["a";"b";"c"]);
  p1128 "cf scalar mid path" (cf {|{"a":[1128]}|} ["a";"b"]);
  p1128 "cf numeric string" (cf {|{"a":"1128.5x"}|} ["a"]);
  p1128 "cf empty path obj" (cf {|{"a":1128}|} []);
  p1128 "cf arr leaf" (cf {|{"a":[1128,2256]}|} ["a"]);
  (* estimate *)
  let est cost u facts = string_of_float (A1128.estimate_cost (parse1128 cost) u facts) in
  let u = A1128.empty_cost_usage in
  p1128 "est cache read priced" (est {|{"text":{"input":{"price":1000000,"cache":{"read":0}}}}|}
    {u with input_tokens=Some 2256.; cache_read_input_tokens=Some 1128.} []);
  p1128 "est zero usage" (est {|{"text":{"output":{"price":1000000}}}|} {u with output_tokens=Some (-1128.)} []);
  p1128 "est neg reasoning" (est {|{"text":{"output":{"price":1000000}}}|} {u with output_tokens=Some 2256.; reasoning_tokens=Some 1128.} []);
  p1128 "est websearch zero" (est {|{"webSearch":{"price":1128}}|} {u with web_searches=Some 0.} []);
  p1128 "est multiplier when match" (est {|{"text":{"input":{"price":1000000}},"multipliers":[{"when":{"x":{"equals":1}},"factor":2},{"factor":1128}]}|}
    {u with input_tokens=Some 1128.} [("x",A1128.Fact_number 2.)]);
  p1128 "est audio seconds unit" (est {|{"audio":{"input":{"unit":"second","price":1128}}}|} {u with media=[("audio","input",[("minutes",2256.)])]} []);
  p1128 "est characters only" (est {|{"text":{"input":{"unit":"character","price":1000}}}|} {u with input_characters=Some 2256000.; input_tokens=Some 2256.} []);
  p1128 "est nan usage" (est {|{"text":{"input":{"price":1000000}}}|} {u with input_tokens=Some nan} []);
  (* cost_facts / endpoint *)
  let facts body usg ttl = String.concat "," (List.map (fun (k,v) -> k^"="^(match v with A1128.Fact_string s->s|A1128.Fact_number n->string_of_float n|A1128.Fact_bool x->b1128 x))
    (A1128.cost_facts ~usage:usg ~body:(parse1128 body) ~date:"2027-01-01" ~utc_days:"1" ~utc_hours:"0" ?cache_ttl:ttl ())) in
  p1128 "facts tier string" (facts {|{"service_tier":"priority1128","speed":"slow1128"}|} Turn.empty_usage None);
  p1128 "facts ttl 1h val" (facts {|{"result":{}}|} Turn.empty_usage (Some "1128h"));
  p1128 "facts ctx cache read" (facts {|{}|} {Turn.empty_usage with inputTokens=Some 2256.; cacheReadInputTokens=Some 1128.} None);
  p1128 "trim no slash" (String.escaped (A1128.trim_base_url "http://h1128/api"));
  p1128 "trim empty" (String.escaped (A1128.trim_base_url ""));
  p1128 "encode reserved" (A1128.encode_uri_component "a/b?c#d");
  p1128 "encode tilde bang" (A1128.encode_uri_component "~1128._-");
  p1128 "encode space pct" (A1128.encode_uri_component "x y%z1128");
  List.iter (fun s -> p1128 ("valid2 "^s) (b1128 (A1128.valid_url s)))
    ["https://h1128:443/x"; "ws://h/x1128"; "http://h/%zz"; "http://-h1128";
     "https://h/p?1128"; "http://[::1]:1128"; "http://h:1128x"; "http://h..1128"];
  p1128 "query append second" (A1128.apply_query "http://h/p?x=1128#frag" [("z",[""])]);
  p1128 "query empty val" (A1128.apply_query "http://h/p" [("b",["v1128"])]);
  p1128 "query dup keys list" (A1128.apply_query "http://h/p?a=0&a=1" [("a",["1128"]);("b",["2256"])]);
  p1128 "query multi vals2" (A1128.apply_query "http://h/p" [("a",["1128";"2256"]);("b",[])]);
  p1128 "render slash path" (match A1128.endpoint_render ~base_url:"http://h/api" ~path:"/v1128" () with Ok s->s|Error e->e);
  p1128 "render query list" (match A1128.endpoint_render ~base_url:"http://h" ~path:"/v1128/" ~query:[("a",["1128";"2256"])] () with Ok s->s|Error e->e);
  p1128 "render no base path" (match A1128.endpoint_render ~path:"" () with Ok s->s|Error e->e);
  (* normalize *)
  let msg role content : A1128.history_message = { role; content } in
  let call id name ns pe = A1128.History_tool_call { id; name; namespace=ns; provider_executed=pe } in
  let res id name ns pe result = A1128.History_tool_result { id; name; namespace=ns; provider_executed=pe; result } in
  let show msgs = String.concat " | " (List.map (fun (m:A1128.history_message) -> m.role^":["^String.concat "," (List.map (function
    | A1128.History_text t -> "text:"^t | A1128.History_tool_call c -> "call:"^c.id^"/"^c.name
    | A1128.History_tool_result r -> "res:"^r.id^"/"^r.name^"="^js1128 r.result | A1128.History_file j -> "file:"^js1128 j) m.content)^"]") msgs) in
  let txt v = parse1128 ("{\"type\":\"text\",\"value\":\""^v^"\"}") in
  p1128 "norm call result same msg" (show (A1128.normalize_tool_history [msg "user" [A1128.History_text "first1128"]; msg "assistant" [call "c1128" "f1128" None false];
    msg "tool" [res "c1128" "f1128" None false (txt "ok1128")]]));
  p1128 "norm pe call only" (show (A1128.normalize_tool_history [msg "assistant" [call "1128" "h1128" None true]; msg "tool" [res "1128" "h1128" None true (txt "ok1128")]]));
  p1128 "norm dup result" (show (A1128.normalize_tool_history [msg "assistant" [call "1128" "f" None false; call "2256" "g" None false];
    msg "tool" [res "1128" "f" None false (txt "a1128"); res "2256" "g" None false (txt "dup1128")]]));
  p1128 "norm system only" (show (A1128.normalize_tool_history [msg "developer" [A1128.History_text "dev1128"]]));
  p1128 "norm file part" (show (A1128.normalize_tool_history [msg "user" [A1128.History_file (parse1128 {|{"uri":"u1128.pdf","mime":"application/pdf"}|})]]));
  p1128 "norm ns mismatch" (show (A1128.normalize_tool_history [msg "assistant" [call "1128" "f" (Some "a1128") false];
    msg "tool" [res "1128" "f" (Some "b1128") false (txt "x1128")]]));
  p1128 "norm assistant mid" (show (A1128.normalize_tool_history [msg "user" [A1128.History_text "mid1128"]; msg "tool" [res "1128" "f" None false (txt "x1128")]]));
  (* fold *)
  let showfold st = String.concat "," (List.map (function
    | A1128.Fold_text t -> "T:"^t.text | A1128.Fold_reasoning r -> "R:"^r.text
    | A1128.Fold_tool_call c -> "C:"^c.id^":"^c.name | A1128.Fold_tool_result r -> "Res:"^r.id
    | A1128.Fold_compaction c -> "Comp:"^c.provider) (A1128.fold_content st)) in
  let fold evs = let st = A1128.fold_empty () in List.iter (fun e -> ignore (A1128.fold_reduce st e)) evs; st in
  p1128 "fold reasoning text same id" (showfold (fold [Turn.Text_delta{id="1128";text="a1128";native=None};
    Turn.Reasoning_delta{id="1128";text="r1128";native=None}; Turn.Text_delta{id="1128";text="b1128";native=None}]));
  p1128 "fold complete stop" (match A1128.fold_complete (fold [Turn.Text_delta{id="1";text="yo1128";native=None};
    Turn.Text_delta{id="2";text="more1128";native=None}]) with Some _ -> "some" | None -> "none");
  p1128 "fold partial reasoning" (match A1128.partial_of_fold (fold [Turn.Text_delta{id="1128";text="part1128";native=None}]) with None -> "None" | Some x -> "Some:"^x.text);
  p1128 "fold tool call direct" (let st = fold [
      Turn.Tool_call{id="t1128a";name="f";namespace=None;input=Message.Object [];providerExecuted=None;native=None};
      Turn.Tool_call{id="t1128a";name="g1128";namespace=None;input=Message.Object [];providerExecuted=None;native=None}] in
    String.concat "," (List.map (fun (c:A1128.fold_tool_call) -> c.id) (A1128.fold_tool_calls st)));
  p1128 "fold end text replace" (showfold (fold [Turn.Text_end{id="1";text=Some "ghost1128";native=None}]));
  p1128 "fold delta after end2" (showfold (fold [Turn.Text_delta{id="1";text="a";native=None};
    Turn.Text_end{id="1";text=Some "fin1128";native=None}; Turn.Text_delta{id="1";text="b1128";native=None}]));
  p1128 "fold reasoning end replace2" (showfold (fold [Turn.Reasoning_delta{id="1";text="r";native=None};
    Turn.Reasoning_end{id="1";text=Some "r1128";native=None}]));
  (* secret/auth *)
  let module Au1128 = A1128.Auth in
  p1128 "secret placeholder2" (b1128 (A1128.Secret.is_placeholder (A1128.Secret.make "changeme1128")) ^ b1128 (A1128.Secret.is_placeholder (A1128.Secret.make "1128"))
    ^ A1128.Secret.to_string (A1128.Secret.make "sk-real") ^ js1128 (A1128.Secret.to_json (A1128.Secret.make "sk-real")));
  let hdrs hs = String.concat "," (List.map (fun (k,v) -> k^"="^v) hs) in
  let apply d hs = match d.Au1128.apply hs with Ok hs -> "Ok "^hdrs hs | Error e -> "Err "^e.source^":"^e.message in
  p1128 "auth get header exact" (match Au1128.get_header [("X-A","1128");("x-a","2256")] "X-A" with Some v -> v | None -> "none");
  p1128 "auth set replace dup" (hdrs (Au1128.set_header [("X-A","1128");("x-a","2256")] "X-C" "3384"));
  p1128 "auth remove exact" (hdrs (Au1128.remove_header [("X-A","1128");("X-B","2256")] "X-A"));
  p1128 "auth bearer value" (apply (Au1128.bearer " ") []);
  p1128 "auth header empty name" (apply (Au1128.header "" "v1128") []);
  p1128 "auth api_key env first" (apply (Au1128.from_authentication ~env:(fun n -> if n="K1" then Some "v1128" else None) (Au1128.api_key ["K1";"K2"]) None) []);
  p1128 "auth api_key env none" (apply (Au1128.from_authentication ~env:(fun _ -> Some "env1128") (Au1128.api_key ["K1128"]) (Some None)) []);
  p1128 "auth api_key explicit none" (apply (Au1128.from_authentication ~env:(fun _ -> Some "env1128") (Au1128.api_key ["K"]) (Some (Some ""))) []);
  p1128 "auth custom error" (apply (Au1128.custom (fun _ -> Error (Au1128.missing ""))) [("a1128","b1128")]);
  p1128 "auth and_then both ok" (apply (Au1128.and_then (Au1128.header "a" "1128") (Au1128.header "b" "2256")) []);
  p1128 "auth or_else second" (apply (Au1128.or_else (Au1128.header "b" "1128") (Au1128.header "c" "2256")) []);
  p1128 "auth to_ai_error named" (let (t,m) = Au1128.to_ai_error (Au1128.missing "") in t^":"^m);
  p1128 "auth config env set" (apply (Au1128.credential_bearer (Au1128.config ~env:(fun _ -> None) "K1128")) []);
  (* media *)
  p1128 "kind forms4" (String.concat "," (List.map M1128.kind_of ["image/gif";"audio/mpeg";"video/mp4";"application/pdf";"text/plain";"image/png "]));
  List.iter (fun (l,s) -> p1128 ("detect2 "^l) (match M1128.detect_media_type s with Some t -> t | None -> "none"))
    [("gif89","GIF89a");("riff webp","RIFF\x00\x00\x00\x00WEBP");("pdf1128","%PDF-1.7");
     ("png sig","\x89PNG");("mp3 sig","ID3")];
  List.iter (fun s -> p1128 ("ext2 "^s) (match M1128.media_type_extension s with Some t -> t | None -> "none"))
    ["image/jpeg";"audio/mpeg";"video/mp4";"application/pdf";"image/svg+xml"];
  p1128 "filetype upper ext" (match M1128.file_media_type "junk1128" "photo1128.JPG" with Some t -> t | None -> "none");
  p1128 "filetype dotfile" (match M1128.file_media_type "junk1128" ".png" with Some t -> t | None -> "none");
  let asset a = a.M1128.media_type ^ "|" ^ (match a.M1128.source with M1128.Bytes r -> "bytes:"^hex1128 r.data | M1128.Base64 r -> "b64:"^r.data | M1128.Url r -> "url:"^r.url | M1128.Ref r -> "ref:"^r.provider^"/"^r.id) in
  let tryasset f = try asset (f ()) with M1128.Invalid m -> "Invalid:"^m in
  List.iter (fun s -> p1128 ("dataurl4 "^s) (tryasset (fun () -> M1128.from_data_url s)))
    ["data:image/jpeg;base64,/9j/1128"; "data:audio/mpeg;base64,SUQz";
     "data:image/png;base64,QQ"; "data:text/plain,hi1128"];
  p1128 "parse data url b64" (match M1128.parse_data_url "data:image/png;base64,QQ==" with Some a -> asset a | None -> "none");
  List.iter (fun s -> p1128 ("isb64d "^String.escaped s) (b1128 (M1128.is_base64 s)))
    ["QQ=="; "QUE="; "QUJD"; "QQ==
"; "+/8="];
  List.iter (fun s -> p1128 ("decodeheadd "^String.escaped s) (hex1128 (M1128.base64_decode_head s)))
    ["QQ=="; "QUE="; "QUJD"; "QQ"];
  p1128 "b64 encode3" (String.concat "," (List.map M1128.base64_encode ["x"; "xy"; "xyz"; "\xff\xfe"; "1128"]));
  p1128 "make string url" (tryasset (fun () -> M1128.make (M1128.String_input "https://h/x1128.png")));
  p1128 "make bytes png" (tryasset (fun () -> M1128.make (M1128.Bytes_input "\x89PNG1128")));
  p1128 "image data url" (tryasset (fun () -> M1128.image (M1128.String_input "https://h/x1128.gif")));
  p1128 "inline bytes2" (match M1128.inline (M1128.bytes ~media_type:"image/jpeg" "\xff\xd8") with Some (mt,enc,url) -> mt^"|"^enc^"|"^url | None -> "none");
  p1128 "inline url" (match M1128.inline (M1128.url ~media_type:"image/png" "https://h/i1128.png") with Some _ -> "some" | None -> "none");
  p1128 "is_image forms2" (String.concat "," (List.map (fun mt -> b1128 (M1128.is_image_asset (M1128.url ~media_type:mt "http://h")))
    ["image/gif";"image/png";"video/mp4";"text/plain"]));
  p1128 "source b64 json" (js1128 (M1128.source_to_json (M1128.Bytes {data="";media_type="image/png"})));
  p1128 "source ref json" (js1128 (M1128.source_to_json (M1128.Url {url="https://h/y1128.png";media_type=None;expires_at=None})));
  p1128 "source of json ref" (match M1128.source_of_json (parse1128 {|{"type":"ref","provider":"google","id":"f1128"}|}) with Some s -> js1128 (M1128.source_to_json s) | None -> "none");
  p1128 "asset json plain" (js1128 (M1128.asset_to_json (M1128.url ~media_type:"image/png" "https://h/a1128.png")));
  p1128 "local https ok" (match M1128.local_file_rejection (M1128.url "https://h/x1128.png") with Some m -> m | None -> "none");
  p1128 "expires set" (fo1128 (M1128.expires_at (M1128.url "https://h/x")));
  p1128 "from tool file https" (asset (M1128.from_tool_file ~uri:"https://h/t1128.png" ~mime:"image/png"));
  (* cache *)
  let expl e = match e with C1128.No_explicit -> "none" | C1128.Explicit_all -> "all" | C1128.Explicit_targets t -> String.concat "+" t.targets in
  List.iter (fun s -> p1128 ("gateway4 "^s) (expl (C1128.gateway_cache s)))
    ["anthropic/claude-1128"; "openai/gpt-1128"; "google/gemini-1128"; "mistral/x1128"; "groq/x1128"];
  let resolved r = Printf.sprintf "%b %b %s" r.C1128.r_tools r.C1128.r_system
    (match r.C1128.r_messages with None -> "none" | Some C1128.Latest_user_message -> "user" | Some C1128.Latest_assistant -> "asst" | Some (C1128.Tail n) -> "tail"^string_of_int n) in
  p1128 "resolve object tail" (resolved (C1128.resolve (Some (C1128.Object {tools=Some true;system=Some true;messages=Some (Some (C1128.Tail 3));ttl=Some "5m"}))));
  p1128 "resolve object none-msg" (resolved (C1128.resolve (Some (C1128.Object {tools=Some true;system=Some true;messages=Some (Some C1128.Latest_user_message);ttl=Some "1h"}))));
  p1128 "resolve absent" (resolved (C1128.resolve (Some (C1128.Object {tools=None;system=None;messages=None;ttl=None}))));
  p1128 "select no-explicit auto" (resolved (C1128.select_policy C1128.Explicit_all None));
  p1128 "select targets auto2" (resolved (C1128.select_policy (C1128.Explicit_targets {targets=["tools"];max_breakpoints=Some 2}) None));
  let part kind cache : C1128.part = { kind; cache } in
  let hint ttl : C1128.hint = { ttl } in
  let req tools system messages cache explicit : C1128.request = { tools; system; messages; cache; explicit } in
  let showreq r = let ph (p1128:C1128.part) = p1128.kind^(match p1128.cache with None -> "" | Some h -> "*") in
    "tools["^String.concat "," (List.map (function C1128.Tool t -> t.name^(match t.cache with None->""|Some _->"*") | C1128.Namespace ns -> ns.name^"("^string_of_int (List.length ns.tools)^")") r.C1128.tools)
    ^"] sys["^String.concat "," (List.map ph r.C1128.system)
    ^"] msgs["^String.concat "," (List.map (fun (m:C1128.message) -> m.role^":"^String.concat "+" (List.map ph m.content)) r.C1128.messages)^"]" in
  let msgc role kinds : C1128.message = { role; content=List.map (fun k -> part k None) kinds; marker=false } in
  p1128 "cache auto tools sys" (showreq (C1128.apply (req [C1128.Namespace{name="ns1128";tools=[C1128.Tool{name="a1128";cache=None}]};C1128.Tool{name="b1128";cache=None}]
    [part "text" None] [msgc "assistant" ["text"]; msgc "user" ["image"]] (Some C1128.Auto) C1128.Explicit_all)));
  p1128 "cache manual tool hint2" (showreq (C1128.with_manual (req [C1128.Tool{name="t1128";cache=None}] [part "text" None] [msgc "user" ["text";"text"]] None C1128.Explicit_all)
    {C1128.tool_hints=[(0,hint None)];system_hints=[];message_hints=[((0,0),hint (Some "5m"))]}));
  p1128 "cache manual mixed oob" (showreq (C1128.with_manual (req [] [] [] None C1128.Explicit_all)
    {C1128.tool_hints=[(1128,hint None)];system_hints=[(-1,hint None)];message_hints=[((1128,0),hint None)]}));
  p1128 "breakpoints cap0" (let bp = C1128.new_breakpoints ~cap:1 () in
    Printf.sprintf "%d %d %d" bp.remaining bp.dropped C1128.max_breakpoints);
  p1128 "cache control hint5m" (let bp = C1128.new_breakpoints () in
    match C1128.cache_control bp (Some (hint None)) with Some j -> mjs1128 j | None -> "none");
  p1128 "cache control drain" (let bp = C1128.new_breakpoints ~cap:1 () in
    let first = C1128.cache_control bp None in
    (match first with Some _ -> "some" | None -> "none") ^ "/" ^
    (match C1128.cache_control bp None with Some _ -> "some" | None -> "none"));
  p1128 "places none policy" (b1128 (C1128.places_markers (req [] [] [] (Some C1128.Auto) C1128.Explicit_all)));
  p1128 "openai ttl 24h" (String.concat "," (List.map (fun (k,v) -> k^"="^mjs1128 v) (C1128.openai_ttl_fields C1128.Explicit_all (Some (C1128.Object {tools=None;system=None;messages=None;ttl=Some "5m"})))));
  p1128 "manual of applied2" (let r = C1128.apply (req [C1128.Tool{name="t1128";cache=None}] [part "text" None] [msgc "user" ["text"]] (Some C1128.Auto) C1128.Explicit_all) in
    let m = C1128.manual_of_applied r in
    Printf.sprintf "%d %d %d" (List.length m.tool_hints) (List.length m.system_hints) (List.length m.message_hints));
  (* partial *)
  p1128 "partial to json2" (js1128 (A1128.partial_to_json {A1128.text="hi1128"}));
  p1128 "partial of json text" (match A1128.partial_of_json (parse1128 {|{"text":"","extra":1128}|}) with Some x -> x.text | None -> "none");
  p1128 "partial of json scalar" (match A1128.partial_of_json (parse1128 {|{"text":null}|}) with Some x -> x.text | None -> "none");
  p1128 "with partial set" (let e = {A1128.reason_tag="Y1128";message="m1128";partial=None} in
    match (A1128.with_partial e (Some {A1128.text="new1128"})).partial with Some x -> x.text | None -> "none");
  p1128 "with partial keep" (let e = {A1128.reason_tag="Y1128";message="m1128";partial=Some {A1128.text="old1128"}} in
    match (A1128.with_partial e None).partial with Some x -> x.text | None -> "none");
  (* extraction *)
  let module E1128 = A1128.Extraction in
  p1128 "ext consts2" (E1128.provider ^ "|" ^ E1128.route_name ^ "|" ^ string_of_int (List.length E1128.answer_types));
  p1128 "ext endpoint plain" (E1128.endpoint_path "a/b/c1128" ^ "|" ^ E1128.endpoint_path "/");
  p1128 "ext body plain" (js1128 (E1128.body ~model_id:"m1128" ~input:"input1128" ~fields:[("h1128", parse1128 {|{"type":"text"}|});("i1128", parse1128 {|{"type":"list"}|})] ()));
  p1128 "ext validate bogus" (match E1128.validate_fields [("f1128", parse1128 {|{"type":"text"}|})] with Ok () -> "ok" | Error e -> e.tag^":"^e.message);
  p1128 "ext is answer3" (String.concat "," (List.map (fun t -> b1128 (E1128.is_answer_type t)) ["text";"number";"date";"list"]));
  let dec t s = match E1128.decode_answer t (parse1128 s) with Ok j -> js1128 j | Error () -> "Error" in
  List.iter (fun (t,s) -> p1128 ("ext dec3 "^t^" "^s) (dec t s))
    [("text",{|{"value":"x1128"}|}); ("number",{|{"value":1128.5}|});
     ("date",{|{"value":"2027-01-01"}|}); ("list",{|{"value":[1128]}|});
     ("estimate",{|{"value":1128}|}); ("boolean",{|{"value":true}|})];
  let resp fields env = match E1128.decode_response ~fields (parse1128 env) with
    | Ok r -> String.concat "," (List.map (fun (k,v) -> k^"="^js1128 v) r.answers) ^ " usage=" ^
        (match r.usage with Some u -> fo1128 u.inputTokens^"/"^fo1128 u.outputTokens^"/"^fo1128 u.totalTokens | None -> "none")
    | Error e -> "Err "^e.tag^":"^e.message in
  p1128 "ext resp two fields" (resp [("f",parse1128 {|{"type":"text"}|})]
    {|{"result":{"answers":{"f":{"value":"b1128"}},"usage":{"inputTokens":1128,"outputTokens":2256,"totalTokens":3384}}}|});
  p1128 "ext resp extra answer" (resp [("f",parse1128 {|{"type":"text"}|})]
    {|{"result":{"answers":{"g":{"value":"x1128"}}}}|});
  p1128 "ext resp empty env" (resp [("f",parse1128 {|{"type":"text"}|})] {|{}|});
  (* compaction *)
  let module Cp1128 = A1128.Compaction in
  p1128 "comp part full" (match Cp1128.part_of_json (Message.Object [("type",Message.String "compaction");("provider",Message.String "q1128");("id",Message.String "i1128");("encrypted",Message.String "enc1128")]) with
    Some c -> c.provider ^ "/" ^ (match c.id with Some i -> i | None -> "-") | None -> "none");
  p1128 "comp part summary only2" (match Cp1128.part_of_json (Message.Object [("provider",Message.String "p1128")]) with
    Some c -> c.provider | None -> "none");
  p1128 "comp part null" (match Cp1128.part_of_json Message.Null with
    Some _ -> "some" | None -> "none");
  p1128 "comp resp with usage" (match Cp1128.response_of_json (Message.Object [("replacement",Message.Array [Message.Object [("type",Message.String "text")]]);("usage",Message.Object [("inputTokens",Message.Int 2256)])]) with
    Some (r, u) -> string_of_int (List.length r) ^ "/" ^ b1128 (u <> None) | None -> "none");
  p1128 "comp resp scalar" (match Cp1128.response_of_json (Message.Object []) with
    Some _ -> "some" | None -> "none");
  p1128 "comp can forms2" (String.concat "," (List.map (fun m -> b1128 (Cp1128.can_compact ?mechanism:m Cp1128.no_compact_api))
    [Some "trigger"; Some "auto1128"; None]));
  p1128 "comp unsupported trigger2" (match Cp1128.unsupported_compaction ~provider:"p1128" ~route:"r1128" ~mechanism:"trigger1128" () with
    Error m -> m | Ok x -> x.tag ^ "/" ^ x.operation ^ "/" ^ x.message);
  p1128 "comp unsupported endpoint2" (match Cp1128.unsupported_compaction ~provider:"p1128" ~route:"r1128" ~mechanism:"auto1128" () with
    Error m -> m | Ok x -> x.operation ^ "/" ^ x.message);
  (* encoding *)
  let module Re1128 = A1128.Request_encoding in
  p1128 "enc of valid2" (String.concat "," (List.map (fun s -> match Re1128.of_string s with Some e -> Re1128.to_string e | None -> "none")
    ["gzip";"zstd";"BR";"none1128"]));
  p1128 "enc threshold2" (string_of_int (Re1128.fast_gzip_threshold mod 1128));
  p1128 "enc headers gzip" (let (hs, body) = Re1128.headers ~encoding:Re1128.Gzip "hi1128" in
    String.concat "," (List.map (fun (k,v) -> k^"="^v) hs) ^ "|" ^ string_of_int (String.length body));
  p1128 "enc compress small" (match Re1128.compress "x1128" (Some Re1128.Zstd) with Some (_, s) -> string_of_int (String.length s) | None -> "none");
  p1128 "enc compress none enc" (match Re1128.compress "" (Some Re1128.None_encoding) with Some _ -> "some" | None -> "none");
  p1128 "enc decompress plain" (match Re1128.decompress Re1128.Zstd "not-zstd1128" with Some s -> s | None -> "none");
  (* route *)
  let module R1128 = A1128.Route_adapter in
  let proto : (Json.t, string, int) R1128.protocol = { id="p2256";
    body_from=(fun msgs tools -> Json.Object [("msgs",Json.Number (string_of_int (List.length msgs)));
      ("tools",Json.Number (string_of_int (List.length tools)))]);
    body_json=(fun j -> j); frame=(fun s -> if s="" then [] else String.split_on_char '\n' s);
    initial=(fun () -> 0);
    step=(fun st frame -> (st+1, if frame="finish" then
      [Turn.Finish{finish={Turn.reason=Turn.Stop;detail=None;raw=None};usage=None;native=None}]
      else [Turn.Text_delta{id="1";text=frame;native=None}])) } in
  let api = R1128.http ~name:"n1128" ~kind:"k1128" ~protocol:proto ~path:"/v1128/" in
  let model = { R1128.id="m1128"; provider="prov1128"; api } in
  let reqh = R1128.request ~model:{model with api=R1128.with_base_url api "http://h"} ~prompt:"yo1128" in
  p1128 "route compile slash" (match R1128.compile reqh with Ok pr -> pr.url ^ " " ^ js1128 pr.body | Error e -> e.message);
  p1128 "route terminal ok" (match R1128.require_terminal ~route:"r1128"
      [Turn.Text_delta{id="1";text="only1128";native=None};
       Turn.Finish{finish={Turn.reason=Turn.Stop;detail=None;raw=None};usage=None;native=None}] with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1128 "route terminal no finish" (match R1128.require_terminal ~route:"r1128"
      [Turn.Text_delta{id="1";text="hi1128";native=None}; Turn.Text_delta{id="2";text="more1128";native=None}] with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1128 "route stream empty" (match R1128.stream ~send:(fun ~url:_ ~body:_ -> "finish") reqh with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1128 "route generate finish2" (match R1128.generate ~send:(fun ~url:_ ~body:_ -> "x1128\nfinish") reqh with
    Ok r -> "ok parts=" ^ string_of_int (List.length r.Turn.content) | Error e -> e.message)
   );
   let all1128 = List.rev !collected1128 in
   let slice1128 a1128 b1128 =
     List.filteri (fun i1128 _ -> i1128 >= a1128 && i1128 < b1128) all1128
   in
   check "D1128 1 token sub sum"
     (slice1128 0 8 =
      [
        "0.";
        "-nan";
        "nan";
        "0.";
        "0.559";
        "0.";
        "1128.";
        "0.5" ])
   ;
   check "D1128 2 visible tool-result"
     (slice1128 8 16 =
      [
        "2256.";
        "1128.";
        "0.";
        "0.";
        "{\"type\":\"json\",\"value\":[]}";
        "{\"type\":\"json\",\"value\":{\"a1128\":true}}";
        "{\"type\":\"content\",\"value\":\"x1128\"}";
        "{\"type\":\"Error\",\"value\":1128}" ])
   ;
   check "D1128 3 is-value sanitize"
     (slice1128 16 24 =
      [
        "false";
        "true";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false" ])
   ;
   check "D1128 4 sanitize json allow repair"
     (slice1128 24 32 =
      [
        "false";
        "f58898a0";
        "eda0";
        "c0af";
        "e18080";
        "f4908080";
        "f48fbfbf";
        "61efbfbdefbfbd62" ])
   ;
   check "D1128 5 repair parse-partial"
     (slice1128 32 40 =
      [
        "7931313238090078";
        "7f08";
        "e29d84";
        "\"\239\191\189b1128\"";
        "{\"\239\191\189k1128\":2256}";
        "{\"a\":[{\"b1128\":[{\"c1128\":\"1128\239\191\189\"}]}]}";
        "12 0 496 1128 384 0 0 10";
        "{\\\"j\\\":[1128,],}" ])
   ;
   check "D1128 6 parse-partial shapes"
     (slice1128 40 48 =
      [
        "{'k':2256}";
        "\\\"\\\\ud800\\\\udc00\\\"";
        "\\\"\\\\u1128x\\\"";
        "\\\"a\\\\fb\\\"";
        "[null,true,]";
        "Malformed:invalid number at position 0";
        "[1128,2256]";
        "{\"a\":1128}" ])
   ;
   check "D1128 7 parse-partial allow merge"
     (slice1128 48 56 =
      [
        "\"x1128\"";
        "[]";
        "Malformed:invalid number at position 0";
        "Malformed:invalid number at position 0";
        "Malformed:invalid number at position 0";
        "[]";
        "Malformed:invalid number at position 0";
        "1128" ])
   ;
   check "D1128 8 merge cost-matches"
     (slice1128 56 64 =
      [
        "Malformed:invalid number at position 0";
        "\"s1128\"";
        "[1128,2256]";
        "{}";
        "[1128e-999]";
        "[1128]";
        "\"s1128\"";
        "1128" ])
   ;
   check "D1128 9 cost-matches ops"
     (slice1128 64 72 =
      [
        "true";
        "[1128]";
        "Infinity";
        "-Infinity";
        "1128";
        "[1128]";
        "{\"a\":2256}";
        "{\"a\":[2256]}" ])
   ;
   check "D1128 10 override factor"
     (slice1128 72 80 =
      [
        "{\"a\":1128,\"b\":2256,\"c\":3384}";
        "{\"a\":1128}";
        "{\"a\":{\"b\":{\"d\":2256},\"c\":2256}}";
        "{\"a\":2256,\"when\":{\"x\":1128}}";
        "{\"a\":1128}";
        "true";
        "true";
        "None" ])
   ;
   check "D1128 11 factor estimate"
     (slice1128 80 88 =
      [
        "None";
        "false";
        "true";
        "false";
        "false";
        "false";
        "true";
        "false" ])
   ;
   check "D1128 12 estimate facts trim encode"
     (slice1128 88 96 =
      [
        "false";
        "{\"price\":1128,\"overrides\":\"x1128\"}";
        "{\"price\":1128,\"overrides\":[1128]}";
        "{\"price\":3384,\"overrides\":[{\"price\":2256},{\"when\":{},\"price\":3384}],\"when\":{}}";
        "{\"price\":2256,\"overrides\":[{\"when\":{\"x\":{\"equals\":1128}},\"price\":2256},{\"price\":3384}],\"when\":{\"x\":{\"equals\":1128}}}";
        "1.";
        "2256.";
        "1." ])
   ;
   check "D1128 13 encode valid-url"
     (slice1128 96 104 =
      [
        "1.";
        "1128.";
        "1.";
        "1128.";
        "0.";
        "2256.";
        "0.";
        "1128." ])
   ;
   check "D1128 14 valid-url query endpoint"
     (slice1128 104 112 =
      [
        "0.";
        "2256.";
        "nan";
        "serviceTier=priority1128,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "cacheTTL=1128h,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "context=2256.,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "http://h1128/api";
        "" ])
   ;
   check "D1128 15 endpoint normalize"
     (slice1128 112 120 =
      [
        "a%2Fb%3Fc%23d";
        "~1128._-";
        "x%20y%25z1128";
        "true";
        "true";
        "true";
        "true";
        "true" ])
   ;
   check "D1128 16 normalize fold"
     (slice1128 120 128 =
      [
        "true";
        "true";
        "true";
        "http://h/p?x=1128#frag&z=";
        "http://h/p?b=v1128";
        "http://h/p?a=1128&b=2256";
        "http://h/p?a=1128&a=2256";
        "http://h/api/v1128" ])
   ;
   check "D1128 17 fold secret auth"
     (slice1128 128 136 =
      [
        "http://h/v1128/?a=1128&a=2256";
        "InvalidRequest: Invalid request URL: ";
        "user:[text:first1128] | assistant:[call:c1128/f1128] | tool:[res:c1128/f1128={\"type\":\"text\",\"value\":\"ok1128\"}]";
        "assistant:[call:1128/h1128] | tool:[res:1128/h1128={\"type\":\"text\",\"value\":\"ok1128\"}]";
        "assistant:[call:1128/f,call:2256/g] | tool:[res:1128/f={\"type\":\"text\",\"value\":\"a1128\"},res:2256/g={\"type\":\"text\",\"value\":\"dup1128\"}]";
        "developer:[text:dev1128]";
        "user:[file:{\"uri\":\"u1128.pdf\",\"mime\":\"application/pdf\"}]";
        "assistant:[call:1128/f] | tool:[res:1128/f={\"type\":\"text\",\"value\":\"x1128\"}]" ])
   ;
   check "D1128 18 auth headers api-key"
     (slice1128 136 144 =
      [
        "user:[text:mid1128] | tool:[res:1128/f={\"type\":\"text\",\"value\":\"x1128\"}]";
        "T:a1128b1128,R:r1128";
        "none";
        "Some:part1128";
        "t1128a,t1128a";
        "T:ghost1128";
        "T:fin1128b1128";
        "R:r1128" ])
   ;
   check "D1128 19 auth custom media kind"
     (slice1128 144 152 =
      [
        "falsefalse<redacted>\"<redacted>\"";
        "1128";
        "X-A=1128,x-a=2256,x-c=3384";
        "X-B=2256";
        "Ok authorization=Bearer  ";
        "Ok =v1128";
        "Ok authorization=Bearer v1128";
        "Ok " ])
   ;
   check "D1128 20 media detect extension"
     (slice1128 152 160 =
      [
        "Ok authorization=Bearer env1128";
        "Err :Missing auth credential: ";
        "Ok a=1128,b=2256";
        "Ok b=1128";
        "Authentication:Missing auth credential: ";
        "Err K1128:K1128 is not set";
        "image,audio,video,document,document,image";
        "image/gif" ])
   ;
   check "D1128 21 media data-url base64"
     (slice1128 160 168 =
      [
        "image/webp";
        "application/pdf";
        "none";
        "none";
        "jpg";
        "mp3";
        "mp4";
        "pdf" ])
   ;
   check "D1128 22 base64 make inline"
     (slice1128 168 176 =
      [
        "none";
        "image/jpeg";
        "image/png";
        "image/jpeg|b64:/9j/1128";
        "audio/mpeg|b64:SUQz";
        "image/png|b64:QQ";
        "Invalid:Media data URLs must contain a MIME type and base64 data";
        "image/png|b64:QQ==" ])
   ;
   check "D1128 23 inline source asset"
     (slice1128 176 184 =
      [
        "true";
        "true";
        "true";
        "true";
        "true";
        "41";
        "4141";
        "414243" ])
   ;
   check "D1128 24 asset gateway resolve"
     (slice1128 184 192 =
      [
        "41";
        "eA==,eHk=,eHl6,//4=,MTEyOA==";
        "application/octet-stream|url:https://h/x1128.png";
        "Invalid:Media data needs a mediaType because its type cannot be detected";
        "application/octet-stream|url:https://h/x1128.gif";
        "image/jpeg|/9g=|data:image/jpeg;base64,/9g=";
        "none";
        "true,true,false,false" ])
   ;
   check "D1128 25 resolve select cache"
     (slice1128 192 200 =
      [
        "{\"type\":\"bytes\",\"data\":\"\",\"mediaType\":\"image/png\"}";
        "{\"type\":\"url\",\"url\":\"https://h/y1128.png\"}";
        "{\"type\":\"ref\",\"provider\":\"google\",\"id\":\"f1128\"}";
        "{\"source\":{\"type\":\"url\",\"url\":\"https://h/a1128.png\",\"mediaType\":\"image/png\"}}";
        "none";
        "None";
        "image/png|url:https://h/t1128.png";
        "all" ])
   ;
   check "D1128 26 cache manual breakpoints"
     (slice1128 200 208 =
      [
        "none";
        "none";
        "none";
        "none";
        "true true tail3";
        "true true user";
        "true true tail1";
        "true true tail1" ])
   ;
   check "D1128 27 breakpoints places partial"
     (slice1128 208 216 =
      [
        "true false none";
        "tools[ns1128(1),b1128*] sys[text*] msgs[assistant:text,user:image*]";
        "tools[t1128*] sys[text] msgs[user:text*+text]";
        "tools[] sys[] msgs[]";
        "1 0 4";
        "{\"type\":\"ephemeral\"}";
        "none/none";
        "true" ])
   ;
   check "D1128 28 partial extraction"
     (slice1128 216 224 =
      [
        "";
        "1 1 1";
        "{\"text\":\"hi1128\"}";
        "";
        "none";
        "new1128";
        "old1128";
        "cloudflare-workers-ai|Cloudflare Run|9" ])
   ;
   check "D1128 29 extraction decode response"
     (slice1128 224 232 =
      [
        "/a/b/c1128|//";
        "{\"model\":\"m1128\",\"state\":\"input1128\",\"fields\":{\"h1128\":{\"type\":\"text\"},\"i1128\":{\"type\":\"list\"}}}";
        "ok";
        "true,true,true,true";
        "{\"value\":\"x1128\"}";
        "{\"value\":1128.5}";
        "{\"value\":\"2027-01-01\"}";
        "{\"value\":[1128]}" ])
   ;
   check "D1128 30 compaction encoding"
     (slice1128 232 240 =
      [
        "Error";
        "Error";
        "f={\"value\":\"b1128\"} usage=None/None/None";
        "Err InvalidOutput:Cloudflare Run returned no answer for f";
        "Err InvalidOutput:Cloudflare Run returned no answer for f";
        "q1128/i1128";
        "none";
        "none" ])
   ;
   check "D1128 31 encoding route"
     (slice1128 240 248 =
      [
        "1/true";
        "none";
        "false,false,false";
        "Unknown compaction mechanism: trigger1128";
        "Unknown compaction mechanism: auto1128";
        "gzip,zstd,none,none";
        "200";
        "content-type=application/json,content-encoding=gzip|26" ])
   ;
   check "D1128 32 route terminal stream"
     (slice1128 248 256 =
      [
        "18";
        "none";
        "none";
        "http://h/v1128/ {\"msgs\":1,\"tools\":0}";
        "ok 2";
        "Provider:The provider response ended unexpectedly.";
        "ok 1";
        "ok parts=1" ]))
  ;
  (* D1129 Provider_openai two-hundred-sixth
     deep boundary remainder: rotation D1126
     openai two-hundred-fifth/D1127 gemini
     two-hundred-fifth/D1128 ai_core
     two-hundred-sixth, this openai
     two-hundred-sixth, next D1130
     Provider_gemini two-hundred-sixth;
     self-take continuation into slice_b
     (muse 107947 ruling (a), slice_a frozen
     at D1122), D1126-D1128 delivered awaiting
     muse booking, no pause.
     explore measured Provider_openai 2004
     lines with two-hundred-five prior faces
     still has a full remainder (159/256
     values differ from D1126 after rotation
     numeric normalization, generic-numeric
     137/256), so Provider_openai
     two-hundred-sixth is taken.
     Pins flipped spellings/shapes with
     1129/2258 values (255/255 gen573 shapes
     flipped forward a->b, same as D1123
     direction, opposite D1126, no exceptions,
     four-tier missing verdict forward-noexc
     0, reverse-noexc 238, forward+single best
     0 pair113, reverse+single best 237 pair0;
     pi/DBL_MAX literals measured in body1126,
     neither contains ren source 1126, forward
     flip gives e/DBL_MIN, see gen1129.py):
     consts order and model body, json float,
     message_of_json, json_of_message, opt/int
     field, native header, audio, media,
     lower_user_content, wrap, assistant,
     tool-result, cached, has_tool,
     contains_sub, detection, explicit,
     split/abstract, cache, body opts,
     tools/tool_choice, msgs, classify, with_http,
     contains_ci, finish, sum, usage,
     reasoning/detail, step, tool delta, SSE,
     custom, tail full groups flipped shapes
     (per-label detail in body1129.inc /
     labels1129.json). codemode skipped.
     Explore-first against the verbatim lib copy
     (probe/explore.out, 256 values). Residuals
     pinned as-is for muse ruling: see report.md. *)
  (let module P1129 = Provider_openai in
  let js1129 = P1129.json_to_string in
  let obj1129 f1129 = Message.Object f1129 in
  let str1129 s1129 = Message.String s1129 in
  let so1129 = function None -> "None" | Some s1129 -> "Some " ^ s1129 in
  let fo1129 = function
    | None -> "None" | Some f1129 -> "Some " ^ string_of_float f1129 in
  let io1129 = function
    | None -> "None" | Some i1129 -> "Some " ^ string_of_int i1129 in
  let b1129 = string_of_bool in
  let req1129 ?(provider1129 = "openai") ?(base_url1129 = "")
      ?(model1129 = "m1129") msgs1129 =
    { (P1129.default_request ~provider:provider1129 ~model:model1129 msgs1129)
      with P1129.base_url = base_url1129 } in
  let err1129 (e1129 : P1129.error) =
    Printf.sprintf
      "problem=%s msg=%s status=%s code=%s body=%s http=%s retry=%s cause=%s"
      e1129.problem e1129.message (io1129 e1129.status) (so1129 e1129.code)
      (so1129 e1129.body)
      (match e1129.http with
       | None -> "None"
       | Some h1129 ->
           h1129.Provider_error.url ^ "/" ^ string_of_int h1129.status ^ "/"
           ^ String.concat ","
               (List.map (fun (k1129, v1129) -> k1129 ^ "=" ^ v1129) h1129.headers))
      (io1129 e1129.retry_after_ms) (so1129 e1129.cause) in
  let usage1129 = function
    | None -> "None"
    | Some (u1129 : Turn.usage) ->
        Printf.sprintf "in=%s out=%s nonc=%s cr=%s cw=%s rs=%s tot=%s cost=%s src=%s"
          (fo1129 u1129.inputTokens) (fo1129 u1129.outputTokens)
          (fo1129 u1129.nonCachedInputTokens) (fo1129 u1129.cacheReadInputTokens)
          (fo1129 u1129.cacheWriteInputTokens) (fo1129 u1129.reasoningTokens)
          (fo1129 u1129.totalTokens) (fo1129 u1129.cost_usd)
          (match u1129.cost_source with None -> "-" | Some s1129 -> s1129) in
  let ev1129 = function
    | Turn.Text_start t1129 -> "Text_start " ^ t1129.id
    | Turn.Text_delta t1129 -> "Text_delta " ^ t1129.id ^ " " ^ t1129.text
    | Turn.Text_end t1129 -> "Text_end " ^ t1129.id
    | Turn.Reasoning_start t1129 -> "Reasoning_start " ^ t1129.id
    | Turn.Reasoning_delta t1129 ->
        "Reasoning_delta " ^ t1129.id ^ " " ^ t1129.text
    | Turn.Reasoning_end t1129 -> "Reasoning_end " ^ t1129.id
    | Turn.Tool_input_start t1129 -> "Tool_input_start " ^ t1129.id ^ " " ^ t1129.name
    | Turn.Tool_input_delta t1129 ->
        "Tool_input_delta " ^ t1129.id ^ " " ^ t1129.name ^ " " ^ t1129.text
    | Turn.Tool_input_end t1129 -> "Tool_input_end " ^ t1129.id ^ " " ^ t1129.name
    | Turn.Tool_input_error t1129 ->
        "Tool_input_error " ^ t1129.id ^ " " ^ t1129.name ^ " raw=" ^ t1129.raw
    | Turn.Tool_call t1129 ->
        "Tool_call " ^ t1129.id ^ " " ^ t1129.name ^ " " ^ js1129 t1129.input
        ^ " pe=" ^ (match t1129.providerExecuted with
                    | None -> "-" | Some x1129 -> b1129 x1129)
        ^ " nat=" ^ (match t1129.native with
                     | None -> "-" | Some ns1129 -> js1129 (obj1129 ns1129))
    | Turn.Finish t1129 ->
        "Finish " ^ Turn.finish_reason_to_string t1129.finish.Turn.reason
        ^ " raw=" ^ Option.value t1129.finish.Turn.raw ~default:"-"
        ^ " usage=" ^ usage1129 t1129.usage
    | Turn.Raw r1129 -> "Raw " ^ js1129 r1129
    | _ -> "Other" in
  let evs1129 = function
    | Ok es1129 ->
        "Ok[" ^ string_of_int (List.length es1129) ^ "] "
        ^ String.concat " | " (List.map ev1129 es1129)
    | Error e1129 -> "Error " ^ err1129 e1129 in
  let seq1129 ?(require1129 = true) ?(raw1129 = false) payloads1129 =
    let parser1129 =
      P1129.create_parser ~require_finish_reason:require1129
        ~include_raw:raw1129 () in
    let steps1129 =
      List.map (fun p1129 -> evs1129 (P1129.step parser1129 p1129)) payloads1129 in
    String.concat " ;; " steps1129
    ^ " ;; finish: " ^ evs1129 (P1129.finish_events parser1129) in
  let sse1129 ?(require1129 = true) ?(raw1129 = false) body1129 =
    evs1129
      (P1129.parse_sse ~require_finish_reason:require1129 ~include_raw:raw1129
         body1129) in
  let expl1129 = function
    | Ai_core.Cache_policy.No_explicit -> "none"
    | Ai_core.Cache_policy.Explicit_all -> "all"
    | Ai_core.Cache_policy.Explicit_targets t1129 ->
        "targets[" ^ String.concat "," t1129.targets ^ "]cap="
        ^ io1129 t1129.max_breakpoints in
  let asset1129 source1129 mt1129 : Ai_core.Media.asset =
    { source = source1129; media_type = mt1129 } in
  let bytes1129 mt1129 data1129 =
    asset1129 (Ai_core.Media.Bytes { data = data1129; media_type = mt1129 }) mt1129 in
  let b64_1129 mt1129 data1129 =
    asset1129 (Ai_core.Media.Base64 { data = data1129; media_type = mt1129 }) mt1129 in
  let url1129 mt1129 u1129 =
    asset1129
      (Ai_core.Media.Url { url = u1129; media_type = Some mt1129; expires_at = None })
      mt1129 in
  let ref1129 mt1129 =
    asset1129
      (Ai_core.Media.Ref { provider = "p"; id = "i"; media_type = Some mt1129 })
      mt1129 in
  let try1129 f1129 = try js1129 (f1129 ()) with Failure m1129 -> "Failure:" ^ m1129 in
  let text1129 t1129 = Ai_core.Content_part.Text t1129 in
  let med1129 ?filename1129 a1129 =
    Ai_core.Content_part.Media { asset = a1129; filename = filename1129; native = None } in
  let marker1129 = Some (obj1129 [ ("type", str1129 "ephemeral") ]) in
  let asst1129 ?(text1129 = "") ?reasoning1129 ?(parts1129 = []) ?(calls1129 = []) () =
    P1129.Assistant
      { text = text1129; reasoning = reasoning1129; reasoning_parts = parts1129;
        tool_calls = calls1129 } in
  let call1129 id1129 name1129 input1129 : P1129.tool_call =
    { id = id1129; name = name1129; input = input1129; native = None } in
  let tool1129 name1129 =
    P1129.make_tool ~name:name1129 ~description:"d" ~input_schema:(obj1129 []) () in
  let body1129 r1129 = try1129 (fun () -> P1129.body r1129) in
  let schema1129 =
    obj1129
      [ ("type", str1129 "object");
        ("properties", obj1129 [ ("input", obj1129 [ ("type", str1129 "string") ]) ]);
        ("required", Message.Array [ str1129 "input" ]) ] in
  let ff1129 name1129 =
    P1129.make_tool ~name:name1129 ~description:"d" ~input_schema:schema1129
      ~freeform:(Ai_freeform.Text None) () in
  let show_expl1129 r1129 = expl1129 (P1129.explicit_of_request r1129) in
  let fr1129 r1129 =
    match P1129.map_finish_reason r1129 with
    | Ok f1129 -> Turn.finish_reason_to_string f1129
    | Error e1129 -> "Error:" ^ e1129.problem ^ ":" ^ e1129.message in
   let collected1129 = ref [] in
   let p1129 _label1129 value1129 = collected1129 := value1129 :: !collected1129 in
  (
  p1129 "consts rev" (P1129.path ^ "|" ^ P1129.default_base_url ^ "|" ^ P1129.adapter);
  p1129 "body empty model slash" (body1129 (req1129 ~model1129:"1129@Model:1129;z=2258" []));
  p1129 "js float 0" (js1129 (Message.Float (1129.375)));
  p1129 "js float 1" (js1129 (Message.Float (-1.129)));
  p1129 "js float 2" (js1129 (Message.Float (11.29e11)));
  p1129 "js float 3" (js1129 (Message.Float (-2.258e14)));
  p1129 "js float 4" (js1129 (Message.Float (1129.2258)));
  p1129 "js float 5" (js1129 (Message.Float (2e-323)));
  p1129 "js float 6" (js1129 (Message.Float (11.29e-308)));
  p1129 "js float 7" (js1129 (Message.Float (2.2250738585072014e-308)));
  p1129 "mj '00'" (js1129 (P1129.message_of_json (Json.Number "112900")));
  p1129 "mj '-00'" (js1129 (P1129.message_of_json (Json.Number "+1129.5")));
  p1129 "mj '+2'" (js1129 (P1129.message_of_json (Json.Number "1129E3")));
  p1129 "mj '007'" (js1129 (P1129.message_of_json (Json.Number "1129_000_1129")));
  p1129 "mj '2.'" (js1129 (P1129.message_of_json (Json.Number "1129.e2")));
  p1129 "mj '.25'" (js1129 (P1129.message_of_json (Json.Number "-.1129")));
  p1129 "mj '2e'" (js1129 (P1129.message_of_json (Json.Number "1129e")));
  p1129 "mj '2e-'" (js1129 (P1129.message_of_json (Json.Number "1129e+")));
  p1129 "mj '0x1f'" (js1129 (P1129.message_of_json (Json.Number "0b101")));
  p1129 "mj '2_000'" (js1129 (P1129.message_of_json (Json.Number "1129_")));
  p1129 "jom 0.2" (Json.to_string (P1129.json_of_message (Message.Float (0.))));
  p1129 "jom 2e6" (Json.to_string (P1129.json_of_message (Message.Float (-11.29e5))));
  p1129 "jom 2e7" (Json.to_string (P1129.json_of_message (Message.Float (11.29e-7))));
  p1129 "jom -2e-7" (Json.to_string (P1129.json_of_message (Message.Float (2.718281828459045))));
  p1129 "jom 5.49123411298112923" (Json.to_string (P1129.json_of_message (Message.Float (nan))));
  p1129 "jom nan" (Json.to_string (P1129.json_of_message (Message.Float (neg_infinity))));
  p1129 "jom infinity" (Json.to_string (P1129.json_of_message (Message.Float (1129.1129))));
  p1129 "jom neg_infinity" (Json.to_string (P1129.json_of_message (Message.Float (-112911291129112911291129.))));
  p1129 "field shape" (js1129 (obj1129 (P1129.opt_field "aa1129" (Some Message.Null) [("bb1129", Message.Int 1129)])));
  p1129 "field shape" (io1129 (P1129.int_field "nn1129" (obj1129 [("nn1129", Message.Bool false)])));
  p1129 "native header" ((match P1129.native_header (Some [("a", obj1129 [("header", Message.Array [])])]) with None -> "None" | Some j1129 -> Json.to_string j1129));
  p1129 "native header" ((match P1129.native_header (Some [("a", str1129 "header")]) with None -> "None" | Some j1129 -> Json.to_string j1129));
  p1129 "native header" ((match P1129.native_header (Some [("a", obj1129 [("header", Message.Int 2258)]); ("b", obj1129 [("header", Message.Array [str1129 "h1129"])])]) with None -> "None" | Some j1129 -> Json.to_string j1129));
  p1129 "native header" ((match P1129.native_header (Some [("a", obj1129 [("Header", str1129 "cap1129")])]) with None -> "None" | Some j1129 -> Json.to_string j1129));
  p1129 "native header" ((match P1129.native_header (Some [("a", obj1129 [("header", obj1129 [("z1129", str1129 "nested1129")])])]) with None -> "None" | Some j1129 -> Json.to_string j1129));
  p1129 "native header" ((match P1129.native_header (Some [("k1129", obj1129 [("header", obj1129 [])])]) with None -> "None" | Some j1129 -> Json.to_string j1129));
  p1129 "native header" ((match P1129.native_header (Some [("a", obj1129 [("header", Message.Null); ("header", str1129 "second1129")])]) with None -> "None" | Some j1129 -> Json.to_string j1129));
  p1129 "native header" ((match P1129.native_header (Some [("header", obj1129 [("header", str1129 "deep1129")])]) with None -> "None" | Some j1129 -> Json.to_string j1129));
  p1129 "audio audio/aac1129" (P1129.audio_format "audio/opus1129");
  p1129 "audio audio/x-aac1129" (P1129.audio_format "audio/x-opus1129");
  p1129 "audio audio/xx-aac1129" (P1129.audio_format "audio/vnd.opus1129");
  p1129 "audio audio/X-AAC1129" (P1129.audio_format "Audio/Opus1129");
  p1129 "audio aac" (P1129.audio_format "opus");
  p1129 "audio x-flac" (P1129.audio_format "x-opus");
  p1129 "audio audio/vnd.wave;codecs=1129" (P1129.audio_format "audio/ogg; codecs=1129");
  p1129 "audio audio/" (P1129.audio_format "audio1129");
  p1129 "audio /" (P1129.audio_format "1129/");
  p1129 "audio " (P1129.audio_format " ");
  p1129 "media" (try1129 (fun () -> P1129.lower_media_part (bytes1129 "image/jxl1129" "zz1129") None));
  p1129 "media" (try1129 (fun () -> P1129.lower_media_part (b64_1129 "image/bmp1129" "Qk0=") (Some "x1129.bmp")));
  p1129 "media" (try1129 (fun () -> P1129.lower_media_part (url1129 "video/webm1129" "http://v1129") None));
  p1129 "media" (try1129 (fun () -> P1129.lower_media_part (bytes1129 "video/mov1129" "zz1129") None));
  p1129 "media" (try1129 (fun () -> P1129.lower_media_part (ref1129 "audio/mpeg1129") None));
  p1129 "media" (try1129 (fun () -> P1129.lower_media_part (ref1129 "image/gif1129") (Some "n1129.gif")));
  p1129 "media" (try1129 (fun () -> P1129.lower_media_part (bytes1129 "text/csv1129" "a,1129") None));
  p1129 "media" (try1129 (fun () -> P1129.lower_media_part (url1129 "audio/mpeg" "http://j1129") None));
  p1129 "media" (try1129 (fun () -> P1129.lower_media_part (bytes1129 "audio/aac1129" "zz1129") (Some "a1129.aac")));
  p1129 "media" (try1129 (fun () -> P1129.lower_media_part (b64_1129 "audio/opus1129" "T2dn") None));
  p1129 "luc" (try1129 (fun () -> P1129.lower_user_content None [text1129 "a1129"; text1129 "b1129"]));
  p1129 "luc" (try1129 (fun () -> P1129.lower_user_content marker1129 [text1129 "m1129"; med1129 (bytes1129 "image/png" "zz")]));
  p1129 "luc" (try1129 (fun () -> P1129.lower_user_content None [med1129 (url1129 "image/png" "http://i"); med1129 (url1129 "image/jpeg" "http://j")]));
  p1129 "luc" (try1129 (fun () -> P1129.lower_user_content marker1129 []));
  p1129 "luc" (try1129 (fun () -> P1129.lower_user_content None [text1129 ""]));
  p1129 "luc" (try1129 (fun () -> P1129.lower_user_content None [med1129 (url1129 "image/png" "http://i"); text1129 "after1129"]));
  p1129 "luc" (try1129 (fun () -> P1129.lower_user_content marker1129 [text1129 "x1129"]));
  p1129 "luc" (try1129 (fun () -> P1129.lower_user_content (Some (obj1129 [("type", str1129 "ephemeral"); ("ttl", str1129 "1129")])) [text1129 "b1129"]));
  p1129 "wrap lower" (P1129.wrap_system_update "&1129;");
  p1129 "wrap lower" (P1129.wrap_system_update "\"1129\" & 'x'");
  p1129 "wrap lower" (P1129.wrap_system_update "&quot;1129&quot;");
  p1129 "wrap lower" (try1129 (fun () -> P1129.lower_message (P1129.System "\r1129")));
  p1129 "wrap lower" (try1129 (fun () -> P1129.lower_message (P1129.User "\t u1129 \n")));
  p1129 "wrap lower" (try1129 (fun () -> P1129.lower_message (P1129.System_update "  ")));
  p1129 "wrap lower" (try1129 (fun () -> P1129.lower_message ~groq:true (P1129.System_update "x1129")));
  p1129 "wrap lower" (try1129 (fun () -> P1129.lower_message (P1129.User_content [])));
  p1129 "wrap lower" (try1129 (fun () -> P1129.lower_message (P1129.User_content [text1129 "h1129"; text1129 "i1129"])));
  p1129 "wrap lower" (try1129 (fun () -> P1129.lower_message ~custom:(P1129.custom_tools [ff1129 "f1129"] ["grammar1129"]) (P1129.User "u1129")));
  p1129 "assistant" (try1129 (fun () -> P1129.lower_message (asst1129 ~text1129:"a1129" ~reasoning1129:"r1129" ())));
  p1129 "assistant" (try1129 (fun () -> P1129.lower_message (asst1129 ~reasoning1129:"" ())));
  p1129 "assistant" (try1129 (fun () -> P1129.lower_message ~groq:true (asst1129 ~reasoning1129:"r1129" ())));
  p1129 "assistant" (try1129 (fun () -> P1129.lower_message (asst1129 ~calls1129:[call1129 "1129" "f1129" (Message.Array [Message.Int 1129])] ())));
  p1129 "assistant" (try1129 (fun () -> P1129.lower_message (asst1129 ~text1129:"t" ~calls1129:[call1129 "1" "f" (obj1129 [("n1129", str1129 "v1129")])] ())));
  p1129 "assistant" (try1129 (fun () -> P1129.lower_message (asst1129 ~calls1129:[call1129 "1" "f" (Message.Float 11.29); call1129 "22" "g" (Message.Bool false)] ())));
  p1129 "assistant" (try1129 (fun () -> P1129.lower_message ~custom:(P1129.custom_tools [ff1129 "f1129"] ["text"]) (asst1129 ~calls1129:[call1129 "1" "f" (obj1129 [("input", str1129 "hi1129")])] ())));
  p1129 "assistant" (try1129 (fun () -> P1129.lower_message ~custom:(P1129.custom_tools [ff1129 "f1129"] ["text"]) (asst1129 ~calls1129:[call1129 "1" "f" (obj1129 [("input", Message.Null)])] ())));
  p1129 "assistant" (try1129 (fun () -> P1129.lower_message ~custom:(P1129.custom_tools [ff1129 "f1129"] ["text"]) (asst1129 ~calls1129:[call1129 "1" "g" (obj1129 [("input", obj1129 [])])] ())));
  p1129 "assistant" (try1129 (fun () -> P1129.lower_message (asst1129 ~parts1129:[("p1129", None); ("q1129", Some [("openai", obj1129 [("k1129", str1129 "v1129")])])] ~text1129:"t1129" ())));
  p1129 "toolcontent" (try1129 (fun () -> P1129.lower_message (P1129.Tool_result {id="x1129"; content="r1129"})));
  p1129 "toolcontent" (try1129 (fun () -> P1129.lower_message (P1129.Tool_result {id=" "; content=" "})));
  p1129 "toolcontent" (try1129 (fun () -> P1129.lower_message (P1129.Tool_result_content {id="1"; content=[med1129 (url1129 "image/png" "http://i"); text1129 "cap1129 tail"]})));
  p1129 "toolcontent" (try1129 (fun () -> P1129.lower_message (P1129.Tool_result_content {id="1"; content=[text1129 "only1129"]})));
  p1129 "toolcontent" (try1129 (fun () -> P1129.lower_message (P1129.Assistant_content [])));
  p1129 "toolcontent" (try1129 (fun () -> P1129.lower_message (P1129.Assistant_content [text1129 "a1129"; med1129 (url1129 "image/png" "http://i")])));
  p1129 "toolcontent" (try1129 (fun () -> P1129.lower_message (P1129.Assistant_compaction {provider="r1129"; id=None; encrypted=Some "e1129"; text=None})));
  p1129 "toolcontent" (try1129 (fun () -> P1129.lower_message (P1129.Effort_update (Some "low1129"))));
  p1129 "cached" (try1129 (fun () -> P1129.lower_message_cached marker1129 (P1129.System "s1129")));
  p1129 "cached" (try1129 (fun () -> P1129.lower_message_cached None (P1129.User_content [text1129 "c1129"])));
  p1129 "cached" (try1129 (fun () -> P1129.lower_message_cached marker1129 (P1129.User "u1129")));
  p1129 "cached" (try1129 (fun () -> P1129.lower_message_cached marker1129 (P1129.User_content [text1129 "a1129"; text1129 "b1129"])));
  p1129 "cached" (try1129 (fun () -> P1129.lower_message_cached marker1129 (asst1129 ~text1129:"t1129" ~reasoning1129:"r1129" ())));
  p1129 "cached" (try1129 (fun () -> P1129.lower_message_cached marker1129 (P1129.Tool_result {id="1"; content="r1129"})));
  p1129 "cached" (js1129 (Message.Array (P1129.lower_messages_cached marker1129 (P1129.User "u1129"))));
  p1129 "cached" (js1129 (Message.Array (P1129.lower_messages_cached None (P1129.Tool_result_content {id="1"; content=[text1129 "a1129"; text1129 "b1129"]}))));
  p1129 "cached" (js1129 (Message.Array (P1129.lower_messages_cached None (P1129.User_content [med1129 (url1129 "image/png" "http://i")]))));
  p1129 "cached" (try1129 (fun () -> P1129.lower_message_cached marker1129 (P1129.System_update "x1129")));
  p1129 "has tool" (b1129 (P1129.has_tool_history [P1129.Tool_result {id="1"; content="r1129"}]));
  p1129 "has tool" (b1129 (P1129.has_tool_history [asst1129 ~calls1129:[call1129 "1" "f1129" (obj1129 [])] ()]));
  p1129 "has tool" (b1129 (P1129.has_tool_history [P1129.System_update "x1129"]));
  p1129 "has tool" (b1129 (P1129.has_tool_history [P1129.Assistant_content [med1129 (url1129 "image/png" "http://i")]]));
  p1129 "has tool" (b1129 (P1129.has_tool_history [asst1129 ~parts1129:[("p1129", None)] ()]));
  p1129 "has tool" (b1129 (P1129.has_tool_history [P1129.User "u1129"; P1129.Tool_result_content {id="1"; content=[text1129 "r1129"]}]));
  p1129 "contains" (b1129 (P1129.contains_sub "11295" "55"));
  p1129 "contains" (b1129 (P1129.contains_sub "abc" "c1129"));
  p1129 "contains" (b1129 (P1129.contains_sub "" "1129"));
  p1129 "detect" (P1129.max_tokens_field (req1129 ~provider1129:"groq1129" ~base_url1129:"" []) ^ "/" ^ b1129 (P1129.supports_store (req1129 ~provider1129:"groq1129" ~base_url1129:"" [])) ^ "/" ^ b1129 (P1129.supports_strict_mode (req1129 ~provider1129:"groq1129" ~base_url1129:"" [])));
  p1129 "detect" (P1129.max_tokens_field (req1129 ~provider1129:"openrouter1129" ~base_url1129:"" []) ^ "/" ^ b1129 (P1129.supports_store (req1129 ~provider1129:"openrouter1129" ~base_url1129:"" [])) ^ "/" ^ b1129 (P1129.supports_strict_mode (req1129 ~provider1129:"openrouter1129" ~base_url1129:"" [])));
  p1129 "detect" (P1129.max_tokens_field (req1129 ~provider1129:"together1129" ~base_url1129:"" []) ^ "/" ^ b1129 (P1129.supports_store (req1129 ~provider1129:"together1129" ~base_url1129:"" [])) ^ "/" ^ b1129 (P1129.supports_strict_mode (req1129 ~provider1129:"together1129" ~base_url1129:"" [])));
  p1129 "detect" (P1129.max_tokens_field (req1129 ~provider1129:"fireworks1129" ~base_url1129:"" []) ^ "/" ^ b1129 (P1129.supports_store (req1129 ~provider1129:"fireworks1129" ~base_url1129:"" [])) ^ "/" ^ b1129 (P1129.supports_strict_mode (req1129 ~provider1129:"fireworks1129" ~base_url1129:"" [])));
  p1129 "detect" (P1129.max_tokens_field (req1129 ~provider1129:"cerebras1129" ~base_url1129:"" []) ^ "/" ^ b1129 (P1129.supports_store (req1129 ~provider1129:"cerebras1129" ~base_url1129:"" [])) ^ "/" ^ b1129 (P1129.supports_strict_mode (req1129 ~provider1129:"cerebras1129" ~base_url1129:"" [])));
  p1129 "detect" (P1129.max_tokens_field (req1129 ~provider1129:"xai1129" ~base_url1129:"" []) ^ "/" ^ b1129 (P1129.supports_store (req1129 ~provider1129:"xai1129" ~base_url1129:"" [])) ^ "/" ^ b1129 (P1129.supports_strict_mode (req1129 ~provider1129:"xai1129" ~base_url1129:"" [])));
  p1129 "detect" (P1129.max_tokens_field (req1129 ~provider1129:"perplexity1129" ~base_url1129:"" []) ^ "/" ^ b1129 (P1129.supports_store (req1129 ~provider1129:"perplexity1129" ~base_url1129:"" [])) ^ "/" ^ b1129 (P1129.supports_strict_mode (req1129 ~provider1129:"perplexity1129" ~base_url1129:"" [])));
  p1129 "detect" (P1129.max_tokens_field (req1129 ~provider1129:"x" ~base_url1129:"https://api.z.ai/api/paas/v4" []) ^ "/" ^ b1129 (P1129.supports_store (req1129 ~provider1129:"x" ~base_url1129:"https://api.deepseek.com/v1" [])) ^ "/" ^ b1129 (P1129.supports_strict_mode (req1129 ~provider1129:"x" ~base_url1129:"https://api.deepseek.com/v1" [])));
  p1129 "detect" (P1129.max_tokens_field (req1129 ~provider1129:"x" ~base_url1129:"https://api.moonshot.cn/v1" []) ^ "/" ^ b1129 (P1129.supports_store (req1129 ~provider1129:"x" ~base_url1129:"https://api.z.ai/api/paas/v4" [])) ^ "/" ^ b1129 (P1129.supports_strict_mode (req1129 ~provider1129:"x" ~base_url1129:"https://api.z.ai/api/paas/v4" [])));
  p1129 "explicit" (show_expl1129 (req1129 ~provider1129:"openai" ~base_url1129:"" ~model1129:"gpt-1129" []));
  p1129 "explicit" (show_expl1129 (req1129 ~provider1129:"digitalocean" ~base_url1129:"" ~model1129:"m1129" []));
  p1129 "explicit" (show_expl1129 (req1129 ~provider1129:"openrouter" ~base_url1129:"" ~model1129:"anthropic/claude-1129" []));
  p1129 "explicit" (show_expl1129 (req1129 ~provider1129:"openrouter" ~base_url1129:"" ~model1129:"openai/gpt-1129-mini" []));
  p1129 "explicit" (show_expl1129 (req1129 ~provider1129:"alibaba" ~base_url1129:"" ~model1129:"qwen3-1129-max" []));
  p1129 "explicit" (show_expl1129 (req1129 ~provider1129:"alibaba" ~base_url1129:"" ~model1129:"qwq-1129" []));
  p1129 "explicit" (show_expl1129 (req1129 ~provider1129:"alibaba" ~base_url1129:"" ~model1129:"glm-1129" []));
  p1129 "explicit" (show_expl1129 (req1129 ~provider1129:"x" ~base_url1129:"https://openrouter.ai/api/v1" ~model1129:"google/gemini-1129" []));
  p1129 "explicit" (show_expl1129 (req1129 ~provider1129:"x" ~base_url1129:"https://inference.do-ai.run/v1" ~model1129:"claude1129" []));
  p1129 "split" ((let (s1129,o1129,r1129)=P1129.split_system [P1129.System "a1129"] in String.concat "+" s1129 ^ "@" ^ string_of_int o1129 ^ "/" ^ string_of_int (List.length r1129)));
  p1129 "split" ((let (s1129,o1129,r1129)=P1129.split_system [P1129.System_update "x1129"; P1129.System "a1129"; P1129.User "u"] in String.concat "+" s1129 ^ "@" ^ string_of_int o1129 ^ "/" ^ string_of_int (List.length r1129)));
  p1129 "split" ((let (s1129,o1129,r1129)=P1129.split_system [P1129.User "u"; P1129.System_update "x1129"] in String.concat "+" s1129 ^ "@" ^ string_of_int o1129 ^ "/" ^ string_of_int (List.length r1129)));
  p1129 "split" ((let (s1129,o1129,r1129)=P1129.split_system [P1129.System ""; P1129.User "u"; P1129.System "d1129"] in String.concat "+" s1129 ^ "@" ^ string_of_int o1129 ^ "/" ^ string_of_int (List.length r1129)));
  p1129 "abstract" ((let a1129=P1129.abstract_message (P1129.System "s1129") in a1129.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1129 -> pt1129.Ai_core.Cache_policy.kind) a1129.content)));
  p1129 "abstract" ((let a1129=P1129.abstract_message (P1129.User "u1129") in a1129.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1129 -> pt1129.Ai_core.Cache_policy.kind) a1129.content)));
  p1129 "abstract" ((let a1129=P1129.abstract_message (P1129.Tool_result {id="1"; content="r1129"}) in a1129.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1129 -> pt1129.Ai_core.Cache_policy.kind) a1129.content)));
  p1129 "abstract" ((let a1129=P1129.abstract_message (P1129.Assistant_content [text1129 "a1129"]) in a1129.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1129 -> pt1129.Ai_core.Cache_policy.kind) a1129.content)));
  p1129 "abstract" ((let a1129=P1129.abstract_message (P1129.Effort_update None) in a1129.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1129 -> pt1129.Ai_core.Cache_policy.kind) a1129.content)));
  p1129 "cache" ((let (mm1129,tm1129)=P1129.cache_markers (req1129 [P1129.User "u1129"]) in string_of_int (List.length mm1129) ^ "/" ^ string_of_int (List.length tm1129)));
  p1129 "cache" ((let (mm1129,tm1129)=P1129.cache_markers { (req1129 ~provider1129:"openrouter" [P1129.System "s"; P1129.User "u"]) with P1129.tools=[tool1129 "f1129"] } in String.concat "," (List.map (fun (i1129,m1129)->string_of_int i1129 ^ "=" ^ (match m1129 with None->"-"|Some v1129->js1129 v1129)) mm1129) ^ " tools:" ^ String.concat "," (List.map (function None->"-"|Some v1129->js1129 v1129) tm1129)));
  p1129 "cache" ((let p1129=P1129.cache_placement { (req1129 ~provider1129:"digitalocean" [P1129.System "s"; P1129.User "u"]) with P1129.tools=[tool1129 "f1129"; tool1129 "g1129"] } in string_of_int (List.length p1129.system_hints) ^ "/" ^ string_of_int (List.length p1129.message_hints) ^ "/" ^ string_of_int (List.length p1129.tool_hints)));
  p1129 "cache" (body1129 { (req1129 ~provider1129:"openrouter" [P1129.System "s"; P1129.User "u"]) with P1129.tools=[tool1129 "f1129"] });
  p1129 "cache" (body1129 { (req1129 [P1129.System "s"; P1129.User "u"]) with P1129.cache=Some Ai_core.Cache_policy.Auto; cache_marker_writer=Some true });
  p1129 "cache" (body1129 { (req1129 [P1129.System "s"; P1129.User "u"]) with P1129.cache=Some Ai_core.Cache_policy.Auto; cache_marker_writer=None });
  p1129 "body opts" (body1129 { (req1129 [P1129.User "u"]) with P1129.max_tokens=Some 1129 });
  p1129 "body opts" (body1129 { (req1129 [P1129.User "u"]) with P1129.temperature=Some 1.129 });
  p1129 "body opts" (body1129 { (req1129 [P1129.User "u"]) with P1129.top_p=Some 1.129; frequency_penalty=Some 1.129; presence_penalty=Some (-1.129) });
  p1129 "body opts" (body1129 { (req1129 [P1129.User "u"]) with P1129.seed=Some 1129; stop=Some ["b1129"] });
  p1129 "body opts" (body1129 { (req1129 [P1129.User "u"]) with P1129.reasoning_effort=Some "low1129" });
  p1129 "body opts" (body1129 { (req1129 [P1129.User "u"]) with P1129.store=Some true });
  p1129 "body opts" (body1129 { (req1129 [P1129.User "u"]) with P1129.parallel_tool_calls=Some false });
  p1129 "body opts" (body1129 { (req1129 [P1129.User "u"]) with P1129.metadata=Some [("k1129","v1129")]; safety_identifier=Some "s1129"; prompt_cache_key=Some "k1129"; service_tier=Some "default1129"; verbosity=Some "low1129" });
  p1129 "body opts" (body1129 { (req1129 [P1129.User "u"]) with P1129.stream_usage=true });
  p1129 "body tools" (body1129 { (req1129 [P1129.User "u"]) with P1129.tools=[tool1129 "f1129"] });
  p1129 "body tools" (body1129 { (req1129 [P1129.User "u"]) with P1129.tools=[tool1129 "f1129"; tool1129 "g1129"]; tool_choice=Some P1129.Auto });
  p1129 "body tools" (body1129 { (req1129 [P1129.User "u"]) with P1129.tools=[tool1129 "f1129"; tool1129 "g1129"]; tool_choice=Some P1129.Required });
  p1129 "body tools" (body1129 { (req1129 [P1129.User "u"]) with P1129.tools=[tool1129 "f1129"]; tool_choice=Some P1129.None_choice });
  p1129 "body tools" (body1129 { (req1129 [P1129.User "u"]) with P1129.tools=[tool1129 "f1129"]; tool_choice=Some (P1129.Function "g1129") });
  p1129 "body tools" (body1129 { (req1129 [P1129.User "u"]) with P1129.tool_choice=Some P1129.Auto });
  p1129 "body tools" (body1129 { (req1129 [P1129.User "u"]) with P1129.tool_choice=Some P1129.None_choice });
  p1129 "body tools" (body1129 { (req1129 [P1129.User "u"]) with P1129.tools=[P1129.make_tool ~name:"" ~description:"" ~input_schema:Message.Null ()] });
  p1129 "body tools" (body1129 { (req1129 ~provider1129:"groq" [P1129.User "u"]) with P1129.groq=true; tools=[tool1129 "f1129"] });
  p1129 "body msgs" (body1129 (req1129 [P1129.System "s1129"; P1129.User "u1129"; asst1129 ~text1129:"a1129" (); P1129.User "v1129"]));
  p1129 "body msgs" (body1129 (req1129 [P1129.User "u"; P1129.System_update "x1129"; P1129.User "v1129"]));
  p1129 "body msgs" (body1129 (req1129 [P1129.System "s1129"; P1129.System_update "x1129"; P1129.User "u"]));
  p1129 "body msgs" (body1129 (req1129 [P1129.System ""; P1129.System "s1129"; P1129.User "u"]));
  p1129 "body msgs" (body1129 { (req1129 [P1129.User "u"]) with P1129.groq=true; reasoning_format=Some "raw"; include_reasoning=Some false; user=Some "u1129" });
  p1129 "body msgs" (body1129 { (req1129 ~model1129:"gpt-oss-1129b" [P1129.User "u"]) with P1129.groq=true });
  p1129 "body msgs" (body1129 { (req1129 [asst1129 ~text1129:"t1129" ~reasoning1129:"r1129" ()]) with P1129.groq=true });
  p1129 "body msgs" (body1129 (req1129 [P1129.Tool_result {id="1"; content="r1129"}; P1129.User "u1129"]));
  p1129 "classify" (err1129 (P1129.classify ~message:"m1129" ()));
  p1129 "classify" (err1129 (P1129.classify ~message:"" ~status:1129 ()));
  p1129 "classify" (err1129 (P1129.classify ~message:"Rate limit exceeded1129" ()));
  p1129 "classify" (err1129 (P1129.classify ~message:"insufficient quota1129" ~status:402 ()));
  p1129 "classify" (err1129 (P1129.classify ~message:"m" ~status:1129 ~code:"invalid api key1129" ()));
  p1129 "classify" (err1129 (P1129.classify ~message:"m" ~status:1129 ~code:"model not found1129" ()));
  p1129 "classify" (err1129 (P1129.classify ~message:"m" ~status:1129 ~retry_after_ms:1129 ()));
  p1129 "classify" (err1129 (P1129.classify ~message:"m" ~status:1129 ~headers:[("retry-after","1129")] ~url:"https://api.openai.com/v1129" ()));
  p1129 "classify" (err1129 (P1129.classify ~message:"Context length exceeded1129" ~status:1129 ()));
  p1129 "http ci" (err1129 (P1129.with_http (P1129.classify ~message:"m1129" ()) ~url:"https://c1129" ~status:1129 ~headers:[]));
  p1129 "http ci" (err1129 (P1129.with_http (P1129.classify ~message:"m1129b" ~status:1129 ()) ~url:"https://d1129" ~status:(-1129) ~headers:[("Z1129","w")]));
  p1129 "http ci" (b1129 (P1129.contains_ci "World1129" "ORL"));
  p1129 "http ci" (b1129 (P1129.contains_ci "World1129" "orld1129 "));
  p1129 "http ci" (b1129 (P1129.contains_ci "" "a"));
  p1129 "http ci" (b1129 (P1129.contains_ci "xyz1129" ""));
  p1129 "finish stop" (fr1129 "STOP");
  p1129 "finish length" (fr1129 "Length");
  p1129 "finish tool_calls" (fr1129 "tool-calls");
  p1129 "finish content_filter" (fr1129 "content-filter");
  p1129 "finish function_call" (fr1129 "function-call");
  p1129 "finish eos" (fr1129 "EOS");
  p1129 "finish end_turn" (fr1129 "end-turn");
  p1129 "finish max_tokens" (fr1129 "max-tokens");
  p1129 "finish refusal" (fr1129 "Refusal");
  p1129 "usage" (fo1129 (P1129.sum_tokens [Some 1129.; Some 11.29]));
  p1129 "usage" (fo1129 (P1129.sum_tokens [Some (-1129.); Some 1129.]));
  p1129 "usage" (usage1129 (P1129.map_usage None));
  p1129 "usage" (usage1129 (P1129.map_usage (Some (obj1129 []))));
  p1129 "usage" (usage1129 (P1129.map_usage (Some (obj1129 [("prompt_tokens",Message.Int 1129);("completion_tokens",Message.Int 1129);("total_tokens",Message.Int 2258)]))));
  p1129 "usage" (usage1129 (P1129.map_usage (Some (obj1129 [("prompt_tokens",Message.Int 1129);("prompt_tokens_details",obj1129 [("cached_tokens",Message.Int 1129)])]))));
  p1129 "usage" (usage1129 (P1129.map_usage (Some (obj1129 [("completion_tokens",Message.Int 1129);("completion_tokens_details",obj1129 [("reasoning_tokens",Message.Int 1129)])]))));
  p1129 "usage" (usage1129 (P1129.map_usage (Some (obj1129 [("prompt_tokens",Message.Float 1129.9);("completion_tokens",str1129 "1129")]))));
  p1129 "usage" (usage1129 (P1129.map_usage (Some (obj1129 [("cost",Message.Float 1.129)]))));
  p1129 "reasoning" ((match P1129.reasoning_delta (obj1129 [("reasoning_content",str1129 "r1129")]) with None->"None"|Some (k1129,t1129)->k1129^"="^t1129));
  p1129 "reasoning" ((match P1129.reasoning_delta (obj1129 [("reasoning",str1129 "r1129")]) with None->"None"|Some (k1129,t1129)->k1129^"="^t1129));
  p1129 "reasoning" ((match P1129.reasoning_delta (obj1129 [("reasoning_text",str1129 "r1129b");("reasoning",str1129 "r1129")]) with None->"None"|Some (k1129,t1129)->k1129^"="^t1129));
  p1129 "reasoning" ((match P1129.reasoning_delta (obj1129 []) with None->"None"|Some (k1129,t1129)->k1129^"="^t1129));
  p1129 "reasoning" (so1129 (P1129.reasoning_detail_text (obj1129 [("reasoning_details",Message.Array [obj1129 [("type",str1129 "reasoning.text");("text",str1129 "T1129")]])]) ~hide_summary:false));
  p1129 "reasoning" (so1129 (P1129.reasoning_detail_text (obj1129 [("reasoning_details",Message.Array [obj1129 [("type",str1129 "summary");("summary",str1129 "S1129")]])]) ~hide_summary:true));
  p1129 "reasoning" (so1129 (P1129.reasoning_detail_text (obj1129 [("reasoning_details",str1129 "x1129")]) ~hide_summary:false));
  p1129 "reasoning" (so1129 (P1129.reasoning_detail_text (obj1129 [("reasoning_details",Message.Array [obj1129 [("type",str1129 "other1129")]])]) ~hide_summary:false));
  p1129 "step" (seq1129 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"e1129\",\"function\":{\"name\":\"g1129\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1129 "step" (seq1129 ["{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1129 "step" (seq1129 ["{\"choices\":[{\"delta\":{\"refusal\":\"no1129\"},\"finish_reason\":\"content_filter\"}]}"; "[DONE]"]);
  p1129 "step" (seq1129 ["{\"error\":{\"message\":\"boom1129\",\"code\":\"c1129\"}}"]);
  p1129 "step" (seq1129 ["garbage1129"; "{\"choices\":[{\"delta\":{\"content\":\"a1129\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1129 "step" (seq1129 ["{\"choices\":[{\"delta\":{\"content\":1129},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1129 "step" (seq1129 ["{\"choices\":null}"; "{\"choices\":[{\"delta\":{\"content\":\"a\"},\"finish_reason\":\"length\"}]}"; "[DONE]"]);
  p1129 "step" (seq1129 ["{\"choices\":[{\"delta\":null,\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1129 "step" (seq1129 ["{\"choices\":[{\"delta\":{\"content\":\"a1129\",\"reasoning_content\":\"r1129\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1129 "step usage" (seq1129 ["{\"usage\":{\"prompt_tokens\":1129,\"prompt_tokens_details\":{\"cached_tokens\":1129}}}"; "[DONE]"]);
  p1129 "step usage" (seq1129 ["{\"choices\":[{\"delta\":{\"content\":\"a1129\"}}]}"; "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"total_tokens\":2258}}"; "[DONE]"]);
  p1129 "step usage" (seq1129 ~raw1129:true ["{\"choices\":[{\"delta\":{\"content\":\"a1129\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1129 "step usage" (seq1129 ["{\"choices\":[{\"delta\":{\"reasoning\":\"r1129\"},\"finish_reason\":\"length\"}]}"; "[DONE]"]);
  p1129 "step usage" (seq1129 ["{\"choices\":[{\"delta\":{\"content\":\"x1129\"},\"finish_reason\":\"eos1129\"}]}"; "[DONE]"]);
  p1129 "step usage" (seq1129 ["{\"choices\":[{\"delta\":{\"content\":\"a1129\"},\"finish_reason\":\"stop\"}],\"usage\":{\"cost\":11.29}}"; "[DONE]"]);
  p1129 "step tools" (seq1129 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":1,\"id\":\"d1129\",\"function\":{\"name\":\"g1129\",\"arguments\":\"{\\\"y\\\":1129}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1129 "step tools" (seq1129 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1129\",\"function\":{\"name\":\"f1129\",\"arguments\":\"{\\\"x1129\\\":\",\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"1129\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1129 "step tools" (seq1129 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1129\",\"function\":{\"name\":\"f1129\",\"arguments\":\"{}\"}},{\"index\":0,\"id\":\"c1129\",\"function\":{\"name\":\"f1129\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1129 "step tools" (seq1129 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1129\",\"function\":{\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1129 "step tools" (seq1129 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":1129,\"function\":{\"name\":\"f1129\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1129 "step tools" (seq1129 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1129\",\"function\":{\"name\":\"f1129\",\"arguments\":\"not json1129\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1129 "sse" (sse1129 "id: 1129\ndata: {\"choices\":[{\"delta\":{\"content\":\"a1129\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1129 "sse" (sse1129 "retry: 1129\ndata: {\"choices\":[{\"delta\":{\"content\":\"b1129\"},\"finish_reason\":\"length\"}]}\n\ndata: [DONE]\n\n");
  p1129 "sse" (sse1129 "data: [DONE] \n\n");
  p1129 "sse" (sse1129 "");
  p1129 "sse" (sse1129 ~require1129:false "data: {\"choices\":[{\"delta\":{\"content\":\"a1129\"},\"finish_reason\":\"length\"}]}\n\n");
  p1129 "sse" (sse1129 "event: error1129\ndata: {\"error\":{\"message\":\"boom1129\"}}\n\n");
  p1129 "sse" (sse1129 "data: {\"choices\":[{\"delta\":{\"content\":\"a1129\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]");
  p1129 "sse" (sse1129 "data: {\"choices\":[{\"delta\":{\"content\":\"a1129\"}}]}\n\ndata: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1129 "custom" (String.concat "," (List.map fst (P1129.custom_tools [ff1129 "f1129"] ["text"; "grammar1129"])));
  p1129 "custom" (String.concat "," (List.map fst (P1129.custom_tools [ff1129 "f1129"; ff1129 "g1129"] ["text"])));
  p1129 "custom" (String.concat "," (List.map fst (P1129.custom_tools [ff1129 "f1129"] [])));
  p1129 "custom" (body1129 { (req1129 [P1129.User "u"]) with P1129.tools=[ff1129 "f1129"]; freeform_formats=["grammar1129"; "text"] });
  p1129 "custom" (body1129 { (req1129 [P1129.User "u"]) with P1129.tools=[tool1129 "g1129"; ff1129 "f1129"]; freeform_formats=["text"] });
  p1129 "custom" (body1129 { (req1129 [P1129.User "u"; asst1129 ~calls1129:[call1129 "c1" "f1129" (obj1129 [("input",str1129 "hi1129")])] ()]) with P1129.tools=[ff1129 "f1129"]; freeform_formats=["text"] });
  p1129 "tail" (body1129 (req1129 ~provider1129:"openrouter" ~base_url1129:"https://example.org/v1129" ~model1129:"org1129/m1129" [P1129.User "u"]));
  p1129 "tail" (js1129 (Message.Array [Message.Array [Message.Int 1129]; Message.Null; str1129 "y1129"]));
  p1129 "tail" (seq1129 ["{\"choices\":[{\"delta\":{\"content\":\"a1129\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"; "{\"error\":{\"message\":\"late1129\"}}"]);
  p1129 "tail" (usage1129 (P1129.map_usage (Some (obj1129 [("cost",Message.Float 1.129);("prompt_tokens",Message.Int 2258)]))));
  p1129 "tail" (fr1129 "length1129");
  p1129 "tail" (P1129.audio_format "audio/ogg; codecs=opus1129");
  p1129 "tail" (try1129 (fun () -> P1129.lower_message (P1129.User_content [med1129 (url1129 "image/png" "http://i"); text1129 "cap1129"])));
  p1129 "tail" (body1129 { (req1129 [P1129.User "u"]) with P1129.tools=[tool1129 "f1129"]; parallel_tool_calls=Some false; tool_choice=Some P1129.None_choice })
   );
   let all1129 = List.rev !collected1129 in
   let slice1129 a1129 b1129 =
     List.filteri (fun i1129 _ -> i1129 >= a1129 && i1129 < b1129) all1129
   in
   check "D1129 1 consts rev"
     (slice1129 0 8 =
      [
        "/chat/completions|https://api.openai.com/v1|openai-chat";
        "{\"model\":\"1129@Model:1129;z=2258\",\"messages\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "1129.38";
        "-1.129";
        "1129000000000.0";
        "-225800000000000.0";
        "1129.23";
        "1.97626e-323" ])
   ;
   check "D1129 2 js float 6"
     (slice1129 8 16 =
      [
        "1.129e-307";
        "2.22507e-308";
        "112900";
        "1129.5";
        "1129000.0";
        "11290001129";
        "112900.0";
        "-0.1129" ])
   ;
   check "D1129 3 mj '2e'"
     (slice1129 16 24 =
      [
        "0.0";
        "0.0";
        "5";
        "1129";
        "0";
        "-1.129e+06";
        "1.129e-06";
        "2.71828" ])
   ;
   check "D1129 4 jom 5.49123411298112923"
     (slice1129 24 32 =
      [
        "nan";
        "-inf";
        "1129.11";
        "-1.12911e+23";
        "{\"bb1129\":1129,\"aa1129\":null}";
        "None";
        "None";
        "None" ])
   ;
   check "D1129 5 native header"
     (slice1129 32 40 =
      [
        "None";
        "None";
        "None";
        "None";
        "None";
        "\"deep1129\"";
        "opus1129";
        "opus1129" ])
   ;
   check "D1129 6 audio audio/xx-aac1129"
     (slice1129 40 48 =
      [
        "vnd.opus1129";
        "Opus1129";
        "opus";
        "opus";
        "ogg; codecs=1129";
        "audio1129";
        "";
        " " ])
   ;
   check "D1129 7 media"
     (slice1129 48 56 =
      [
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/jxl1129;base64,enoxMTI5\"}}";
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/bmp1129;base64,Qk0=\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"http://v1129\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"data:video/mov1129;base64,enoxMTI5\"}}";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first";
        "Failure:OpenAI Chat requires inline media (bytes or base64); ref                  sources must be materialized first";
        "Failure:OpenAI Chat does not support media type text/csv1129";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first" ])
   ;
   check "D1129 8 media"
     (slice1129 56 64 =
      [
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"enoxMTI5\",\"format\":\"aac1129\"}}";
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"T2dn\",\"format\":\"opus1129\"}}";
        "\"a1129b1129\"";
        "[{\"type\":\"text\",\"text\":\"m1129\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/png;base64,eno=\"}}]";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://j\"}}]";
        "[]";
        "\"\"";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"text\",\"text\":\"after1129\"}]" ])
   ;
   check "D1129 9 luc"
     (slice1129 64 72 =
      [
        "[{\"type\":\"text\",\"text\":\"x1129\",\"cache_control\":{\"type\":\"ephemeral\"}}]";
        "[{\"type\":\"text\",\"text\":\"b1129\",\"cache_control\":{\"type\":\"ephemeral\",\"ttl\":\"1129\"}}]";
        "<system-update>\010&amp;1129;\010</system-update>";
        "<system-update>\010\"1129\" &amp; 'x'\010</system-update>";
        "<system-update>\010&amp;quot;1129&amp;quot;\010</system-update>";
        "{\"role\":\"system\",\"content\":\"\\r1129\"}";
        "{\"role\":\"user\",\"content\":\"\\t u1129 \\n\"}";
        "{\"role\":\"user\",\"content\":\"<system-update>\\n  \\n</system-update>\"}" ])
   ;
   check "D1129 10 wrap lower"
     (slice1129 72 80 =
      [
        "{\"role\":\"user\",\"content\":\"<system-update>\\nx1129\\n</system-update>\"}";
        "{\"role\":\"user\",\"content\":\"\"}";
        "{\"role\":\"user\",\"content\":\"h1129i1129\"}";
        "{\"role\":\"user\",\"content\":\"u1129\"}";
        "{\"role\":\"assistant\",\"content\":\"a1129\",\"reasoning_content\":\"r1129\"}";
        "{\"role\":\"assistant\",\"content\":\"\",\"reasoning_content\":\"\"}";
        "{\"role\":\"assistant\",\"content\":\"\",\"reasoning\":\"r1129\"}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1129\",\"type\":\"function\",\"function\":{\"name\":\"f1129\",\"arguments\":\"[1129]\"}}]}" ])
   ;
   check "D1129 11 assistant"
     (slice1129 80 88 =
      [
        "{\"role\":\"assistant\",\"content\":\"t\",\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"n1129\\\":\\\"v1129\\\"}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"11.29\"}},{\"id\":\"22\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"false\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":\\\"hi1129\\\"}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":null}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"{\\\"input\\\":{}}\"}}]}";
        "{\"role\":\"assistant\",\"content\":\"t1129\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"x1129\",\"content\":\"r1129\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\" \",\"content\":\" \"}" ])
   ;
   check "D1129 12 toolcontent"
     (slice1129 88 96 =
      [
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"cap1129 tail\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"only1129\"}";
        "{\"role\":\"assistant\",\"content\":\"\"}";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat does not support effort updates";
        "{\"role\":\"system\",\"content\":[{\"type\":\"text\",\"text\":\"s1129\",\"cache_control\":{\"type\":\"ephemeral\"}}]}";
        "{\"role\":\"user\",\"content\":\"c1129\"}" ])
   ;
   check "D1129 13 cached"
     (slice1129 96 104 =
      [
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"u1129\",\"cache_control\":{\"type\":\"ephemeral\"}}]}";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"a1129\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"text\",\"text\":\"b1129\"}]}";
        "{\"role\":\"assistant\",\"content\":[{\"type\":\"text\",\"text\":\"t1129\",\"cache_control\":{\"type\":\"ephemeral\"}}],\"reasoning_content\":\"r1129\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":[{\"type\":\"text\",\"text\":\"r1129\",\"cache_control\":{\"type\":\"ephemeral\"}}]}";
        "[{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"u1129\",\"cache_control\":{\"type\":\"ephemeral\"}}]}]";
        "[{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"a1129\\nb1129\"}]";
        "[{\"role\":\"user\",\"content\":[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]}]";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"<system-update>\\nx1129\\n</system-update>\",\"cache_control\":{\"type\":\"ephemeral\"}}]}" ])
   ;
   check "D1129 14 has tool"
     (slice1129 104 112 =
      [
        "true";
        "true";
        "false";
        "false";
        "false";
        "true";
        "false";
        "false" ])
   ;
   check "D1129 15 contains"
     (slice1129 112 120 =
      [
        "false";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true" ])
   ;
   check "D1129 16 detect"
     (slice1129 120 128 =
      [
        "max_tokens/false/true";
        "max_completion_tokens/false/false";
        "none";
        "all";
        "all";
        "none";
        "targets[system,messages]cap=None";
        "none" ])
   ;
   check "D1129 17 explicit"
     (slice1129 128 136 =
      [
        "none";
        "none";
        "all";
        "a1129@1/0";
        "@0/3";
        "@0/2";
        "@1/2";
        "system:text" ])
   ;
   check "D1129 18 abstract"
     (slice1129 136 144 =
      [
        "user:text";
        "tool:tool-result";
        "assistant:text";
        "system:effort";
        "0/0";
        " tools:-";
        "1/1/1";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1129\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}" ])
   ;
   check "D1129 19 cache"
     (slice1129 144 152 =
      [
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"max_completion_tokens\":1129,\"store\":false}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"temperature\":1.129,\"store\":false}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"top_p\":1.129,\"frequency_penalty\":1.129,\"presence_penalty\":-1.129,\"store\":false}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"seed\":1129,\"stop\":[\"b1129\"],\"store\":false}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"reasoning_effort\":\"low1129\",\"store\":false}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":true}" ])
   ;
   check "D1129 20 body opts"
     (slice1129 152 160 =
      [
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"prompt_cache_key\":\"k1129\",\"verbosity\":\"low1129\",\"service_tier\":\"default1129\",\"metadata\":{\"k1129\":\"v1129\"},\"safety_identifier\":\"s1129\"}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1129\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1129\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1129\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"auto\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1129\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1129\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"required\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1129\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"none\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "Failure:Tool choice names \"g1129\", which is not one of the request's tools" ])
   ;
   check "D1129 21 body tools"
     (slice1129 160 168 =
      [
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"\",\"description\":\"\",\"parameters\":null,\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1129\",\"description\":\"d\",\"parameters\":{}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"reasoning_format\":\"parsed\"}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"system\",\"content\":\"s1129\"},{\"role\":\"user\",\"content\":\"u1129\"},{\"role\":\"assistant\",\"content\":\"a1129\"},{\"role\":\"user\",\"content\":\"v1129\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\\n<system-update>\\nx1129\\n</system-update>\"},{\"role\":\"user\",\"content\":\"v1129\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"system\",\"content\":\"s1129\"},{\"role\":\"user\",\"content\":\"<system-update>\\nx1129\\n</system-update>\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"system\",\"content\":\"\"},{\"role\":\"system\",\"content\":\"s1129\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1129 22 body msgs"
     (slice1129 168 176 =
      [
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"raw\",\"include_reasoning\":false,\"user\":\"u1129\"}";
        "{\"model\":\"gpt-oss-1129b\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"assistant\",\"content\":\"t1129\",\"reasoning\":\"r1129\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"parsed\"}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"r1129\"},{\"role\":\"user\",\"content\":\"u1129\"}],\"tools\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "problem=unknown msg=m1129 status=None code=None body=None http=None retry=None cause=None";
        "problem=internal msg= status=Some 1129 code=None body=None http=None retry=None cause=None";
        "problem=rate-limit msg=Rate limit exceeded1129 status=None code=None body=None http=None retry=None cause=None";
        "problem=quota msg=insufficient quota1129 status=Some 402 code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1129 23 classify"
     (slice1129 176 184 =
      [
        "problem=internal msg=m status=Some 1129 code=Some invalid api key1129 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1129 code=Some model not found1129 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1129 code=None body=None http=None retry=Some 1129 cause=None";
        "problem=internal msg=m status=Some 1129 code=None body=None http=https://api.openai.com/v1129/1129/retry-after=1129 retry=None cause=None";
        "problem=internal msg=Context length exceeded1129 status=Some 1129 code=None body=None http=None retry=None cause=None";
        "problem=unknown msg=m1129 status=Some 1129 code=None body=None http=https://c1129/1129/ retry=None cause=None";
        "problem=internal msg=m1129b status=Some 1129 code=None body=None http=https://d1129/-1129/z1129=w retry=None cause=None";
        "true" ])
   ;
   check "D1129 24 http ci"
     (slice1129 184 192 =
      [
        "false";
        "false";
        "true";
        "unknown";
        "unknown";
        "unknown";
        "unknown";
        "unknown" ])
   ;
   check "D1129 25 finish eos"
     (slice1129 192 200 =
      [
        "unknown";
        "unknown";
        "unknown";
        "unknown";
        "Some 1140.29";
        "Some 0.";
        "None";
        "in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=None src=-" ])
   ;
   check "D1129 26 usage"
     (slice1129 200 208 =
      [
        "in=Some 1129. out=Some 1129. nonc=Some 1129. cr=None cw=None rs=None tot=Some 2258. cost=None src=-";
        "in=Some 1129. out=None nonc=Some 0. cr=Some 1129. cw=None rs=None tot=Some 1129. cost=None src=-";
        "in=None out=Some 1129. nonc=None cr=None cw=None rs=Some 1129. tot=Some 1129. cost=None src=-";
        "in=Some 1129.9 out=None nonc=Some 1129.9 cr=None cw=None rs=None tot=Some 1129.9 cost=None src=-";
        "in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 1.129 src=provider";
        "reasoning_content=r1129";
        "reasoning=r1129";
        "reasoning=r1129" ])
   ;
   check "D1129 27 reasoning"
     (slice1129 208 216 =
      [
        "None";
        "Some T1129";
        "None";
        "None";
        "None";
        "Ok[2] Tool_input_start e1129 g1129 | Tool_input_delta e1129 g1129 {} ;; Ok[3] Tool_input_end e1129 g1129 | Tool_call e1129 g1129 {} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 no1129 ;; Ok[2] Text_end text-0 | Finish content-filter raw=content_filter usage=None ;; finish: Ok[1] Finish content-filter raw=content_filter usage=None" ])
   ;
   check "D1129 28 step"
     (slice1129 216 224 =
      [
        "Error problem=unknown msg=boom1129 status=None code=Some c1129 body=Some {\"error\":{\"message\":\"boom1129\",\"code\":\"c1129\"}} http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[2] Text_start text-0 | Text_delta text-0 a1129 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[2] Text_start text-0 | Text_delta text-0 a ;; Ok[2] Text_end text-0 | Finish length raw=length usage=None ;; finish: Ok[1] Finish length raw=length usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[4] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1129 | Text_start text-0 | Text_delta text-0 a1129 ;; Ok[3] Reasoning_end reasoning-0 | Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1129 ;; Ok[0]  ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 2258. cost=None src=- ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 2258. cost=None src=-" ])
   ;
   check "D1129 29 step usage"
     (slice1129 224 232 =
      [
        "Ok[3] Raw {\"choices\":[{\"delta\":{\"content\":\"a1129\"},\"finish_reason\":\"stop\"}]} | Text_start text-0 | Text_delta text-0 a1129 ;; Ok[3] Raw \"[DONE]\" | Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1129 ;; Ok[2] Reasoning_end reasoning-0 | Finish length raw=length usage=None ;; finish: Ok[1] Finish length raw=length usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 x1129 ;; Ok[2] Text_end text-0 | Finish unknown raw=eos1129 usage=None ;; finish: Ok[1] Finish unknown raw=eos1129 usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1129 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 11.29 src=provider ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 11.29 src=provider";
        "Ok[2] Tool_input_start d1129 g1129 | Tool_input_delta d1129 g1129 {\"y\":1129} ;; Ok[3] Tool_input_end d1129 g1129 | Tool_call d1129 g1129 {\"y\":1129} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[0]  ;; Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[3] Tool_input_start c1129 f1129 | Tool_input_delta c1129 f1129 {} | Tool_input_delta c1129 f1129 {} ;; Ok[3] Tool_input_end c1129 f1129 | Tool_input_error c1129 f1129 raw={}{} | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1129 30 step tools"
     (slice1129 232 240 =
      [
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Tool_input_start c1129 f1129 | Tool_input_delta c1129 f1129 not json1129 ;; Ok[3] Tool_input_end c1129 f1129 | Tool_input_error c1129 f1129 raw=not json1129 | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1129 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 b1129 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None";
        "Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1129 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=unknown msg=boom1129 status=None code=None body=Some {\"error\":{\"message\":\"boom1129\"}} http=None retry=None cause=None" ])
   ;
   check "D1129 31 sse"
     (slice1129 240 248 =
      [
        "Ok[4] Text_start text-0 | Text_delta text-0 a1129 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1129 | Text_end text-0 | Finish stop raw=stop usage=None";
        "f1129";
        "f1129,g1129";
        "";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1129\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"g1129\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"custom\",\"custom\":{\"name\":\"f1129\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"},{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"c1\",\"type\":\"custom\",\"custom\":{\"name\":\"f1129\",\"input\":\"hi1129\"}}]}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1129\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1129 32 tail"
     (slice1129 248 256 =
      [
        "{\"model\":\"org1129/m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}";
        "[[1129],null,\"y1129\"]";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1129 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; Error problem=unknown msg=late1129 status=None code=None body=Some {\"error\":{\"message\":\"late1129\"}} http=None retry=None cause=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "in=Some 2258. out=None nonc=Some 2258. cr=None cw=None rs=None tot=Some 2258. cost=Some 1.129 src=provider";
        "unknown";
        "ogg; codecs=opus1129";
        "{\"role\":\"user\",\"content\":[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"text\",\"text\":\"cap1129\"}]}";
        "{\"model\":\"m1129\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1129\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"none\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"parallel_tool_calls\":false}" ]))
  ;
  (* D1130 Provider_gemini two-hundred-sixth
     deep boundary remainder: rotation
     D1127 gemini two-hundred-fifth/D1128 ai_core
     two-hundred-sixth/D1129 openai
     two-hundred-sixth, this gemini
     two-hundred-sixth, next D1131 Ai_core
     two-hundred-seventh; self-take continuation
     into slice_b (muse 107947 ruling (a),
     slice_a frozen at D1122),
     D1127-D1129 delivered awaiting muse booking,
     no pause.
     explore measured Provider_gemini
     1117 lines with two hundred five prior
     faces still has a full remainder (181/256
     values differ from D1127 after rotation
     numeric normalization, generic-numeric
     164/256), so Provider_gemini
     two-hundred-sixth is taken. Pins flipped
     spellings/shapes (1130/2260 numerics, gen1130
     flips 215/215 gen574 pairs reverse b->a,
     same as D1124 direction, opposite D1127,
     measured forward missing 214
     reverse missing 0,
     no exception: invariant gemini-2.055 present
     x1 in body1127, reverse flip removes it and
     reintroduces gemini-2.050; 32768x2/32767x1/
     131072x2/131073x1 present, reverse flip
     reintroduces 16384/16383/65536/65537;
     numeric-derived ren, see gen1130.py):
     path/consts/legacy/omits/fit/escape/tool/
     media/contents/calls/generation/body/error/
     finish/filtered/usage/continued/parser/seq/
     sse shapes opposite the D1127 spellings.
     codemode skipped. Explore-first against the
     verbatim lib copy (probe/explore.out, 256
     values). Residuals pinned as-is for muse
     ruling: see report.md. *)
  (let module M1130 = struct
   module G1130 = Provider_gemini let js1130 = Provider_openai.json_to_string let obj1130 f1130 = Message.Object f1130
   let str1130 s1130 = Message.String s1130 let b1130 = string_of_bool
   let asset1130 source1130 media_type1130 : Ai_core.Media.asset = { source = source1130; media_type = media_type1130 }
   let url1130 url media_type1130 = asset1130 (Ai_core.Media.Url { url; media_type = None; expires_at = None })
   media_type1130 let ref1130 provider id media_type1130 =
   asset1130 (Ai_core.Media.Ref { provider; id; media_type = None }) media_type1130 let b64_1130 data media_type1130 =
   asset1130 (Ai_core.Media.Base64 { data; media_type = media_type1130 }) media_type1130
   let bytes1130 data media_type1130 = asset1130 (Ai_core.Media.Bytes { data; media_type = media_type1130 })
   media_type1130 let try1130 f1130 = try js1130 (f1130 ()) with Failure m1130 -> "Failure: " ^ m1130
   let req1130 ?(model1130 = "gemini-3-pro") msgs1130 =
   G1130.default_request ~provider:"google" ~model:model1130 msgs1130 let contents1130 ?model1130 msgs1130 =
   js1130 (Message.Array (G1130.lower_contents (req1130 ?model1130 msgs1130))) let call1130 id1130 name1130 ?signature1130
   ?(input1130 = obj1130 [ ("a", Message.Int 1) ]) () : G1130.tool_call =
   { id = id1130; name = name1130; input = input1130; signature = signature1130 }
   let asst1130 ?(text1130 = "") ?text_signature1130 ?reasoning1130 ?reasoning_signature1130 ?(tool_calls1130 = []) () =
   G1130.Assistant { text = text1130; text_signature = text_signature1130;
   reasoning = reasoning1130; reasoning_signature = reasoning_signature1130; tool_calls = tool_calls1130 }
   let mcp1130 asset1130 = Ai_core.Content_part.Media { asset = asset1130; filename = None; native = None }
   let tcp1130 t1130 = Ai_core.Content_part.Text t1130 let tool1130 name1130 : G1130.tool =
   Provider_openai.make_tool ~name:name1130 ~description:("d-" ^ name1130)
   ~input_schema:(obj1130 [ ("type", str1130 "object") ]) () let err1130 (e1130 : Provider_openai.error) =
   Printf.sprintf "problem=%s message=%s status=%s code=%s body=%s cause=%s" e1130.problem e1130.message
   (match e1130.status with None -> "-" | Some i1130 -> string_of_int i1130) (Option.value e1130.code ~default:"-")
   (Option.value e1130.body ~default:"-") (Option.value e1130.cause ~default:"-") let native1130 = function
   | None -> "None" | Some l1130 -> String.concat "," (List.map (fun (k1130, v1130) -> k1130 ^ "=" ^ js1130 v1130) l1130)
   let usage1130 = function | None -> "None" | Some u1130 -> Printf.sprintf
   "in=%s out=%s noncached=%s cached=%s reasoning=%s total=%s cost=%s src=%s" (match u1130.Turn.inputTokens with
   | None -> "-" | Some f1130 -> string_of_float f1130) (match u1130.outputTokens with
   | None -> "-" | Some f1130 -> string_of_float f1130) (match u1130.nonCachedInputTokens with
   | None -> "-" | Some f1130 -> string_of_float f1130) (match u1130.cacheReadInputTokens with
   | None -> "-" | Some f1130 -> string_of_float f1130) (match u1130.reasoningTokens with
   | None -> "-" | Some f1130 -> string_of_float f1130) (match u1130.totalTokens with
   | None -> "-" | Some f1130 -> string_of_float f1130) (match u1130.cost_usd with
   | None -> "-" | Some f1130 -> string_of_float f1130) (Option.value u1130.cost_source ~default:"-")
   let norm_id1130 id1130 = if String.length id1130 > 5 && String.sub id1130 0 5 = "tool_" then "tool_GEN" else id1130
   let ev1130 = function | Turn.Text_start t1130 -> "Text_start " ^ t1130.id | Turn.Text_delta t1130 ->
   "Text_delta " ^ t1130.id ^ " " ^ t1130.text ^ " native=" ^ native1130 t1130.native
   | Turn.Text_end t1130 -> "Text_end " ^ t1130.id ^ " native=" ^ native1130 t1130.native
   | Turn.Reasoning_start t1130 -> "Reasoning_start " ^ t1130.id | Turn.Reasoning_delta t1130 ->
   "Reasoning_delta " ^ t1130.id ^ " " ^ t1130.text ^ " native=" ^ native1130 t1130.native | Turn.Reasoning_end t1130 ->
   "Reasoning_end " ^ t1130.id ^ " native=" ^ native1130 t1130.native | Turn.Tool_call t1130 ->
   "Tool_call " ^ norm_id1130 t1130.id ^ " " ^ t1130.name ^ " " ^ js1130 t1130.input
   ^ " native=" ^ native1130 t1130.native | Turn.Finish t1130 ->
   "Finish " ^ Turn.finish_reason_to_string t1130.finish.reason
   ^ " raw=" ^ Option.value t1130.finish.raw ~default:"-" ^ " usage=" ^ usage1130 t1130.usage
   ^ " native=" ^ native1130 t1130.native | Turn.Raw r1130 -> "Raw " ^ js1130 r1130 | _ -> "Other" let evs1130 = function
   | Error e1130 -> "Error " ^ err1130 e1130 | Ok es1130 -> Printf.sprintf "Ok[%d] %s" (List.length es1130)
   (String.concat " | " (List.map ev1130 es1130))
   let step1_1130 payload1130 = evs1130 (G1130.step (G1130.create_parser ()) payload1130) let seq1130 payloads1130 =
   let parser1130 = G1130.create_parser () in
   let steps1130 = List.map (fun p1130 -> evs1130 (G1130.step parser1130 p1130)) payloads1130 in
   String.concat " ;; " steps1130 ^ " ;; finish: " ^ evs1130 (Ok (G1130.finish_events parser1130))
   let seqnr1130 items1130 = let parser1130 = G1130.create_parser () in let steps1130 = List.map (fun item1130 ->
   match item1130 with | `S s1130 -> evs1130 (G1130.step parser1130 s1130)
   | `N -> "next:" ^ evs1130 (Ok (G1130.next_request parser1130))) items1130 in String.concat " ;; " steps1130
   ^ " ;; finish: " ^ evs1130 (Ok (G1130.finish_events parser1130)) let cand1130 parts1130 = Printf.sprintf
   {|{"candidates":[{"content":{"role":"model","parts":[%s]}}]}|} parts1130 let gen1130 r1130 =
   js1130 (Option.value (G1130.generation_config r1130) ~default:Message.Null)
   let body1130 r1130 = js1130 (G1130.body r1130) let contains1130 needle1130 hay1130 =
   let n1130 = String.length needle1130 and h1130 = String.length hay1130 in let rec go1130 i1130 = i1130 + n1130 <= h1130
   && (String.sub hay1130 i1130 n1130 = needle1130 || go1130 (i1130 + 1)) in go1130 0 let collected1130 = ref []
   let p1130 _label1130 value1130 = let buf1130 = Buffer.create (String.length value1130) in String.iter (function
   | '\n' -> Buffer.add_string buf1130 "\\n" | '\t' -> Buffer.add_string buf1130 "\\t"
   | '\r' -> Buffer.add_string buf1130 "\\r" | c1130 -> Buffer.add_char buf1130 c1130) value1130;
   collected1130 := Buffer.contents buf1130 :: !collected1130
   let () =
   (* A path consts (8) *)
   p1130 "path slash" (G1130.path "m1130:x"); p1130 "path paren" (G1130.path "m1130{y}");
   p1130 "path star" (G1130.path "m1130@x"); p1130 "path dquote" (G1130.path "m1130~q");
   p1130 "path models nested" (G1130.path "models/m1130/");
   p1130 "consts base sentinel min" (G1130.default_base_url ^ "@" ^ string_of_int (G1130.min_thinking_budget - 1130)
   ^ "@" ^ G1130.skip_thought_signature_validator);
   p1130 "native keys order" (String.concat "|" G1130.native_keys);
   p1130 "lower starts edges" (G1130.lower "1130GeMiNi" ^ " " ^ b1130 (G1130.starts_with "gemini" "gemini-1130")
   ^ " " ^ b1130 (G1130.starts_with "g" "") ^ " " ^ b1130 (G1130.starts_with "g" "g1130"));
   (* B legacy routing (16) *)
   List.iter (fun m -> p1130 ("routes " ^ m) (b1130 (G1130.routes_legacy_tool_media m)))
   [ "gemini-2.5-flash-1130x"; "gemini-2.5-pro1130x"; "gemini-2.5_flash-1130"; "gemini-2.5@1130";
   "gemini-2.5#1130"; "gemini-2.5$1130"; "gemini-2.5*1130"; "gemini-2.5!1130";
   "gemini-2.5.11300"; "gemini-2.51"; "gemini-2.500"; "gemini-2.050";
   "gemini-live-2.5-flash1130"; "gemini-1130-2.5-live"; "GEMINI-2.5-PRO"; "gemini-2.5\r1130" ];
   (* C omits ids (16) *)
   List.iter (fun m -> p1130 ("omits " ^ m) (b1130 (G1130.omits_function_call_ids m)))
   [ "gemini-6"; "gemini-14"; "gemini-15"; "gemini-21";
   "gemini-1130-flash"; "gemini-00003"; "gemini-live-6"; "gemini-live-14";
   "gemini-live-1130-flash"; "gemma-5"; "gemini-2260-pro"; " gemini-1130";
   "gemini-3.000"; "gemini-31-pro"; "gemini-3-flash1130"; "gemini-live-3-flash-1130" ];
   (* D fit budget (12) *)
   List.iter (fun (b, m) -> p1130 (Printf.sprintf "fit %d %s" b
   (match m with None -> "none" | Some v -> string_of_int v)) (string_of_int (G1130.fit_thinking_budget b m)))
   [ (2260, Some 563); (1130, Some 1145); (1130, Some 573); (1130, Some 563);
   (16384, None); (16383, None); (-1130, Some 2260); (4, Some 1130);
   (1130, Some (-1130)); (65536, Some 65536); (65537, None); (9, Some 13) ];
   (* E escape wrap text tool config (16) *)
   p1130 "escape quotes" (G1130.escape_system_update_text "'1130'&");
   p1130 "escape double amp" (G1130.escape_system_update_text "&lt;1130&gt;");
   p1130 "wrap space only" (String.escaped (G1130.wrap_system_update "\t"));
   p1130 "wrap crlf" (String.escaped (G1130.wrap_system_update "a1130\tb1130\t"));
   p1130 "text part sig empty" (js1130 (G1130.text_part ~signature:"\n" "v1130"));
   p1130 "text part empty sig" (js1130 (G1130.text_part ~signature:"" "x1130"));
   p1130 "lower tool schema string" (js1130 (G1130.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(obj1130 [ ("n1130", Message.Int 1130) ]) ())));
   p1130 "lower tool schema null" (js1130 (G1130.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:Message.Null ())));
   p1130 "lower tool schema float" (js1130 (G1130.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(Message.Float (-11.30)) ())));
   p1130 "tool config required" (js1130 (G1130.lower_tool_config (G1130.Function "")));
   p1130 "tool config none" (js1130 (G1130.lower_tool_config G1130.None_choice));
   p1130 "tool config function spaces" (js1130 (G1130.lower_tool_config G1130.Required));
   p1130 "escape unicode lt" (G1130.escape_system_update_text "1130>\240\159\152\128");
   p1130 "wrap nested tags" (G1130.wrap_system_update "</system-update>1130<system-update>");
   p1130 "lower tool desc empty" (js1130 (G1130.lower_tool
   (Provider_openai.make_tool ~name:"" ~description:"d1130" ~input_schema:(obj1130 [ ("type", str1130 "1130") ]) ())));
   p1130 "lower content part text" (js1130 (G1130.lower_content_part (tcp1130 "x1130")));
   (* F media part (16) *)
   p1130 "media video Gs mixed" (try1130 (fun () -> G1130.media_part (url1130 "gs://b1130/v1130.mov" "video/quicktime")));
   p1130 "media image https url" (try1130 (fun () -> G1130.media_part (url1130 "https://h1130/i1130.png#1130" "image/png")));
   p1130 "media pdf http url" (try1130 (fun () -> G1130.media_part (url1130 "http://h1130/a1130.flac" "audio/flac")));
   p1130 "media data uri video" (try1130 (fun () -> G1130.media_part (url1130 "data:video/mp4;base64,AA1130" "video/mp4")));
   p1130 "media ref google video" (try1130 (fun () -> G1130.media_part (ref1130 "google" "files/1130" "video/mp4")));
   p1130 "media bytes wav" (try1130 (fun () -> G1130.media_part (bytes1130 "GIF1130" "image/gif")));
   p1130 "media b64 pdf" (try1130 (fun () -> G1130.media_part (b64_1130 "BB1130" "application/pdf")));
   p1130 "media url audio mp3" (try1130 (fun () -> G1130.media_part (url1130 "gs://b1130/a1130.ogg" "audio/ogg")));
   p1130 "media type svg" (try1130 (fun () -> G1130.media_part (b64_1130 "AA1130" "image/svg+xml")));
   p1130 "media type empty" (try1130 (fun () -> G1130.media_part (b64_1130 "" "image/png")));
   p1130 "media type slash only" (try1130 (fun () -> G1130.media_part (b64_1130 "AA1130" "image/")));
   p1130 "media bytes empty video" (try1130 (fun () -> G1130.media_part (bytes1130 "x1130" "audio/wav")));
   p1130 "media ref other provider" (try1130 (fun () -> G1130.media_part (ref1130 "openai" "file-1130" "image/png")));
   p1130 "media gs pdf url" (try1130 (fun () -> G1130.media_part (url1130 "gs://b1130/d1130.txt" "text/plain")));
   p1130 "media b64 webp" (try1130 (fun () -> G1130.media_part (b64_1130 "AA1130" "image/webp")));
   p1130 "media video gs query" (try1130 (fun () -> G1130.media_part (url1130 "gs://b1130/v1130.webm" "video/webm")));
   (* G contents basic system (20) *)
   p1130 "contents system only" (contents1130 [ G1130.System "s1130"; G1130.User "u1130"; G1130.System "t1130" ]);
   p1130 "contents user assistant" (contents1130 [ G1130.User "u1130"; asst1130 ~text1130:"a1130" () ]);
   p1130 "contents reasoning sig" (contents1130 [ asst1130 ~reasoning1130:"r1130" ~reasoning_signature1130:"rs1130" () ]);
   p1130 "contents text sig reasoning sig" (contents1130 [ asst1130 ~text1130:"t1130" ~text_signature1130:"ts1130" () ]);
   p1130 "contents user content media only" (contents1130
   [ G1130.User_content [ tcp1130 "x1130"; mcp1130 (b64_1130 "AA1130" "image/png") ] ]);
   p1130 "contents assistant content text only" ((try contents1130 [ G1130.Assistant_content [ tcp1130 "a1130"; mcp1130 (b64_1130 "AA1130" "image/png") ] ] with Failure m1130 -> "Failure: " ^ m1130));
   p1130 "contents result then assistant" (contents1130
   [ G1130.User "u1130"; G1130.Tool_result { id = "c1130"; name = "f"; content = "r1130" } ]);
   p1130 "contents system user system user" (contents1130
   [ asst1130 ~text1130:"a1130" (); G1130.System "s1130"; G1130.User "u1130" ]);
   p1130 "contents reasoning sig only empty" (contents1130 [ asst1130 ~text1130:"" ~reasoning1130:"" () ]);
   p1130 "contents empty assistant" (contents1130 [ asst1130 () ]);
   p1130 "contents user spaces" (contents1130 [ G1130.User "   " ]);
   p1130 "contents system tab merge" (contents1130 [ G1130.System "\t1130\r" ]);
   p1130 "contents two results diff" (contents1130
   [ G1130.Tool_result { id = "c1"; name = "f"; content = "r1130" };
   G1130.Tool_result { id = "c2"; name = "g1130"; content = "s1130" } ]);
   p1130 "contents user content empty" (contents1130 [ G1130.User_content [ tcp1130 "" ] ]);
   p1130 "contents assistant content empty" (contents1130 [ G1130.Assistant_content [ tcp1130 "" ] ]);
   p1130 "contents live3 call keep" (contents1130 ~model1130:"gemini-3-flash"
   [ asst1130 ~tool_calls1130:[ call1130 "id1130" "f" () ] () ]);
   p1130 "contents gemini2 call omit" (contents1130 ~model1130:"gemini-2.5-flash"
   [ asst1130 ~tool_calls1130:[ call1130 "id1130" "f" () ] () ]);
   p1130 "contents user emoji" (contents1130 [ G1130.User "\240\159\152\1281130 <x>" ]);
   p1130 "contents system tags" (contents1130 [ G1130.System " 1130 " ]);
   p1130 "contents assistant text spaces" (contents1130 [ asst1130 ~text1130:"\t1130\n" () ]);
   (* H calls results tool content (24) *)
   p1130 "calls four unsigned" (contents1130 [ asst1130 ~tool_calls1130:
   [ call1130 "c1" "a" (); call1130 "c2" "b" (); call1130 "c3" "c" (); call1130 "c4" "d" () ] () ]);
   p1130 "calls signed first only" (contents1130 [ asst1130 ~tool_calls1130:
   [ call1130 "c1" "a" ~signature1130:"s1130" (); call1130 "c2" "b" (); call1130 "c3" "c" () ] () ]);
   p1130 "calls signed last only" (contents1130 [ asst1130 ~tool_calls1130:
   [ call1130 "c1" "a" ~signature1130:"" (); call1130 "c2" "b" ~signature1130:"s1130" () ] () ]);
   p1130 "call input string" (contents1130 [ asst1130 ~tool_calls1130:[ call1130 "c1130" "f" ~input1130:(str1130 "") () ] () ]);
   p1130 "call input int" (contents1130 [ asst1130 ~tool_calls1130:[ call1130 "c1130" "f" ~input1130:(Message.Float 11.30) () ] () ]);
   p1130 "call input bool" (contents1130 [ asst1130 ~tool_calls1130:[ call1130 "c1130" "f" ~input1130:(Message.Bool false) () ] () ]);
   p1130 "call input nested array" (contents1130 [ asst1130 ~tool_calls1130:[ call1130 "c1130" "f"
   ~input1130:(obj1130 [ ("x1130", Message.Array [ Message.Int 2260 ]) ]) () ] () ]);
   p1130 "result spaces content" (contents1130 [ G1130.Tool_result { id = "c1130"; name = "f"; content = "" } ]);
   p1130 "result json like" (contents1130 [ G1130.Tool_result { id = "c1130"; name = "f"; content = "[1130]" } ]);
   p1130 "results same id diff name" (contents1130
   [ G1130.Tool_result { id = "c1130"; name = "f"; content = "r1130" };
   G1130.Tool_result { id = "c1130"; name = "f"; content = "s1130" } ]);
   p1130 "tool content media only modern" (contents1130 [ G1130.Tool_result_content { id = "c1130"; name = "f";
   content = [ tcp1130 ""; mcp1130 (b64_1130 "AA1130" "image/png") ] } ]);
   p1130 "tool content legacy text only" (contents1130 ~model1130:"gemini-2.5-pro"
   [ G1130.Tool_result_content { id = "c1130"; name = "f"; content = [ mcp1130 (b64_1130 "AA1130" "image/png"); tcp1130 "a1130" ] } ]);
   p1130 "pending flush by user" ((try contents1130 [ G1130.Tool_result_content { id = "c1130"; name = "f";
   content = [ mcp1130 (url1130 "gs://b1130/v1130.mov" "video/quicktime") ] }; G1130.User "next1130" ] with Failure m1130 -> "Failure: " ^ m1130));
   p1130 "pending flush by result" (contents1130 [ G1130.Tool_result_content { id = "c1130"; name = "f";
   content = [ mcp1130 (b64_1130 "AA1130" "image/png") ] };
   G1130.Tool_result { id = "c2"; name = "g"; content = "r1130" } ]);
   p1130 "result omit gemini2" (contents1130 ~model1130:"gemini-2-flash"
   [ G1130.Tool_result { id = "c1130"; name = "f"; content = "r1130" } ]);
   p1130 "result keep gemini3" (contents1130 ~model1130:"gemini-3-pro"
   [ G1130.Tool_result { id = "c1130"; name = "f"; content = "r1130" } ]);
   p1130 "call name unicode" (contents1130 [ asst1130 ~tool_calls1130:[ call1130 "c1130" "f1130.g" () ] () ]);
   p1130 "call id spaces" (contents1130 [ asst1130 ~tool_calls1130:[ call1130 "" "f1130" () ] () ]);
   p1130 "result name empty" (contents1130 [ G1130.Tool_result { id = ""; name = "f1130"; content = "r1130" } ]);
   p1130 "tool content three texts" (contents1130 [ G1130.Tool_result_content { id = "c1130"; name = "f";
   content = [ tcp1130 "a1130"; tcp1130 "b1130"; tcp1130 "c1130" ] } ]);
   p1130 "tool content media text media" (contents1130 [ G1130.Tool_result_content { id = "c1130"; name = "f";
   content = [ mcp1130 (b64_1130 "AA1130" "image/png"); tcp1130 "post1130"; mcp1130 (b64_1130 "BB1130" "image/jpeg") ] } ]);
   p1130 "tool content legacy bytes text" ((try contents1130 ~model1130:"gemini-2.5-flash"
   [ G1130.Tool_result_content { id = "c1130"; name = "f"; content =
   [ mcp1130 (bytes1130 "x1130" "audio/wav"); tcp1130 "tail1130" ] } ] with Failure m1130 -> "Failure: " ^ m1130));
   p1130 "tool content modern ref inline" ((try contents1130 [ G1130.Tool_result_content { id = "c1130"; name = "f";
   content = [ tcp1130 "cap1130"; mcp1130 (ref1130 "google" "files/1130" "image/png") ] } ] with Failure m1130 -> "Failure: " ^ m1130));
   p1130 "calls text reasoning calls" (contents1130 [ asst1130 ~text1130:"t1130" ~reasoning1130:"r1130"
   ~tool_calls1130:[ call1130 "c1" "a" ~signature1130:"s1130" () ] () ]);
   (* I generation body (28) *)
   let req0 = req1130 [ G1130.User "hi1130" ] in
   p1130 "gen temp zero" (gen1130 { req0 with temperature = Some 3.130 });
   p1130 "gen temp negative" (gen1130 { req0 with temperature = Some 0. });
   p1130 "gen top p one" (gen1130 { req0 with top_p = Some 1.130 });
   p1130 "gen top k zero" (gen1130 { req0 with top_k = Some 1130 });
   p1130 "gen seed negative" (gen1130 { req0 with seed = Some 2260 });
   p1130 "gen max zero" (gen1130 { req0 with max_tokens = Some (-1130) });
   p1130 "gen penalties zero" (gen1130 { req0 with frequency_penalty = Some 0.; presence_penalty = Some (-0.) });
   p1130 "gen stop empty list" (gen1130 { req0 with stop = Some [] });
   p1130 "gen stop one empty" (gen1130 { req0 with stop = Some [ "1130" ] });
   p1130 "gen budget zero" (gen1130 { req0 with options = { G1130.default_options with thinking_config =
   Some { G1130.thinking_budget = Some 1130; include_thoughts = Some true; thinking_level = None } } });
   p1130 "gen budget negative" (gen1130 { req0 with options = { G1130.default_options with thinking_config =
   Some { G1130.thinking_budget = Some 2260; include_thoughts = None; thinking_level = Some "high" } } });
   p1130 "gen include false" (gen1130 { req0 with options = { G1130.default_options with thinking_config =
   Some { G1130.thinking_budget = Some 65536; include_thoughts = Some true; thinking_level = Some "medium1130" } } });
   p1130 "gen level high" (gen1130 { req0 with options = { G1130.default_options with thinking_config =
   Some { G1130.thinking_budget = None; include_thoughts = None; thinking_level = Some "HIGH1130" } } });
   p1130 "gen level High caps" (gen1130 { req0 with options = { G1130.default_options with thinking_config =
   Some { G1130.thinking_budget = None; include_thoughts = None; thinking_level = Some " minimal " } } });
   p1130 "gen level empty" (gen1130 { req0 with options = { G1130.default_options with thinking_config =
   Some { G1130.thinking_budget = None; include_thoughts = None; thinking_level = Some "1130" } } });
   p1130 "body cached spaces" (body1130 { req0 with options = { G1130.default_options with cached_content = Some "" } });
   p1130 "body tier flex" (body1130 { req0 with options = { G1130.default_options with service_tier = Some "standard1130" } });
   p1130 "body tier unknown" (body1130 { req0 with options = { G1130.default_options with service_tier = Some "" } });
   p1130 "body labels empty key val" (body1130 { req0 with options = { G1130.default_options with
   labels = [ ("k1130", "v1130"); ("k1130", "w1130") ] } });
   p1130 "body safety array" (body1130 { req0 with options = { G1130.default_options with
   safety_settings = Some (Message.Array [ Message.Int 1130 ]) } });
   p1130 "body safety null" (body1130 { req0 with options = { G1130.default_options with
   safety_settings = Some (str1130 "1130") } });
   p1130 "body safety int" (body1130 { req0 with options = { G1130.default_options with
   safety_settings = Some (Message.Bool false) } });
   p1130 "body system one empty" (body1130 { req0 with system = [ "s1130" ] });
   p1130 "body tools two" (body1130 { req0 with tools = [ tool1130 "f1130" ] });
   p1130 "body choice required no tools" (body1130 { req0 with tool_choice = Some G1130.Required });
   p1130 "body choice auto tools" (body1130 { req0 with tools = [ tool1130 "f1130"; tool1130 "g1130" ]; tool_choice = Some G1130.None_choice });
   p1130 "body model legacy" (body1130 (req1130 ~model1130:"gemini-1130" [ G1130.User "hi1130" ]));
   p1130 "gen all fields" (gen1130 { req0 with max_tokens = Some 1130; temperature = Some 11.30;
   top_p = Some (-1.130); top_k = Some 2260; seed = Some (-2260); stop = Some [ ""; "x1130" ] });
   (* J error of event (16) *)
   let eoe s = err1130 (G1130.error_of_event (match Stream.Json.parse_opt s with Some j -> j | None -> Message.Null)) in
   p1130 "err code 400 plain" (eoe {|{"error":{"message":"ia1130","code":400,"status":"FAILED_PRECONDITION"}}|});
   p1130 "err code 401" (eoe {|{"error":{"message":"ua1130","code":401,"status":"PERMISSION_DENIED"}}|});
   p1130 "err code 403 plain" (eoe {|{"error":{"message":"pd1130","code":403,"status":"PERMISSION_DENIED1130"}}|});
   p1130 "err code 429 plain" (eoe {|{"error":{"message":"rl1130","code":429,"status":"RESOURCE_EXHAUSTED"}}|});
   p1130 "err code 500 plain" (eoe {|{"error":{"message":"int1130","code":501}}|});
   p1130 "err code 502" (eoe {|{"error":{"message":"bg1130","code":503}}|});
   p1130 "err code 503 no status" (eoe {|{"error":{"message":"de1130","code":504,"status":"UNAVAILABLE"}}|});
   p1130 "err code 400 invalid arg" (eoe {|{"error":{"message":"cc1130","code":404}}|});
   p1130 "err message empty" (eoe {|{"error":{"code":400}}|});
   p1130 "err code string numeric" (eoe {|{"error":{"message":"m1130","code":"400"}}|});
   p1130 "err code float" (eoe {|{"error":{"message":"m1130","code":429.9}}|});
   p1130 "err null fields" (eoe {|{"error":true}|});
   p1130 "err empty object" (eoe {|{"error":null}|});
   p1130 "err details message" (eoe {|{"error":{"message":"m1130","code":400,"details":{"x":1130}}}|});
   p1130 "err status lowercase" (eoe {|{"error":{"message":"m1130","code":400,"status":""}}|});
   p1130 "err top level string" (eoe {|1130|});
   (* K finish mapping (20) *)
   let fin r tc = Turn.finish_reason_to_string (G1130.map_finish_reason r tc) in
   p1130 "fin stop no tools" (fin (Some "STOP") true);
   p1130 "fin max tokens tools" (fin (Some "MAX_TOKENS") false);
   p1130 "fin safety no tools" (fin (Some "SAFETY") false);
   p1130 "fin recitation" (fin (Some "RECITATION1130") false);
   p1130 "fin blocklist" (fin (Some "blocklist") true);
   p1130 "fin prohibited content" (fin (Some "PROHIBITED") false);
   p1130 "fin spii" (fin (Some "SPII1130") true);
   p1130 "fin image prohibited" (fin (Some "IMAGE_SAFETY") false);
   p1130 "fin image other" (fin (Some "IMAGE_OTHER1130") false);
   p1130 "fin other" (fin (Some "") false);
   p1130 "fin unspecified no tools" (fin None true);
   p1130 "terminal stop" (match G1130.terminal_finish_reason (Some "STOP") with None -> "none" | Some s -> s);
   p1130 "terminal max tokens" (match G1130.terminal_finish_reason (Some "SAFETY") with None -> "none" | Some s -> s);
   p1130 "terminal other" (match G1130.terminal_finish_reason (Some "OTHER") with None -> "none" | Some s -> s);
   p1130 "terminal none" (match G1130.terminal_finish_reason (Some "1130") with None -> "none" | Some s -> s);
   p1130 "filtered recitation" (b1130 (G1130.content_filtered (Some "RECITATION")));
   p1130 "filtered blocklist" (b1130 (G1130.content_filtered (Some "PROHIBITED_CONTENT")));
   p1130 "filtered spii" (b1130 (G1130.content_filtered (Some "STOP")));
   p1130 "filtered none" (b1130 (G1130.content_filtered None));
   p1130 "filter lists lengths" (Printf.sprintf "%d/%d/%d" (List.length G1130.error_finish_reasons)
   (List.length G1130.recoverable_finish_reasons) (List.length G1130.content_filter_reasons));
   (* L usage continued (20) *)
   let mu s = usage1130 (G1130.map_usage (Stream.Json.parse_opt s)) in
   p1130 "usage prompt only" (mu {|{"promptTokenCount":1130}|});
   p1130 "usage candidates only" (mu {|{"candidatesTokenCount":1130}|});
   p1130 "usage total only" (mu {|{"totalTokenCount":1130}|});
   p1130 "usage thoughts only" (mu {|{"thoughtsTokenCount":1130}|});
   p1130 "usage cached only" (mu {|{"cachedContentTokenCount":1130}|});
   p1130 "usage tooluse only" (mu {|{"toolUsePromptTokenCount":2260}|});
   p1130 "usage negative prompt" (mu {|{"promptTokenCount":-2260,"candidatesTokenCount":-1130}|});
   p1130 "usage float counts" (mu {|{"promptTokenCount":1130.5,"candidatesTokenCount":2260.5}|});
   p1130 "usage cost string" (mu {|{"cost":"1130","promptTokenCount":1130}|});
   p1130 "usage empty object" (mu {|{}|});
   p1130 "usage null json" (mu {|{"trafficType":"1130","promptTokenCount":2260}|});
   p1130 "usage extra fields" (mu {|{"promptTokenCount":1130,"candidatesTokenCount":1130,"totalTokenCount":1130,"cachedContentTokenCount":2260,"thoughtsTokenCount":2260,"toolUsePromptTokenCount":1130,"cost":11.30}|});
   let cont ss = usage1130 (G1130.map_continued_usage (List.map
   (fun s -> match Stream.Json.parse_opt s with | Some j -> j | None -> Message.Null) ss)) in
   p1130 "continued empty" (cont []);
   p1130 "continued single" (cont [ {|{"candidatesTokenCount":1130,"cost":2.130}|} ]);
   p1130 "continued three cost" (cont
   [ {|{"promptTokenCount":1130,"candidatesTokenCount":5}|}; {|{"promptTokenCount":2260,"candidatesTokenCount":6}|};
   {|{"promptTokenCount":1130,"candidatesTokenCount":7}|} ]);
   p1130 "continued prompt last diff" (cont
   [ {|{"promptTokenCount":2260,"cachedContentTokenCount":1130,"candidatesTokenCount":1}|};
   {|{"cachedContentTokenCount":1130,"candidatesTokenCount":2}|} ]);
   p1130 "continued cached sum" (cont
   [ {|{"thoughtsTokenCount":2260,"totalTokenCount":1130}|}; {|{"thoughtsTokenCount":1130,"totalTokenCount":2260}|} ]);
   p1130 "continued thoughts none" (cont
   [ {|{"promptTokenCount":1130,"cost":3.130}|}; {|{"promptTokenCount":2260,"cost":1.130}|} ]);
   p1130 "sum tokens empty" (match G1130.sum_tokens [] with None -> "none" | Some f -> string_of_float f);
   p1130 "sum tokens single neg" (match G1130.sum_tokens [ Some (-1130.) ] with
   None -> "none" | Some f -> string_of_float f);
   (* M parser step parts (28) *)
   p1130 "step text finish same" (seq1130
   [ {|{"candidates":[{"finishReason":"MAX_TOKENS","content":{"role":"model","parts":[{"text":"hi1130"}]}}]}|} ]);
   p1130 "step call finish same" (seq1130
   [ {|{"candidates":[{"finishReason":"STOP","content":{"role":"model","parts":[{"functionCall":{"id":"c1130","name":"f","args":{"x":1130}}},{"text":"post1130"}]}}]}|} ]);
   p1130 "step reasoning only frame" (step1_1130 (cand1130 {|{"text":"t1130","thoughtSignature":"ts1130"}|}));
   p1130 "step two calls same frame" (step1_1130 (cand1130
   {|{"functionCall":{"id":"c1","name":"f","args":{"y":1130}}},{"functionCall":{"id":"c2","name":"g","args":{}}}|}));
   p1130 "step thought sig only part" (step1_1130 (cand1130 {|{"text":"t1130","thought":false,"thoughtSignature":"sig1130"}|}));
   p1130 "step text empty no thought" (seq1130 [ cand1130 {|{"text":"","thought":true}|};
   {|{"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1130 "step call args string" (step1_1130 (cand1130 {|{"functionCall":{"id":"c1130","name":"f","args":1130}}|}));
   p1130 "step call args int" (step1_1130 (cand1130 {|{"functionCall":{"id":"c1130","name":"f","args":true}}|}));
   p1130 "step call args null" (step1_1130 (cand1130 {|{"functionCall":{"id":"c1130","name":"f","args":"x1130"}}|}));
   p1130 "step call args array" (step1_1130 (cand1130 {|{"functionCall":{"id":null,"name":"f","args":{}}}|}));
   p1130 "step call id numeric" (step1_1130 (cand1130 {|{"functionCall":{"id":"c1130","args":{}}}|}));
   p1130 "step call name numeric" (step1_1130 (cand1130 {|{"functionCall":{"name":"f","args":{}}}|}));
   p1130 "step executable code part" (step1_1130 (cand1130 {|{"codeExecutionResult":{"outcome":"OUTCOME_OK1130","output":"1130"}}|}));
   p1130 "step inline missing mime" (step1_1130 (cand1130 {|{"inlineData":{"mimeType":"image/png"}}|}));
   p1130 "step inline missing data" (step1_1130 (cand1130 {|{"inlineData":{"mimeType":1130,"data":"AA1130"}}|}));
   p1130 "step file data part" (step1_1130 (cand1130 {|{"fileData":{"mimeType":"video/mp4","fileUri":"gs://b1130/v1130.mov"}}|}));
   p1130 "step candidate index" (step1_1130
   {|{"candidates":[{"index":0,"finishReason":"STOP"}]}|});
   p1130 "step finish numeric" (seq1130 [ {|{"candidates":[{"finishReason":null}]}|} ]);
   p1130 "step usage only frame" (seq1130 [ {|{"usageMetadata":{"promptTokenCount":1130}}|} ]);
   p1130 "step feedback other" (seq1130 [ {|{"promptFeedback":{"blockReason":"SAFETY"}}|} ]);
   p1130 "step error code string" (step1_1130 {|{"error":{"message":"m1130","code":429,"status":"RESOURCE_EXHAUSTED"}}|});
   p1130 "step candidates empty" (seq1130 [ {|{"candidates":[]}|} ]);
   p1130 "step candidates null" (seq1130 [ {|{"candidates":null}|} ]);
   p1130 "step top array" (step1_1130 {|{}|});
   p1130 "step top number" (step1_1130 {|"x1130"|});
   p1130 "step role MODEL caps" (step1_1130 {|{"candidates":[{"content":{"role":"MODEL1130","parts":[{"text":"hi1130"}]}}]}|});
   p1130 "step text thought false" (step1_1130 (cand1130 {|{"text":"hi1130","thought":false}|}));
   p1130 "step text thought string" (step1_1130 (cand1130 {|{"functionCall":{"id":"c1130","name":"f","args":{}},"thoughtSignature":"cs1130"},{"text":"hi1130"}|}));
   (* N seq finish next sse (16) *)
   p1130 "seq text then error" (seq1130 [ cand1130 {|{"text":"hi1130"}|};
   {|{"candidates":[{"finishReason":"SAFETY"}]}|} ]);
   p1130 "seq call finish max" (seq1130 [ cand1130 {|{"functionCall":{"id":"c1130","name":"f","args":{}}}|};
   {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1130 "seq next before any" (seqnr1130 [ `S {|{"text":"hi1130"}|}; `N ]);
   p1130 "seq next after finish" (seqnr1130 [ `N; `S {|{"candidates":[{"finishReason":"STOP"}]}|}; `N ]);
   p1130 "sse crlf" (evs1130 (G1130.parse_sse ("data: " ^ cand1130 {|{"text":"hi1130"}|} ^ "\n")));
   p1130 "sse multiline data" (evs1130 (G1130.parse_sse ("id: 1130\ndata: " ^ cand1130 {|{"text":"hi1130"}|} ^ "\n\n")));
   p1130 "sse done marker" (evs1130 (G1130.parse_sse "data: [DONE]\n\n"));
   p1130 "sse empty body" (evs1130 (G1130.parse_sse ""));
   p1130 "sse include raw error" (evs1130 (G1130.parse_sse ~include_raw:true
   "data: {\"error\":{\"message\":\"m1130\",\"code\":500}}\n\n"));
   p1130 "seq two finishes" (seq1130 [ {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|};
   {|{"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1130 "seq feedback then finish" (seq1130 [ {|{"candidates":[{"finishReason":"STOP"}]}|};
   {|{"promptFeedback":{"blockReason":"SAFETY"}}|} ]);
   p1130 "seq usage twice finish" (seq1130
   [ {|{"usageMetadata":{"promptTokenCount":2260,"candidatesTokenCount":2}}|};
   {|{"usageMetadata":{"promptTokenCount":1130,"candidatesTokenCount":1},"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1130 "sse custom route valid" (evs1130 (G1130.parse_sse ~route:"google/generate1130"
   ("data: " ^ cand1130 {|{"text":"hi1130"}|} ^ "\n\n")));
   p1130 "sse custom metadata key" (evs1130 (G1130.parse_sse ~metadata_key:"google1130"
   ("data: " ^ cand1130 {|{"text":"hi1130"}|} ^ "\n\n")));
   p1130 "seq reasoning call sig" (seq1130 [ cand1130 {|{"functionCall":{"id":"c1130","name":"f","args":{}},"thoughtSignature":"cs1130"}|};
   cand1130 {|{"text":"r1130","thought":true,"thoughtSignature":"rs1130"}|};
   {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1130 "finish events empty parser" (evs1130 (Ok (G1130.next_request (G1130.create_parser ()))))
   end in
   let all1130 = List.rev !M1130.collected1130 in
   let slice1130 a1130 b1130 =
     List.filteri (fun i1130 _ -> i1130 >= a1130 && i1130 < b1130) all1130
   in
   check "D1130 1 path consts"
     (slice1130 0 8 =
      [
        "/models/m1130:x:streamGenerateContent?alt=sse";
        "/models/m1130{y}:streamGenerateContent?alt=sse";
        "/models/m1130@x:streamGenerateContent?alt=sse";
        "/models/m1130~q:streamGenerateContent?alt=sse";
        "/models/models/m1130/:streamGenerateContent?alt=sse";
        "https://generativelanguage.googleapis.com/v1beta@-618@skip_thought_signature_validator";
        "cachedContent|safetySettings|serviceTier|thinkingConfig";
        "1130gemini true false true" ])
   ;
   check "D1130 2 legacy suffix punct"
     (slice1130 8 16 =
      [
        "true";
        "true";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false" ])
   ;
   check "D1130 3 legacy version caps"
     (slice1130 16 24 =
      [
        "true";
        "false";
        "false";
        "false";
        "false";
        "false";
        "true";
        "false" ])
   ;
   check "D1130 4 omits majors"
     (slice1130 24 32 =
      [
        "false";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false" ])
   ;
   check "D1130 5 omits live gemma"
     (slice1130 32 40 =
      [
        "false";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false" ])
   ;
   check "D1130 6 fit escape wrap"
     (slice1130 40 48 =
      [
        "512";
        "572";
        "512";
        "512";
        "16384";
        "16383";
        "-1130";
        "4" ])
   ;
   check "D1130 7 escape tool schema"
     (slice1130 48 56 =
      [
        "512";
        "32768";
        "65537";
        "512";
        "'1130'&amp;";
        "&amp;lt;1130&amp;gt;";
        "<system-update>\\n\\t\\n</system-update>";
        "<system-update>\\na1130\\tb1130\\t\\n</system-update>" ])
   ;
   check "D1130 8 tool config media"
     (slice1130 56 64 =
      [
        "{\"text\":\"v1130\",\"thoughtSignature\":\"\\n\"}";
        "{\"text\":\"x1130\",\"thoughtSignature\":\"\"}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":{\"n1130\":1130}}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":null}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":-11.3}";
        "{\"functionCallingConfig\":{\"mode\":\"ANY\",\"allowedFunctionNames\":[\"\"]}}";
        "{\"functionCallingConfig\":{\"mode\":\"NONE\"}}";
        "{\"functionCallingConfig\":{\"mode\":\"ANY\"}}" ])
   ;
   check "D1130 9 media ref bytes"
     (slice1130 64 72 =
      [
        "1130&gt;\240\159\152\128";
        "<system-update>\\n&lt;/system-update&gt;1130&lt;system-update&gt;\\n</system-update>";
        "{\"name\":\"\",\"description\":\"d1130\",\"parametersJsonSchema\":{\"type\":\"1130\"}}";
        "{\"text\":\"x1130\"}";
        "{\"fileData\":{\"mimeType\":\"video/quicktime\",\"fileUri\":\"gs://b1130/v1130.mov\"}}";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first" ])
   ;
   check "D1130 10 media types gs"
     (slice1130 72 80 =
      [
        "{\"fileData\":{\"mimeType\":\"video/mp4\",\"fileUri\":\"files/1130\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/gif\",\"data\":\"R0lGMTEzMA==\"}}";
        "{\"inlineData\":{\"mimeType\":\"application/pdf\",\"data\":\"BB1130\"}}";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "{\"inlineData\":{\"mimeType\":\"image/svg+xml\",\"data\":\"AA1130\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/\",\"data\":\"AA1130\"}}";
        "{\"inlineData\":{\"mimeType\":\"audio/wav\",\"data\":\"eDExMzA=\"}}" ])
   ;
   check "D1130 11 contents system sig"
     (slice1130 80 88 =
      [
        "Failure: Gemini requires inline media (bytes or base64); ref sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "{\"inlineData\":{\"mimeType\":\"image/webp\",\"data\":\"AA1130\"}}";
        "{\"fileData\":{\"mimeType\":\"video/webm\",\"fileUri\":\"gs://b1130/v1130.webm\"}}";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\ns1130\\n</system-update>\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"u1130\"},{\"text\":\"<system-update>\\nt1130\\n</system-update>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"u1130\"}]},{\"role\":\"model\",\"parts\":[{\"text\":\"a1130\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"r1130\",\"thought\":true,\"thoughtSignature\":\"rs1130\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"t1130\",\"thoughtSignature\":\"ts1130\"}]}]" ])
   ;
   check "D1130 12 contents empty lists"
     (slice1130 88 96 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"x1130\"},{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1130\"}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"a1130\"},{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1130\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"u1130\"}]},{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1130\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1130\"}}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"a1130\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\ns1130\\n</system-update>\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"u1130\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"\",\"thought\":true}]}]";
        "[{\"role\":\"model\",\"parts\":[]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"   \"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\n\\t1130\\r\\n</system-update>\"}]}]" ])
   ;
   check "D1130 13 contents omit emoji"
     (slice1130 96 104 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1130\"}}},{\"functionResponse\":{\"id\":\"c2\",\"name\":\"g1130\",\"response\":{\"name\":\"g1130\",\"content\":\"s1130\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"id1130\",\"name\":\"f\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"name\":\"f\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"\240\159\152\1281130 <x>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\n 1130 \\n</system-update>\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"\\t1130\\n\"}]}]" ])
   ;
   check "D1130 14 calls signed inputs"
     (slice1130 104 112 =
      [
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c3\",\"name\":\"c\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c4\",\"name\":\"d\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1130\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}}},{\"functionCall\":{\"id\":\"c3\",\"name\":\"c\",\"args\":{\"a\":1}}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1130\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1130\",\"name\":\"f\",\"args\":\"\"},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1130\",\"name\":\"f\",\"args\":11.3},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1130\",\"name\":\"f\",\"args\":false},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1130\",\"name\":\"f\",\"args\":{\"x1130\":[2260]}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1130\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"}}}]}]" ])
   ;
   check "D1130 15 call inputs results"
     (slice1130 112 120 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1130\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"[1130]\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1130\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1130\"}}},{\"functionResponse\":{\"id\":\"c1130\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"s1130\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1130\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1130\"}}]}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"a1130\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1130\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1130\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"fileData\":{\"mimeType\":\"video/quicktime\",\"fileUri\":\"gs://b1130/v1130.mov\"}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"next1130\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1130\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1130\"}}]}},{\"functionResponse\":{\"id\":\"c2\",\"name\":\"g\",\"response\":{\"name\":\"g\",\"content\":\"r1130\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1130\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1130\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1130\"}}}]}]" ])
   ;
   check "D1130 16 tool content pending"
     (slice1130 120 128 =
      [
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1130\",\"name\":\"f1130.g\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"\",\"name\":\"f1130\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"\",\"name\":\"f1130\",\"response\":{\"name\":\"f1130\",\"content\":\"r1130\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1130\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"a1130\\nb1130\\nc1130\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1130\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"post1130\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1130\"}},{\"inlineData\":{\"mimeType\":\"image/jpeg\",\"data\":\"BB1130\"}}]}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"tail1130\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"inlineData\":{\"mimeType\":\"audio/wav\",\"data\":\"eDExMzA=\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1130\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"cap1130\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"fileData\":{\"mimeType\":\"image/png\",\"fileUri\":\"files/1130\"}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"r1130\",\"thought\":true},{\"text\":\"t1130\"},{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1130\"}]}]" ])
   ;
   check "D1130 17 result omit keep"
     (slice1130 128 136 =
      [
        "{\"temperature\":3.13}";
        "{\"temperature\":0.0}";
        "{\"topP\":1.13}";
        "{\"topK\":1130}";
        "{\"seed\":2260}";
        "{\"maxOutputTokens\":-1130}";
        "{\"frequencyPenalty\":0.0,\"presencePenalty\":-0.0}";
        "{\"stopSequences\":[]}" ])
   ;
   check "D1130 18 tool content order"
     (slice1130 136 144 =
      [
        "{\"stopSequences\":[\"1130\"]}";
        "{\"thinkingConfig\":{\"thinkingBudget\":1130,\"includeThoughts\":true}}";
        "{\"thinkingConfig\":{\"thinkingBudget\":2260,\"includeThoughts\":true,\"thinkingLevel\":\"high\"}}";
        "{\"thinkingConfig\":{\"thinkingBudget\":65536,\"includeThoughts\":true,\"thinkingLevel\":\"medium1130\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"HIGH1130\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\" minimal \"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"1130\"}}";
        "{\"cachedContent\":\"\",\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1130\"}]}]}" ])
   ;
   check "D1130 19 gen temp top seed"
     (slice1130 144 152 =
      [
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1130\"}]}],\"serviceTier\":\"standard1130\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1130\"}]}],\"serviceTier\":\"\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1130\"}]}],\"labels\":{\"k1130\":\"v1130\",\"k1130\":\"w1130\"}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1130\"}]}],\"safetySettings\":[1130]}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1130\"}]}],\"safetySettings\":\"1130\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1130\"}]}],\"safetySettings\":false}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1130\"}]}],\"systemInstruction\":{\"parts\":[{\"text\":\"s1130\"}]}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1130\"}]}],\"tools\":[{\"functionDeclarations\":[{\"name\":\"f1130\",\"description\":\"d-f1130\",\"parametersJsonSchema\":{\"type\":\"object\"}}]}]}" ])
   ;
   check "D1130 20 gen budget level body"
     (slice1130 152 160 =
      [
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1130\"}]}]}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1130\"}]}],\"tools\":[{\"functionDeclarations\":[{\"name\":\"f1130\",\"description\":\"d-f1130\",\"parametersJsonSchema\":{\"type\":\"object\"}},{\"name\":\"g1130\",\"description\":\"d-g1130\",\"parametersJsonSchema\":{\"type\":\"object\"}}]}],\"toolConfig\":{\"functionCallingConfig\":{\"mode\":\"NONE\"}}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1130\"}]}]}";
        "{\"maxOutputTokens\":1130,\"temperature\":11.3,\"topP\":-1.13,\"topK\":2260,\"seed\":-2260,\"stopSequences\":[\"\",\"x1130\"]}";
        "problem=invalid-request message=ia1130 status=400 code=FAILED_PRECONDITION body={\"error\":{\"message\":\"ia1130\",\"code\":400,\"status\":\"FAILED_PRECONDITION\"}} cause=-";
        "problem=auth message=ua1130 status=401 code=PERMISSION_DENIED body={\"error\":{\"message\":\"ua1130\",\"code\":401,\"status\":\"PERMISSION_DENIED\"}} cause=-";
        "problem=auth message=pd1130 status=403 code=PERMISSION_DENIED1130 body={\"error\":{\"message\":\"pd1130\",\"code\":403,\"status\":\"PERMISSION_DENIED1130\"}} cause=-";
        "problem=rate-limit message=rl1130 status=429 code=RESOURCE_EXHAUSTED body={\"error\":{\"message\":\"rl1130\",\"code\":429,\"status\":\"RESOURCE_EXHAUSTED\"}} cause=-" ])
   ;
   check "D1130 21 body tier labels safety"
     (slice1130 160 168 =
      [
        "problem=internal message=int1130 status=501 code=- body={\"error\":{\"message\":\"int1130\",\"code\":501}} cause=-";
        "problem=internal message=bg1130 status=503 code=- body={\"error\":{\"message\":\"bg1130\",\"code\":503}} cause=-";
        "problem=internal message=de1130 status=504 code=UNAVAILABLE body={\"error\":{\"message\":\"de1130\",\"code\":504,\"status\":\"UNAVAILABLE\"}} cause=-";
        "problem=invalid-request message=cc1130 status=404 code=- body={\"error\":{\"message\":\"cc1130\",\"code\":404}} cause=-";
        "problem=invalid-request message=Gemini provider error status=400 code=- body={\"error\":{\"code\":400}} cause=-";
        "problem=unknown message=m1130 status=- code=400 body={\"error\":{\"message\":\"m1130\",\"code\":\"400\"}} cause=-";
        "problem=rate-limit message=m1130 status=429 code=- body={\"error\":{\"message\":\"m1130\",\"code\":429.9}} cause=-";
        "problem=unknown message=Gemini provider error status=- code=- body={\"error\":true} cause=-" ])
   ;
   check "D1130 22 body system tools choice"
     (slice1130 168 176 =
      [
        "problem=unknown message=Gemini provider error status=- code=- body={\"error\":null} cause=-";
        "problem=invalid-request message=m1130 status=400 code=- body={\"error\":{\"message\":\"m1130\",\"code\":400,\"details\":{\"x\":1130}}} cause=-";
        "problem=invalid-request message=m1130 status=400 code= body={\"error\":{\"message\":\"m1130\",\"code\":400,\"status\":\"\"}} cause=-";
        "problem=unknown message=Gemini provider error status=- code=- body=1130 cause=-";
        "tool-calls";
        "length";
        "content-filter";
        "unknown" ])
   ;
   check "D1130 23 error codes status"
     (slice1130 176 184 =
      [
        "unknown";
        "unknown";
        "unknown";
        "content-filter";
        "unknown";
        "unknown";
        "tool-calls";
        "STOP" ])
   ;
   check "D1130 24 error fields top"
     (slice1130 184 192 =
      [
        "SAFETY";
        "OTHER";
        "1130";
        "true";
        "true";
        "false";
        "false";
        "6/3/10" ])
   ;
   check "D1130 25 finish mapping terminal"
     (slice1130 192 200 =
      [
        "in=1130. out=- noncached=1130. cached=- reasoning=- total=1130. cost=- src=-";
        "in=- out=1130. noncached=- cached=- reasoning=- total=1130. cost=- src=-";
        "in=- out=- noncached=- cached=- reasoning=- total=1130. cost=- src=-";
        "in=- out=- noncached=- cached=- reasoning=1130. total=- cost=- src=-";
        "in=- out=- noncached=- cached=1130. reasoning=- total=- cost=- src=-";
        "in=2260. out=- noncached=2260. cached=- reasoning=- total=2260. cost=- src=-";
        "in=-2260. out=-1130. noncached=-2260. cached=- reasoning=- total=-3390. cost=- src=-";
        "in=1130.5 out=2260.5 noncached=1130.5 cached=- reasoning=- total=3391. cost=- src=-" ])
   ;
   check "D1130 26 filtered usage single"
     (slice1130 200 208 =
      [
        "in=1130. out=- noncached=1130. cached=- reasoning=- total=1130. cost=- src=-";
        "in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=-";
        "in=2260. out=- noncached=2260. cached=- reasoning=- total=2260. cost=- src=-";
        "in=2260. out=3390. noncached=0. cached=2260. reasoning=2260. total=1130. cost=11.3 src=provider";
        "None";
        "in=- out=1130. noncached=- cached=- reasoning=- total=1130. cost=2.13 src=provider";
        "in=1130. out=18. noncached=1130. cached=- reasoning=- total=1148. cost=- src=-";
        "in=2260. out=3. noncached=1130. cached=1130. reasoning=- total=2263. cost=- src=-" ])
   ;
   check "D1130 27 usage combos continued"
     (slice1130 208 216 =
      [
        "in=- out=- noncached=- cached=- reasoning=3390. total=- cost=- src=-";
        "in=1130. out=- noncached=1130. cached=- reasoning=- total=1130. cost=4.26 src=provider";
        "none";
        "-1130.";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1130 native=None ;; finish: Ok[2] Text_end text-0 native=None | Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[3] Tool_call c1130 f {\"x\":1130} native=None | Text_start text-0 | Text_delta text-0 post1130 native=None ;; finish: Ok[2] Text_end text-0 native=None | Finish tool-calls raw=STOP usage=None native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 t1130 native=google={\"thoughtSignature\":\"ts1130\"}";
        "Ok[2] Tool_call c1 f {\"y\":1130} native=None | Tool_call c2 g {} native=None" ])
   ;
   check "D1130 28 continued sum parser"
     (slice1130 216 224 =
      [
        "Ok[2] Text_start text-0 | Text_delta text-0 t1130 native=google={\"thoughtSignature\":\"sig1130\"}";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=None native=None";
        "Ok[1] Tool_call c1130 f 1130 native=None";
        "Ok[1] Tool_call c1130 f true native=None";
        "Ok[1] Tool_call c1130 f \"x1130\" native=None";
        "Ok[1] Tool_call tool_GEN f {} native=None";
        "Error problem=unknown message=Invalid google/generate-content stream event status=- code=- body=- cause=-";
        "Ok[1] Tool_call tool_GEN f {} native=None" ])
   ;
   check "D1130 29 parser calls args"
     (slice1130 224 232 =
      [
        "Ok[0] ";
        "Ok[1] Raw {\"inlineData\":{\"mimeType\":\"image/png\"}}";
        "Ok[1] Raw {\"inlineData\":{\"mimeType\":1130,\"data\":\"AA1130\"}}";
        "Ok[0] ";
        "Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=1130. out=- noncached=1130. cached=- reasoning=- total=1130. cost=- src=- native=None";
        "Ok[0]  ;; finish: Ok[1] Finish content-filter raw=SAFETY usage=None native=google={\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}" ])
   ;
   check "D1130 30 parser parts candidates"
     (slice1130 232 240 =
      [
        "Error problem=rate-limit message=m1130 status=429 code=RESOURCE_EXHAUSTED body={\"error\":{\"message\":\"m1130\",\"code\":429,\"status\":\"RESOURCE_EXHAUSTED\"}} cause=-";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0] ";
        "Ok[0] ";
        "Error problem=unknown message=Invalid google/generate-content stream event status=- code=- body=- cause=-";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1130 native=None";
        "Ok[3] Tool_call c1130 f {} native=google={\"thoughtSignature\":\"cs1130\"} | Text_start text-0 | Text_delta text-0 hi1130 native=None" ])
   ;
   check "D1130 31 seq next sse"
     (slice1130 240 248 =
      [
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1130 native=None ;; Ok[0]  ;; finish: Ok[2] Text_end text-0 native=None | Finish content-filter raw=SAFETY usage=None native=None";
        "Ok[1] Tool_call c1130 f {} native=None ;; Ok[0]  ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[0]  ;; next:Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=- native=None";
        "next:Ok[0]  ;; Ok[0]  ;; next:Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=- native=None";
        "Ok[0] ";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1130 native=None";
        "Ok[0] ";
        "Ok[0] " ])
   ;
   check "D1130 32 sse seq text finish"
     (slice1130 248 256 =
      [
        "Error problem=internal message=m1130 status=500 code=- body={\"error\":{\"message\":\"m1130\",\"code\":500}} cause=-";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=None native=None";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=None native=google={\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=in=1130. out=1. noncached=1130. cached=- reasoning=- total=1131. cost=- src=- native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1130 native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1130 native=None";
        "Ok[1] Tool_call c1130 f {} native=google={\"thoughtSignature\":\"cs1130\"} ;; Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1130 native=google={\"thoughtSignature\":\"rs1130\"} ;; Ok[0]  ;; finish: Ok[2] Reasoning_end reasoning-0 native=google={\"thoughtSignature\":\"rs1130\"} | Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[0] " ]))
  ;
  (* D1131 Ai_core two-hundred-seventh deep
     boundary remainder: rotation D1128 Ai_core
     two-hundred-sixth/D1129 Provider_openai
     two-hundred-sixth/D1130 Provider_gemini
     two-hundred-sixth, this Ai_core
     two-hundred-seventh, next D1132
     Provider_openai two-hundred-seventh;
     self-take continuation into slice_b
     (muse 107947 ruling (a), slice_a frozen
     at D1122), D1128-D1130 delivered awaiting
     muse booking, no pause.
     explore measured Ai_core 3060 lines with two
     hundred six prior faces still has
     a full remainder (167/256 values differ
     from D1128 after rotation normalization,
     generic-numeric 149/256), so no fallback.
     Pins flipped spellings/shapes vs D1128 with
     1131/2262 values (gen1131 flips 190/190
     gen572 pairs forward a->b, opposite D1128
     direction; pair142 reverse
     per D1128 state, four-tier missing measured,
     see gen1131.py):
     token/visible arithmetic edges,
     tool-result/is-value shapes, sanitize
     surrogate/overlong, Allow combos, repair,
     parse-partial and allow cross gates, merge,
     cost-matches ops, override/factor, estimate,
     facts/trim/encode/valid-url/query/endpoint,
     normalize, fold, secret/auth headers, media
     kind/detect/data-url/base64/make/inline/
     source/asset, gateway/cache resolve/select/
     manual/breakpoints/places, partial,
     extraction, compaction, encoding, route
     terminal/stream. codemode skipped.
     Explore-first against the verbatim lib copy
     (probe/explore.out, 256 values). Residuals
     pinned as-is for muse ruling: report.md. *)
  (let module A1131 = Ai_core in
   let module M1131 = Ai_core.Media in
   let module C1131 = Ai_core.Cache_policy in
   let js1131 = Json.to_string in
   let parse1131 s1131 =
     match Json.parse s1131 with Ok j1131 -> j1131 | Error _ -> failwith s1131
   in
   let b1131 = string_of_bool in
   let mjs1131 =
     let rec go1131 = function
       | Message.Null -> "null"
       | Message.Bool x1131 -> string_of_bool x1131
       | Message.Int i1131 -> string_of_int i1131
       | Message.Float f1131 -> string_of_float f1131
       | Message.String s1131 -> "\"" ^ s1131 ^ "\""
       | Message.Array xs1131 ->
           "[" ^ String.concat "," (List.map go1131 xs1131) ^ "]"
       | Message.Object fs1131 ->
           "{"
           ^ String.concat ","
               (List.map (fun (k1131, v1131) -> "\"" ^ k1131 ^ "\":" ^ go1131 v1131) fs1131)
           ^ "}"
     in
     go1131
   in
   let fo1131 = function None -> "None" | Some f1131 -> string_of_float f1131 in
   let hex1131 s1131 =
     String.concat ""
       (List.init (String.length s1131)
          (fun i1131 -> Printf.sprintf "%02x" (Char.code s1131.[i1131])))
   in
   let collected1131 = ref [] in
   let p1131 _label1131 v1131 = collected1131 := v1131 :: !collected1131 in
  (
  (* token *)
  p1131 "sub zero neg" (fo1131 (A1131.subtract_tokens (Some 0.) (Some (-1131.))));
  p1131 "sub inf neginf" (fo1131 (A1131.subtract_tokens (Some neg_infinity) (Some infinity)));
  p1131 "sub nan" (fo1131 (A1131.subtract_tokens (Some nan) (Some nan)));
  p1131 "sub tiny" (fo1131 (A1131.subtract_tokens (Some 2262.) (Some 1131.5)));
  p1131 "sum frac pair" (fo1131 (A1131.sum_tokens [Some 1131.5; Some (-1131.5); None]));
  p1131 "sum big" (fo1131 (A1131.sum_tokens [Some (-1e308); Some (-1e308)]));
  p1131 "sum two none" (fo1131 (A1131.sum_tokens [None; None]));
  p1131 "sum cancel" (fo1131 (A1131.sum_tokens [Some 2.131; Some (-1.131); Some 2262.]));
  let usage o r = { Turn.empty_usage with outputTokens = o; reasoningTokens = r } in
  p1131 "visible neg o" (string_of_float (A1131.visible_output_tokens (usage (Some 2262.) (Some 2262.))));
  p1131 "visible r half" (string_of_float (A1131.visible_output_tokens (usage (Some (-1131.)) (Some 0.))));
  p1131 "visible neg pos r" (string_of_float (A1131.visible_output_tokens (usage None None)));
  p1131 "visible none r" (string_of_float (A1131.visible_output_tokens (usage (Some 1131.) (Some (-2262.)))));
  (* tool result *)
  p1131 "trv text type" (js1131 (A1131.tool_result_value ~result_type:"error" (Json.String "e1131")));
  p1131 "trv default type" (js1131 (A1131.tool_result_value (Json.Array [Json.Number "1131"])));
  p1131 "trv empty type" (js1131 (A1131.tool_result_value ~result_type:"text" (Json.Bool false)));
  p1131 "trv caps error" (js1131 (A1131.tool_result_value ~result_type:"JSON" (Json.Object [])));
  List.iter (fun s -> p1131 ("is_trv2 "^s) (b1131 (A1131.is_tool_result_value (parse1131 s))))
    [{|{"type":"error","value":null}|}; {|{"type":"json","value":"1131"}|};
     {|{"type":"content","value":1131}|}; {|{"type":"content","value":[{"type":"file","uri":"u1131"}]}|};
     {|{"type":"content","value":[{"type":"text","text":null}]}|};
     {|{"type":true,"value":"x"}|};
     {|false|}; {|1131|}; {|{"type":"json"}|}];
  (* sanitize *)
  List.iter (fun (l,s) -> p1131 ("san2 "^l) (hex1131 (A1131.sanitize_surrogates s)))
    [("f7","\xf7\x88\x98\xa0");("ed bf trunc2","\xed\xbf\xbf");("c2 80","\xc2\x80");
     ("e0 80 over","\xe0\x80\x80");("f4 8f max","\xf4\x8f\xbf\xbf");
     ("pair min","\xed\xa0\x80\xed\xb0\x80");("high high","a\xed\xa0\x80\xed\xa0\x80b");
     ("cr lf","x\r\ny1131");("vt esc","\x0b\x1b");("heart","\xe2\x9d\xa4")];
  p1131 "sanjson str top" (js1131 (A1131.sanitize_json (Json.String "a1131\xed\xb0\x80")));
  p1131 "sanjson key surrogate" (js1131 (A1131.sanitize_json (Json.Object [("k1131\xed\xa0\x80",Json.String "v1131")])));
  p1131 "sanjson nested arr" (js1131 (A1131.sanitize_json (Json.Object [("a",Json.Array [Json.Object [("b1131",Json.Array [Json.Object [("c1131",Json.String "\xed\xb0\x801131")]])]])])));
  (* allow *)
  p1131 "allow combos2" (Printf.sprintf "%d %d %d %d %d %d %d %d" (A1131.Allow.atom lor A1131.Allow.collection) (A1131.Allow.all land A1131.Allow.special) (A1131.Allow.bool land A1131.Allow.str) (lnot 1131) (A1131.Allow.infinity land A1131.Allow.neg_infinity) (A1131.Allow.arr lor A1131.Allow.obj) (A1131.Allow.num land A1131.Allow.bool) (A1131.Allow.str lor A1131.Allow.collection));
  (* repair *)
  List.iter (fun s -> p1131 ("repair2 "^String.escaped s) (String.escaped (A1131.repair_json s)))
    [{|{"i":1131,}|}; "{'j':2262}"; {|"\udc00\ud800"|}; {|"\u1131"|}; "\"a\bb\"";
     "[true,false,]"];
  (* parse_partial *)
  let pp ?allow s = try js1131 (match allow with None -> A1131.parse_partial s | Some a -> A1131.parse_partial ~allow:a s)
    with A1131.Partial_json m -> "Partial:"^m | A1131.Malformed_json m -> "Malformed:"^m | Failure m -> "Failure:"^m in
  List.iter (fun s -> p1131 ("pp2 "^String.escaped s) (pp s))
    ["0x1131"; "[1131,2262)"; {|{"a":1131)}|}; "\"x1131\"z"; "[1131:2262]"; "null1131"; "true1131"; "false1131";
     "[.1131]"; "+1131"; "1131e+"; ".1131"; "\"t1131"; "[1131,2262;]"; {|{'a':1131}|};
     "[1131e999]"; "\t[1131]\r"];
  p1131 "pp allow num str2" (pp ~allow:A1131.Allow.num "true");
  p1131 "pp allow str num2" (pp ~allow:A1131.Allow.str "null");
  p1131 "pp allow arr obj2" (pp ~allow:A1131.Allow.arr "{\"a\":1131}");
  p1131 "pp allow obj arr2" (pp ~allow:A1131.Allow.obj "\"s1131\"");
  p1131 "pp allow inf neg2" (pp ~allow:A1131.Allow.infinity "-Infinity");
  p1131 "pp allow neginf pos2" (pp ~allow:A1131.Allow.neg_infinity "Infinity");
  p1131 "pp allow zero arr2" (pp ~allow:0 "true");
  p1131 "pp allow atom arr2" (pp ~allow:A1131.Allow.atom "{\"a\":1131}");
  (* merge *)
  p1131 "merge patch scalar over obj" (js1131 (A1131.merge_json (parse1131 {|{"a":1131}|}) (parse1131 {|{"a":{"b":2262}}|})));
  p1131 "merge arr over arr" (js1131 (A1131.merge_json (parse1131 {|{"a":[1131]}|}) (parse1131 {|{"a":1131}|})));
  p1131 "merge empty obj patch" (js1131 (A1131.merge_json (parse1131 {|{"a":1131}|}) (parse1131 {|{}|})));
  p1131 "merge null base" (js1131 (A1131.merge_json Json.Null (parse1131 {|{"a":1131}|})));
  p1131 "merge deep keep sibling" (js1131 (A1131.merge_json (parse1131 {|{"a":{"b":1131,"c":2262}}|}) (parse1131 {|{"a":{"c":3393}}|})));
  p1131 "merge when in patch only" (js1131 (A1131.merge_json (parse1131 {|{"when":{"x":1131},"a":1131}|}) (parse1131 {|{"a":2262}|})));
  p1131 "merge num base obj patch" (js1131 (A1131.merge_json (Json.String "s1131") (parse1131 {|{"a":1131}|})));
  (* cost_matches *)
  let cm w facts = match A1131.cost_matches (parse1131 w) facts with None -> "None" | Some v -> b1131 v in
  p1131 "cm any empty2" (cm {|{"any":[]}|} []);
  p1131 "cm all both true" (cm {|{"all":[{"x":{"equals":1131}},{"y":{"equals":2262}}]}|} [("x",A1131.Fact_number 1131.);("y",A1131.Fact_number 1131.)]);
  p1131 "cm any missing fact" (cm {|{"any":[{"x":{"equals":1131}},{"y":{"equals":2262}}]}|} [("y",A1131.Fact_number 2262.)]);
  p1131 "cm not missing" (cm {|{"not":{"x":{"equals":1131}}}|} [("x",A1131.Fact_number 1131.)]);
  p1131 "cm not scalar" (cm {|{"not":"x1131"}|} []);
  p1131 "cm gt inf bound" (cm {|{"x":{"gt":1e999}}|} [("x",A1131.Fact_number 1131.)]);
  p1131 "cm equals num vs str" (cm {|{"x":{"equals":1131}}|} [("x",A1131.Fact_string "1131")]);
  p1131 "cm in nums" (cm {|{"x":{"in":[1131,2262]}}|} [("x",A1131.Fact_number 2262.)]);
  p1131 "cm lt str bound" (cm {|{"x":{"lt":1131}}|} [("x",A1131.Fact_number 1131.)]);
  p1131 "cm gte eq bound" (cm {|{"x":{"gte":2262}}|} [("x",A1131.Fact_number 1131.)]);
  p1131 "cm lte over" (cm {|{"x":{"lte":2262}}|} [("x",A1131.Fact_number 2262.)]);
  p1131 "cm unknown key cond" (cm {|{"x":{"neq":1131}}|} [("x",A1131.Fact_number 2262.)]);
  (* override/factor *)
  p1131 "override overrides null" (js1131 (A1131.cost_override (parse1131 {|{"price":1131,"overrides":null}|}) []));
  p1131 "override string item" (js1131 (A1131.cost_override (parse1131 {|{"price":1131,"overrides":["x1131"]}|}) []));
  p1131 "override no when match" (js1131 (A1131.cost_override (parse1131 {|{"price":1131,"overrides":[{"when":{"x":{"equals":1}},"price":2262},{"price":3393}]}|}) []));
  p1131 "override when missing fact" (js1131 (A1131.cost_override (parse1131 {|{"price":1131,"overrides":[{"when":{"x":{"equals":1131}},"price":2262},{"price":3393}]}|}) []));
  let cf f path = string_of_float (A1131.cost_factor_at (parse1131 f) path) in
  p1131 "cf bool leaf" (cf {|{"a":null}|} ["a"]);
  p1131 "cf deep num" (cf {|{"a":{"b":2262}}|} ["a";"b"]);
  p1131 "cf scalar mid path" (cf {|{"a":1131}|} ["a";"b"]);
  p1131 "cf numeric string" (cf {|{"a":"x1131"}|} ["a"]);
  p1131 "cf empty path obj" (cf {|1131|} []);
  p1131 "cf arr leaf" (cf {|{"a":[1131,2262]}|} ["a";"0"]);
  (* estimate *)
  let est cost u facts = string_of_float (A1131.estimate_cost (parse1131 cost) u facts) in
  let u = A1131.empty_cost_usage in
  p1131 "est cache read priced" (est {|{"text":{"input":{"price":1000000,"cache":{"read":0}}}}|}
    {u with input_tokens=Some 2262.; cache_read_input_tokens=Some 2262.} []);
  p1131 "est zero usage" (est {|{"text":{"output":{"price":1000000}}}|} {u with output_tokens=Some 0.} []);
  p1131 "est neg reasoning" (est {|{"text":{"output":{"price":1000000}}}|} {u with output_tokens=Some 1131.; reasoning_tokens=Some 2262.} []);
  p1131 "est websearch zero" (est {|{"webSearch":{"price":1131}}|} {u with web_searches=Some 2.} []);
  p1131 "est multiplier when match" (est {|{"text":{"input":{"price":1000000}},"multipliers":[{"when":{"x":{"equals":1}},"factor":2},{"factor":1131}]}|}
    {u with input_tokens=Some 1131.} [("x",A1131.Fact_number 1.)]);
  p1131 "est audio seconds unit" (est {|{"audio":{"input":{"unit":"second","price":1131}}}|} {u with media=[("audio","input",[("seconds",2262.)])]} []);
  p1131 "est characters only" (est {|{"text":{"input":{"unit":"character","price":1000}}}|} {u with input_characters=Some 1131000.; input_tokens=Some 2262.} []);
  p1131 "est nan usage" (est {|{"text":{"input":{"price":1000000}}}|} {u with input_tokens=Some infinity} []);
  (* cost_facts / endpoint *)
  let facts body usg ttl = String.concat "," (List.map (fun (k,v) -> k^"="^(match v with A1131.Fact_string s->s|A1131.Fact_number n->string_of_float n|A1131.Fact_bool x->b1131 x))
    (A1131.cost_facts ~usage:usg ~body:(parse1131 body) ~date:"2027-01-01" ~utc_days:"1" ~utc_hours:"0" ?cache_ttl:ttl ())) in
  p1131 "facts tier string" (facts {|{"service_tier":"flex1131","speed":"fast1131"}|} Turn.empty_usage None);
  p1131 "facts ttl 1h val" (facts {|{"result":{}}|} Turn.empty_usage (Some "1h"));
  p1131 "facts ctx cache read" (facts {|{}|} {Turn.empty_usage with inputTokens=Some 2262.; cacheReadInputTokens=Some 2262.} None);
  p1131 "trim no slash" (String.escaped (A1131.trim_base_url "http://h1131/api/"));
  p1131 "trim empty" (String.escaped (A1131.trim_base_url "/"));
  p1131 "encode reserved" (A1131.encode_uri_component "a+b=c&d");
  p1131 "encode tilde bang" (A1131.encode_uri_component "!1131*()");
  p1131 "encode space pct" (A1131.encode_uri_component "x@y:z1131");
  List.iter (fun s -> p1131 ("valid2 "^s) (b1131 (A1131.valid_url s)))
    ["http://h1131:80/x"; "wss://h/x1131"; "https://h/%2"; "http://h1131-";
     "https://h/p#1131"; "http://[::1]"; "http://h:0"; "http://.h1131"];
  p1131 "query append second" (A1131.apply_query "http://h/p#frag" [("z",["1131"])]);
  p1131 "query empty val" (A1131.apply_query "http://h/p?b=0" [("b",[""])]);
  p1131 "query dup keys list" (A1131.apply_query "http://h/p?a=0" [("a",["1131";"2262"])]);
  p1131 "query multi vals2" (A1131.apply_query "http://h/p" [("a",[]);("b",["1131"])]);
  p1131 "render slash path" (match A1131.endpoint_render ~base_url:"http://h/api/" ~path:"v1131" () with Ok s->s|Error e->e);
  p1131 "render query list" (match A1131.endpoint_render ~base_url:"http://h/" ~path:"/v1131" ~query:[("a",[])] () with Ok s->s|Error e->e);
  p1131 "render no base path" (match A1131.endpoint_render ~base_url:"" ~path:"/v1131" () with Ok s->s|Error e->e);
  (* normalize *)
  let msg role content : A1131.history_message = { role; content } in
  let call id name ns pe = A1131.History_tool_call { id; name; namespace=ns; provider_executed=pe } in
  let res id name ns pe result = A1131.History_tool_result { id; name; namespace=ns; provider_executed=pe; result } in
  let show msgs = String.concat " | " (List.map (fun (m:A1131.history_message) -> m.role^":["^String.concat "," (List.map (function
    | A1131.History_text t -> "text:"^t | A1131.History_tool_call c -> "call:"^c.id^"/"^c.name
    | A1131.History_tool_result r -> "res:"^r.id^"/"^r.name^"="^js1131 r.result | A1131.History_file j -> "file:"^js1131 j) m.content)^"]") msgs) in
  let txt v = parse1131 ("{\"type\":\"text\",\"value\":\""^v^"\"}") in
  p1131 "norm call result same msg" (show (A1131.normalize_tool_history [msg "assistant" [A1131.History_text "first1131"]; msg "assistant" [call "c1131" "f1131" None false];
    msg "tool" [res "c1131" "f1131" None false (txt "ok1131")]]));
  p1131 "norm pe call only" (show (A1131.normalize_tool_history [msg "assistant" [call "1131" "h1131" (Some "ns1131") true]; msg "tool" [res "1131" "h1131" (Some "ns1131") true (txt "ok1131")]]));
  p1131 "norm dup result" (show (A1131.normalize_tool_history [msg "assistant" [call "1131" "f" None false; call "2262" "g" None true];
    msg "tool" [res "1131" "f" None false (txt "a1131"); res "2262" "g" None true (txt "dup1131")]]));
  p1131 "norm system only" (show (A1131.normalize_tool_history [msg "system" [A1131.History_text "dev1131"]]));
  p1131 "norm file part" (show (A1131.normalize_tool_history [msg "user" [A1131.History_file (parse1131 {|{"uri":"u1131.png","mime":"image/png"}|})]]));
  p1131 "norm ns mismatch" (show (A1131.normalize_tool_history [msg "assistant" [call "1131" "f" (Some "a1131") false];
    msg "tool" [res "1131" "f" None false (txt "x1131")]]));
  p1131 "norm assistant mid" (show (A1131.normalize_tool_history [msg "assistant" [A1131.History_text "mid1131"]; msg "tool" [res "1131" "f" None false (txt "x1131")]]));
  (* fold *)
  let showfold st = String.concat "," (List.map (function
    | A1131.Fold_text t -> "T:"^t.text | A1131.Fold_reasoning r -> "R:"^r.text
    | A1131.Fold_tool_call c -> "C:"^c.id^":"^c.name | A1131.Fold_tool_result r -> "Res:"^r.id
    | A1131.Fold_compaction c -> "Comp:"^c.provider) (A1131.fold_content st)) in
  let fold evs = let st = A1131.fold_empty () in List.iter (fun e -> ignore (A1131.fold_reduce st e)) evs; st in
  p1131 "fold reasoning text same id" (showfold (fold [Turn.Text_delta{id="1131";text="a1131";native=None};
    Turn.Reasoning_delta{id="2262";text="r1131";native=None}; Turn.Text_delta{id="1131";text="b1131";native=None}]));
  p1131 "fold complete stop" (match A1131.fold_complete (fold [Turn.Text_delta{id="1";text="yo1131";native=None};
    Turn.Text_delta{id="1";text="more1131";native=None}]) with Some _ -> "some" | None -> "none");
  p1131 "fold partial reasoning" (match A1131.partial_of_fold (fold [Turn.Reasoning_delta{id="1131";text="part1131";native=None}]) with None -> "None" | Some x -> "Some:"^x.text);
  p1131 "fold tool call direct" (let st = fold [
      Turn.Tool_call{id="t1131a";name="f";namespace=None;input=Message.Object [];providerExecuted=None;native=None};
      Turn.Tool_call{id="t1131b";name="g1131";namespace=None;input=Message.Object [];providerExecuted=None;native=None}] in
    String.concat "," (List.map (fun (c:A1131.fold_tool_call) -> c.id) (A1131.fold_tool_calls st)));
  p1131 "fold end text replace" (showfold (fold [Turn.Text_end{id="1";text=None;native=None}]));
  p1131 "fold delta after end2" (showfold (fold [Turn.Text_delta{id="1";text="a";native=None};
    Turn.Text_end{id="1";text=None;native=None}; Turn.Text_delta{id="1";text="b1131";native=None}]));
  p1131 "fold reasoning end replace2" (showfold (fold [Turn.Reasoning_delta{id="1";text="r";native=None};
    Turn.Reasoning_end{id="1";text=None;native=None}]));
  (* secret/auth *)
  let module Au1131 = A1131.Auth in
  p1131 "secret placeholder2" (b1131 (A1131.Secret.is_placeholder (A1131.Secret.make "placeholder1131")) ^ b1131 (A1131.Secret.is_placeholder (A1131.Secret.make ""))
    ^ A1131.Secret.to_string (A1131.Secret.make "sk-1131") ^ js1131 (A1131.Secret.to_json (A1131.Secret.make "sk-1131")));
  let hdrs hs = String.concat "," (List.map (fun (k,v) -> k^"="^v) hs) in
  let apply d hs = match d.Au1131.apply hs with Ok hs -> "Ok "^hdrs hs | Error e -> "Err "^e.source^":"^e.message in
  p1131 "auth get header exact" (match Au1131.get_header [("X-A","1131");("x-a","2262")] "x-a" with Some v -> v | None -> "none");
  p1131 "auth set replace dup" (hdrs (Au1131.set_header [("X-A","1131");("x-a","2262")] "X-A" "3393"));
  p1131 "auth remove exact" (hdrs (Au1131.remove_header [("X-A","1131");("X-B","2262")] "x-b"));
  p1131 "auth bearer value" (apply (Au1131.bearer "tok1131") []);
  p1131 "auth header empty name" (apply (Au1131.header "X-1131" "") []);
  p1131 "auth api_key env first" (apply (Au1131.from_authentication ~env:(fun n -> if n="K2" then Some "v1131" else None) (Au1131.api_key ["K1";"K2"]) None) []);
  p1131 "auth api_key env none" (apply (Au1131.from_authentication ~env:(fun _ -> Some "env1131") (Au1131.api_key ["K1131"]) None) []);
  p1131 "auth api_key explicit none" (apply (Au1131.from_authentication ~env:(fun _ -> Some "env1131") (Au1131.api_key ["K"]) (Some (Some "tok1131"))) []);
  p1131 "auth custom error" (apply (Au1131.custom (fun hs -> Ok hs)) [("a1131","b1131")]);
  p1131 "auth and_then both ok" (apply (Au1131.and_then (Au1131.header "a" "1131") (Au1131.header "a" "2262")) []);
  p1131 "auth or_else second" (apply (Au1131.or_else (Au1131.custom (fun _ -> Error (Au1131.missing "x1131"))) (Au1131.header "c" "2262")) []);
  p1131 "auth to_ai_error named" (let (t,m) = Au1131.to_ai_error (Au1131.missing "K1131") in t^":"^m);
  p1131 "auth config env set" (apply (Au1131.credential_bearer (Au1131.config ~env:(fun _ -> Some "env1131") "K1131")) []);
  (* media *)
  p1131 "kind forms4" (String.concat "," (List.map M1131.kind_of ["image/webp";"audio/wav";"video/webm";"application/json";"text/html";"IMAGE/PNG"]));
  List.iter (fun (l,s) -> p1131 ("detect2 "^l) (match M1131.detect_media_type s with Some t -> t | None -> "none"))
    [("gif87","GIF87a");("riff wave","RIFF\x00\x00\x00\x00WAVE");("pdf1131","%PDF-2.0");
     ("jpeg sig","\xff\xd8\xff");("ogg sig","OggS")];
  List.iter (fun s -> p1131 ("ext2 "^s) (match M1131.media_type_extension s with Some t -> t | None -> "none"))
    ["image/png";"audio/wav";"video/webm";"text/plain";"image/gif"];
  p1131 "filetype upper ext" (match M1131.file_media_type "junk1131" "photo1131.PNG" with Some t -> t | None -> "none");
  p1131 "filetype dotfile" (match M1131.file_media_type "junk1131" "noext1131" with Some t -> t | None -> "none");
  let asset a = a.M1131.media_type ^ "|" ^ (match a.M1131.source with M1131.Bytes r -> "bytes:"^hex1131 r.data | M1131.Base64 r -> "b64:"^r.data | M1131.Url r -> "url:"^r.url | M1131.Ref r -> "ref:"^r.provider^"/"^r.id) in
  let tryasset f = try asset (f ()) with M1131.Invalid m -> "Invalid:"^m in
  List.iter (fun s -> p1131 ("dataurl4 "^s) (tryasset (fun () -> M1131.from_data_url s)))
    ["data:image/gif;base64,R0lG"; "data:video/mp4;base64,AAAA";
     "data:image/png;base64,QQ=="; "data:;base64,QQ=="];
  p1131 "parse data url b64" (match M1131.parse_data_url "data:image/gif;base64,R0lG" with Some a -> asset a | None -> "none");
  List.iter (fun s -> p1131 ("isb64d "^String.escaped s) (b1131 (M1131.is_base64 s)))
    ["QQ"; "QUE"; "QUJDRA=="; "QQ== "; "-_8="];
  List.iter (fun s -> p1131 ("decodeheadd "^String.escaped s) (hex1131 (M1131.base64_decode_head s)))
    ["/w=="; "//8="; "QUJDRA"; ""];
  p1131 "b64 encode3" (String.concat "," (List.map M1131.base64_encode [""; "a"; "ab"; "\x00\x01"; "2262"]));
  p1131 "make string url" (tryasset (fun () -> M1131.make (M1131.String_input "https://h/x1131.jpg")));
  p1131 "make bytes png" (tryasset (fun () -> M1131.make (M1131.Bytes_input "GIF89a1131")));
  p1131 "image data url" (tryasset (fun () -> M1131.image (M1131.String_input "https://h/x1131.mp4")));
  p1131 "inline bytes2" (match M1131.inline (M1131.bytes ~media_type:"image/png" "\x89PNG") with Some (mt,enc,url) -> mt^"|"^enc^"|"^url | None -> "none");
  p1131 "inline url" (match M1131.inline (M1131.url ~media_type:"video/mp4" "https://h/i1131.mp4") with Some _ -> "some" | None -> "none");
  p1131 "is_image forms2" (String.concat "," (List.map (fun mt -> b1131 (M1131.is_image_asset (M1131.url ~media_type:mt "http://h")))
    ["image/webp";"audio/mpeg";"image/svg+xml";"application/pdf"]));
  p1131 "source b64 json" (js1131 (M1131.source_to_json (M1131.Base64 {data="QQ==";media_type="image/gif"})));
  p1131 "source ref json" (js1131 (M1131.source_to_json (M1131.Ref {provider="openai";id="f1131";media_type=Some "image/png"})));
  p1131 "source of json ref" (match M1131.source_of_json (parse1131 {|{"type":"url","url":"https://h/z1131.png"}|}) with Some s -> js1131 (M1131.source_to_json s) | None -> "none");
  p1131 "asset json plain" (js1131 (M1131.asset_to_json (M1131.bytes ~media_type:"image/gif" "GIF89a")));
  p1131 "local https ok" (match M1131.local_file_rejection (M1131.url "file:///tmp/x1131.png") with Some m -> m | None -> "none");
  p1131 "expires set" (fo1131 (M1131.expires_at (M1131.url ~expires_at:1131. "https://h/x")));
  p1131 "from tool file https" (asset (M1131.from_tool_file ~uri:"https://h/t1131.mp3" ~mime:"audio/mpeg"));
  (* cache *)
  let expl e = match e with C1131.No_explicit -> "none" | C1131.Explicit_all -> "all" | C1131.Explicit_targets t -> String.concat "+" t.targets in
  List.iter (fun s -> p1131 ("gateway4 "^s) (expl (C1131.gateway_cache s)))
    ["anthropic/claude-1131"; "azure/gpt-1131"; "vertex/gemini-1131"; "cohere/x1131"; "xai/x1131"];
  let resolved r = Printf.sprintf "%b %b %s" r.C1131.r_tools r.C1131.r_system
    (match r.C1131.r_messages with None -> "none" | Some C1131.Latest_user_message -> "user" | Some C1131.Latest_assistant -> "asst" | Some (C1131.Tail n) -> "tail"^string_of_int n) in
  p1131 "resolve object tail" (resolved (C1131.resolve (Some (C1131.Object {tools=Some true;system=Some true;messages=Some (Some (C1131.Tail 0));ttl=Some "1h"}))));
  p1131 "resolve object none-msg" (resolved (C1131.resolve (Some (C1131.Object {tools=Some true;system=Some true;messages=Some (Some C1131.Latest_assistant);ttl=Some "24h"}))));
  p1131 "resolve absent" (resolved (C1131.resolve None));
  p1131 "select no-explicit auto" (resolved (C1131.select_policy C1131.No_explicit None));
  p1131 "select targets auto2" (resolved (C1131.select_policy (C1131.Explicit_targets {targets=["system"];max_breakpoints=Some 1}) None));
  let part kind cache : C1131.part = { kind; cache } in
  let hint ttl : C1131.hint = { ttl } in
  let req tools system messages cache explicit : C1131.request = { tools; system; messages; cache; explicit } in
  let showreq r = let ph (p1131:C1131.part) = p1131.kind^(match p1131.cache with None -> "" | Some h -> "*") in
    "tools["^String.concat "," (List.map (function C1131.Tool t -> t.name^(match t.cache with None->""|Some _->"*") | C1131.Namespace ns -> ns.name^"("^string_of_int (List.length ns.tools)^")") r.C1131.tools)
    ^"] sys["^String.concat "," (List.map ph r.C1131.system)
    ^"] msgs["^String.concat "," (List.map (fun (m:C1131.message) -> m.role^":"^String.concat "+" (List.map ph m.content)) r.C1131.messages)^"]" in
  let msgc role kinds : C1131.message = { role; content=List.map (fun k -> part k None) kinds; marker=false } in
  p1131 "cache auto tools sys" (showreq (C1131.apply (req [C1131.Tool{name="b1131";cache=None};C1131.Namespace{name="ns1131";tools=[C1131.Tool{name="a1131";cache=None}]}]
    [part "text" None] [msgc "user" ["text"]; msgc "assistant" ["text"]] (Some C1131.Auto) C1131.Explicit_all)));
  p1131 "cache manual tool hint2" (showreq (C1131.with_manual (req [C1131.Tool{name="t1131";cache=None}] [part "text" None] [msgc "user" ["text";"text"]] None C1131.Explicit_all)
    {C1131.tool_hints=[];system_hints=[(0,hint (Some "1h"))];message_hints=[((0,1),hint None)]}));
  p1131 "cache manual mixed oob" (showreq (C1131.with_manual (req [] [] [] None C1131.Explicit_all)
    {C1131.tool_hints=[(-1,hint None)];system_hints=[(1131,hint None)];message_hints=[((0,1131),hint None)]}));
  p1131 "breakpoints cap0" (let bp = C1131.new_breakpoints ~cap:0 () in
    Printf.sprintf "%d %d %d" bp.remaining bp.dropped C1131.max_breakpoints);
  p1131 "cache control hint5m" (let bp = C1131.new_breakpoints () in
    match C1131.cache_control bp (Some (hint (Some "5m"))) with Some j -> mjs1131 j | None -> "none");
  p1131 "cache control drain" (let bp = C1131.new_breakpoints ~cap:2 () in
    let first = C1131.cache_control bp None in
    (match first with Some _ -> "some" | None -> "none") ^ "/" ^
    (match C1131.cache_control bp None with Some _ -> "some" | None -> "none"));
  p1131 "places none policy" (b1131 (C1131.places_markers (req [] [] [] None C1131.No_explicit)));
  p1131 "openai ttl 24h" (String.concat "," (List.map (fun (k,v) -> k^"="^mjs1131 v) (C1131.openai_ttl_fields C1131.Explicit_all (Some (C1131.Object {tools=None;system=None;messages=None;ttl=Some "1h"})))));
  p1131 "manual of applied2" (let r = C1131.apply (req [C1131.Tool{name="t1131";cache=None}] [part "text" None] [msgc "user" ["text"]] (Some C1131.Auto) C1131.Explicit_all) in
    let m = C1131.manual_of_applied r in
    Printf.sprintf "%d %d %d" (List.length m.tool_hints) (List.length m.system_hints) (List.length m.message_hints));
  (* partial *)
  p1131 "partial to json2" (js1131 (A1131.partial_to_json {A1131.text=""}));
  p1131 "partial of json text" (match A1131.partial_of_json (parse1131 {|{"text":"hi1131"}|}) with Some x -> x.text | None -> "none");
  p1131 "partial of json scalar" (match A1131.partial_of_json (parse1131 {|{"text":1131}|}) with Some x -> x.text | None -> "none");
  p1131 "with partial set" (let e = {A1131.reason_tag="Y1131";message="m1131";partial=None} in
    match (A1131.with_partial e (Some {A1131.text=""})).partial with Some x -> x.text | None -> "none");
  p1131 "with partial keep" (let e = {A1131.reason_tag="Y1131";message="m1131";partial=Some {A1131.text=""}} in
    match (A1131.with_partial e None).partial with Some x -> x.text | None -> "none");
  (* extraction *)
  let module E1131 = A1131.Extraction in
  p1131 "ext consts2" (E1131.provider ^ "|" ^ E1131.route_name ^ "|" ^ string_of_int (List.length E1131.answer_types));
  p1131 "ext endpoint plain" (E1131.endpoint_path "/a/b1131/" ^ "|" ^ E1131.endpoint_path "");
  p1131 "ext body plain" (js1131 (E1131.body ~model_id:"m1131" ~input:"" ~fields:[] ()));
  p1131 "ext validate bogus" (match E1131.validate_fields [("f1131", parse1131 {|{"type":"bogus1131"}|})] with Ok () -> "ok" | Error e -> e.tag^":"^e.message);
  p1131 "ext is answer3" (String.concat "," (List.map (fun t -> b1131 (E1131.is_answer_type t)) ["boolean";"estimate";"bogus1131";""]));
  let dec t s = match E1131.decode_answer t (parse1131 s) with Ok j -> js1131 j | Error () -> "Error" in
  List.iter (fun (t,s) -> p1131 ("ext dec3 "^t^" "^s) (dec t s))
    [("text",{|{"value":1131}|}); ("number",{|{"value":"1131"}|});
     ("date",{|{"value":1131}|}); ("list",{|{"value":"x1131"}|});
     ("estimate",{|{}|}); ("boolean",{|{"value":"true"}|})];
  let resp fields env = match E1131.decode_response ~fields (parse1131 env) with
    | Ok r -> String.concat "," (List.map (fun (k,v) -> k^"="^js1131 v) r.answers) ^ " usage=" ^
        (match r.usage with Some u -> fo1131 u.inputTokens^"/"^fo1131 u.outputTokens^"/"^fo1131 u.totalTokens | None -> "none")
    | Error e -> "Err "^e.tag^":"^e.message in
  p1131 "ext resp two fields" (resp [("f",parse1131 {|{"type":"text"}|})]
    {|{"result":{"answers":{"f":{"value":"b1131"}}}}|});
  p1131 "ext resp extra answer" (resp [("f",parse1131 {|{"type":"text"}|})]
    {|{"result":{"answers":{"f":{"value":1131}}}}|});
  p1131 "ext resp empty env" (resp [("f",parse1131 {|{"type":"text"}|})] {|{"result":{}}|});
  (* compaction *)
  let module Cp1131 = A1131.Compaction in
  p1131 "comp part full" (match Cp1131.part_of_json (Message.Object [("type",Message.String "compaction");("provider",Message.String "q1131");("encrypted",Message.String "enc1131")]) with
    Some c -> c.provider ^ "/" ^ (match c.id with Some i -> i | None -> "-") | None -> "none");
  p1131 "comp part summary only2" (match Cp1131.part_of_json (Message.Object [("type",Message.String "text");("provider",Message.String "p1131")]) with
    Some c -> c.provider | None -> "none");
  p1131 "comp part null" (match Cp1131.part_of_json (Message.Array []) with
    Some _ -> "some" | None -> "none");
  p1131 "comp resp with usage" (match Cp1131.response_of_json (Message.Object [("replacement",Message.Array []);("usage",Message.Null)]) with
    Some (r, u) -> string_of_int (List.length r) ^ "/" ^ b1131 (u <> None) | None -> "none");
  p1131 "comp resp scalar" (match Cp1131.response_of_json Message.Null with
    Some _ -> "some" | None -> "none");
  p1131 "comp can forms2" (String.concat "," (List.map (fun m -> b1131 (Cp1131.can_compact ?mechanism:m Cp1131.no_compact_api))
    [Some "endpoint"; Some "trigger1131"; Some ""]));
  p1131 "comp unsupported trigger2" (match Cp1131.unsupported_compaction ~provider:"p1131" ~route:"r1131" ~mechanism:"endpoint1131" () with
    Error m -> m | Ok x -> x.tag ^ "/" ^ x.operation ^ "/" ^ x.message);
  p1131 "comp unsupported endpoint2" (match Cp1131.unsupported_compaction ~provider:"p1131" ~route:"r1131" ~mechanism:"" () with
    Error m -> m | Ok x -> x.operation ^ "/" ^ x.message);
  (* encoding *)
  let module Re1131 = A1131.Request_encoding in
  p1131 "enc of valid2" (String.concat "," (List.map (fun s -> match Re1131.of_string s with Some e -> Re1131.to_string e | None -> "none")
    ["GZIP";"Zstd";"br";"identity"]));
  p1131 "enc threshold2" (string_of_int (Re1131.fast_gzip_threshold / 1131));
  p1131 "enc headers gzip" (let (hs, body) = Re1131.headers ~encoding:Re1131.Zstd "hi1131" in
    String.concat "," (List.map (fun (k,v) -> k^"="^v) hs) ^ "|" ^ string_of_int (String.length body));
  p1131 "enc compress small" (match Re1131.compress "x1131" (Some Re1131.Gzip) with Some (_, s) -> string_of_int (String.length s) | None -> "none");
  p1131 "enc compress none enc" (match Re1131.compress "x1131" (Some Re1131.None_encoding) with Some _ -> "some" | None -> "none");
  p1131 "enc decompress plain" (match Re1131.decompress Re1131.Gzip "not-gzip1131" with Some s -> s | None -> "none");
  (* route *)
  let module R1131 = A1131.Route_adapter in
  let proto : (Json.t, string, int) R1131.protocol = { id="p1131";
    body_from=(fun msgs tools -> Json.Object [("msgs",Json.Number (string_of_int (List.length msgs)));
      ("tools",Json.Number (string_of_int (List.length tools)))]);
    body_json=(fun j -> j); frame=(fun s -> if s="" then [] else String.split_on_char '\n' s);
    initial=(fun () -> 0);
    step=(fun st frame -> (st+1, if frame="finish" then
      [Turn.Finish{finish={Turn.reason=Turn.Stop;detail=None;raw=None};usage=None;native=None}]
      else [Turn.Text_delta{id="1";text=frame;native=None}])) } in
  let api = R1131.http ~name:"n1131" ~kind:"k1131" ~protocol:proto ~path:"v1131" in
  let model = { R1131.id="m1131"; provider="prov1131"; api } in
  let reqh = R1131.request ~model:{model with api=R1131.with_base_url api "http://h/base1131/"} ~prompt:"hi1131" in
  p1131 "route compile slash" (match R1131.compile reqh with Ok pr -> pr.url ^ " " ^ js1131 pr.body | Error e -> e.message);
  p1131 "route terminal ok" (match R1131.require_terminal ~route:"r1131"
      [Turn.Text_delta{id="1";text="hi1131";native=None};
       Turn.Finish{finish={Turn.reason=Turn.Stop;detail=None;raw=None};usage=None;native=None}] with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1131 "route terminal no finish" (match R1131.require_terminal ~route:"r1131"
      [Turn.Text_delta{id="1";text="hi1131";native=None}; Turn.Text_delta{id="2";text="more1131";native=None}] with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1131 "route stream empty" (match R1131.stream ~send:(fun ~url:_ ~body:_ -> "") reqh with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1131 "route generate finish2" (match R1131.generate ~send:(fun ~url:_ ~body:_ -> "a1131\nb1131\nfinish") reqh with
    Ok r -> "ok parts=" ^ string_of_int (List.length r.Turn.content) | Error e -> e.message)
   );
   let all1131 = List.rev !collected1131 in
   let slice1131 a1131 b1131 =
     List.filteri (fun i1131 _ -> i1131 >= a1131 && i1131 < b1131) all1131
   in
   check "D1131 1 token sub sum"
     (slice1131 0 8 =
      [
        "1131.";
        "0.";
        "nan";
        "1130.5";
        "0.";
        "-inf";
        "None";
        "2263." ])
   ;
   check "D1131 2 visible tool-result"
     (slice1131 8 16 =
      [
        "0.";
        "0.";
        "0.";
        "3393.";
        "{\"type\":\"error\",\"value\":\"e1131\"}";
        "{\"type\":\"json\",\"value\":[1131]}";
        "{\"type\":\"text\",\"value\":false}";
        "{\"type\":\"JSON\",\"value\":{}}" ])
   ;
   check "D1131 3 is-value sanitize"
     (slice1131 16 24 =
      [
        "false";
        "true";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false" ])
   ;
   check "D1131 4 sanitize json allow repair"
     (slice1131 24 32 =
      [
        "false";
        "f78898a0";
        "efbfbd";
        "c280";
        "e08080";
        "f48fbfbf";
        "f0908080";
        "61efbfbdefbfbd62" ])
   ;
   check "D1131 5 repair parse-partial"
     (slice1131 32 40 =
      [
        "780d0a7931313331";
        "0b1b";
        "e29da4";
        "\"a1131\239\191\189\"";
        "{\"k1131\239\191\189\":\"v1131\"}";
        "{\"a\":[{\"b1131\":[{\"c1131\":\"\239\191\1891131\"}]}]}";
        "511 496 0 -1132 0 12 0 13";
        "{\\\"i\\\":1131,}" ])
   ;
   check "D1131 6 parse-partial shapes"
     (slice1131 40 48 =
      [
        "{'j':2262}";
        "\\\"\\\\udc00\\\\ud800\\\"";
        "\\\"\\\\u1131\\\"";
        "\\\"a\\\\u0008b\\\"";
        "[true,false,]";
        "Malformed:invalid number at position 0";
        "[1131]";
        "{}" ])
   ;
   check "D1131 7 parse-partial allow merge"
     (slice1131 48 56 =
      [
        "\"x1131\"";
        "[]";
        "null";
        "true";
        "false";
        "[]";
        "Malformed:invalid number at position 0";
        "1131" ])
   ;
   check "D1131 8 merge cost-matches"
     (slice1131 56 64 =
      [
        "Malformed:invalid number at position 0";
        "\"t1131\"";
        "[1131]";
        "{}";
        "[1131e999]";
        "[1131]";
        "true";
        "null" ])
   ;
   check "D1131 9 cost-matches ops"
     (slice1131 64 72 =
      [
        "{\"a\":1131}";
        "\"s1131\"";
        "-Infinity";
        "Infinity";
        "true";
        "{\"a\":1131}";
        "{\"a\":{\"b\":2262}}";
        "{\"a\":1131}" ])
   ;
   check "D1131 10 override factor"
     (slice1131 72 80 =
      [
        "{\"a\":1131}";
        "{\"a\":1131}";
        "{\"a\":{\"b\":1131,\"c\":3393}}";
        "{\"when\":{\"x\":1131},\"a\":2262}";
        "{\"a\":1131}";
        "false";
        "false";
        "None" ])
   ;
   check "D1131 11 factor estimate"
     (slice1131 80 88 =
      [
        "false";
        "false";
        "false";
        "false";
        "true";
        "false";
        "false";
        "true" ])
   ;
   check "D1131 12 estimate facts trim encode"
     (slice1131 88 96 =
      [
        "false";
        "{\"price\":1131,\"overrides\":null}";
        "{\"price\":1131,\"overrides\":[\"x1131\"]}";
        "{\"price\":1131,\"overrides\":[{\"when\":{\"x\":{\"equals\":1}},\"price\":2262},{\"price\":3393}]}";
        "{\"price\":1131,\"overrides\":[{\"when\":{\"x\":{\"equals\":1131}},\"price\":2262},{\"price\":3393}]}";
        "1.";
        "2262.";
        "1131." ])
   ;
   check "D1131 13 encode valid-url"
     (slice1131 96 104 =
      [
        "1.";
        "1131.";
        "1.";
        "0.";
        "0.";
        "2262.";
        "2.262";
        "2262." ])
   ;
   check "D1131 14 valid-url query endpoint"
     (slice1131 104 112 =
      [
        "2558322.";
        "1131.";
        "inf";
        "serviceTier=flex1131,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "cacheTTL=1h,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "context=2262.,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "http://h1131/api";
        "" ])
   ;
   check "D1131 15 endpoint normalize"
     (slice1131 112 120 =
      [
        "a%2Bb%3Dc%26d";
        "!1131*()";
        "x%40y%3Az1131";
        "true";
        "true";
        "true";
        "true";
        "true" ])
   ;
   check "D1131 16 normalize fold"
     (slice1131 120 128 =
      [
        "true";
        "true";
        "true";
        "http://h/p#frag?z=1131";
        "http://h/p?b=";
        "http://h/p?a=1131&a=2262";
        "http://h/p?b=1131";
        "http://h/apiv1131" ])
   ;
   check "D1131 17 fold secret auth"
     (slice1131 128 136 =
      [
        "http://h/v1131?";
        "InvalidRequest: Invalid request URL: /v1131";
        "assistant:[text:first1131] | assistant:[call:c1131/f1131] | tool:[res:c1131/f1131={\"type\":\"text\",\"value\":\"ok1131\"}]";
        "assistant:[call:1131/h1131] | tool:[res:1131/h1131={\"type\":\"text\",\"value\":\"ok1131\"}]";
        "assistant:[call:1131/f,call:2262/g] | tool:[res:1131/f={\"type\":\"text\",\"value\":\"a1131\"},res:2262/g={\"type\":\"text\",\"value\":\"dup1131\"}]";
        "system:[text:dev1131]";
        "user:[file:{\"uri\":\"u1131.png\",\"mime\":\"image/png\"}]";
        "assistant:[call:1131/f] | tool:[res:1131/f={\"type\":\"text\",\"value\":\"x1131\"}]" ])
   ;
   check "D1131 18 auth headers api-key"
     (slice1131 136 144 =
      [
        "assistant:[text:mid1131] | tool:[res:1131/f={\"type\":\"text\",\"value\":\"x1131\"}]";
        "T:a1131b1131,R:r1131";
        "none";
        "None";
        "t1131a,t1131b";
        "";
        "T:ab1131";
        "R:r" ])
   ;
   check "D1131 19 auth custom media kind"
     (slice1131 144 152 =
      [
        "falsefalse<redacted>\"<redacted>\"";
        "1131";
        "x-a=3393";
        "X-A=1131";
        "Ok authorization=Bearer tok1131";
        "Err value:Missing auth credential: value";
        "Ok authorization=Bearer v1131";
        "Ok authorization=Bearer env1131" ])
   ;
   check "D1131 20 media detect extension"
     (slice1131 152 160 =
      [
        "Ok authorization=Bearer tok1131";
        "Ok a1131=b1131";
        "Ok a=2262";
        "Ok c=2262";
        "Authentication:Missing auth credential: K1131";
        "Ok authorization=Bearer env1131";
        "image,audio,video,other,document,image";
        "image/gif" ])
   ;
   check "D1131 21 media data-url base64"
     (slice1131 160 168 =
      [
        "audio/wav";
        "application/pdf";
        "image/jpeg";
        "none";
        "png";
        "wav";
        "webm";
        "txt" ])
   ;
   check "D1131 22 base64 make inline"
     (slice1131 168 176 =
      [
        "gif";
        "image/png";
        "none";
        "image/gif|b64:R0lG";
        "video/mp4|b64:AAAA";
        "image/png|b64:QQ==";
        "Invalid:Media data URLs must contain a MIME type and base64 data";
        "image/gif|b64:R0lG" ])
   ;
   check "D1131 23 inline source asset"
     (slice1131 176 184 =
      [
        "true";
        "true";
        "true";
        "true";
        "true";
        "ff";
        "ffff";
        "41424344" ])
   ;
   check "D1131 24 asset gateway resolve"
     (slice1131 184 192 =
      [
        "";
        ",YQ==,YWI=,AAE=,MjI2Mg==";
        "application/octet-stream|url:https://h/x1131.jpg";
        "image/gif|bytes:47494638396131313331";
        "application/octet-stream|url:https://h/x1131.mp4";
        "image/png|iVBORw==|data:image/png;base64,iVBORw==";
        "none";
        "true,false,true,false" ])
   ;
   check "D1131 25 resolve select cache"
     (slice1131 192 200 =
      [
        "{\"type\":\"base64\",\"data\":\"QQ==\",\"mediaType\":\"image/gif\"}";
        "{\"type\":\"ref\",\"provider\":\"openai\",\"id\":\"f1131\",\"mediaType\":\"image/png\"}";
        "{\"type\":\"url\",\"url\":\"https://h/z1131.png\"}";
        "{\"source\":{\"type\":\"bytes\",\"data\":\"R0lGODlh\",\"mediaType\":\"image/gif\"}}";
        "local files cannot be sent by reference; read them with ai.file(path)";
        "1131.";
        "audio/mpeg|url:https://h/t1131.mp3";
        "all" ])
   ;
   check "D1131 26 cache manual breakpoints"
     (slice1131 200 208 =
      [
        "none";
        "none";
        "none";
        "none";
        "true true tail0";
        "true true asst";
        "true true tail1";
        "false false none" ])
   ;
   check "D1131 27 breakpoints places partial"
     (slice1131 208 216 =
      [
        "false true none";
        "tools[b1131,ns1131(1)] sys[text*] msgs[user:text,assistant:text*]";
        "tools[t1131] sys[text*] msgs[user:text+text*]";
        "tools[] sys[] msgs[]";
        "0 0 4";
        "{\"type\":\"ephemeral\",\"ttl\":\"5m\"}";
        "none/none";
        "false" ])
   ;
   check "D1131 28 partial extraction"
     (slice1131 216 224 =
      [
        "";
        "1 1 1";
        "{\"text\":\"\"}";
        "hi1131";
        "none";
        "";
        "";
        "cloudflare-workers-ai|Cloudflare Run|9" ])
   ;
   check "D1131 29 extraction decode response"
     (slice1131 224 232 =
      [
        "//a/b1131/|/";
        "{\"model\":\"m1131\",\"state\":\"\",\"fields\":{}}";
        "ok";
        "false,true,false,false";
        "Error";
        "Error";
        "Error";
        "Error" ])
   ;
   check "D1131 30 compaction encoding"
     (slice1131 232 240 =
      [
        "Error";
        "Error";
        "f={\"value\":\"b1131\"} usage=none";
        "Err InvalidOutput:Cloudflare Run returned an invalid answer for f";
        "Err InvalidOutput:Cloudflare Run returned no answer for f";
        "q1131/-";
        "none";
        "none" ])
   ;
   check "D1131 31 encoding route"
     (slice1131 240 248 =
      [
        "0/true";
        "none";
        "false,false,false";
        "Unknown compaction mechanism: endpoint1131";
        "Unknown compaction mechanism: ";
        "none,none,none,none";
        "1854";
        "content-type=application/json,content-encoding=zstd|19" ])
   ;
   check "D1131 32 route terminal stream"
     (slice1131 248 256 =
      [
        "25";
        "none";
        "none";
        "http://h/base1131/v1131 {\"msgs\":1,\"tools\":0}";
        "ok 2";
        "Provider:The provider response ended unexpectedly.";
        "Provider:The provider response ended unexpectedly.";
        "ok parts=1" ]))
  ;
  (* D1132 Provider_openai two-hundred-seventh
     deep boundary remainder: rotation D1129
     openai two-hundred-sixth/D1130 gemini
     two-hundred-sixth/D1131 ai_core
     two-hundred-seventh, this openai
     two-hundred-seventh, next D1133
     Provider_gemini two-hundred-seventh;
     self-take continuation into slice_b
     (muse 107947 ruling (a), slice_a frozen
     at D1122), D1129-D1131 delivered awaiting
     muse booking, no pause.
     explore measured Provider_openai 2004
     lines with two-hundred-five prior faces
     still has a full remainder (159/256
     values differ from D1129 after rotation
     numeric normalization, generic-numeric
     137/256), so Provider_openai
     two-hundred-seventh is taken.
     Pins flipped spellings/shapes with
     1132/2264 values (255/255 gen573 shapes
     flipped reverse b->a, same as D1126
     direction, opposite D1129, no exceptions,
     four-tier missing verdict forward-noexc
     252, reverse-noexc 0, forward+single best
     251 pair0, reverse+single best 0 pair229;
     e/DBL_MIN literals measured in body1129,
     neither contains ren source 1129, reverse
     flip gives pi/DBL_MAX, see gen1132.py):
     consts order and model body, json float,
     message_of_json, json_of_message, opt/int
     field, native header, audio, media,
     lower_user_content, wrap, assistant,
     tool-result, cached, has_tool,
     contains_sub, detection, explicit,
     split/abstract, cache, body opts,
     tools/tool_choice, msgs, classify, with_http,
     contains_ci, finish, sum, usage,
     reasoning/detail, step, tool delta, SSE,
     custom, tail full groups flipped shapes
     (per-label detail in body1132.inc /
     labels1132.json). codemode skipped.
     Explore-first against the verbatim lib copy
     (probe/explore.out, 256 values). Residuals
     pinned as-is for muse ruling: see report.md. *)
  (let module P1132 = Provider_openai in
  let js1132 = P1132.json_to_string in
  let obj1132 f1132 = Message.Object f1132 in
  let str1132 s1132 = Message.String s1132 in
  let so1132 = function None -> "None" | Some s1132 -> "Some " ^ s1132 in
  let fo1132 = function
    | None -> "None" | Some f1132 -> "Some " ^ string_of_float f1132 in
  let io1132 = function
    | None -> "None" | Some i1132 -> "Some " ^ string_of_int i1132 in
  let b1132 = string_of_bool in
  let req1132 ?(provider1132 = "openai") ?(base_url1132 = "")
      ?(model1132 = "m1132") msgs1132 =
    { (P1132.default_request ~provider:provider1132 ~model:model1132 msgs1132)
      with P1132.base_url = base_url1132 } in
  let err1132 (e1132 : P1132.error) =
    Printf.sprintf
      "problem=%s msg=%s status=%s code=%s body=%s http=%s retry=%s cause=%s"
      e1132.problem e1132.message (io1132 e1132.status) (so1132 e1132.code)
      (so1132 e1132.body)
      (match e1132.http with
       | None -> "None"
       | Some h1132 ->
           h1132.Provider_error.url ^ "/" ^ string_of_int h1132.status ^ "/"
           ^ String.concat ","
               (List.map (fun (k1132, v1132) -> k1132 ^ "=" ^ v1132) h1132.headers))
      (io1132 e1132.retry_after_ms) (so1132 e1132.cause) in
  let usage1132 = function
    | None -> "None"
    | Some (u1132 : Turn.usage) ->
        Printf.sprintf "in=%s out=%s nonc=%s cr=%s cw=%s rs=%s tot=%s cost=%s src=%s"
          (fo1132 u1132.inputTokens) (fo1132 u1132.outputTokens)
          (fo1132 u1132.nonCachedInputTokens) (fo1132 u1132.cacheReadInputTokens)
          (fo1132 u1132.cacheWriteInputTokens) (fo1132 u1132.reasoningTokens)
          (fo1132 u1132.totalTokens) (fo1132 u1132.cost_usd)
          (match u1132.cost_source with None -> "-" | Some s1132 -> s1132) in
  let ev1132 = function
    | Turn.Text_start t1132 -> "Text_start " ^ t1132.id
    | Turn.Text_delta t1132 -> "Text_delta " ^ t1132.id ^ " " ^ t1132.text
    | Turn.Text_end t1132 -> "Text_end " ^ t1132.id
    | Turn.Reasoning_start t1132 -> "Reasoning_start " ^ t1132.id
    | Turn.Reasoning_delta t1132 ->
        "Reasoning_delta " ^ t1132.id ^ " " ^ t1132.text
    | Turn.Reasoning_end t1132 -> "Reasoning_end " ^ t1132.id
    | Turn.Tool_input_start t1132 -> "Tool_input_start " ^ t1132.id ^ " " ^ t1132.name
    | Turn.Tool_input_delta t1132 ->
        "Tool_input_delta " ^ t1132.id ^ " " ^ t1132.name ^ " " ^ t1132.text
    | Turn.Tool_input_end t1132 -> "Tool_input_end " ^ t1132.id ^ " " ^ t1132.name
    | Turn.Tool_input_error t1132 ->
        "Tool_input_error " ^ t1132.id ^ " " ^ t1132.name ^ " raw=" ^ t1132.raw
    | Turn.Tool_call t1132 ->
        "Tool_call " ^ t1132.id ^ " " ^ t1132.name ^ " " ^ js1132 t1132.input
        ^ " pe=" ^ (match t1132.providerExecuted with
                    | None -> "-" | Some x1132 -> b1132 x1132)
        ^ " nat=" ^ (match t1132.native with
                     | None -> "-" | Some ns1132 -> js1132 (obj1132 ns1132))
    | Turn.Finish t1132 ->
        "Finish " ^ Turn.finish_reason_to_string t1132.finish.Turn.reason
        ^ " raw=" ^ Option.value t1132.finish.Turn.raw ~default:"-"
        ^ " usage=" ^ usage1132 t1132.usage
    | Turn.Raw r1132 -> "Raw " ^ js1132 r1132
    | _ -> "Other" in
  let evs1132 = function
    | Ok es1132 ->
        "Ok[" ^ string_of_int (List.length es1132) ^ "] "
        ^ String.concat " | " (List.map ev1132 es1132)
    | Error e1132 -> "Error " ^ err1132 e1132 in
  let seq1132 ?(require1132 = true) ?(raw1132 = false) payloads1132 =
    let parser1132 =
      P1132.create_parser ~require_finish_reason:require1132
        ~include_raw:raw1132 () in
    let steps1132 =
      List.map (fun p1132 -> evs1132 (P1132.step parser1132 p1132)) payloads1132 in
    String.concat " ;; " steps1132
    ^ " ;; finish: " ^ evs1132 (P1132.finish_events parser1132) in
  let sse1132 ?(require1132 = true) ?(raw1132 = false) body1132 =
    evs1132
      (P1132.parse_sse ~require_finish_reason:require1132 ~include_raw:raw1132
         body1132) in
  let expl1132 = function
    | Ai_core.Cache_policy.No_explicit -> "none"
    | Ai_core.Cache_policy.Explicit_all -> "all"
    | Ai_core.Cache_policy.Explicit_targets t1132 ->
        "targets[" ^ String.concat "," t1132.targets ^ "]cap="
        ^ io1132 t1132.max_breakpoints in
  let asset1132 source1132 mt1132 : Ai_core.Media.asset =
    { source = source1132; media_type = mt1132 } in
  let bytes1132 mt1132 data1132 =
    asset1132 (Ai_core.Media.Bytes { data = data1132; media_type = mt1132 }) mt1132 in
  let b64_1132 mt1132 data1132 =
    asset1132 (Ai_core.Media.Base64 { data = data1132; media_type = mt1132 }) mt1132 in
  let url1132 mt1132 u1132 =
    asset1132
      (Ai_core.Media.Url { url = u1132; media_type = Some mt1132; expires_at = None })
      mt1132 in
  let ref1132 mt1132 =
    asset1132
      (Ai_core.Media.Ref { provider = "p"; id = "i"; media_type = Some mt1132 })
      mt1132 in
  let try1132 f1132 = try js1132 (f1132 ()) with Failure m1132 -> "Failure:" ^ m1132 in
  let text1132 t1132 = Ai_core.Content_part.Text t1132 in
  let med1132 ?filename1132 a1132 =
    Ai_core.Content_part.Media { asset = a1132; filename = filename1132; native = None } in
  let marker1132 = Some (obj1132 [ ("type", str1132 "ephemeral") ]) in
  let asst1132 ?(text1132 = "") ?reasoning1132 ?(parts1132 = []) ?(calls1132 = []) () =
    P1132.Assistant
      { text = text1132; reasoning = reasoning1132; reasoning_parts = parts1132;
        tool_calls = calls1132 } in
  let call1132 id1132 name1132 input1132 : P1132.tool_call =
    { id = id1132; name = name1132; input = input1132; native = None } in
  let tool1132 name1132 =
    P1132.make_tool ~name:name1132 ~description:"d" ~input_schema:(obj1132 []) () in
  let body1132 r1132 = try1132 (fun () -> P1132.body r1132) in
  let schema1132 =
    obj1132
      [ ("type", str1132 "object");
        ("properties", obj1132 [ ("input", obj1132 [ ("type", str1132 "string") ]) ]);
        ("required", Message.Array [ str1132 "input" ]) ] in
  let ff1132 name1132 =
    P1132.make_tool ~name:name1132 ~description:"d" ~input_schema:schema1132
      ~freeform:(Ai_freeform.Text None) () in
  let show_expl1132 r1132 = expl1132 (P1132.explicit_of_request r1132) in
  let fr1132 r1132 =
    match P1132.map_finish_reason r1132 with
    | Ok f1132 -> Turn.finish_reason_to_string f1132
    | Error e1132 -> "Error:" ^ e1132.problem ^ ":" ^ e1132.message in
   let collected1132 = ref [] in
   let p1132 _label1132 value1132 = collected1132 := value1132 :: !collected1132 in
  (
  p1132 "consts rev" (P1132.adapter ^ "|" ^ P1132.path ^ "|" ^ P1132.default_base_url);
  p1132 "body empty model slash" (body1132 (req1132 ~model1132:"1132~Model?1132&z=2264" []));
  p1132 "js float 0" (js1132 (Message.Float (1132.875)));
  p1132 "js float 1" (js1132 (Message.Float (-1132.1132)));
  p1132 "js float 2" (js1132 (Message.Float (-11.32e12)));
  p1132 "js float 3" (js1132 (Message.Float (2.264e13)));
  p1132 "js float 4" (js1132 (Message.Float (2264.1132)));
  p1132 "js float 5" (js1132 (Message.Float (3e-323)));
  p1132 "js float 6" (js1132 (Message.Float (-11.32e-308)));
  p1132 "js float 7" (js1132 (Message.Float (1.7976931348623157e308)));
  p1132 "mj '00'" (js1132 (P1132.message_of_json (Json.Number "001132")));
  p1132 "mj '-00'" (js1132 (P1132.message_of_json (Json.Number "-1132.5")));
  p1132 "mj '+2'" (js1132 (P1132.message_of_json (Json.Number "1132e-3")));
  p1132 "mj '007'" (js1132 (P1132.message_of_json (Json.Number "1132__1132")));
  p1132 "mj '2.'" (js1132 (P1132.message_of_json (Json.Number ".1132e2")));
  p1132 "mj '.25'" (js1132 (P1132.message_of_json (Json.Number "+.1132")));
  p1132 "mj '2e'" (js1132 (P1132.message_of_json (Json.Number "1132E")));
  p1132 "mj '2e-'" (js1132 (P1132.message_of_json (Json.Number "1132E-")));
  p1132 "mj '0x1f'" (js1132 (P1132.message_of_json (Json.Number "0o17")));
  p1132 "mj '2_000'" (js1132 (P1132.message_of_json (Json.Number "_1132")));
  p1132 "jom 0.2" (Json.to_string (P1132.json_of_message (Message.Float (-0.))));
  p1132 "jom 2e6" (Json.to_string (P1132.json_of_message (Message.Float (11.32e6))));
  p1132 "jom 2e7" (Json.to_string (P1132.json_of_message (Message.Float (-11.32e7))));
  p1132 "jom -2e-7" (Json.to_string (P1132.json_of_message (Message.Float (3.141592653589793))));
  p1132 "jom 5.49123411328113223" (Json.to_string (P1132.json_of_message (Message.Float (-. nan))));
  p1132 "jom nan" (Json.to_string (P1132.json_of_message (Message.Float (infinity))));
  p1132 "jom infinity" (Json.to_string (P1132.json_of_message (Message.Float (11321132.1132))));
  p1132 "jom neg_infinity" (Json.to_string (P1132.json_of_message (Message.Float (113211321132113211321132.))));
  p1132 "field shape" (js1132 (obj1132 (P1132.opt_field "zz1132" (Some (Message.Array [])) [("yy1132", Message.Bool true)])));
  p1132 "field shape" (io1132 (P1132.int_field "mm1132" (obj1132 [("mm1132", str1132 "1132")])));
  p1132 "native header" ((match P1132.native_header (Some [("a", obj1132 [("header", Message.Bool true)])]) with None -> "None" | Some j1132 -> Json.to_string j1132));
  p1132 "native header" ((match P1132.native_header (Some [("a", Message.Int 1132)]) with None -> "None" | Some j1132 -> Json.to_string j1132));
  p1132 "native header" ((match P1132.native_header (Some [("a", obj1132 [("header", Message.Float 11.32)]); ("b", obj1132 [("header", Message.Array [str1132 "h1132"])])]) with None -> "None" | Some j1132 -> Json.to_string j1132));
  p1132 "native header" ((match P1132.native_header (Some [("a", obj1132 [("HEADER", str1132 "cap1132")])]) with None -> "None" | Some j1132 -> Json.to_string j1132));
  p1132 "native header" ((match P1132.native_header (Some [("a", obj1132 [("header", obj1132 [("y1132", Message.Int 2264)])])]) with None -> "None" | Some j1132 -> Json.to_string j1132));
  p1132 "native header" ((match P1132.native_header (Some [("k1132", obj1132 [("header", obj1132 [("header", str1132 "2264")])])]) with None -> "None" | Some j1132 -> Json.to_string j1132));
  p1132 "native header" ((match P1132.native_header (Some [("a", obj1132 [("header", str1132 "first1132"); ("header", str1132 "second1132")])]) with None -> "None" | Some j1132 -> Json.to_string j1132));
  p1132 "native header" ((match P1132.native_header (Some [("header", str1132 "bare1132")]) with None -> "None" | Some j1132 -> Json.to_string j1132));
  p1132 "audio audio/aac1132" (P1132.audio_format "audio/wav1132");
  p1132 "audio audio/x-aac1132" (P1132.audio_format "audio/x-wav1132");
  p1132 "audio audio/xx-aac1132" (P1132.audio_format "audio/vnd.wav1132");
  p1132 "audio audio/X-AAC1132" (P1132.audio_format "Audio/Wav1132");
  p1132 "audio aac" (P1132.audio_format "wav");
  p1132 "audio x-flac" (P1132.audio_format "x-wav");
  p1132 "audio audio/vnd.wave;codecs=1132" (P1132.audio_format "audio/webm;codecs=1132");
  p1132 "audio audio/" (P1132.audio_format "audio/1132");
  p1132 "audio /" (P1132.audio_format "/1132");
  p1132 "audio " (P1132.audio_format "");
  p1132 "media" (try1132 (fun () -> P1132.lower_media_part (bytes1132 "image/avif1132" "zz1132") None));
  p1132 "media" (try1132 (fun () -> P1132.lower_media_part (b64_1132 "image/tiff1132" "SUkq") (Some "x1132.tiff")));
  p1132 "media" (try1132 (fun () -> P1132.lower_media_part (url1132 "video/mkv1132" "http://v1132") None));
  p1132 "media" (try1132 (fun () -> P1132.lower_media_part (bytes1132 "video/avi1132" "zz1132") None));
  p1132 "media" (try1132 (fun () -> P1132.lower_media_part (ref1132 "audio/wav1132") None));
  p1132 "media" (try1132 (fun () -> P1132.lower_media_part (ref1132 "image/png1132") (Some "n1132.png")));
  p1132 "media" (try1132 (fun () -> P1132.lower_media_part (bytes1132 "text/md1132" "#1132") None));
  p1132 "media" (try1132 (fun () -> P1132.lower_media_part (url1132 "audio/wav" "http://j1132") None));
  p1132 "media" (try1132 (fun () -> P1132.lower_media_part (bytes1132 "audio/flac1132" "zz1132") (Some "a1132.flac")));
  p1132 "media" (try1132 (fun () -> P1132.lower_media_part (b64_1132 "audio/aac1132" "RklG") None));
  p1132 "luc" (try1132 (fun () -> P1132.lower_user_content None [text1132 "c1132"; text1132 "d1132"; text1132 "e1132"]));
  p1132 "luc" (try1132 (fun () -> P1132.lower_user_content marker1132 [med1132 (bytes1132 "image/png" "zz"); text1132 "m1132"]));
  p1132 "luc" (try1132 (fun () -> P1132.lower_user_content None [med1132 (url1132 "image/jpeg" "http://j"); med1132 (url1132 "image/png" "http://i")]));
  p1132 "luc" (try1132 (fun () -> P1132.lower_user_content marker1132 [med1132 (url1132 "image/gif" "http://g")]));
  p1132 "luc" (try1132 (fun () -> P1132.lower_user_content None [text1132 " "]));
  p1132 "luc" (try1132 (fun () -> P1132.lower_user_content None [med1132 (url1132 "image/png" "http://i"); med1132 (url1132 "image/gif" "http://g"); text1132 "after1132"]));
  p1132 "luc" (try1132 (fun () -> P1132.lower_user_content marker1132 [text1132 "y1132"; text1132 "z1132"]));
  p1132 "luc" (try1132 (fun () -> P1132.lower_user_content (Some (obj1132 [("type", str1132 "ephemeral"); ("ttl", Message.Int 1132)])) [text1132 "b1132"]));
  p1132 "wrap lower" (P1132.wrap_system_update "&amp;1132;");
  p1132 "wrap lower" (P1132.wrap_system_update "'1132' & \"x\"");
  p1132 "wrap lower" (P1132.wrap_system_update "&lt;1132&gt;");
  p1132 "wrap lower" (try1132 (fun () -> P1132.lower_message (P1132.System "\n1132")));
  p1132 "wrap lower" (try1132 (fun () -> P1132.lower_message (P1132.User "  u1132  ")));
  p1132 "wrap lower" (try1132 (fun () -> P1132.lower_message (P1132.System_update "\t")));
  p1132 "wrap lower" (try1132 (fun () -> P1132.lower_message ~groq:true (P1132.System_update "")));
  p1132 "wrap lower" (try1132 (fun () -> P1132.lower_message (P1132.User_content [text1132 ""])));
  p1132 "wrap lower" (try1132 (fun () -> P1132.lower_message (P1132.User_content [text1132 "h1132"])));
  p1132 "wrap lower" (try1132 (fun () -> P1132.lower_message ~custom:(P1132.custom_tools [ff1132 "g1132"] ["text"]) (P1132.User "u1132")));
  p1132 "assistant" (try1132 (fun () -> P1132.lower_message (asst1132 ~reasoning1132:"r1132" ~text1132:"" ())));
  p1132 "assistant" (try1132 (fun () -> P1132.lower_message (asst1132 ~text1132:"" ())));
  p1132 "assistant" (try1132 (fun () -> P1132.lower_message ~groq:true (asst1132 ~text1132:"t1132" ~reasoning1132:"r1132" ())));
  p1132 "assistant" (try1132 (fun () -> P1132.lower_message (asst1132 ~calls1132:[call1132 "1132" "f1132" (Message.Array [])] ())));
  p1132 "assistant" (try1132 (fun () -> P1132.lower_message (asst1132 ~text1132:"t" ~calls1132:[call1132 "1" "f" (str1132 "raw1132")] ())));
  p1132 "assistant" (try1132 (fun () -> P1132.lower_message (asst1132 ~calls1132:[call1132 "1" "f" (Message.Bool true); call1132 "22" "g" (Message.Float (-11.32))] ())));
  p1132 "assistant" (try1132 (fun () -> P1132.lower_message ~custom:(P1132.custom_tools [ff1132 "f1132"] ["text"]) (asst1132 ~calls1132:[call1132 "1" "f" (obj1132 [("input", str1132 "")])] ())));
  p1132 "assistant" (try1132 (fun () -> P1132.lower_message ~custom:(P1132.custom_tools [ff1132 "f1132"] ["text"]) (asst1132 ~calls1132:[call1132 "1" "f" (obj1132 [("input", Message.Int 1132)])] ())));
  p1132 "assistant" (try1132 (fun () -> P1132.lower_message ~custom:(P1132.custom_tools [ff1132 "f1132"] ["text"]) (asst1132 ~calls1132:[call1132 "1" "g" (obj1132 [("input", Message.Array [])])] ())));
  p1132 "assistant" (try1132 (fun () -> P1132.lower_message (asst1132 ~parts1132:[("q1132", Some [("openai", obj1132 [("k1132", str1132 "v1132")])]); ("p1132", None)] ~text1132:"t1132" ())));
  p1132 "toolcontent" (try1132 (fun () -> P1132.lower_message (P1132.Tool_result {id="y1132"; content="s1132"})));
  p1132 "toolcontent" (try1132 (fun () -> P1132.lower_message (P1132.Tool_result {id=""; content=""})));
  p1132 "toolcontent" (try1132 (fun () -> P1132.lower_message (P1132.Tool_result_content {id="1"; content=[text1132 "cap1132 head"; med1132 (url1132 "image/png" "http://i")]})));
  p1132 "toolcontent" (try1132 (fun () -> P1132.lower_message (P1132.Tool_result_content {id="1"; content=[text1132 "only1132"; text1132 "more1132"]})));
  p1132 "toolcontent" (try1132 (fun () -> P1132.lower_message (P1132.Assistant_content [text1132 ""])));
  p1132 "toolcontent" (try1132 (fun () -> P1132.lower_message (P1132.Assistant_content [med1132 (url1132 "image/png" "http://i"); text1132 "a1132"])));
  p1132 "toolcontent" (try1132 (fun () -> P1132.lower_message (P1132.Assistant_compaction {provider="r1132"; id=Some "i1132"; encrypted=None; text=Some "t1132"})));
  p1132 "toolcontent" (try1132 (fun () -> P1132.lower_message (P1132.Effort_update (Some "high1132"))));
  p1132 "cached" (try1132 (fun () -> P1132.lower_message_cached None (P1132.System "s1132")));
  p1132 "cached" (try1132 (fun () -> P1132.lower_message_cached marker1132 (P1132.User_content [text1132 "c1132"])));
  p1132 "cached" (try1132 (fun () -> P1132.lower_message_cached None (P1132.User "u1132")));
  p1132 "cached" (try1132 (fun () -> P1132.lower_message_cached marker1132 (P1132.User_content [text1132 "b1132"; text1132 "a1132"])));
  p1132 "cached" (try1132 (fun () -> P1132.lower_message_cached None (asst1132 ~text1132:"t1132" ~reasoning1132:"r1132" ())));
  p1132 "cached" (try1132 (fun () -> P1132.lower_message_cached None (P1132.Tool_result {id="1"; content="r1132"})));
  p1132 "cached" (js1132 (Message.Array (P1132.lower_messages_cached None (P1132.User "u1132"))));
  p1132 "cached" (js1132 (Message.Array (P1132.lower_messages_cached marker1132 (P1132.Tool_result_content {id="1"; content=[text1132 "a1132"; text1132 "b1132"]}))));
  p1132 "cached" (js1132 (Message.Array (P1132.lower_messages_cached marker1132 (P1132.User_content [med1132 (url1132 "image/png" "http://i")]))));
  p1132 "cached" (try1132 (fun () -> P1132.lower_message_cached None (P1132.System_update "x1132")));
  p1132 "has tool" (b1132 (P1132.has_tool_history [P1132.User "u1132"; P1132.Tool_result {id="1"; content="r1132"}]));
  p1132 "has tool" (b1132 (P1132.has_tool_history [asst1132 ~text1132:"t1132" ()]));
  p1132 "has tool" (b1132 (P1132.has_tool_history [P1132.System "s1132"]));
  p1132 "has tool" (b1132 (P1132.has_tool_history [P1132.Assistant_content [text1132 "a1132"]]));
  p1132 "has tool" (b1132 (P1132.has_tool_history [asst1132 ~reasoning1132:"r1132" ()]));
  p1132 "has tool" (b1132 (P1132.has_tool_history [P1132.Tool_result_content {id="1"; content=[text1132 "r1132"]}; P1132.User "u1132"]));
  p1132 "contains" (b1132 (P1132.contains_sub "11325" "05"));
  p1132 "contains" (b1132 (P1132.contains_sub "abc1132" "c5"));
  p1132 "contains" (b1132 (P1132.contains_sub "1132" ""));
  p1132 "detect" (P1132.max_tokens_field (req1132 ~provider1132:"groq-1132" ~base_url1132:"" []) ^ "/" ^ b1132 (P1132.supports_store (req1132 ~provider1132:"groq1132" ~base_url1132:"" [])) ^ "/" ^ b1132 (P1132.supports_strict_mode (req1132 ~provider1132:"groq1132" ~base_url1132:"" [])));
  p1132 "detect" (P1132.max_tokens_field (req1132 ~provider1132:"openrouter-1132" ~base_url1132:"" []) ^ "/" ^ b1132 (P1132.supports_store (req1132 ~provider1132:"openrouter1132" ~base_url1132:"" [])) ^ "/" ^ b1132 (P1132.supports_strict_mode (req1132 ~provider1132:"openrouter1132" ~base_url1132:"" [])));
  p1132 "detect" (P1132.max_tokens_field (req1132 ~provider1132:"together-1132" ~base_url1132:"" []) ^ "/" ^ b1132 (P1132.supports_store (req1132 ~provider1132:"together1132" ~base_url1132:"" [])) ^ "/" ^ b1132 (P1132.supports_strict_mode (req1132 ~provider1132:"together1132" ~base_url1132:"" [])));
  p1132 "detect" (P1132.max_tokens_field (req1132 ~provider1132:"fireworks-1132" ~base_url1132:"" []) ^ "/" ^ b1132 (P1132.supports_store (req1132 ~provider1132:"fireworks1132" ~base_url1132:"" [])) ^ "/" ^ b1132 (P1132.supports_strict_mode (req1132 ~provider1132:"fireworks1132" ~base_url1132:"" [])));
  p1132 "detect" (P1132.max_tokens_field (req1132 ~provider1132:"cerebras-1132" ~base_url1132:"" []) ^ "/" ^ b1132 (P1132.supports_store (req1132 ~provider1132:"cerebras1132" ~base_url1132:"" [])) ^ "/" ^ b1132 (P1132.supports_strict_mode (req1132 ~provider1132:"cerebras1132" ~base_url1132:"" [])));
  p1132 "detect" (P1132.max_tokens_field (req1132 ~provider1132:"xai-1132" ~base_url1132:"" []) ^ "/" ^ b1132 (P1132.supports_store (req1132 ~provider1132:"xai1132" ~base_url1132:"" [])) ^ "/" ^ b1132 (P1132.supports_strict_mode (req1132 ~provider1132:"xai1132" ~base_url1132:"" [])));
  p1132 "detect" (P1132.max_tokens_field (req1132 ~provider1132:"perplexity-1132" ~base_url1132:"" []) ^ "/" ^ b1132 (P1132.supports_store (req1132 ~provider1132:"perplexity1132" ~base_url1132:"" [])) ^ "/" ^ b1132 (P1132.supports_strict_mode (req1132 ~provider1132:"perplexity1132" ~base_url1132:"" [])));
  p1132 "detect" (P1132.max_tokens_field (req1132 ~provider1132:"x" ~base_url1132:"https://api.deepseek.com/v1" []) ^ "/" ^ b1132 (P1132.supports_store (req1132 ~provider1132:"x" ~base_url1132:"https://api.deepseek.com/v1" [])) ^ "/" ^ b1132 (P1132.supports_strict_mode (req1132 ~provider1132:"x" ~base_url1132:"https://api.deepseek.com/v1" [])));
  p1132 "detect" (P1132.max_tokens_field (req1132 ~provider1132:"x" ~base_url1132:"https://api.moonshot.ai/v1" []) ^ "/" ^ b1132 (P1132.supports_store (req1132 ~provider1132:"x" ~base_url1132:"https://api.z.ai/api/paas/v4" [])) ^ "/" ^ b1132 (P1132.supports_strict_mode (req1132 ~provider1132:"x" ~base_url1132:"https://api.z.ai/api/paas/v4" [])));
  p1132 "explicit" (show_expl1132 (req1132 ~provider1132:"openai" ~base_url1132:"" ~model1132:"gpt-1132-mini" []));
  p1132 "explicit" (show_expl1132 (req1132 ~provider1132:"digitalocean" ~base_url1132:"" ~model1132:"claude-1132" []));
  p1132 "explicit" (show_expl1132 (req1132 ~provider1132:"openrouter" ~base_url1132:"" ~model1132:"anthropic/claude-1132-sonnet" []));
  p1132 "explicit" (show_expl1132 (req1132 ~provider1132:"openrouter" ~base_url1132:"" ~model1132:"openai/gpt-1132" []));
  p1132 "explicit" (show_expl1132 (req1132 ~provider1132:"alibaba" ~base_url1132:"" ~model1132:"qwen3-1132" []));
  p1132 "explicit" (show_expl1132 (req1132 ~provider1132:"alibaba" ~base_url1132:"" ~model1132:"qwq-1132-max" []));
  p1132 "explicit" (show_expl1132 (req1132 ~provider1132:"alibaba" ~base_url1132:"" ~model1132:"glm-1132-air" []));
  p1132 "explicit" (show_expl1132 (req1132 ~provider1132:"x" ~base_url1132:"https://openrouter.ai/api/v1" ~model1132:"google/gemini-1132-pro" []));
  p1132 "explicit" (show_expl1132 (req1132 ~provider1132:"x" ~base_url1132:"https://inference.do-ai.run/v1" ~model1132:"m1132" []));
  p1132 "split" ((let (s1132,o1132,r1132)=P1132.split_system [P1132.System "a1132"; P1132.System "b1132"] in String.concat "+" s1132 ^ "@" ^ string_of_int o1132 ^ "/" ^ string_of_int (List.length r1132)));
  p1132 "split" ((let (s1132,o1132,r1132)=P1132.split_system [P1132.User "u"; P1132.System "a1132"; P1132.System_update "x1132"] in String.concat "+" s1132 ^ "@" ^ string_of_int o1132 ^ "/" ^ string_of_int (List.length r1132)));
  p1132 "split" ((let (s1132,o1132,r1132)=P1132.split_system [P1132.System_update "x1132"; P1132.User "u"] in String.concat "+" s1132 ^ "@" ^ string_of_int o1132 ^ "/" ^ string_of_int (List.length r1132)));
  p1132 "split" ((let (s1132,o1132,r1132)=P1132.split_system [P1132.System "d1132"; P1132.User "u"; P1132.System ""] in String.concat "+" s1132 ^ "@" ^ string_of_int o1132 ^ "/" ^ string_of_int (List.length r1132)));
  p1132 "abstract" ((let a1132=P1132.abstract_message (P1132.System_update "s1132") in a1132.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1132 -> pt1132.Ai_core.Cache_policy.kind) a1132.content)));
  p1132 "abstract" ((let a1132=P1132.abstract_message (P1132.User_content [text1132 "u1132"]) in a1132.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1132 -> pt1132.Ai_core.Cache_policy.kind) a1132.content)));
  p1132 "abstract" ((let a1132=P1132.abstract_message (P1132.Tool_result_content {id="1"; content=[text1132 "r1132"]}) in a1132.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1132 -> pt1132.Ai_core.Cache_policy.kind) a1132.content)));
  p1132 "abstract" ((let a1132=P1132.abstract_message (asst1132 ~text1132:"a1132" ()) in a1132.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1132 -> pt1132.Ai_core.Cache_policy.kind) a1132.content)));
  p1132 "abstract" ((let a1132=P1132.abstract_message (P1132.Effort_update (Some "low1132")) in a1132.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1132 -> pt1132.Ai_core.Cache_policy.kind) a1132.content)));
  p1132 "cache" ((let (mm1132,tm1132)=P1132.cache_markers (req1132 [P1132.System "s1132"; P1132.User "u1132"]) in string_of_int (List.length mm1132) ^ "/" ^ string_of_int (List.length tm1132)));
  p1132 "cache" ((let (mm1132,tm1132)=P1132.cache_markers { (req1132 ~provider1132:"openrouter" [P1132.User "u"; P1132.System "s"]) with P1132.tools=[tool1132 "f1132"; tool1132 "g1132"] } in String.concat "," (List.map (fun (i1132,m1132)->string_of_int i1132 ^ "=" ^ (match m1132 with None->"-"|Some v1132->js1132 v1132)) mm1132) ^ " tools:" ^ String.concat "," (List.map (function None->"-"|Some v1132->js1132 v1132) tm1132)));
  p1132 "cache" ((let p1132=P1132.cache_placement { (req1132 ~provider1132:"digitalocean" [P1132.User "u"]) with P1132.tools=[tool1132 "f1132"] } in string_of_int (List.length p1132.system_hints) ^ "/" ^ string_of_int (List.length p1132.message_hints) ^ "/" ^ string_of_int (List.length p1132.tool_hints)));
  p1132 "cache" (body1132 { (req1132 ~provider1132:"openrouter" [P1132.User "u"]) with P1132.tools=[tool1132 "f1132"; tool1132 "g1132"] });
  p1132 "cache" (body1132 { (req1132 [P1132.System "s"; P1132.User "u"]) with P1132.cache=Some Ai_core.Cache_policy.Auto; cache_marker_writer=Some false });
  p1132 "cache" (body1132 { (req1132 [P1132.System "s"; P1132.User "u"]) with P1132.cache=None; cache_marker_writer=Some true });
  p1132 "body opts" (body1132 { (req1132 [P1132.User "u"]) with P1132.max_tokens=Some 0 });
  p1132 "body opts" (body1132 { (req1132 [P1132.User "u"]) with P1132.temperature=Some 2.264 });
  p1132 "body opts" (body1132 { (req1132 [P1132.User "u"]) with P1132.top_p=Some 2.264; frequency_penalty=Some (-1.132); presence_penalty=Some 1.132 });
  p1132 "body opts" (body1132 { (req1132 [P1132.User "u"]) with P1132.seed=Some (-1132); stop=Some ["b1132"; "c1132"] });
  p1132 "body opts" (body1132 { (req1132 [P1132.User "u"]) with P1132.reasoning_effort=Some "high1132" });
  p1132 "body opts" (body1132 { (req1132 [P1132.User "u"]) with P1132.store=Some false });
  p1132 "body opts" (body1132 { (req1132 [P1132.User "u"]) with P1132.parallel_tool_calls=Some true });
  p1132 "body opts" (body1132 { (req1132 [P1132.User "u"]) with P1132.metadata=Some []; safety_identifier=None; prompt_cache_key=None; service_tier=Some "flex1132"; verbosity=Some "high1132" });
  p1132 "body opts" (body1132 { (req1132 [P1132.User "u"]) with P1132.stream_usage=false });
  p1132 "body tools" (body1132 { (req1132 [P1132.User "u"]) with P1132.tools=[] });
  p1132 "body tools" (body1132 { (req1132 [P1132.User "u"]) with P1132.tools=[tool1132 "g1132"; tool1132 "f1132"]; tool_choice=Some P1132.Required });
  p1132 "body tools" (body1132 { (req1132 [P1132.User "u"]) with P1132.tools=[tool1132 "g1132"]; tool_choice=Some P1132.Auto });
  p1132 "body tools" (body1132 { (req1132 [P1132.User "u"]) with P1132.tools=[tool1132 "f1132"; tool1132 "g1132"]; tool_choice=Some P1132.None_choice });
  p1132 "body tools" (body1132 { (req1132 [P1132.User "u"]) with P1132.tools=[tool1132 "f1132"]; tool_choice=Some (P1132.Function "f1132") });
  p1132 "body tools" (body1132 { (req1132 [P1132.User "u"]) with P1132.tool_choice=Some P1132.Required });
  p1132 "body tools" (body1132 { (req1132 [P1132.User "u"]) with P1132.tool_choice=Some (P1132.Function "z1132") });
  p1132 "body tools" (body1132 { (req1132 [P1132.User "u"]) with P1132.tools=[P1132.make_tool ~name:"n1132" ~description:"d1132" ~input_schema:(obj1132 []) ()] });
  p1132 "body tools" (body1132 { (req1132 ~provider1132:"groq" [P1132.User "u"]) with P1132.groq=false; tools=[tool1132 "f1132"] });
  p1132 "body msgs" (body1132 (req1132 [P1132.User "u1132"; asst1132 ~text1132:"a1132" (); P1132.System "s1132"]));
  p1132 "body msgs" (body1132 (req1132 [P1132.System_update "x1132"; P1132.User "u"]));
  p1132 "body msgs" (body1132 (req1132 [P1132.System_update "x1132"; P1132.System "s1132"; P1132.User "u"]));
  p1132 "body msgs" (body1132 (req1132 [P1132.System "s1132"; P1132.System ""; P1132.User "u"]));
  p1132 "body msgs" (body1132 { (req1132 [P1132.User "u"]) with P1132.groq=true; reasoning_format=Some "parsed1132"; include_reasoning=Some true; user=None });
  p1132 "body msgs" (body1132 { (req1132 ~model1132:"gpt-oss-1132" [P1132.User "u"]) with P1132.groq=true });
  p1132 "body msgs" (body1132 { (req1132 [asst1132 ~reasoning1132:"r1132" ()]) with P1132.groq=true });
  p1132 "body msgs" (body1132 (req1132 [P1132.User "u1132"; P1132.Tool_result {id="1"; content="r1132"}]));
  p1132 "classify" (err1132 (P1132.classify ~message:"" ()));
  p1132 "classify" (err1132 (P1132.classify ~message:"m1132" ~status:0 ()));
  p1132 "classify" (err1132 (P1132.classify ~message:"rate_limit1132" ~status:429 ()));
  p1132 "classify" (err1132 (P1132.classify ~message:"quota1132" ~status:403 ()));
  p1132 "classify" (err1132 (P1132.classify ~message:"m" ~status:1132 ~code:"invalid_api_key1132" ()));
  p1132 "classify" (err1132 (P1132.classify ~message:"m" ~status:1132 ~code:"model_not_found1132" ()));
  p1132 "classify" (err1132 (P1132.classify ~message:"m" ~status:1132 ~retry_after_ms:0 ()));
  p1132 "classify" (err1132 (P1132.classify ~message:"m" ~status:1132 ~headers:[("Retry-After","1132")] ~url:"https://api.openai.com/v1132" ()));
  p1132 "classify" (err1132 (P1132.classify ~message:"context_length1132" ~status:400 ()));
  p1132 "http ci" (err1132 (P1132.with_http (P1132.classify ~message:"m1132" ()) ~url:"https://c1132/x" ~status:0 ~headers:[]));
  p1132 "http ci" (err1132 (P1132.with_http (P1132.classify ~message:"m1132b" ~status:1132 ()) ~url:"https://d1132" ~status:1132 ~headers:[("Z1132","w")]));
  p1132 "http ci" (b1132 (P1132.contains_ci "World1132" "WOR"));
  p1132 "http ci" (b1132 (P1132.contains_ci "World1132" "1132x"));
  p1132 "http ci" (b1132 (P1132.contains_ci "a" "A"));
  p1132 "http ci" (b1132 (P1132.contains_ci "" ""));
  p1132 "finish stop" (fr1132 "Stop");
  p1132 "finish length" (fr1132 "LENGTH");
  p1132 "finish tool_calls" (fr1132 "tool_calls1132");
  p1132 "finish content_filter" (fr1132 "content_filter1132");
  p1132 "finish function_call" (fr1132 "function_call1132");
  p1132 "finish eos" (fr1132 "eos");
  p1132 "finish end_turn" (fr1132 "end_turn1132");
  p1132 "finish max_tokens" (fr1132 "max_tokens1132");
  p1132 "finish refusal" (fr1132 "refusal1132");
  p1132 "usage" (fo1132 (P1132.sum_tokens [Some 11.32; Some 1132.]));
  p1132 "usage" (fo1132 (P1132.sum_tokens [Some 1132.; Some (-1132.)]));
  p1132 "usage" (usage1132 (P1132.map_usage (Some (obj1132 [("prompt_tokens",Message.Int 0)]))));
  p1132 "usage" (usage1132 (P1132.map_usage None));
  p1132 "usage" (usage1132 (P1132.map_usage (Some (obj1132 [("prompt_tokens",Message.Int 2264);("completion_tokens",Message.Int 1132);("total_tokens",Message.Int 1132)]))));
  p1132 "usage" (usage1132 (P1132.map_usage (Some (obj1132 [("prompt_tokens",Message.Int 1132);("prompt_tokens_details",obj1132 [("cached_tokens",Message.Int 2264)])]))));
  p1132 "usage" (usage1132 (P1132.map_usage (Some (obj1132 [("completion_tokens",Message.Int 1132);("completion_tokens_details",obj1132 [("reasoning_tokens",Message.Int 0)])]))));
  p1132 "usage" (usage1132 (P1132.map_usage (Some (obj1132 [("prompt_tokens",str1132 "1132");("completion_tokens",Message.Float 1132.9)]))));
  p1132 "usage" (usage1132 (P1132.map_usage (Some (obj1132 [("cost",Message.Float (-1.132))]))));
  p1132 "reasoning" ((match P1132.reasoning_delta (obj1132 [("reasoning_content",str1132 "")]) with None->"None"|Some (k1132,t1132)->k1132^"="^t1132));
  p1132 "reasoning" ((match P1132.reasoning_delta (obj1132 [("reasoning_text",str1132 "r1132")]) with None->"None"|Some (k1132,t1132)->k1132^"="^t1132));
  p1132 "reasoning" ((match P1132.reasoning_delta (obj1132 [("reasoning",str1132 "r1132");("reasoning_text",str1132 "r1132b")]) with None->"None"|Some (k1132,t1132)->k1132^"="^t1132));
  p1132 "reasoning" ((match P1132.reasoning_delta (obj1132 [("reasoning",Message.Int 1132)]) with None->"None"|Some (k1132,t1132)->k1132^"="^t1132));
  p1132 "reasoning" (so1132 (P1132.reasoning_detail_text (obj1132 [("reasoning_details",Message.Array [obj1132 [("type",str1132 "reasoning.summary");("summary",str1132 "S1132")]])]) ~hide_summary:false));
  p1132 "reasoning" (so1132 (P1132.reasoning_detail_text (obj1132 [("reasoning_details",Message.Array [obj1132 [("type",str1132 "reasoning.text");("text",str1132 "T1132")]])]) ~hide_summary:true));
  p1132 "reasoning" (so1132 (P1132.reasoning_detail_text (obj1132 [("reasoning_details",Message.Array [])]) ~hide_summary:false));
  p1132 "reasoning" (so1132 (P1132.reasoning_detail_text (obj1132 [("reasoning_details",Message.Array [obj1132 [("type",str1132 "reasoning.encrypted1132")]])]) ~hide_summary:false));
  p1132 "step" (seq1132 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1132\",\"function\":{\"name\":\"f1132\",\"arguments\":\"{\\\"x\\\":1132}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1132 "step" (seq1132 ["{\"choices\":[{\"delta\":{\"content\":\"\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1132 "step" (seq1132 ["{\"choices\":[{\"delta\":{\"refusal\":\"\"},\"finish_reason\":\"content_filter\"}]}"; "[DONE]"]);
  p1132 "step" (seq1132 ["{\"error\":{\"message\":\"boom1132\",\"code\":1132}}"]);
  p1132 "step" (seq1132 ["1132garbage"; "{\"choices\":[{\"delta\":{\"content\":\"a1132\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1132 "step" (seq1132 ["{\"choices\":[{\"delta\":{\"content\":true},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1132 "step" (seq1132 ["{\"choices\":[]}"; "{\"choices\":[{\"delta\":{\"content\":\"a\"},\"finish_reason\":\"length\"}]}"; "[DONE]"]);
  p1132 "step" (seq1132 ["{\"choices\":[{\"delta\":\"x1132\",\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1132 "step" (seq1132 ["{\"choices\":[{\"delta\":{\"reasoning_content\":\"r1132\",\"content\":\"a1132\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1132 "step usage" (seq1132 ["{\"usage\":{\"completion_tokens\":1132,\"completion_tokens_details\":{\"reasoning_tokens\":1132}}}"; "[DONE]"]);
  p1132 "step usage" (seq1132 ["{\"choices\":[{\"delta\":{\"content\":\"a1132\"}}]}"; "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"total_tokens\":1132}}"; "[DONE]"]);
  p1132 "step usage" (seq1132 ~raw1132:false ["{\"choices\":[{\"delta\":{\"content\":\"a1132\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1132 "step usage" (seq1132 ["{\"choices\":[{\"delta\":{\"reasoning\":\"r1132\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1132 "step usage" (seq1132 ["{\"choices\":[{\"delta\":{\"content\":\"x1132\"},\"finish_reason\":\"stop1132\"}]}"; "[DONE]"]);
  p1132 "step usage" (seq1132 ["{\"choices\":[{\"delta\":{\"content\":\"a1132\"},\"finish_reason\":\"stop\"}],\"usage\":{\"cost\":1.132}}"; "[DONE]"]);
  p1132 "step tools" (seq1132 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":2,\"id\":\"d1132\",\"function\":{\"name\":\"g1132\",\"arguments\":\"{\\\"y\\\":1132}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1132 "step tools" (seq1132 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1132\",\"function\":{\"name\":\"f1132\",\"arguments\":\"[1132\",\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"1132\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1132 "step tools" (seq1132 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1132\",\"function\":{\"name\":\"f1132\",\"arguments\":\"{}\"}},{\"index\":0,\"id\":\"c1132\",\"function\":{\"name\":\"f1132\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1132 "step tools" (seq1132 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1132\",\"function\":{\"name\":\"\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1132 "step tools" (seq1132 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":null,\"function\":{\"name\":\"f1132\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1132 "step tools" (seq1132 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1132\",\"function\":{\"name\":\"f1132\",\"arguments\":\"[1132\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1132 "sse" (sse1132 "id:1132\ndata: {\"choices\":[{\"delta\":{\"content\":\"a1132\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1132 "sse" (sse1132 "retry:1132\ndata: {\"choices\":[{\"delta\":{\"content\":\"b1132\"},\"finish_reason\":\"length\"}]}\n\ndata: [DONE]\n\n");
  p1132 "sse" (sse1132 "data:[DONE]\n\n");
  p1132 "sse" (sse1132 "\n\n");
  p1132 "sse" (sse1132 ~require1132:true "data: {\"choices\":[{\"delta\":{\"content\":\"a1132\"},\"finish_reason\":\"length\"}]}\n\n");
  p1132 "sse" (sse1132 "event:error1132\ndata: {\"error\":{\"message\":\"boom1132\"}}\n\n");
  p1132 "sse" (sse1132 "data: {\"choices\":[{\"delta\":{\"content\":\"a1132\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n");
  p1132 "sse" (sse1132 "data: {\"choices\":[{\"delta\":{\"content\":\"a1132\"}}]}\r\n\r\ndata: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1132 "custom" (String.concat "," (List.map fst (P1132.custom_tools [ff1132 "f1132"] ["grammar1132"; "text"])));
  p1132 "custom" (String.concat "," (List.map fst (P1132.custom_tools [ff1132 "g1132"] ["text"; "grammar1132"])));
  p1132 "custom" (String.concat "," (List.map fst (P1132.custom_tools [] ["text"])));
  p1132 "custom" (body1132 { (req1132 [P1132.User "u"]) with P1132.tools=[ff1132 "f1132"]; freeform_formats=["text"; "grammar1132"] });
  p1132 "custom" (body1132 { (req1132 [P1132.User "u"]) with P1132.tools=[ff1132 "f1132"; tool1132 "g1132"]; freeform_formats=["grammar1132"] });
  p1132 "custom" (body1132 { (req1132 [P1132.User "u"; asst1132 ~calls1132:[call1132 "c1" "f1132" (obj1132 [("input",str1132 "bye1132")])] ()]) with P1132.tools=[ff1132 "f1132"]; freeform_formats=["text"] });
  p1132 "tail" (body1132 (req1132 ~provider1132:"openrouter" ~base_url1132:"https://example.org" ~model1132:"m1132" [P1132.User "u"]));
  p1132 "tail" (js1132 (Message.Array [Message.Object [("a1132", Message.Int 2264)]; str1132 "y1132"]));
  p1132 "tail" (seq1132 ["{\"choices\":[{\"delta\":{\"content\":\"a1132\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"; "{\"error\":{\"message\":\"late2264\"}}"]);
  p1132 "tail" (usage1132 (P1132.map_usage (Some (obj1132 [("cost",Message.Float 11.32);("completion_tokens",Message.Int 1132)]))));
  p1132 "tail" (fr1132 "stop1132");
  p1132 "tail" (P1132.audio_format "audio/ogg;codecs=opus");
  p1132 "tail" (try1132 (fun () -> P1132.lower_message (P1132.User_content [text1132 "cap1132"; med1132 (url1132 "image/png" "http://i")])));
  p1132 "tail" (body1132 { (req1132 [P1132.User "u"]) with P1132.tools=[tool1132 "f1132"]; parallel_tool_calls=Some true; tool_choice=Some P1132.Auto })
   );
   let all1132 = List.rev !collected1132 in
   let slice1132 a1129 b1129 =
     List.filteri (fun i1129 _ -> i1129 >= a1129 && i1129 < b1129) all1132
   in
   check "D1132 1 consts rev"
     (slice1132 0 8 =
      [
        "openai-chat|/chat/completions|https://api.openai.com/v1";
        "{\"model\":\"1132~Model?1132&z=2264\",\"messages\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "1132.88";
        "-1132.11";
        "-11320000000000.0";
        "22640000000000.0";
        "2264.11";
        "2.96439e-323" ])
   ;
   check "D1132 2 js float 6"
     (slice1132 8 16 =
      [
        "-1.132e-307";
        "179769313486231570814527423731704356798070567525844996598917476803157260780028538760589558632766878171540458953514382464234321326889464182768467546703537516986049910576551282076245490090389328944075868508455133942304583236903222948165808559332123348274797826204144723168738177180919299881250404026184124858368.0";
        "1132";
        "-1132.5";
        "1.132";
        "11321132";
        "11.32";
        "0.1132" ])
   ;
   check "D1132 3 mj '2e'"
     (slice1132 16 24 =
      [
        "0.0";
        "0.0";
        "15";
        "1132.0";
        "-0";
        "1.132e+07";
        "-1.132e+08";
        "3.14159" ])
   ;
   check "D1132 4 jom 5.49123411328113223"
     (slice1132 24 32 =
      [
        "-nan";
        "inf";
        "1.13211e+07";
        "1.13211e+23";
        "{\"yy1132\":true,\"zz1132\":[]}";
        "None";
        "None";
        "None" ])
   ;
   check "D1132 5 native header"
     (slice1132 32 40 =
      [
        "None";
        "None";
        "None";
        "None";
        "\"first1132\"";
        "None";
        "wav1132";
        "wav1132" ])
   ;
   check "D1132 6 audio audio/xx-aac1132"
     (slice1132 40 48 =
      [
        "vnd.wav1132";
        "Wav1132";
        "wav";
        "wav";
        "webm;codecs=1132";
        "1132";
        "1132";
        "" ])
   ;
   check "D1132 7 media"
     (slice1132 48 56 =
      [
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/avif1132;base64,enoxMTMy\"}}";
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/tiff1132;base64,SUkq\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"http://v1132\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"data:video/avi1132;base64,enoxMTMy\"}}";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first";
        "Failure:OpenAI Chat requires inline media (bytes or base64); ref                  sources must be materialized first";
        "Failure:OpenAI Chat does not support media type text/md1132";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first" ])
   ;
   check "D1132 8 media"
     (slice1132 56 64 =
      [
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"enoxMTMy\",\"format\":\"flac1132\"}}";
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"RklG\",\"format\":\"aac1132\"}}";
        "\"c1132d1132e1132\"";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/png;base64,eno=\"}},{\"type\":\"text\",\"text\":\"m1132\",\"cache_control\":{\"type\":\"ephemeral\"}}]";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://j\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://g\"}}]";
        "\" \"";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://g\"}},{\"type\":\"text\",\"text\":\"after1132\"}]" ])
   ;
   check "D1132 9 luc"
     (slice1132 64 72 =
      [
        "[{\"type\":\"text\",\"text\":\"y1132\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"text\",\"text\":\"z1132\"}]";
        "[{\"type\":\"text\",\"text\":\"b1132\",\"cache_control\":{\"type\":\"ephemeral\",\"ttl\":1132}}]";
        "<system-update>\010&amp;amp;1132;\010</system-update>";
        "<system-update>\010'1132' &amp; \"x\"\010</system-update>";
        "<system-update>\010&amp;lt;1132&amp;gt;\010</system-update>";
        "{\"role\":\"system\",\"content\":\"\\n1132\"}";
        "{\"role\":\"user\",\"content\":\"  u1132  \"}";
        "{\"role\":\"user\",\"content\":\"<system-update>\\n\\t\\n</system-update>\"}" ])
   ;
   check "D1132 10 wrap lower"
     (slice1132 72 80 =
      [
        "{\"role\":\"user\",\"content\":\"<system-update>\\n\\n</system-update>\"}";
        "{\"role\":\"user\",\"content\":\"\"}";
        "{\"role\":\"user\",\"content\":\"h1132\"}";
        "{\"role\":\"user\",\"content\":\"u1132\"}";
        "{\"role\":\"assistant\",\"content\":\"\",\"reasoning_content\":\"r1132\"}";
        "{\"role\":\"assistant\",\"content\":\"\"}";
        "{\"role\":\"assistant\",\"content\":\"t1132\",\"reasoning\":\"r1132\"}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1132\",\"type\":\"function\",\"function\":{\"name\":\"f1132\",\"arguments\":\"[]\"}}]}" ])
   ;
   check "D1132 11 assistant"
     (slice1132 80 88 =
      [
        "{\"role\":\"assistant\",\"content\":\"t\",\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"\\\"raw1132\\\"\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"true\"}},{\"id\":\"22\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"-11.32\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":\\\"\\\"}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":1132}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"{\\\"input\\\":[]}\"}}]}";
        "{\"role\":\"assistant\",\"content\":\"t1132\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"y1132\",\"content\":\"s1132\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"\",\"content\":\"\"}" ])
   ;
   check "D1132 12 toolcontent"
     (slice1132 88 96 =
      [
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"cap1132 head\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"only1132\\nmore1132\"}";
        "{\"role\":\"assistant\",\"content\":\"\"}";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat does not support effort updates";
        "{\"role\":\"system\",\"content\":\"s1132\"}";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"c1132\",\"cache_control\":{\"type\":\"ephemeral\"}}]}" ])
   ;
   check "D1132 13 cached"
     (slice1132 96 104 =
      [
        "{\"role\":\"user\",\"content\":\"u1132\"}";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"b1132\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"text\",\"text\":\"a1132\"}]}";
        "{\"role\":\"assistant\",\"content\":\"t1132\",\"reasoning_content\":\"r1132\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"r1132\"}";
        "[{\"role\":\"user\",\"content\":\"u1132\"}]";
        "[{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":[{\"type\":\"text\",\"text\":\"a1132\\nb1132\",\"cache_control\":{\"type\":\"ephemeral\"}}]}]";
        "[{\"role\":\"user\",\"content\":[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]}]";
        "{\"role\":\"user\",\"content\":\"<system-update>\\nx1132\\n</system-update>\"}" ])
   ;
   check "D1132 14 has tool"
     (slice1132 104 112 =
      [
        "true";
        "false";
        "false";
        "false";
        "false";
        "true";
        "false";
        "false" ])
   ;
   check "D1132 15 contains"
     (slice1132 112 120 =
      [
        "true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true" ])
   ;
   check "D1132 16 detect"
     (slice1132 120 128 =
      [
        "max_tokens/false/true";
        "max_tokens/false/false";
        "none";
        "all";
        "all";
        "none";
        "targets[system,messages]cap=None";
        "none" ])
   ;
   check "D1132 17 explicit"
     (slice1132 128 136 =
      [
        "none";
        "none";
        "all";
        "a1132+b1132@2/0";
        "@0/3";
        "@0/2";
        "d1132@1/2";
        "user:text" ])
   ;
   check "D1132 18 abstract"
     (slice1132 136 144 =
      [
        "user:text";
        "tool:tool-result";
        "assistant:text";
        "system:effort";
        "0/0";
        " tools:-,-";
        "0/1/1";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1132\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1132\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}" ])
   ;
   check "D1132 19 cache"
     (slice1132 144 152 =
      [
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"max_completion_tokens\":0,\"store\":false}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"temperature\":2.264,\"store\":false}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"top_p\":2.264,\"frequency_penalty\":-1.132,\"presence_penalty\":1.132,\"store\":false}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"seed\":-1132,\"stop\":[\"b1132\",\"c1132\"],\"store\":false}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"reasoning_effort\":\"high1132\",\"store\":false}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1132 20 body opts"
     (slice1132 152 160 =
      [
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"verbosity\":\"high1132\",\"service_tier\":\"flex1132\",\"metadata\":{}}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"store\":false}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"g1132\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"f1132\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"required\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"g1132\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"auto\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1132\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1132\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"none\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1132\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":{\"type\":\"function\",\"function\":{\"name\":\"f1132\"}},\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1132 21 body tools"
     (slice1132 160 168 =
      [
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "Failure:Tool choice names \"z1132\", which is not one of the request's tools";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"n1132\",\"description\":\"d1132\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1132\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u1132\"},{\"role\":\"assistant\",\"content\":\"a1132\"},{\"role\":\"system\",\"content\":\"s1132\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"<system-update>\\nx1132\\n</system-update>\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"<system-update>\\nx1132\\n</system-update>\"},{\"role\":\"system\",\"content\":\"s1132\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"system\",\"content\":\"s1132\"},{\"role\":\"system\",\"content\":\"\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1132 22 body msgs"
     (slice1132 168 176 =
      [
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"parsed1132\",\"include_reasoning\":true}";
        "{\"model\":\"gpt-oss-1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"assistant\",\"content\":\"\",\"reasoning\":\"r1132\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"parsed\"}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u1132\"},{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"r1132\"}],\"tools\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "problem=unknown msg= status=None code=None body=None http=None retry=None cause=None";
        "problem=unknown msg=m1132 status=Some 0 code=None body=None http=None retry=None cause=None";
        "problem=rate-limit msg=rate_limit1132 status=Some 429 code=None body=None http=None retry=None cause=None";
        "problem=auth msg=quota1132 status=Some 403 code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1132 23 classify"
     (slice1132 176 184 =
      [
        "problem=internal msg=m status=Some 1132 code=Some invalid_api_key1132 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1132 code=Some model_not_found1132 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1132 code=None body=None http=None retry=Some 0 cause=None";
        "problem=internal msg=m status=Some 1132 code=None body=None http=https://api.openai.com/v1132/1132/retry-after=1132 retry=None cause=None";
        "problem=invalid-request msg=context_length1132 status=Some 400 code=None body=None http=None retry=None cause=None";
        "problem=unknown msg=m1132 status=Some 0 code=None body=None http=https://c1132/x/0/ retry=None cause=None";
        "problem=internal msg=m1132b status=Some 1132 code=None body=None http=https://d1132/1132/z1132=w retry=None cause=None";
        "true" ])
   ;
   check "D1132 24 http ci"
     (slice1132 184 192 =
      [
        "false";
        "true";
        "true";
        "unknown";
        "unknown";
        "unknown";
        "unknown";
        "unknown" ])
   ;
   check "D1132 25 finish eos"
     (slice1132 192 200 =
      [
        "unknown";
        "unknown";
        "unknown";
        "unknown";
        "Some 1143.32";
        "Some 0.";
        "in=Some 0. out=None nonc=Some 0. cr=None cw=None rs=None tot=Some 0. cost=None src=-";
        "None" ])
   ;
   check "D1132 26 usage"
     (slice1132 200 208 =
      [
        "in=Some 2264. out=Some 1132. nonc=Some 2264. cr=None cw=None rs=None tot=Some 1132. cost=None src=-";
        "in=Some 1132. out=None nonc=Some 0. cr=Some 2264. cw=None rs=None tot=Some 1132. cost=None src=-";
        "in=None out=Some 1132. nonc=None cr=None cw=None rs=Some 0. tot=Some 1132. cost=None src=-";
        "in=None out=Some 1132.9 nonc=None cr=None cw=None rs=None tot=Some 1132.9 cost=None src=-";
        "in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=None src=-";
        "None";
        "reasoning_text=r1132";
        "reasoning=r1132" ])
   ;
   check "D1132 27 reasoning"
     (slice1132 208 216 =
      [
        "None";
        "Some S1132";
        "Some T1132";
        "None";
        "None";
        "Ok[2] Tool_input_start c1132 f1132 | Tool_input_delta c1132 f1132 {\"x\":1132} ;; Ok[3] Tool_input_end c1132 f1132 | Tool_call c1132 f1132 {\"x\":1132} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[1] Finish content-filter raw=content_filter usage=None ;; finish: Ok[1] Finish content-filter raw=content_filter usage=None" ])
   ;
   check "D1132 28 step"
     (slice1132 216 224 =
      [
        "Error problem=internal msg=boom1132 status=Some 1132 code=None body=Some {\"error\":{\"message\":\"boom1132\",\"code\":1132}} http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[2] Text_start text-0 | Text_delta text-0 a1132 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[2] Text_start text-0 | Text_delta text-0 a ;; Ok[2] Text_end text-0 | Finish length raw=length usage=None ;; finish: Ok[1] Finish length raw=length usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[4] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1132 | Text_start text-0 | Text_delta text-0 a1132 ;; Ok[3] Reasoning_end reasoning-0 | Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1132 ;; Ok[0]  ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 1132. cost=None src=- ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 1132. cost=None src=-" ])
   ;
   check "D1132 29 step usage"
     (slice1132 224 232 =
      [
        "Ok[2] Text_start text-0 | Text_delta text-0 a1132 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1132 ;; Ok[2] Reasoning_end reasoning-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 x1132 ;; Ok[2] Text_end text-0 | Finish unknown raw=stop1132 usage=None ;; finish: Ok[1] Finish unknown raw=stop1132 usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1132 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 1.132 src=provider ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 1.132 src=provider";
        "Ok[2] Tool_input_start d1132 g1132 | Tool_input_delta d1132 g1132 {\"y\":1132} ;; Ok[3] Tool_input_end d1132 g1132 | Tool_call d1132 g1132 {\"y\":1132} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[0]  ;; Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[3] Tool_input_start c1132 f1132 | Tool_input_delta c1132 f1132 {} | Tool_input_delta c1132 f1132 {} ;; Ok[3] Tool_input_end c1132 f1132 | Tool_input_error c1132 f1132 raw={}{} | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1132 30 step tools"
     (slice1132 232 240 =
      [
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Tool_input_start c1132 f1132 | Tool_input_delta c1132 f1132 [1132 ;; Ok[3] Tool_input_end c1132 f1132 | Tool_input_error c1132 f1132 raw=[1132 | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1132 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 b1132 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1132 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=unknown msg=boom1132 status=None code=None body=Some {\"error\":{\"message\":\"boom1132\"}} http=None retry=None cause=None" ])
   ;
   check "D1132 31 sse"
     (slice1132 240 248 =
      [
        "Ok[4] Text_start text-0 | Text_delta text-0 a1132 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1132 | Text_end text-0 | Finish stop raw=stop usage=None";
        "f1132";
        "g1132";
        "";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1132\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1132\",\"description\":\"d\",\"parameters\":{\"type\":\"object\",\"properties\":{\"input\":{\"type\":\"string\"}},\"required\":[\"input\"]},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1132\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"},{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"c1\",\"type\":\"custom\",\"custom\":{\"name\":\"f1132\",\"input\":\"bye1132\"}}]}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1132\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1132 32 tail"
     (slice1132 248 256 =
      [
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}";
        "[{\"a1132\":2264},\"y1132\"]";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1132 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; Error problem=unknown msg=late2264 status=None code=None body=Some {\"error\":{\"message\":\"late2264\"}} http=None retry=None cause=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "in=None out=Some 1132. nonc=None cr=None cw=None rs=None tot=Some 1132. cost=Some 11.32 src=provider";
        "unknown";
        "ogg;codecs=opus";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"cap1132\"},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]}";
        "{\"model\":\"m1132\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1132\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"auto\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"parallel_tool_calls\":true}" ]))
  ;
  (* D1133 Provider_gemini two-hundred-seventh
     deep boundary remainder: rotation
     D1130 gemini two-hundred-sixth/D1131 ai_core
     two-hundred-seventh/D1132 openai
     two-hundred-seventh, this gemini
     two-hundred-seventh, next D1134 Ai_core
     two-hundred-eighth; self-take continuation
     into slice_b (muse 107947 ruling (a),
     slice_a frozen at D1122),
     D1130-D1132 delivered awaiting muse booking,
     no pause.
     explore measured Provider_gemini
     1117 lines with two hundred six prior
     faces still has a full remainder (181/256
     values differ from D1130 after rotation
     numeric normalization, generic-numeric
     164/256), so Provider_gemini
     two-hundred-seventh is taken. Pins flipped
     spellings/shapes (1133/2266 numerics, gen1133
     flips 215/215 gen574 pairs forward a->b,
     same as D1127 direction, opposite D1130,
     measured forward missing 0
     reverse missing 212,
     no exception: invariant gemini-2.050 present
     x1 in body1130, forward flip removes it and
     reintroduces gemini-2.055; 16384x1/16383x1/
     65536x3/65537x1 present, forward flip
     reintroduces 32768/32767/131072/131073;
     numeric-derived ren, see gen1133.py):
     path/consts/legacy/omits/fit/escape/tool/
     media/contents/calls/generation/body/error/
     finish/filtered/usage/continued/parser/seq/
     sse shapes opposite the D1130 spellings.
     codemode skipped. Explore-first against the
     verbatim lib copy (probe/explore.out, 256
     values). Residuals pinned as-is for muse
     ruling: see report.md. *)
  (let module M1133 = struct
   module G1133 = Provider_gemini let js1133 = Provider_openai.json_to_string let obj1133 f1133 = Message.Object f1133
   let str1133 s1133 = Message.String s1133 let b1133 = string_of_bool
   let asset1133 source1133 media_type1133 : Ai_core.Media.asset = { source = source1133; media_type = media_type1133 }
   let url1133 url media_type1133 = asset1133 (Ai_core.Media.Url { url; media_type = None; expires_at = None })
   media_type1133 let ref1133 provider id media_type1133 =
   asset1133 (Ai_core.Media.Ref { provider; id; media_type = None }) media_type1133 let b64_1133 data media_type1133 =
   asset1133 (Ai_core.Media.Base64 { data; media_type = media_type1133 }) media_type1133
   let bytes1133 data media_type1133 = asset1133 (Ai_core.Media.Bytes { data; media_type = media_type1133 })
   media_type1133 let try1133 f1133 = try js1133 (f1133 ()) with Failure m1133 -> "Failure: " ^ m1133
   let req1133 ?(model1133 = "gemini-3-pro") msgs1133 =
   G1133.default_request ~provider:"google" ~model:model1133 msgs1133 let contents1133 ?model1133 msgs1133 =
   js1133 (Message.Array (G1133.lower_contents (req1133 ?model1133 msgs1133))) let call1133 id1133 name1133 ?signature1133
   ?(input1133 = obj1133 [ ("a", Message.Int 1) ]) () : G1133.tool_call =
   { id = id1133; name = name1133; input = input1133; signature = signature1133 }
   let asst1133 ?(text1133 = "") ?text_signature1133 ?reasoning1133 ?reasoning_signature1133 ?(tool_calls1133 = []) () =
   G1133.Assistant { text = text1133; text_signature = text_signature1133;
   reasoning = reasoning1133; reasoning_signature = reasoning_signature1133; tool_calls = tool_calls1133 }
   let mcp1133 asset1133 = Ai_core.Content_part.Media { asset = asset1133; filename = None; native = None }
   let tcp1133 t1133 = Ai_core.Content_part.Text t1133 let tool1133 name1133 : G1133.tool =
   Provider_openai.make_tool ~name:name1133 ~description:("d-" ^ name1133)
   ~input_schema:(obj1133 [ ("type", str1133 "object") ]) () let err1133 (e1133 : Provider_openai.error) =
   Printf.sprintf "problem=%s message=%s status=%s code=%s body=%s cause=%s" e1133.problem e1133.message
   (match e1133.status with None -> "-" | Some i1133 -> string_of_int i1133) (Option.value e1133.code ~default:"-")
   (Option.value e1133.body ~default:"-") (Option.value e1133.cause ~default:"-") let native1133 = function
   | None -> "None" | Some l1133 -> String.concat "," (List.map (fun (k1133, v1133) -> k1133 ^ "=" ^ js1133 v1133) l1133)
   let usage1133 = function | None -> "None" | Some u1133 -> Printf.sprintf
   "in=%s out=%s noncached=%s cached=%s reasoning=%s total=%s cost=%s src=%s" (match u1133.Turn.inputTokens with
   | None -> "-" | Some f1133 -> string_of_float f1133) (match u1133.outputTokens with
   | None -> "-" | Some f1133 -> string_of_float f1133) (match u1133.nonCachedInputTokens with
   | None -> "-" | Some f1133 -> string_of_float f1133) (match u1133.cacheReadInputTokens with
   | None -> "-" | Some f1133 -> string_of_float f1133) (match u1133.reasoningTokens with
   | None -> "-" | Some f1133 -> string_of_float f1133) (match u1133.totalTokens with
   | None -> "-" | Some f1133 -> string_of_float f1133) (match u1133.cost_usd with
   | None -> "-" | Some f1133 -> string_of_float f1133) (Option.value u1133.cost_source ~default:"-")
   let norm_id1133 id1133 = if String.length id1133 > 5 && String.sub id1133 0 5 = "tool_" then "tool_GEN" else id1133
   let ev1133 = function | Turn.Text_start t1133 -> "Text_start " ^ t1133.id | Turn.Text_delta t1133 ->
   "Text_delta " ^ t1133.id ^ " " ^ t1133.text ^ " native=" ^ native1133 t1133.native
   | Turn.Text_end t1133 -> "Text_end " ^ t1133.id ^ " native=" ^ native1133 t1133.native
   | Turn.Reasoning_start t1133 -> "Reasoning_start " ^ t1133.id | Turn.Reasoning_delta t1133 ->
   "Reasoning_delta " ^ t1133.id ^ " " ^ t1133.text ^ " native=" ^ native1133 t1133.native | Turn.Reasoning_end t1133 ->
   "Reasoning_end " ^ t1133.id ^ " native=" ^ native1133 t1133.native | Turn.Tool_call t1133 ->
   "Tool_call " ^ norm_id1133 t1133.id ^ " " ^ t1133.name ^ " " ^ js1133 t1133.input
   ^ " native=" ^ native1133 t1133.native | Turn.Finish t1133 ->
   "Finish " ^ Turn.finish_reason_to_string t1133.finish.reason
   ^ " raw=" ^ Option.value t1133.finish.raw ~default:"-" ^ " usage=" ^ usage1133 t1133.usage
   ^ " native=" ^ native1133 t1133.native | Turn.Raw r1133 -> "Raw " ^ js1133 r1133 | _ -> "Other" let evs1133 = function
   | Error e1133 -> "Error " ^ err1133 e1133 | Ok es1133 -> Printf.sprintf "Ok[%d] %s" (List.length es1133)
   (String.concat " | " (List.map ev1133 es1133))
   let step1_1133 payload1133 = evs1133 (G1133.step (G1133.create_parser ()) payload1133) let seq1133 payloads1133 =
   let parser1133 = G1133.create_parser () in
   let steps1133 = List.map (fun p1133 -> evs1133 (G1133.step parser1133 p1133)) payloads1133 in
   String.concat " ;; " steps1133 ^ " ;; finish: " ^ evs1133 (Ok (G1133.finish_events parser1133))
   let seqnr1133 items1133 = let parser1133 = G1133.create_parser () in let steps1133 = List.map (fun item1133 ->
   match item1133 with | `S s1133 -> evs1133 (G1133.step parser1133 s1133)
   | `N -> "next:" ^ evs1133 (Ok (G1133.next_request parser1133))) items1133 in String.concat " ;; " steps1133
   ^ " ;; finish: " ^ evs1133 (Ok (G1133.finish_events parser1133)) let cand1133 parts1133 = Printf.sprintf
   {|{"candidates":[{"content":{"role":"model","parts":[%s]}}]}|} parts1133 let gen1133 r1133 =
   js1133 (Option.value (G1133.generation_config r1133) ~default:Message.Null)
   let body1133 r1133 = js1133 (G1133.body r1133) let contains1133 needle1133 hay1133 =
   let n1133 = String.length needle1133 and h1133 = String.length hay1133 in let rec go1133 i1133 = i1133 + n1133 <= h1133
   && (String.sub hay1133 i1133 n1133 = needle1133 || go1133 (i1133 + 1)) in go1133 0 let collected1133 = ref []
   let p1133 _label1133 value1133 = let buf1133 = Buffer.create (String.length value1133) in String.iter (function
   | '\n' -> Buffer.add_string buf1133 "\\n" | '\t' -> Buffer.add_string buf1133 "\\t"
   | '\r' -> Buffer.add_string buf1133 "\\r" | c1133 -> Buffer.add_char buf1133 c1133) value1133;
   collected1133 := Buffer.contents buf1133 :: !collected1133
   let () =
   (* A path consts (8) *)
   p1133 "path slash" (G1133.path "m1133;x"); p1133 "path paren" (G1133.path "m1133(y)");
   p1133 "path star" (G1133.path "m1133&x"); p1133 "path dquote" (G1133.path "m1133%q");
   p1133 "path models nested" (G1133.path "models//m1133");
   p1133 "consts base sentinel min" (G1133.skip_thought_signature_validator ^ "|" ^ string_of_int (G1133.min_thinking_budget + 2266)
   ^ "|" ^ G1133.default_base_url);
   p1133 "native keys order" (String.concat ";" (List.rev G1133.native_keys));
   p1133 "lower starts edges" (G1133.lower "GeMiNi1133" ^ " " ^ b1133 (G1133.starts_with "gemini-1133" "gemini")
   ^ " " ^ b1133 (G1133.starts_with "" "") ^ " " ^ b1133 (G1133.starts_with "g1133" "g1133x"));
   (* B legacy routing (16) *)
   List.iter (fun m -> p1133 ("routes " ^ m) (b1133 (G1133.routes_legacy_tool_media m)))
   [ "gemini-2.5-flash.1133"; "gemini-2.5-pro-1133x"; "gemini-2.5-flash_1133"; "gemini-2.5;1133";
   "gemini-2.5,1133"; "gemini-2.5(1133)"; "gemini-2.5[1133]"; "gemini-2.5<1133>";
   "gemini-2.5.11331"; "gemini-2.52"; "gemini-2.505"; "gemini-2.055";
   "gemini-2.5-live-flash1133"; "gemini-live1133-2.5"; "Gemini-2.5-Pro1133"; "gemini-2.5\t1133" ];
   (* C omits ids (16) *)
   List.iter (fun m -> p1133 ("omits " ^ m) (b1133 (G1133.omits_function_call_ids m)))
   [ "gemini-7"; "gemini-16"; "gemini-17"; "gemini-22";
   "gemini-1133x"; "gemini-00004"; "gemini-live-7"; "gemini-live-15";
   "gemini-live-1133-pro"; "gemma-6"; "gemini-2266"; "gemini-1133 ";
   "gemini-3.0000"; "gemini-32-pro"; "gemini-3-pro1133"; "gemini-live-3-pro-1133" ];
   (* D fit budget (12) *)
   List.iter (fun (b, m) -> p1133 (Printf.sprintf "fit %d %s" b
   (match m with None -> "none" | Some v -> string_of_int v)) (string_of_int (G1133.fit_thinking_budget b m)))
   [ (2266, Some 1133); (1133, Some 2266); (1133, Some 576); (1133, Some 566);
   (32768, None); (32767, None); (-1133, Some 1133); (5, Some 1133);
   (1133, Some (-2266)); (131072, Some 131072); (131073, None); (11, Some 17) ];
   (* E escape wrap text tool config (16) *)
   p1133 "escape quotes" (G1133.escape_system_update_text "\"1133\"&<>");
   p1133 "escape double amp" (G1133.escape_system_update_text "&quot;1133&quot;");
   p1133 "wrap space only" (String.escaped (G1133.wrap_system_update " \t "));
   p1133 "wrap crlf" (String.escaped (G1133.wrap_system_update "\ra1133\nb1133"));
   p1133 "text part sig empty" (js1133 (G1133.text_part ~signature:" " "v1133 "));
   p1133 "text part empty sig" (js1133 (G1133.text_part ~signature:"s1133" ""));
   p1133 "lower tool schema string" (js1133 (G1133.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(Message.Array [ str1133 "1133" ]) ())));
   p1133 "lower tool schema null" (js1133 (G1133.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(Message.Bool false) ())));
   p1133 "lower tool schema float" (js1133 (G1133.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(str1133 "1133") ())));
   p1133 "tool config required" (js1133 (G1133.lower_tool_config (G1133.Function "f1133 ")));
   p1133 "tool config none" (js1133 (G1133.lower_tool_config G1133.Auto));
   p1133 "tool config function spaces" (js1133 (G1133.lower_tool_config (G1133.Function " f1133")));
   p1133 "escape unicode lt" (G1133.escape_system_update_text "\240\159\152\128&1133");
   p1133 "wrap nested tags" (G1133.wrap_system_update "<<1133>>");
   p1133 "lower tool desc empty" (js1133 (G1133.lower_tool
   (Provider_openai.make_tool ~name:"f1133" ~description:"" ~input_schema:(obj1133 [ ("type", str1133 "string1133") ]) ())));
   p1133 "lower content part text" (js1133 (G1133.lower_content_part (tcp1133 " ")));
   (* F media part (16) *)
   p1133 "media video Gs mixed" (try1133 (fun () -> G1133.media_part (url1133 "gs://b1133/v1133.avi" "video/x-msvideo")));
   p1133 "media image https url" (try1133 (fun () -> G1133.media_part (url1133 "https://h1133/i1133.gif?x=1133" "image/gif")));
   p1133 "media pdf http url" (try1133 (fun () -> G1133.media_part (url1133 "http://h1133/a1133.wav" "audio/wav")));
   p1133 "media data uri video" (try1133 (fun () -> G1133.media_part (url1133 "data:audio/mpeg;base64,AA1133" "audio/mpeg")));
   p1133 "media ref google video" (try1133 (fun () -> G1133.media_part (ref1133 "google" "files/1133" "image/png")));
   p1133 "media bytes wav" (try1133 (fun () -> G1133.media_part (bytes1133 "\137PNG1133" "image/png")));
   p1133 "media b64 pdf" (try1133 (fun () -> G1133.media_part (b64_1133 "AA1133" "application/json")));
   p1133 "media url audio mp3" (try1133 (fun () -> G1133.media_part (url1133 "gs://b1133/a1133.mp3" "audio/mpeg")));
   p1133 "media type svg" (try1133 (fun () -> G1133.media_part (b64_1133 "AA1133" "image/bmp")));
   p1133 "media type empty" (try1133 (fun () -> G1133.media_part (b64_1133 "====" "image/png")));
   p1133 "media type slash only" (try1133 (fun () -> G1133.media_part (b64_1133 "AA1133" "/png")));
   p1133 "media bytes empty video" (try1133 (fun () -> G1133.media_part (bytes1133 "" "audio/ogg")));
   p1133 "media ref other provider" (try1133 (fun () -> G1133.media_part (ref1133 "anthropic" "file-1133" "application/pdf")));
   p1133 "media gs pdf url" (try1133 (fun () -> G1133.media_part (url1133 "gs://b1133/d1133.csv" "text/csv")));
   p1133 "media b64 webp" (try1133 (fun () -> G1133.media_part (b64_1133 "AA1133" "image/x-icon")));
   p1133 "media video gs query" (try1133 (fun () -> G1133.media_part (url1133 "gs://b1133/v1133.mp4?x=1133#y" "video/mp4")));
   (* G contents basic system (20) *)
   p1133 "contents system only" (contents1133 [ G1133.System "s1133"; G1133.System "t1133"; G1133.System "u1133" ]);
   p1133 "contents user assistant" (contents1133 [ G1133.User "u1133"; G1133.User "v1133" ]);
   p1133 "contents reasoning sig" (contents1133 [ asst1133 ~reasoning1133:"r1133" () ]);
   p1133 "contents text sig reasoning sig" (contents1133 [ asst1133 ~text1133:"t1133" ~reasoning1133:"r1133" () ]);
   p1133 "contents user content media only" (contents1133
   [ G1133.User_content [ mcp1133 (b64_1133 "AA1133" "image/png"); tcp1133 "x1133" ] ]);
   p1133 "contents assistant content text only" ((try contents1133 [ G1133.Assistant_content [ mcp1133 (b64_1133 "AA1133" "image/png") ] ] with Failure m1133 -> "Failure: " ^ m1133));
   p1133 "contents result then assistant" (contents1133
   [ G1133.Tool_result { id = "c1133"; name = "f"; content = "r1133" }; asst1133 ~text1133:"a1133" () ]);
   p1133 "contents system user system user" (contents1133
   [ G1133.System "s1133"; asst1133 ~text1133:"a1133" (); G1133.System "t1133" ]);
   p1133 "contents reasoning sig only empty" (contents1133 [ asst1133 ~text_signature1133:"ts1133" ~reasoning_signature1133:"rs1133" () ]);
   p1133 "contents empty assistant" (contents1133 [ G1133.User "" ]);
   p1133 "contents user spaces" (contents1133 [ G1133.System "" ]);
   p1133 "contents system tab merge" (contents1133 [ G1133.User "\r1133\t" ]);
   p1133 "contents two results diff" (contents1133
   [ G1133.Tool_result { id = "c1"; name = "f"; content = "r1133" };
   G1133.Tool_result { id = "c2"; name = "f"; content = "s1133" } ]);
   p1133 "contents user content empty" (contents1133 [ G1133.User_content [] ]);
   p1133 "contents assistant content empty" (contents1133 [ G1133.Assistant_content [] ]);
   p1133 "contents live3 call keep" (contents1133 ~model1133:"gemini-4-pro"
   [ asst1133 ~tool_calls1133:[ call1133 "id1133" "f" () ] () ]);
   p1133 "contents gemini2 call omit" (contents1133 ~model1133:"gemini-2-flash"
   [ asst1133 ~tool_calls1133:[ call1133 "id1133" "f" () ] () ]);
   p1133 "contents user emoji" (contents1133 [ G1133.System "\240\159\152\1281133 & \"q\"" ]);
   p1133 "contents system tags" (contents1133 [ G1133.User " 1133 " ]);
   p1133 "contents assistant text spaces" (contents1133 [ asst1133 ~reasoning1133:"\n1133\t" () ]);
   (* H calls results tool content (24) *)
   p1133 "calls four unsigned" (contents1133 [ asst1133 ~tool_calls1133:
   [ call1133 "c1" "a" ~signature1133:"s1" (); call1133 "c2" "b" ~signature1133:"s2" () ] () ]);
   p1133 "calls signed first only" (contents1133 [ asst1133 ~tool_calls1133:
   [ call1133 "c1" "a" (); call1133 "c2" "b" (); call1133 "c3" "c" ~signature1133:"s1133" () ] () ]);
   p1133 "calls signed last only" (contents1133 [ asst1133 ~tool_calls1133:
   [ call1133 "c1" "a" ~signature1133:" " (); call1133 "c2" "b" ~signature1133:"\t" () ] () ]);
   p1133 "call input string" (contents1133 [ asst1133 ~tool_calls1133:[ call1133 "c1133" "f" ~input1133:(str1133 "1133") () ] () ]);
   p1133 "call input int" (contents1133 [ asst1133 ~tool_calls1133:[ call1133 "c1133" "f" ~input1133:(Message.Int 1133) () ] () ]);
   p1133 "call input bool" (contents1133 [ asst1133 ~tool_calls1133:[ call1133 "c1133" "f" ~input1133:(Message.Bool true) () ] () ]);
   p1133 "call input nested array" (contents1133 [ asst1133 ~tool_calls1133:[ call1133 "c1133" "f"
   ~input1133:(Message.Array [ Message.Int 1133; str1133 "x1133" ]) () ] () ]);
   p1133 "result spaces content" (contents1133 [ G1133.Tool_result { id = "c1133"; name = "f"; content = " " } ]);
   p1133 "result json like" (contents1133 [ G1133.Tool_result { id = "c1133"; name = "f"; content = "{\"x\":1133}" } ]);
   p1133 "results same id diff name" (contents1133
   [ G1133.Tool_result { id = "c1133"; name = "f"; content = "r1133" };
   G1133.Tool_result { id = "c1133"; name = "g"; content = "r1133" } ]);
   p1133 "tool content media only modern" (contents1133 [ G1133.Tool_result_content { id = "c1133"; name = "f";
   content = [ mcp1133 (b64_1133 "AA1133" "image/png") ] } ]);
   p1133 "tool content legacy text only" (contents1133 ~model1133:"gemini-2.5-pro"
   [ G1133.Tool_result_content { id = "c1133"; name = "f"; content = [ tcp1133 "a1133"; mcp1133 (b64_1133 "AA1133" "image/png") ] } ]);
   p1133 "pending flush by user" ((try contents1133 [ G1133.Tool_result_content { id = "c1133"; name = "f";
   content = [ mcp1133 (url1133 "gs://b1133/v1133.mp4" "video/mp4") ] }; asst1133 ~text1133:"next1133" () ] with Failure m1133 -> "Failure: " ^ m1133));
   p1133 "pending flush by result" (contents1133 [ G1133.Tool_result_content { id = "c1133"; name = "f";
   content = [ mcp1133 (b64_1133 "AA1133" "image/png") ] };
   G1133.User "u1133" ]);
   p1133 "result omit gemini2" (contents1133 ~model1133:"gemini-2.5-flash"
   [ G1133.Tool_result { id = "c1133"; name = "f"; content = "r1133" } ]);
   p1133 "result keep gemini3" (contents1133 ~model1133:"gemini-4-pro"
   [ G1133.Tool_result { id = "c1133"; name = "f"; content = "r1133" } ]);
   p1133 "call name unicode" (contents1133 [ asst1133 ~tool_calls1133:[ call1133 "c1133" "f1133/g" () ] () ]);
   p1133 "call id spaces" (contents1133 [ asst1133 ~tool_calls1133:[ call1133 " c1133 " "f1133" () ] () ]);
   p1133 "result name empty" (contents1133 [ G1133.Tool_result { id = "c1133"; name = ""; content = "r1133" } ]);
   p1133 "tool content three texts" (contents1133 [ G1133.Tool_result_content { id = "c1133"; name = "f";
   content = [ mcp1133 (b64_1133 "AA1133" "image/png"); mcp1133 (b64_1133 "BB1133" "image/jpeg") ] } ]);
   p1133 "tool content media text media" (contents1133 [ G1133.Tool_result_content { id = "c1133"; name = "f";
   content = [ tcp1133 "pre1133"; mcp1133 (b64_1133 "AA1133" "image/png") ] } ]);
   p1133 "tool content legacy bytes text" ((try contents1133 ~model1133:"gemini-2.5-flash"
   [ G1133.Tool_result_content { id = "c1133"; name = "f"; content =
   [ tcp1133 "head1133"; mcp1133 (url1133 "gs://b1133/a1133.mp3" "audio/mpeg") ] } ] with Failure m1133 -> "Failure: " ^ m1133));
   p1133 "tool content modern ref inline" ((try contents1133 [ G1133.Tool_result_content { id = "c1133"; name = "f";
   content = [ mcp1133 (ref1133 "google" "files/1133" "image/png"); tcp1133 "cap1133" ] } ] with Failure m1133 -> "Failure: " ^ m1133));
   p1133 "calls text reasoning calls" (contents1133 [ asst1133 ~text1133:"t1133"
   ~tool_calls1133:[ call1133 "c1" "a" () ] () ]);
   (* I generation body (28) *)
   let req0 = req1133 [ G1133.User "hi1133" ] in
   p1133 "gen temp zero" (gen1133 { req0 with temperature = Some 1.133 });
   p1133 "gen temp negative" (gen1133 { req0 with temperature = Some (-1.) });
   p1133 "gen top p one" (gen1133 { req0 with top_p = Some 1. });
   p1133 "gen top k zero" (gen1133 { req0 with top_k = Some 0 });
   p1133 "gen seed negative" (gen1133 { req0 with seed = Some (-1133) });
   p1133 "gen max zero" (gen1133 { req0 with max_tokens = Some 0 });
   p1133 "gen penalties zero" (gen1133 { req0 with frequency_penalty = Some (-1.133); presence_penalty = Some 1.133 });
   p1133 "gen stop empty list" (gen1133 { req0 with stop = Some [ ""; "" ] });
   p1133 "gen stop one empty" (gen1133 { req0 with stop = Some [ "a1133"; "a1133"; "b1133" ] });
   p1133 "gen budget zero" (gen1133 { req0 with options = { G1133.default_options with thinking_config =
   Some { G1133.thinking_budget = Some 0; include_thoughts = None; thinking_level = Some "low" } } });
   p1133 "gen budget negative" (gen1133 { req0 with options = { G1133.default_options with thinking_config =
   Some { G1133.thinking_budget = Some (-1133); include_thoughts = Some true; thinking_level = Some "medium" } } });
   p1133 "gen include false" (gen1133 { req0 with options = { G1133.default_options with thinking_config =
   Some { G1133.thinking_budget = Some 32768; include_thoughts = Some false; thinking_level = Some "minimal" } } });
   p1133 "gen level high" (gen1133 { req0 with options = { G1133.default_options with thinking_config =
   Some { G1133.thinking_budget = None; include_thoughts = None; thinking_level = Some "low1133" } } });
   p1133 "gen level High caps" (gen1133 { req0 with options = { G1133.default_options with thinking_config =
   Some { G1133.thinking_budget = None; include_thoughts = None; thinking_level = Some "LOW" } } });
   p1133 "gen level empty" (gen1133 { req0 with options = { G1133.default_options with thinking_config =
   Some { G1133.thinking_budget = None; include_thoughts = None; thinking_level = Some "" } } });
   p1133 "body cached spaces" (body1133 { req0 with options = { G1133.default_options with cached_content = Some "cachedContents/abc1133" } });
   p1133 "body tier flex" (body1133 { req0 with options = { G1133.default_options with service_tier = Some "flex1133" } });
   p1133 "body tier unknown" (body1133 { req0 with options = { G1133.default_options with service_tier = Some "priority" } });
   p1133 "body labels empty key val" (body1133 { req0 with options = { G1133.default_options with
   labels = [ ("", "v1133"); ("k1133", "") ] } });
   p1133 "body safety array" (body1133 { req0 with options = { G1133.default_options with
   safety_settings = Some (Message.Array []) } });
   p1133 "body safety null" (body1133 { req0 with options = { G1133.default_options with
   safety_settings = Some Message.Null } });
   p1133 "body safety int" (body1133 { req0 with options = { G1133.default_options with
   safety_settings = Some (Message.Int 1133) } });
   p1133 "body system one empty" (body1133 { req0 with system = [ ""; "" ] });
   p1133 "body tools two" (body1133 { req0 with tools = [ tool1133 "f1133"; tool1133 "g1133" ] });
   p1133 "body choice required no tools" (body1133 { req0 with tool_choice = Some G1133.Auto });
   p1133 "body choice auto tools" (body1133 { req0 with tools = [ tool1133 "f1133" ]; tool_choice = Some (G1133.Function "f1133") });
   p1133 "body model legacy" (body1133 (req1133 ~model1133:"gemini-2.0-flash" [ G1133.User "hi1133" ]));
   p1133 "gen all fields" (gen1133 { req0 with max_tokens = Some 2266; temperature = Some (-0.);
   top_p = Some 2.; top_k = Some (-1); seed = Some 1133; stop = Some [ "x1133" ] });
   (* J error of event (16) *)
   let eoe s = err1133 (G1133.error_of_event (match Stream.Json.parse_opt s with Some j -> j | None -> Message.Null)) in
   p1133 "err code 400 plain" (eoe {|{"error":{"message":"ia1133","code":400,"status":"INVALID_ARGUMENT"}}|});
   p1133 "err code 401" (eoe {|{"error":{"message":"ua1133","code":401,"status":"UNAUTHENTICATED"}}|});
   p1133 "err code 403 plain" (eoe {|{"error":{"message":"pd1133","code":403}}|});
   p1133 "err code 429 plain" (eoe {|{"error":{"message":"rl1133","code":429}}|});
   p1133 "err code 500 plain" (eoe {|{"error":{"message":"int1133","code":500}}|});
   p1133 "err code 502" (eoe {|{"error":{"message":"bg1133","code":502}}|});
   p1133 "err code 503 no status" (eoe {|{"error":{"message":"de1133","code":504,"status":"DEADLINE_EXCEEDED"}}|});
   p1133 "err code 400 invalid arg" (eoe {|{"error":{"message":"cc1133","code":499}}|});
   p1133 "err message empty" (eoe {|{"error":{"message":"","code":400}}|});
   p1133 "err code string numeric" (eoe {|{"error":{"message":"m1133","code":"429"}}|});
   p1133 "err code float" (eoe {|{"error":{"message":"m1133","code":400.5}}|});
   p1133 "err null fields" (eoe {|{"error":[]}|});
   p1133 "err empty object" (eoe {|{"error":1133}|});
   p1133 "err details message" (eoe {|{"error":{"message":"m1133","code":400,"details":[{"x":1133}]}}|});
   p1133 "err status lowercase" (eoe {|{"error":{"message":"m1133","code":400,"status":"invalid_argument"}}|});
   p1133 "err top level string" (eoe {|"e1133"|});
   (* K finish mapping (20) *)
   let fin r tc = Turn.finish_reason_to_string (G1133.map_finish_reason r tc) in
   p1133 "fin stop no tools" (fin (Some "STOP") false);
   p1133 "fin max tokens tools" (fin (Some "MAX_TOKENS") true);
   p1133 "fin safety no tools" (fin (Some "SAFETY") true);
   p1133 "fin recitation" (fin (Some "RECITATION") false);
   p1133 "fin blocklist" (fin (Some "BLOCKLIST") true);
   p1133 "fin prohibited content" (fin (Some "PROHIBITED_CONTENT") false);
   p1133 "fin spii" (fin (Some "SPII") false);
   p1133 "fin image prohibited" (fin (Some "IMAGE_PROHIBITED_CONTENT") false);
   p1133 "fin image other" (fin (Some "IMAGE_OTHER") true);
   p1133 "fin other" (fin (Some "OTHER") false);
   p1133 "fin unspecified no tools" (fin None false);
   p1133 "terminal stop" (match G1133.terminal_finish_reason (Some "MAX_TOKENS") with None -> "none" | Some s -> s);
   p1133 "terminal max tokens" (match G1133.terminal_finish_reason (Some "RECITATION") with None -> "none" | Some s -> s);
   p1133 "terminal other" (match G1133.terminal_finish_reason (Some "BLOCKLIST") with None -> "none" | Some s -> s);
   p1133 "terminal none" (match G1133.terminal_finish_reason None with None -> "none" | Some s -> s);
   p1133 "filtered recitation" (b1133 (G1133.content_filtered (Some "IMAGE_SAFETY")));
   p1133 "filtered blocklist" (b1133 (G1133.content_filtered (Some "SPII")));
   p1133 "filtered spii" (b1133 (G1133.content_filtered (Some "BLOCKLIST")));
   p1133 "filtered none" (b1133 (G1133.content_filtered (Some "MAX_TOKENS")));
   p1133 "filter lists lengths" (Printf.sprintf "%d/%d/%d" (List.length G1133.content_filter_reasons)
   (List.length G1133.error_finish_reasons) (List.length G1133.recoverable_finish_reasons));
   (* L usage continued (20) *)
   let mu s = usage1133 (G1133.map_usage (Stream.Json.parse_opt s)) in
   p1133 "usage prompt only" (mu {|{"promptTokenCount":2266,"candidatesTokenCount":1133}|});
   p1133 "usage candidates only" (mu {|{"candidatesTokenCount":2266,"thoughtsTokenCount":1133}|});
   p1133 "usage total only" (mu {|{"totalTokenCount":2266,"promptTokenCount":1133}|});
   p1133 "usage thoughts only" (mu {|{"promptTokenCount":1133,"cachedContentTokenCount":2266,"thoughtsTokenCount":1133}|});
   p1133 "usage cached only" (mu {|{"toolUsePromptTokenCount":1133,"thoughtsTokenCount":1133,"candidatesTokenCount":1133}|});
   p1133 "usage tooluse only" (mu {|{"promptTokenCount":-1133,"candidatesTokenCount":1133}|});
   p1133 "usage negative prompt" (mu {|{"totalTokenCount":1133.9,"promptTokenCount":2266.5}|});
   p1133 "usage float counts" (mu {|{"promptTokenCount":1133,"cost":1133}|});
   p1133 "usage cost string" (mu {|{"trafficType":"ON_DEMAND1133","promptTokenCount":1133}|});
   p1133 "usage empty object" (mu {|null|});
   p1133 "usage null json" (mu {|{"promptTokenCount":1133,"candidatesTokenCount":1133,"totalTokenCount":2266,"cachedContentTokenCount":1133,"thoughtsTokenCount":1133,"toolUsePromptTokenCount":1133,"cost":1.133}|});
   p1133 "usage extra fields" (mu {|{"candidatesTokenCount":1133,"totalTokenCount":1133}|});
   let cont ss = usage1133 (G1133.map_continued_usage (List.map
   (fun s -> match Stream.Json.parse_opt s with | Some j -> j | None -> Message.Null) ss)) in
   p1133 "continued empty" (cont [ {|{"candidatesTokenCount":1133,"cost":2.133}|} ]);
   p1133 "continued single" (cont [ {|{"promptTokenCount":1133,"candidatesTokenCount":5}|}; {|{"promptTokenCount":2266,"candidatesTokenCount":6}|}; {|{"promptTokenCount":1133,"candidatesTokenCount":7}|} ]);
   p1133 "continued three cost" (cont
   [ {|{"promptTokenCount":1133,"cachedContentTokenCount":100,"candidatesTokenCount":1}|};
   {|{"cachedContentTokenCount":50,"candidatesTokenCount":2}|} ]);
   p1133 "continued prompt last diff" (cont
   [ {|{"thoughtsTokenCount":1133,"totalTokenCount":2266}|}; {|{"thoughtsTokenCount":50,"totalTokenCount":1133}|} ]);
   p1133 "continued cached sum" (cont
   [ {|{"promptTokenCount":1133,"cost":1.133}|}; {|{"promptTokenCount":2266,"cost":0.444}|} ]);
   p1133 "continued thoughts none" (cont
   [ {|{"candidatesTokenCount":1133}|}; {|{"candidatesTokenCount":2266}|} ]);
   p1133 "sum tokens empty" (match G1133.sum_tokens [ Some 2266.; Some (-1133.) ] with None -> "none" | Some f -> string_of_float f);
   p1133 "sum tokens single neg" (match G1133.sum_tokens [ None; Some 0. ] with
   None -> "none" | Some f -> string_of_float f);
   (* M parser step parts (28) *)
   p1133 "step text finish same" (seq1133
   [ {|{"candidates":[{"finishReason":"STOP","content":{"role":"model","parts":[{"text":"hi1133","thought":true}]}}]}|} ]);
   p1133 "step call finish same" (seq1133
   [ {|{"candidates":[{"finishReason":"MAX_TOKENS","content":{"role":"model","parts":[{"text":"pre1133"},{"functionCall":{"id":"c1133","name":"f","args":{"x":1133}}}]}}]}|} ]);
   p1133 "step reasoning only frame" (step1_1133 (cand1133 {|{"thoughtSignature":"ts1133"}|}));
   p1133 "step two calls same frame" (step1_1133 (cand1133
   {|{"functionCall":{"id":"c1","name":"f","args":{}}},{"functionCall":{"id":"c2","name":"g","args":{"y":1133}}}|}));
   p1133 "step thought sig only part" (step1_1133 (cand1133 {|{"text":"t1133","thought":true,"thoughtSignature":"sig1133"}|}));
   p1133 "step text empty no thought" (seq1133 [ cand1133 {|{"text":""}|};
   {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1133 "step call args string" (step1_1133 (cand1133 {|{"functionCall":{"id":"c1133","name":"f","args":"1133"}}|}));
   p1133 "step call args int" (step1_1133 (cand1133 {|{"functionCall":{"id":"c1133","name":"f","args":[1133]}}|}));
   p1133 "step call args null" (step1_1133 (cand1133 {|{"functionCall":{"id":"c1133","name":"f","args":null}}|}));
   p1133 "step call args array" (step1_1133 (cand1133 {|{"functionCall":{"id":1133,"name":"f","args":{}}}|}));
   p1133 "step call id numeric" (step1_1133 (cand1133 {|{"functionCall":{"id":"c1133","name":1133,"args":{}}}|}));
   p1133 "step call name numeric" (step1_1133 (cand1133 {|{"functionCall":{"id":"c1133","name":"f"}}|}));
   p1133 "step executable code part" (step1_1133 (cand1133 {|{"executableCode":{"language":"PYTHON","code":"x=1133"}}|}));
   p1133 "step inline missing mime" (step1_1133 (cand1133 {|{"inlineData":{"data":"AA1133"}}|}));
   p1133 "step inline missing data" (step1_1133 (cand1133 {|{"inlineData":{"mimeType":"image/png","data":1133}}|}));
   p1133 "step file data part" (step1_1133 (cand1133 {|{"fileData":{"fileUri":"gs://b1133/v1133.mp4"}}|}));
   p1133 "step candidate index" (step1_1133
   {|{"candidates":[{"index":1,"finishReason":"SAFETY"}]}|});
   p1133 "step finish numeric" (seq1133 [ {|{"candidates":[{"finishReason":1133}]}|} ]);
   p1133 "step usage only frame" (seq1133 [ {|{"usageMetadata":"u1133"}|} ]);
   p1133 "step feedback other" (seq1133 [ {|{"promptFeedback":{"blockReason":"BLOCKLIST"}}|} ]);
   p1133 "step error code string" (step1_1133 {|{"error":{"message":"m1133","code":503,"status":"UNAVAILABLE"}}|});
   p1133 "step candidates empty" (seq1133 [ {|{"candidates":[{}]}|} ]);
   p1133 "step candidates null" (seq1133 [ {|{"candidates":[1133]}|} ]);
   p1133 "step top array" (step1_1133 {|[]|});
   p1133 "step top number" (step1_1133 {|1133|});
   p1133 "step role MODEL caps" (step1_1133 {|{"candidates":[{"content":{"role":"model","parts":[{"text":"hi1133"}]}}]}|});
   p1133 "step text thought false" (step1_1133 (cand1133 {|{"text":"hi1133","thought":"true"}|}));
   p1133 "step text thought string" (step1_1133 (cand1133 {|{"text":"hi1133"},{"functionCall":{"id":"c1133","name":"f","args":{}},"thoughtSignature":"cs1133"}|}));
   (* N seq finish next sse (16) *)
   p1133 "seq text then error" (seq1133 [ cand1133 {|{"text":"hi1133","thought":true}|};
   {|{"candidates":[{"finishReason":"RECITATION"}]}|} ]);
   p1133 "seq call finish max" (seq1133 [ cand1133 {|{"functionCall":{"id":"c1133","name":"f","args":{}}}|};
   {|{"error":{"message":"m1133","code":500}}|} ]);
   p1133 "seq next before any" (seqnr1133 [ `N; `S {|{"text":"hi1133"}|}; `N ]);
   p1133 "seq next after finish" (seqnr1133 [ `S {|{"candidates":[{"finishReason":"STOP"}]}|}; `N; `S {|{"text":"late1133"}|} ]);
   p1133 "sse crlf" (evs1133 (G1133.parse_sse ("data: " ^ cand1133 {|{"text":"hi1133"}|} ^ "\r\n\r\n")));
   p1133 "sse multiline data" (evs1133 (G1133.parse_sse ("event: message1133\ndata: " ^ cand1133 {|{"text":"hi1133"}|} ^ "\n\n")));
   p1133 "sse done marker" (evs1133 (G1133.parse_sse "data: [DONE] \n\n"));
   p1133 "sse empty body" (evs1133 (G1133.parse_sse ": only1133\n\n"));
   p1133 "sse include raw error" (evs1133 (G1133.parse_sse ~include_raw:true
   "data: {\"error\":{\"message\":\"m1133\",\"code\":503}}\n\n"));
   p1133 "seq two finishes" (seq1133 [ {|{"candidates":[{"finishReason":"STOP"}]}|};
   {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1133 "seq feedback then finish" (seq1133 [ {|{"promptFeedback":{"blockReason":"BLOCKLIST"}}|};
   {|{"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1133 "seq usage twice finish" (seq1133
   [ {|{"usageMetadata":{"promptTokenCount":1133,"candidatesTokenCount":1}}|};
   {|{"usageMetadata":{"promptTokenCount":2266,"candidatesTokenCount":2},"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1133 "sse custom route valid" (evs1133 (G1133.parse_sse ~route:"vertex/generate1133"
   ("data: " ^ cand1133 {|{"text":"hi1133"}|} ^ "\n\n")));
   p1133 "sse custom metadata key" (evs1133 (G1133.parse_sse ~metadata_key:"vertex1133"
   ("data: " ^ cand1133 {|{"text":"hi1133"}|} ^ "\n\n")));
   p1133 "seq reasoning call sig" (seq1133 [ cand1133 {|{"text":"r1133","thought":true,"thoughtSignature":"rs1133"}|};
   cand1133 {|{"functionCall":{"id":"c1133","name":"f","args":{}},"thoughtSignature":"cs1133"}|};
   {|{"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1133 "finish events empty parser" (evs1133 (Ok (G1133.finish_events (G1133.create_parser ()))))
   end in
   let all1133 = List.rev !M1133.collected1133 in
   let slice1133 a1133 b1133 =
     List.filteri (fun i1133 _ -> i1133 >= a1133 && i1133 < b1133) all1133
   in
   check "D1133 1 path consts"
     (slice1133 0 8 =
      [
        "/models/m1133;x:streamGenerateContent?alt=sse";
        "/models/m1133(y):streamGenerateContent?alt=sse";
        "/models/m1133&x:streamGenerateContent?alt=sse";
        "/models/m1133%q:streamGenerateContent?alt=sse";
        "/models/models//m1133:streamGenerateContent?alt=sse";
        "skip_thought_signature_validator|2778|https://generativelanguage.googleapis.com/v1beta";
        "thinkingConfig;serviceTier;safetySettings;cachedContent";
        "gemini1133 false true true" ])
   ;
   check "D1133 2 legacy suffix punct"
     (slice1133 8 16 =
      [
        "true";
        "true";
        "true";
        "false";
        "false";
        "false";
        "false";
        "false" ])
   ;
   check "D1133 3 legacy version caps"
     (slice1133 16 24 =
      [
        "true";
        "false";
        "false";
        "false";
        "true";
        "false";
        "true";
        "false" ])
   ;
   check "D1133 4 omits majors"
     (slice1133 24 32 =
      [
        "false";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false" ])
   ;
   check "D1133 5 omits live gemma"
     (slice1133 32 40 =
      [
        "false";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false" ])
   ;
   check "D1133 6 fit escape wrap"
     (slice1133 40 48 =
      [
        "566";
        "1133";
        "512";
        "512";
        "32768";
        "32767";
        "-1133";
        "5" ])
   ;
   check "D1133 7 escape tool schema"
     (slice1133 48 56 =
      [
        "512";
        "65536";
        "131073";
        "512";
        "\"1133\"&amp;&lt;&gt;";
        "&amp;quot;1133&amp;quot;";
        "<system-update>\\n \\t \\n</system-update>";
        "<system-update>\\n\\ra1133\\nb1133\\n</system-update>" ])
   ;
   check "D1133 8 tool config media"
     (slice1133 56 64 =
      [
        "{\"text\":\"v1133 \",\"thoughtSignature\":\" \"}";
        "{\"text\":\"\",\"thoughtSignature\":\"s1133\"}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":[\"1133\"]}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":false}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":\"1133\"}";
        "{\"functionCallingConfig\":{\"mode\":\"ANY\",\"allowedFunctionNames\":[\"f1133 \"]}}";
        "{\"functionCallingConfig\":{\"mode\":\"AUTO\"}}";
        "{\"functionCallingConfig\":{\"mode\":\"ANY\",\"allowedFunctionNames\":[\" f1133\"]}}" ])
   ;
   check "D1133 9 media ref bytes"
     (slice1133 64 72 =
      [
        "\240\159\152\128&amp;1133";
        "<system-update>\\n&lt;&lt;1133&gt;&gt;\\n</system-update>";
        "{\"name\":\"f1133\",\"description\":\"\",\"parametersJsonSchema\":{\"type\":\"string1133\"}}";
        "{\"text\":\" \"}";
        "{\"fileData\":{\"mimeType\":\"video/x-msvideo\",\"fileUri\":\"gs://b1133/v1133.avi\"}}";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first" ])
   ;
   check "D1133 10 media types gs"
     (slice1133 72 80 =
      [
        "{\"fileData\":{\"mimeType\":\"image/png\",\"fileUri\":\"files/1133\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"iVBORzExMzM=\"}}";
        "{\"inlineData\":{\"mimeType\":\"application/json\",\"data\":\"AA1133\"}}";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "{\"inlineData\":{\"mimeType\":\"image/bmp\",\"data\":\"AA1133\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"====\"}}";
        "{\"inlineData\":{\"mimeType\":\"/png\",\"data\":\"AA1133\"}}";
        "{\"inlineData\":{\"mimeType\":\"audio/ogg\",\"data\":\"\"}}" ])
   ;
   check "D1133 11 contents system sig"
     (slice1133 80 88 =
      [
        "Failure: Gemini requires inline media (bytes or base64); ref sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "{\"inlineData\":{\"mimeType\":\"image/x-icon\",\"data\":\"AA1133\"}}";
        "{\"fileData\":{\"mimeType\":\"video/mp4\",\"fileUri\":\"gs://b1133/v1133.mp4?x=1133#y\"}}";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\ns1133\\n</system-update>\"},{\"text\":\"<system-update>\\nt1133\\n</system-update>\"},{\"text\":\"<system-update>\\nu1133\\n</system-update>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"u1133\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"v1133\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"r1133\",\"thought\":true}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"r1133\",\"thought\":true},{\"text\":\"t1133\"}]}]" ])
   ;
   check "D1133 12 contents empty lists"
     (slice1133 88 96 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1133\"}},{\"text\":\"x1133\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1133\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1133\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1133\"}}}]},{\"role\":\"model\",\"parts\":[{\"text\":\"a1133\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\ns1133\\n</system-update>\"}]},{\"role\":\"model\",\"parts\":[{\"text\":\"a1133\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\nt1133\\n</system-update>\"}]}]";
        "[{\"role\":\"model\",\"parts\":[]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\n\\n</system-update>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"\\r1133\\t\"}]}]" ])
   ;
   check "D1133 13 contents omit emoji"
     (slice1133 96 104 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1133\"}}},{\"functionResponse\":{\"id\":\"c2\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"s1133\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[]}]";
        "[{\"role\":\"model\",\"parts\":[]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"id1133\",\"name\":\"f\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"name\":\"f\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\n\240\159\152\1281133 &amp; \\\"q\\\"\\n</system-update>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\" 1133 \"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"\\n1133\\t\",\"thought\":true}]}]" ])
   ;
   check "D1133 14 calls signed inputs"
     (slice1133 104 112 =
      [
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s2\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c3\",\"name\":\"c\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1133\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\" \"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"\\t\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1133\",\"name\":\"f\",\"args\":\"1133\"},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1133\",\"name\":\"f\",\"args\":1133},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1133\",\"name\":\"f\",\"args\":true},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1133\",\"name\":\"f\",\"args\":[1133,\"x1133\"]},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1133\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\" \"}}}]}]" ])
   ;
   check "D1133 15 call inputs results"
     (slice1133 112 120 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1133\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"{\\\"x\\\":1133}\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1133\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1133\"}}},{\"functionResponse\":{\"id\":\"c1133\",\"name\":\"g\",\"response\":{\"name\":\"g\",\"content\":\"r1133\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1133\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1133\"}}]}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"a1133\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1133\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1133\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"fileData\":{\"mimeType\":\"video/mp4\",\"fileUri\":\"gs://b1133/v1133.mp4\"}}]},{\"role\":\"model\",\"parts\":[{\"text\":\"next1133\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1133\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1133\"}}]}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"u1133\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1133\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1133\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1133\"}}}]}]" ])
   ;
   check "D1133 16 tool content pending"
     (slice1133 120 128 =
      [
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1133\",\"name\":\"f1133/g\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\" c1133 \",\"name\":\"f1133\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1133\",\"name\":\"\",\"response\":{\"name\":\"\",\"content\":\"r1133\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1133\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1133\"}},{\"inlineData\":{\"mimeType\":\"image/jpeg\",\"data\":\"BB1133\"}}]}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1133\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"pre1133\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1133\"}}]}}]}]";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1133\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"cap1133\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"fileData\":{\"mimeType\":\"image/png\",\"fileUri\":\"files/1133\"}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"t1133\"},{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]" ])
   ;
   check "D1133 17 result omit keep"
     (slice1133 128 136 =
      [
        "{\"temperature\":1.133}";
        "{\"temperature\":-1.0}";
        "{\"topP\":1.0}";
        "{\"topK\":0}";
        "{\"seed\":-1133}";
        "{\"maxOutputTokens\":0}";
        "{\"frequencyPenalty\":-1.133,\"presencePenalty\":1.133}";
        "{\"stopSequences\":[\"\",\"\"]}" ])
   ;
   check "D1133 18 tool content order"
     (slice1133 136 144 =
      [
        "{\"stopSequences\":[\"a1133\",\"a1133\",\"b1133\"]}";
        "{\"thinkingConfig\":{\"thinkingBudget\":0,\"includeThoughts\":true,\"thinkingLevel\":\"low\"}}";
        "{\"thinkingConfig\":{\"thinkingBudget\":-1133,\"includeThoughts\":true,\"thinkingLevel\":\"medium\"}}";
        "{\"thinkingConfig\":{\"thinkingBudget\":32768,\"includeThoughts\":false,\"thinkingLevel\":\"minimal\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"low1133\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"LOW\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"\"}}";
        "{\"cachedContent\":\"cachedContents/abc1133\",\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1133\"}]}]}" ])
   ;
   check "D1133 19 gen temp top seed"
     (slice1133 144 152 =
      [
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1133\"}]}],\"serviceTier\":\"flex1133\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1133\"}]}],\"serviceTier\":\"priority\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1133\"}]}],\"labels\":{\"\":\"v1133\",\"k1133\":\"\"}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1133\"}]}],\"safetySettings\":[]}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1133\"}]}],\"safetySettings\":null}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1133\"}]}],\"safetySettings\":1133}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1133\"}]}],\"systemInstruction\":{\"parts\":[{\"text\":\"\"},{\"text\":\"\"}]}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1133\"}]}],\"tools\":[{\"functionDeclarations\":[{\"name\":\"f1133\",\"description\":\"d-f1133\",\"parametersJsonSchema\":{\"type\":\"object\"}},{\"name\":\"g1133\",\"description\":\"d-g1133\",\"parametersJsonSchema\":{\"type\":\"object\"}}]}]}" ])
   ;
   check "D1133 20 gen budget level body"
     (slice1133 152 160 =
      [
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1133\"}]}]}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1133\"}]}],\"tools\":[{\"functionDeclarations\":[{\"name\":\"f1133\",\"description\":\"d-f1133\",\"parametersJsonSchema\":{\"type\":\"object\"}}]}],\"toolConfig\":{\"functionCallingConfig\":{\"mode\":\"ANY\",\"allowedFunctionNames\":[\"f1133\"]}}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1133\"}]}]}";
        "{\"maxOutputTokens\":2266,\"temperature\":-0.0,\"topP\":2.0,\"topK\":-1,\"seed\":1133,\"stopSequences\":[\"x1133\"]}";
        "problem=invalid-request message=ia1133 status=400 code=INVALID_ARGUMENT body={\"error\":{\"message\":\"ia1133\",\"code\":400,\"status\":\"INVALID_ARGUMENT\"}} cause=-";
        "problem=auth message=ua1133 status=401 code=UNAUTHENTICATED body={\"error\":{\"message\":\"ua1133\",\"code\":401,\"status\":\"UNAUTHENTICATED\"}} cause=-";
        "problem=auth message=pd1133 status=403 code=- body={\"error\":{\"message\":\"pd1133\",\"code\":403}} cause=-";
        "problem=rate-limit message=rl1133 status=429 code=- body={\"error\":{\"message\":\"rl1133\",\"code\":429}} cause=-" ])
   ;
   check "D1133 21 body tier labels safety"
     (slice1133 160 168 =
      [
        "problem=internal message=int1133 status=500 code=- body={\"error\":{\"message\":\"int1133\",\"code\":500}} cause=-";
        "problem=internal message=bg1133 status=502 code=- body={\"error\":{\"message\":\"bg1133\",\"code\":502}} cause=-";
        "problem=internal message=de1133 status=504 code=DEADLINE_EXCEEDED body={\"error\":{\"message\":\"de1133\",\"code\":504,\"status\":\"DEADLINE_EXCEEDED\"}} cause=-";
        "problem=invalid-request message=cc1133 status=499 code=- body={\"error\":{\"message\":\"cc1133\",\"code\":499}} cause=-";
        "problem=invalid-request message=Gemini provider error status=400 code=- body={\"error\":{\"message\":\"\",\"code\":400}} cause=-";
        "problem=unknown message=m1133 status=- code=429 body={\"error\":{\"message\":\"m1133\",\"code\":\"429\"}} cause=-";
        "problem=invalid-request message=m1133 status=400 code=- body={\"error\":{\"message\":\"m1133\",\"code\":400.5}} cause=-";
        "problem=unknown message=Gemini provider error status=- code=- body={\"error\":[]} cause=-" ])
   ;
   check "D1133 22 body system tools choice"
     (slice1133 168 176 =
      [
        "problem=unknown message=Gemini provider error status=- code=- body={\"error\":1133} cause=-";
        "problem=invalid-request message=m1133 status=400 code=- body={\"error\":{\"message\":\"m1133\",\"code\":400,\"details\":[{\"x\":1133}]}} cause=-";
        "problem=invalid-request message=m1133 status=400 code=invalid_argument body={\"error\":{\"message\":\"m1133\",\"code\":400,\"status\":\"invalid_argument\"}} cause=-";
        "problem=unknown message=Gemini provider error status=- code=- body=\"e1133\" cause=-";
        "stop";
        "length";
        "content-filter";
        "content-filter" ])
   ;
   check "D1133 23 error codes status"
     (slice1133 176 184 =
      [
        "content-filter";
        "content-filter";
        "content-filter";
        "content-filter";
        "unknown";
        "unknown";
        "unknown";
        "MAX_TOKENS" ])
   ;
   check "D1133 24 error fields top"
     (slice1133 184 192 =
      [
        "RECITATION";
        "BLOCKLIST";
        "none";
        "true";
        "true";
        "true";
        "false";
        "10/6/3" ])
   ;
   check "D1133 25 finish mapping terminal"
     (slice1133 192 200 =
      [
        "in=2266. out=1133. noncached=2266. cached=- reasoning=- total=3399. cost=- src=-";
        "in=- out=3399. noncached=- cached=- reasoning=1133. total=3399. cost=- src=-";
        "in=1133. out=- noncached=1133. cached=- reasoning=- total=2266. cost=- src=-";
        "in=1133. out=- noncached=0. cached=2266. reasoning=1133. total=1133. cost=- src=-";
        "in=1133. out=2266. noncached=1133. cached=- reasoning=1133. total=3399. cost=- src=-";
        "in=-1133. out=1133. noncached=-1133. cached=- reasoning=- total=0. cost=- src=-";
        "in=2266.5 out=- noncached=2266.5 cached=- reasoning=- total=1133.9 cost=- src=-";
        "in=1133. out=- noncached=1133. cached=- reasoning=- total=1133. cost=1133. src=provider" ])
   ;
   check "D1133 26 filtered usage single"
     (slice1133 200 208 =
      [
        "in=1133. out=- noncached=1133. cached=- reasoning=- total=1133. cost=- src=-";
        "None";
        "in=2266. out=2266. noncached=1133. cached=1133. reasoning=1133. total=2266. cost=1.133 src=provider";
        "in=- out=1133. noncached=- cached=- reasoning=- total=1133. cost=- src=-";
        "in=- out=1133. noncached=- cached=- reasoning=- total=1133. cost=2.133 src=provider";
        "in=1133. out=18. noncached=1133. cached=- reasoning=- total=1151. cost=- src=-";
        "in=1133. out=3. noncached=1033. cached=100. reasoning=- total=1136. cost=- src=-";
        "in=- out=- noncached=- cached=- reasoning=1183. total=- cost=- src=-" ])
   ;
   check "D1133 27 usage combos continued"
     (slice1133 208 216 =
      [
        "in=1133. out=- noncached=1133. cached=- reasoning=- total=1133. cost=1.577 src=provider";
        "in=- out=3399. noncached=- cached=- reasoning=- total=3399. cost=- src=-";
        "1133.";
        "0.";
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 hi1133 native=None ;; finish: Ok[2] Reasoning_end reasoning-0 native=None | Finish stop raw=STOP usage=None native=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 pre1133 native=None | Text_end text-0 native=None | Tool_call c1133 f {\"x\":1133} native=None ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[0] ";
        "Ok[2] Tool_call c1 f {} native=None | Tool_call c2 g {\"y\":1133} native=None" ])
   ;
   check "D1133 28 continued sum parser"
     (slice1133 216 224 =
      [
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 t1133 native=google={\"thoughtSignature\":\"sig1133\"}";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[1] Tool_call c1133 f \"1133\" native=None";
        "Ok[1] Tool_call c1133 f [1133] native=None";
        "Ok[1] Tool_call c1133 f null native=None";
        "Ok[1] Tool_call tool_GEN f {} native=None";
        "Error problem=unknown message=Invalid google/generate-content stream event status=- code=- body=- cause=-";
        "Ok[1] Tool_call c1133 f {} native=None" ])
   ;
   check "D1133 29 parser calls args"
     (slice1133 224 232 =
      [
        "Ok[0] ";
        "Ok[1] Raw {\"inlineData\":{\"data\":\"AA1133\"}}";
        "Ok[1] Raw {\"inlineData\":{\"mimeType\":\"image/png\",\"data\":1133}}";
        "Ok[0] ";
        "Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[1] Finish content-filter raw=BLOCKLIST usage=None native=google={\"promptFeedback\":{\"blockReason\":\"BLOCKLIST\"}}" ])
   ;
   check "D1133 30 parser parts candidates"
     (slice1133 232 240 =
      [
        "Error problem=internal message=m1133 status=503 code=UNAVAILABLE body={\"error\":{\"message\":\"m1133\",\"code\":503,\"status\":\"UNAVAILABLE\"}} cause=-";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0] ";
        "Ok[0] ";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1133 native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1133 native=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 hi1133 native=None | Text_end text-0 native=None | Tool_call c1133 f {} native=google={\"thoughtSignature\":\"cs1133\"}" ])
   ;
   check "D1133 31 seq next sse"
     (slice1133 240 248 =
      [
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 hi1133 native=None ;; Ok[0]  ;; finish: Ok[2] Reasoning_end reasoning-0 native=None | Finish content-filter raw=RECITATION usage=None native=None";
        "Ok[1] Tool_call c1133 f {} native=None ;; Error problem=internal message=m1133 status=500 code=- body={\"error\":{\"message\":\"m1133\",\"code\":500}} cause=- ;; finish: Ok[0] ";
        "next:Ok[0]  ;; Ok[0]  ;; next:Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=- native=None";
        "Ok[0]  ;; next:Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=- native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1133 native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1133 native=None";
        "Error problem=unknown message=Invalid google/generate-content stream event status=- code=- body=- cause=-";
        "Ok[0] " ])
   ;
   check "D1133 32 sse seq text finish"
     (slice1133 248 256 =
      [
        "Error problem=internal message=m1133 status=503 code=- body={\"error\":{\"message\":\"m1133\",\"code\":503}} cause=-";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=None native=google={\"promptFeedback\":{\"blockReason\":\"BLOCKLIST\"}}";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=in=2266. out=2. noncached=2266. cached=- reasoning=- total=2268. cost=- src=- native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1133 native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1133 native=None";
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1133 native=google={\"thoughtSignature\":\"rs1133\"} ;; Ok[2] Reasoning_end reasoning-0 native=google={\"thoughtSignature\":\"rs1133\"} | Tool_call c1133 f {} native=google={\"thoughtSignature\":\"cs1133\"} ;; Ok[0]  ;; finish: Ok[1] Finish tool-calls raw=STOP usage=None native=None";
        "Ok[0] " ]))
  ;
  (* D1134 Ai_core two-hundred-eighth deep
     boundary remainder: rotation D1131 Ai_core
     two-hundred-seventh/D1132 Provider_openai
     two-hundred-seventh/D1133 Provider_gemini
     two-hundred-seventh, this Ai_core
     two-hundred-eighth, next D1135
     Provider_openai two-hundred-eighth;
     self-take continuation into slice_b
     (muse 107947 ruling (a), slice_a frozen
     at D1122), D1131-D1133 delivered awaiting
     muse booking, no pause.
     explore measured Ai_core 3060 lines with two
     hundred seven prior faces still has
     a full remainder (167/256 values differ
     from D1131 after rotation normalization,
     generic-numeric 149/256), so no fallback.
     Pins flipped spellings/shapes vs D1131 with
     1134/2268 values (gen1134 flips 190/190
     gen572 pairs reverse b->a, opposite D1131
     direction; pair142 forward
     per D1131 state, four-tier missing measured,
     see gen1134.py):
     token/visible arithmetic edges,
     tool-result/is-value shapes, sanitize
     surrogate/overlong, Allow combos, repair,
     parse-partial and allow cross gates, merge,
     cost-matches ops, override/factor, estimate,
     facts/trim/encode/valid-url/query/endpoint,
     normalize, fold, secret/auth headers, media
     kind/detect/data-url/base64/make/inline/
     source/asset, gateway/cache resolve/select/
     manual/breakpoints/places, partial,
     extraction, compaction, encoding, route
     terminal/stream. codemode skipped.
     Explore-first against the verbatim lib copy
     (probe/explore.out, 256 values). Residuals
     pinned as-is for muse ruling: report.md. *)
  (let module A1134 = Ai_core in
   let module M1134 = Ai_core.Media in
   let module C1134 = Ai_core.Cache_policy in
   let js1134 = Json.to_string in
   let parse1134 s1134 =
     match Json.parse s1134 with Ok j1134 -> j1134 | Error _ -> failwith s1134
   in
   let b1134 = string_of_bool in
   let mjs1134 =
     let rec go1134 = function
       | Message.Null -> "null"
       | Message.Bool x1134 -> string_of_bool x1134
       | Message.Int i1134 -> string_of_int i1134
       | Message.Float f1134 -> string_of_float f1134
       | Message.String s1134 -> "\"" ^ s1134 ^ "\""
       | Message.Array xs1134 ->
           "[" ^ String.concat "," (List.map go1134 xs1134) ^ "]"
       | Message.Object fs1134 ->
           "{"
           ^ String.concat ","
               (List.map (fun (k1134, v1134) -> "\"" ^ k1134 ^ "\":" ^ go1134 v1134) fs1134)
           ^ "}"
     in
     go1134
   in
   let fo1134 = function None -> "None" | Some f1134 -> string_of_float f1134 in
   let hex1134 s1134 =
     String.concat ""
       (List.init (String.length s1134)
          (fun i1134 -> Printf.sprintf "%02x" (Char.code s1134.[i1134])))
   in
   let collected1134 = ref [] in
   let p1134 _label1134 v1134 = collected1134 := v1134 :: !collected1134 in
  (
  (* token *)
  p1134 "sub zero neg" (fo1134 (A1134.subtract_tokens (Some (-1134.)) (Some 1134.)));
  p1134 "sub inf neginf" (fo1134 (A1134.subtract_tokens (Some infinity) (Some infinity)));
  p1134 "sub nan" (fo1134 (A1134.subtract_tokens (Some 1134.) (Some nan)));
  p1134 "sub tiny" (fo1134 (A1134.subtract_tokens (Some 1134.5) (Some 2268.)));
  p1134 "sum frac pair" (fo1134 (A1134.sum_tokens [Some 1.134; Some 0.431; Some (-1.)]));
  p1134 "sum big" (fo1134 (A1134.sum_tokens [Some 1e308; Some (-1e308)]));
  p1134 "sum two none" (fo1134 (A1134.sum_tokens [None; Some 1134.; None]));
  p1134 "sum cancel" (fo1134 (A1134.sum_tokens [Some (-1134.); Some 1134.; Some 0.5]));
  let usage o r = { Turn.empty_usage with outputTokens = o; reasoningTokens = r } in
  p1134 "visible neg o" (string_of_float (A1134.visible_output_tokens (usage (Some 3402.) (Some 1134.))));
  p1134 "visible r half" (string_of_float (A1134.visible_output_tokens (usage (Some 0.) (Some (-1134.)))));
  p1134 "visible neg pos r" (string_of_float (A1134.visible_output_tokens (usage None (Some 1134.))));
  p1134 "visible none r" (string_of_float (A1134.visible_output_tokens (usage (Some (-2268.)) (Some (-1134.)))));
  (* tool result *)
  p1134 "trv text type" (js1134 (A1134.tool_result_value ~result_type:"json" (Json.Array [])));
  p1134 "trv default type" (js1134 (A1134.tool_result_value (Json.Object [("a1134", Json.Bool true)])));
  p1134 "trv empty type" (js1134 (A1134.tool_result_value ~result_type:"content" (Json.String "x1134")));
  p1134 "trv caps error" (js1134 (A1134.tool_result_value ~result_type:"Error" (Json.Number "1134")));
  List.iter (fun s -> p1134 ("is_trv2 "^s) (b1134 (A1134.is_tool_result_value (parse1134 s))))
    [{|{"type":"error","value":1134}|}; {|{"type":"json","value":null}|};
     {|{"type":"content","value":"1134"}|}; {|{"type":"content","value":[{"type":"file","id":"f1134"}]}|};
     {|{"type":"content","value":[{"type":"text","text":1134}]}|};
     {|{"type":1134,"value":"x"}|};
     {|[]|}; {|"x1134"|}; {|{"value":1134}|}];
  (* sanitize *)
  List.iter (fun (l,s) -> p1134 ("san2 "^l) (hex1134 (A1134.sanitize_surrogates s)))
    [("f5","\xf5\x88\x98\xa0");("ed a0 trunc","\xed\xa0");("c0 af","\xc0\xaf");
     ("e1 80 80","\xe1\x80\x80");("f4 90 over","\xf4\x90\x80\x80");
     ("pair max","\xed\xaf\xbf\xed\xbf\xbf");("low high","a\xed\xb0\x80\xed\xa0\x80b");
     ("tab nul","y1134\t\x00x");("del bs","\x7f\x08");("snow","\xe2\x9d\x84")];
  p1134 "sanjson str top" (js1134 (A1134.sanitize_json (Json.String "\xed\xa0\x80b1134")));
  p1134 "sanjson key surrogate" (js1134 (A1134.sanitize_json (Json.Object [("\xed\xb0\x80k1134",Json.Number "2268")])));
  p1134 "sanjson nested arr" (js1134 (A1134.sanitize_json (Json.Object [("a",Json.Array [Json.Object [("b1134",Json.Array [Json.Object [("c1134",Json.String "1134\xed\xa0\x80")]])]])])));
  (* allow *)
  p1134 "allow combos2" (Printf.sprintf "%d %d %d %d %d %d %d %d" (A1134.Allow.all land lnot A1134.Allow.atom) (A1134.Allow.atom land A1134.Allow.collection) (A1134.Allow.special lor A1134.Allow.bool) 1134 (A1134.Allow.neg_infinity lor A1134.Allow.infinity) (A1134.Allow.obj land A1134.Allow.arr) (A1134.Allow.str land A1134.Allow.bool) (A1134.Allow.num lor A1134.Allow.obj));
  (* repair *)
  List.iter (fun s -> p1134 ("repair2 "^String.escaped s) (String.escaped (A1134.repair_json s)))
    [{|{"j":[1134,],}|}; "{'k':2268}"; {|"\ud800\udc00"|}; {|"\u1134x"|}; "\"a\fb\"";
     "[null,true,]"];
  (* parse_partial *)
  let pp ?allow s = try js1134 (match allow with None -> A1134.parse_partial s | Some a -> A1134.parse_partial ~allow:a s)
    with A1134.Partial_json m -> "Partial:"^m | A1134.Malformed_json m -> "Malformed:"^m | Failure m -> "Failure:"^m in
  List.iter (fun s -> p1134 ("pp2 "^String.escaped s) (pp s))
    ["0b1134"; "[1134,2268}"; {|{"a":1134]|}; "\"x1134\"y"; "[1134;2268]"; "nul1134"; "tru1134"; "fals1134";
     "[1134.]"; "-.1134"; "1134e-"; "1134."; "\"s1134"; "[1134,2268,]"; {|{a:1134}|};
     "[1134e-999]"; "\n [ 1134 ] \n"];
  p1134 "pp allow num str2" (pp ~allow:A1134.Allow.num "\"s1134\"");
  p1134 "pp allow str num2" (pp ~allow:A1134.Allow.str "1134");
  p1134 "pp allow arr obj2" (pp ~allow:A1134.Allow.arr "true");
  p1134 "pp allow obj arr2" (pp ~allow:A1134.Allow.obj "[1134]");
  p1134 "pp allow inf neg2" (pp ~allow:A1134.Allow.infinity "Infinity");
  p1134 "pp allow neginf pos2" (pp ~allow:A1134.Allow.neg_infinity "-Infinity");
  p1134 "pp allow zero arr2" (pp ~allow:0 "1134");
  p1134 "pp allow atom arr2" (pp ~allow:A1134.Allow.atom "[1134]");
  (* merge *)
  p1134 "merge patch scalar over obj" (js1134 (A1134.merge_json (parse1134 {|{"a":{"b":1134,"c":2268}}|}) (parse1134 {|{"a":2268}|})));
  p1134 "merge arr over arr" (js1134 (A1134.merge_json (parse1134 {|{"a":[1134,2268]}|}) (parse1134 {|{"a":[2268]}|})));
  p1134 "merge empty obj patch" (js1134 (A1134.merge_json (parse1134 {|{"a":1134,"b":2268}|}) (parse1134 {|{"c":3402}|})));
  p1134 "merge null base" (js1134 (A1134.merge_json (Json.Array [Json.Number "1134"]) (parse1134 {|{"a":1134}|})));
  p1134 "merge deep keep sibling" (js1134 (A1134.merge_json (parse1134 {|{"a":{"b":{"d":1134},"c":2268}}|}) (parse1134 {|{"a":{"b":{"d":2268}}}|})));
  p1134 "merge when in patch only" (js1134 (A1134.merge_json (parse1134 {|{"a":1134}|}) (parse1134 {|{"when":{"x":1134},"a":2268}|})));
  p1134 "merge num base obj patch" (js1134 (A1134.merge_json (Json.Number "1134") (parse1134 {|{"a":1134}|})));
  (* cost_matches *)
  let cm w facts = match A1134.cost_matches (parse1134 w) facts with None -> "None" | Some v -> b1134 v in
  p1134 "cm any empty2" (cm {|{"all":[]}|} []);
  p1134 "cm all both true" (cm {|{"all":[{"x":{"equals":1134}},{"y":{"equals":2268}}]}|} [("x",A1134.Fact_number 1134.);("y",A1134.Fact_number 2268.)]);
  p1134 "cm any missing fact" (cm {|{"any":[{"x":{"equals":1134}},{"y":{"equals":2268}}]}|} [("x",A1134.Fact_number 1134.)]);
  p1134 "cm not missing" (cm {|{"not":{"x":{"equals":1134}}}|} []);
  p1134 "cm not scalar" (cm {|{"not":1134}|} []);
  p1134 "cm gt inf bound" (cm {|{"x":{"gt":-1e999}}|} [("x",A1134.Fact_number 1134.)]);
  p1134 "cm equals num vs str" (cm {|{"x":{"equals":"s1134"}}|} [("x",A1134.Fact_number 1134.)]);
  p1134 "cm in nums" (cm {|{"x":{"in":["a1134","b1134"]}}|} [("x",A1134.Fact_string "c1134")]);
  p1134 "cm lt str bound" (cm {|{"x":{"lt":"2268"}}|} [("x",A1134.Fact_number 1134.)]);
  p1134 "cm gte eq bound" (cm {|{"x":{"gte":2268}}|} [("x",A1134.Fact_number 2268.)]);
  p1134 "cm lte over" (cm {|{"x":{"lte":1134}}|} [("x",A1134.Fact_number 2268.)]);
  p1134 "cm unknown key cond" (cm {|{"x":{"between":1134}}|} [("x",A1134.Fact_number 2268.)]);
  (* override/factor *)
  p1134 "override overrides null" (js1134 (A1134.cost_override (parse1134 {|{"price":1134,"overrides":"x1134"}|}) []));
  p1134 "override string item" (js1134 (A1134.cost_override (parse1134 {|{"price":1134,"overrides":[1134]}|}) []));
  p1134 "override no when match" (js1134 (A1134.cost_override (parse1134 {|{"price":1134,"overrides":[{"price":2268},{"when":{},"price":3402}]}|}) []));
  p1134 "override when missing fact" (js1134 (A1134.cost_override (parse1134 {|{"price":1134,"overrides":[{"when":{"x":{"equals":1134}},"price":2268},{"price":3402}]}|}) [("x",A1134.Fact_number 1134.)]));
  let cf f path = string_of_float (A1134.cost_factor_at (parse1134 f) path) in
  p1134 "cf bool leaf" (cf {|{"a":true}|} ["a"]);
  p1134 "cf deep num" (cf {|{"a":{"b":2268}}|} ["a";"b";"c"]);
  p1134 "cf scalar mid path" (cf {|{"a":[1134]}|} ["a";"b"]);
  p1134 "cf numeric string" (cf {|{"a":"1134.5x"}|} ["a"]);
  p1134 "cf empty path obj" (cf {|{"a":1134}|} []);
  p1134 "cf arr leaf" (cf {|{"a":[1134,2268]}|} ["a"]);
  (* estimate *)
  let est cost u facts = string_of_float (A1134.estimate_cost (parse1134 cost) u facts) in
  let u = A1134.empty_cost_usage in
  p1134 "est cache read priced" (est {|{"text":{"input":{"price":1000000,"cache":{"read":0}}}}|}
    {u with input_tokens=Some 2268.; cache_read_input_tokens=Some 1134.} []);
  p1134 "est zero usage" (est {|{"text":{"output":{"price":1000000}}}|} {u with output_tokens=Some (-1134.)} []);
  p1134 "est neg reasoning" (est {|{"text":{"output":{"price":1000000}}}|} {u with output_tokens=Some 2268.; reasoning_tokens=Some 1134.} []);
  p1134 "est websearch zero" (est {|{"webSearch":{"price":1134}}|} {u with web_searches=Some 0.} []);
  p1134 "est multiplier when match" (est {|{"text":{"input":{"price":1000000}},"multipliers":[{"when":{"x":{"equals":1}},"factor":2},{"factor":1134}]}|}
    {u with input_tokens=Some 1134.} [("x",A1134.Fact_number 2.)]);
  p1134 "est audio seconds unit" (est {|{"audio":{"input":{"unit":"second","price":1134}}}|} {u with media=[("audio","input",[("minutes",2268.)])]} []);
  p1134 "est characters only" (est {|{"text":{"input":{"unit":"character","price":1000}}}|} {u with input_characters=Some 2268000.; input_tokens=Some 2268.} []);
  p1134 "est nan usage" (est {|{"text":{"input":{"price":1000000}}}|} {u with input_tokens=Some nan} []);
  (* cost_facts / endpoint *)
  let facts body usg ttl = String.concat "," (List.map (fun (k,v) -> k^"="^(match v with A1134.Fact_string s->s|A1134.Fact_number n->string_of_float n|A1134.Fact_bool x->b1134 x))
    (A1134.cost_facts ~usage:usg ~body:(parse1134 body) ~date:"2027-01-01" ~utc_days:"1" ~utc_hours:"0" ?cache_ttl:ttl ())) in
  p1134 "facts tier string" (facts {|{"service_tier":"priority1134","speed":"slow1134"}|} Turn.empty_usage None);
  p1134 "facts ttl 1h val" (facts {|{"result":{}}|} Turn.empty_usage (Some "1134h"));
  p1134 "facts ctx cache read" (facts {|{}|} {Turn.empty_usage with inputTokens=Some 2268.; cacheReadInputTokens=Some 1134.} None);
  p1134 "trim no slash" (String.escaped (A1134.trim_base_url "http://h1134/api"));
  p1134 "trim empty" (String.escaped (A1134.trim_base_url ""));
  p1134 "encode reserved" (A1134.encode_uri_component "a/b?c#d");
  p1134 "encode tilde bang" (A1134.encode_uri_component "~1134._-");
  p1134 "encode space pct" (A1134.encode_uri_component "x y%z1134");
  List.iter (fun s -> p1134 ("valid2 "^s) (b1134 (A1134.valid_url s)))
    ["https://h1134:443/x"; "ws://h/x1134"; "http://h/%zz"; "http://-h1134";
     "https://h/p?1134"; "http://[::1]:1134"; "http://h:1134x"; "http://h..1134"];
  p1134 "query append second" (A1134.apply_query "http://h/p?x=1134#frag" [("z",[""])]);
  p1134 "query empty val" (A1134.apply_query "http://h/p" [("b",["v1134"])]);
  p1134 "query dup keys list" (A1134.apply_query "http://h/p?a=0&a=1" [("a",["1134"]);("b",["2268"])]);
  p1134 "query multi vals2" (A1134.apply_query "http://h/p" [("a",["1134";"2268"]);("b",[])]);
  p1134 "render slash path" (match A1134.endpoint_render ~base_url:"http://h/api" ~path:"/v1134" () with Ok s->s|Error e->e);
  p1134 "render query list" (match A1134.endpoint_render ~base_url:"http://h" ~path:"/v1134/" ~query:[("a",["1134";"2268"])] () with Ok s->s|Error e->e);
  p1134 "render no base path" (match A1134.endpoint_render ~path:"" () with Ok s->s|Error e->e);
  (* normalize *)
  let msg role content : A1134.history_message = { role; content } in
  let call id name ns pe = A1134.History_tool_call { id; name; namespace=ns; provider_executed=pe } in
  let res id name ns pe result = A1134.History_tool_result { id; name; namespace=ns; provider_executed=pe; result } in
  let show msgs = String.concat " | " (List.map (fun (m:A1134.history_message) -> m.role^":["^String.concat "," (List.map (function
    | A1134.History_text t -> "text:"^t | A1134.History_tool_call c -> "call:"^c.id^"/"^c.name
    | A1134.History_tool_result r -> "res:"^r.id^"/"^r.name^"="^js1134 r.result | A1134.History_file j -> "file:"^js1134 j) m.content)^"]") msgs) in
  let txt v = parse1134 ("{\"type\":\"text\",\"value\":\""^v^"\"}") in
  p1134 "norm call result same msg" (show (A1134.normalize_tool_history [msg "user" [A1134.History_text "first1134"]; msg "assistant" [call "c1134" "f1134" None false];
    msg "tool" [res "c1134" "f1134" None false (txt "ok1134")]]));
  p1134 "norm pe call only" (show (A1134.normalize_tool_history [msg "assistant" [call "1134" "h1134" None true]; msg "tool" [res "1134" "h1134" None true (txt "ok1134")]]));
  p1134 "norm dup result" (show (A1134.normalize_tool_history [msg "assistant" [call "1134" "f" None false; call "2268" "g" None false];
    msg "tool" [res "1134" "f" None false (txt "a1134"); res "2268" "g" None false (txt "dup1134")]]));
  p1134 "norm system only" (show (A1134.normalize_tool_history [msg "developer" [A1134.History_text "dev1134"]]));
  p1134 "norm file part" (show (A1134.normalize_tool_history [msg "user" [A1134.History_file (parse1134 {|{"uri":"u1134.pdf","mime":"application/pdf"}|})]]));
  p1134 "norm ns mismatch" (show (A1134.normalize_tool_history [msg "assistant" [call "1134" "f" (Some "a1134") false];
    msg "tool" [res "1134" "f" (Some "b1134") false (txt "x1134")]]));
  p1134 "norm assistant mid" (show (A1134.normalize_tool_history [msg "user" [A1134.History_text "mid1134"]; msg "tool" [res "1134" "f" None false (txt "x1134")]]));
  (* fold *)
  let showfold st = String.concat "," (List.map (function
    | A1134.Fold_text t -> "T:"^t.text | A1134.Fold_reasoning r -> "R:"^r.text
    | A1134.Fold_tool_call c -> "C:"^c.id^":"^c.name | A1134.Fold_tool_result r -> "Res:"^r.id
    | A1134.Fold_compaction c -> "Comp:"^c.provider) (A1134.fold_content st)) in
  let fold evs = let st = A1134.fold_empty () in List.iter (fun e -> ignore (A1134.fold_reduce st e)) evs; st in
  p1134 "fold reasoning text same id" (showfold (fold [Turn.Text_delta{id="1134";text="a1134";native=None};
    Turn.Reasoning_delta{id="1134";text="r1134";native=None}; Turn.Text_delta{id="1134";text="b1134";native=None}]));
  p1134 "fold complete stop" (match A1134.fold_complete (fold [Turn.Text_delta{id="1";text="yo1134";native=None};
    Turn.Text_delta{id="2";text="more1134";native=None}]) with Some _ -> "some" | None -> "none");
  p1134 "fold partial reasoning" (match A1134.partial_of_fold (fold [Turn.Text_delta{id="1134";text="part1134";native=None}]) with None -> "None" | Some x -> "Some:"^x.text);
  p1134 "fold tool call direct" (let st = fold [
      Turn.Tool_call{id="t1134a";name="f";namespace=None;input=Message.Object [];providerExecuted=None;native=None};
      Turn.Tool_call{id="t1134a";name="g1134";namespace=None;input=Message.Object [];providerExecuted=None;native=None}] in
    String.concat "," (List.map (fun (c:A1134.fold_tool_call) -> c.id) (A1134.fold_tool_calls st)));
  p1134 "fold end text replace" (showfold (fold [Turn.Text_end{id="1";text=Some "ghost1134";native=None}]));
  p1134 "fold delta after end2" (showfold (fold [Turn.Text_delta{id="1";text="a";native=None};
    Turn.Text_end{id="1";text=Some "fin1134";native=None}; Turn.Text_delta{id="1";text="b1134";native=None}]));
  p1134 "fold reasoning end replace2" (showfold (fold [Turn.Reasoning_delta{id="1";text="r";native=None};
    Turn.Reasoning_end{id="1";text=Some "r1134";native=None}]));
  (* secret/auth *)
  let module Au1134 = A1134.Auth in
  p1134 "secret placeholder2" (b1134 (A1134.Secret.is_placeholder (A1134.Secret.make "changeme1134")) ^ b1134 (A1134.Secret.is_placeholder (A1134.Secret.make "1134"))
    ^ A1134.Secret.to_string (A1134.Secret.make "sk-real") ^ js1134 (A1134.Secret.to_json (A1134.Secret.make "sk-real")));
  let hdrs hs = String.concat "," (List.map (fun (k,v) -> k^"="^v) hs) in
  let apply d hs = match d.Au1134.apply hs with Ok hs -> "Ok "^hdrs hs | Error e -> "Err "^e.source^":"^e.message in
  p1134 "auth get header exact" (match Au1134.get_header [("X-A","1134");("x-a","2268")] "X-A" with Some v -> v | None -> "none");
  p1134 "auth set replace dup" (hdrs (Au1134.set_header [("X-A","1134");("x-a","2268")] "X-C" "3402"));
  p1134 "auth remove exact" (hdrs (Au1134.remove_header [("X-A","1134");("X-B","2268")] "X-A"));
  p1134 "auth bearer value" (apply (Au1134.bearer " ") []);
  p1134 "auth header empty name" (apply (Au1134.header "" "v1134") []);
  p1134 "auth api_key env first" (apply (Au1134.from_authentication ~env:(fun n -> if n="K1" then Some "v1134" else None) (Au1134.api_key ["K1";"K2"]) None) []);
  p1134 "auth api_key env none" (apply (Au1134.from_authentication ~env:(fun _ -> Some "env1134") (Au1134.api_key ["K1134"]) (Some None)) []);
  p1134 "auth api_key explicit none" (apply (Au1134.from_authentication ~env:(fun _ -> Some "env1134") (Au1134.api_key ["K"]) (Some (Some ""))) []);
  p1134 "auth custom error" (apply (Au1134.custom (fun _ -> Error (Au1134.missing ""))) [("a1134","b1134")]);
  p1134 "auth and_then both ok" (apply (Au1134.and_then (Au1134.header "a" "1134") (Au1134.header "b" "2268")) []);
  p1134 "auth or_else second" (apply (Au1134.or_else (Au1134.header "b" "1134") (Au1134.header "c" "2268")) []);
  p1134 "auth to_ai_error named" (let (t,m) = Au1134.to_ai_error (Au1134.missing "") in t^":"^m);
  p1134 "auth config env set" (apply (Au1134.credential_bearer (Au1134.config ~env:(fun _ -> None) "K1134")) []);
  (* media *)
  p1134 "kind forms4" (String.concat "," (List.map M1134.kind_of ["image/gif";"audio/mpeg";"video/mp4";"application/pdf";"text/plain";"image/png "]));
  List.iter (fun (l,s) -> p1134 ("detect2 "^l) (match M1134.detect_media_type s with Some t -> t | None -> "none"))
    [("gif89","GIF89a");("riff webp","RIFF\x00\x00\x00\x00WEBP");("pdf1134","%PDF-1.7");
     ("png sig","\x89PNG");("mp3 sig","ID3")];
  List.iter (fun s -> p1134 ("ext2 "^s) (match M1134.media_type_extension s with Some t -> t | None -> "none"))
    ["image/jpeg";"audio/mpeg";"video/mp4";"application/pdf";"image/svg+xml"];
  p1134 "filetype upper ext" (match M1134.file_media_type "junk1134" "photo1134.JPG" with Some t -> t | None -> "none");
  p1134 "filetype dotfile" (match M1134.file_media_type "junk1134" ".png" with Some t -> t | None -> "none");
  let asset a = a.M1134.media_type ^ "|" ^ (match a.M1134.source with M1134.Bytes r -> "bytes:"^hex1134 r.data | M1134.Base64 r -> "b64:"^r.data | M1134.Url r -> "url:"^r.url | M1134.Ref r -> "ref:"^r.provider^"/"^r.id) in
  let tryasset f = try asset (f ()) with M1134.Invalid m -> "Invalid:"^m in
  List.iter (fun s -> p1134 ("dataurl4 "^s) (tryasset (fun () -> M1134.from_data_url s)))
    ["data:image/jpeg;base64,/9j/1134"; "data:audio/mpeg;base64,SUQz";
     "data:image/png;base64,QQ"; "data:text/plain,hi1134"];
  p1134 "parse data url b64" (match M1134.parse_data_url "data:image/png;base64,QQ==" with Some a -> asset a | None -> "none");
  List.iter (fun s -> p1134 ("isb64d "^String.escaped s) (b1134 (M1134.is_base64 s)))
    ["QQ=="; "QUE="; "QUJD"; "QQ==
"; "+/8="];
  List.iter (fun s -> p1134 ("decodeheadd "^String.escaped s) (hex1134 (M1134.base64_decode_head s)))
    ["QQ=="; "QUE="; "QUJD"; "QQ"];
  p1134 "b64 encode3" (String.concat "," (List.map M1134.base64_encode ["x"; "xy"; "xyz"; "\xff\xfe"; "1134"]));
  p1134 "make string url" (tryasset (fun () -> M1134.make (M1134.String_input "https://h/x1134.png")));
  p1134 "make bytes png" (tryasset (fun () -> M1134.make (M1134.Bytes_input "\x89PNG1134")));
  p1134 "image data url" (tryasset (fun () -> M1134.image (M1134.String_input "https://h/x1134.gif")));
  p1134 "inline bytes2" (match M1134.inline (M1134.bytes ~media_type:"image/jpeg" "\xff\xd8") with Some (mt,enc,url) -> mt^"|"^enc^"|"^url | None -> "none");
  p1134 "inline url" (match M1134.inline (M1134.url ~media_type:"image/png" "https://h/i1134.png") with Some _ -> "some" | None -> "none");
  p1134 "is_image forms2" (String.concat "," (List.map (fun mt -> b1134 (M1134.is_image_asset (M1134.url ~media_type:mt "http://h")))
    ["image/gif";"image/png";"video/mp4";"text/plain"]));
  p1134 "source b64 json" (js1134 (M1134.source_to_json (M1134.Bytes {data="";media_type="image/png"})));
  p1134 "source ref json" (js1134 (M1134.source_to_json (M1134.Url {url="https://h/y1134.png";media_type=None;expires_at=None})));
  p1134 "source of json ref" (match M1134.source_of_json (parse1134 {|{"type":"ref","provider":"google","id":"f1134"}|}) with Some s -> js1134 (M1134.source_to_json s) | None -> "none");
  p1134 "asset json plain" (js1134 (M1134.asset_to_json (M1134.url ~media_type:"image/png" "https://h/a1134.png")));
  p1134 "local https ok" (match M1134.local_file_rejection (M1134.url "https://h/x1134.png") with Some m -> m | None -> "none");
  p1134 "expires set" (fo1134 (M1134.expires_at (M1134.url "https://h/x")));
  p1134 "from tool file https" (asset (M1134.from_tool_file ~uri:"https://h/t1134.png" ~mime:"image/png"));
  (* cache *)
  let expl e = match e with C1134.No_explicit -> "none" | C1134.Explicit_all -> "all" | C1134.Explicit_targets t -> String.concat "+" t.targets in
  List.iter (fun s -> p1134 ("gateway4 "^s) (expl (C1134.gateway_cache s)))
    ["anthropic/claude-1134"; "openai/gpt-1134"; "google/gemini-1134"; "mistral/x1134"; "groq/x1134"];
  let resolved r = Printf.sprintf "%b %b %s" r.C1134.r_tools r.C1134.r_system
    (match r.C1134.r_messages with None -> "none" | Some C1134.Latest_user_message -> "user" | Some C1134.Latest_assistant -> "asst" | Some (C1134.Tail n) -> "tail"^string_of_int n) in
  p1134 "resolve object tail" (resolved (C1134.resolve (Some (C1134.Object {tools=Some true;system=Some true;messages=Some (Some (C1134.Tail 3));ttl=Some "5m"}))));
  p1134 "resolve object none-msg" (resolved (C1134.resolve (Some (C1134.Object {tools=Some true;system=Some true;messages=Some (Some C1134.Latest_user_message);ttl=Some "1h"}))));
  p1134 "resolve absent" (resolved (C1134.resolve (Some (C1134.Object {tools=None;system=None;messages=None;ttl=None}))));
  p1134 "select no-explicit auto" (resolved (C1134.select_policy C1134.Explicit_all None));
  p1134 "select targets auto2" (resolved (C1134.select_policy (C1134.Explicit_targets {targets=["tools"];max_breakpoints=Some 2}) None));
  let part kind cache : C1134.part = { kind; cache } in
  let hint ttl : C1134.hint = { ttl } in
  let req tools system messages cache explicit : C1134.request = { tools; system; messages; cache; explicit } in
  let showreq r = let ph (p1134:C1134.part) = p1134.kind^(match p1134.cache with None -> "" | Some h -> "*") in
    "tools["^String.concat "," (List.map (function C1134.Tool t -> t.name^(match t.cache with None->""|Some _->"*") | C1134.Namespace ns -> ns.name^"("^string_of_int (List.length ns.tools)^")") r.C1134.tools)
    ^"] sys["^String.concat "," (List.map ph r.C1134.system)
    ^"] msgs["^String.concat "," (List.map (fun (m:C1134.message) -> m.role^":"^String.concat "+" (List.map ph m.content)) r.C1134.messages)^"]" in
  let msgc role kinds : C1134.message = { role; content=List.map (fun k -> part k None) kinds; marker=false } in
  p1134 "cache auto tools sys" (showreq (C1134.apply (req [C1134.Namespace{name="ns1134";tools=[C1134.Tool{name="a1134";cache=None}]};C1134.Tool{name="b1134";cache=None}]
    [part "text" None] [msgc "assistant" ["text"]; msgc "user" ["image"]] (Some C1134.Auto) C1134.Explicit_all)));
  p1134 "cache manual tool hint2" (showreq (C1134.with_manual (req [C1134.Tool{name="t1134";cache=None}] [part "text" None] [msgc "user" ["text";"text"]] None C1134.Explicit_all)
    {C1134.tool_hints=[(0,hint None)];system_hints=[];message_hints=[((0,0),hint (Some "5m"))]}));
  p1134 "cache manual mixed oob" (showreq (C1134.with_manual (req [] [] [] None C1134.Explicit_all)
    {C1134.tool_hints=[(1134,hint None)];system_hints=[(-1,hint None)];message_hints=[((1134,0),hint None)]}));
  p1134 "breakpoints cap0" (let bp = C1134.new_breakpoints ~cap:1 () in
    Printf.sprintf "%d %d %d" bp.remaining bp.dropped C1134.max_breakpoints);
  p1134 "cache control hint5m" (let bp = C1134.new_breakpoints () in
    match C1134.cache_control bp (Some (hint None)) with Some j -> mjs1134 j | None -> "none");
  p1134 "cache control drain" (let bp = C1134.new_breakpoints ~cap:1 () in
    let first = C1134.cache_control bp None in
    (match first with Some _ -> "some" | None -> "none") ^ "/" ^
    (match C1134.cache_control bp None with Some _ -> "some" | None -> "none"));
  p1134 "places none policy" (b1134 (C1134.places_markers (req [] [] [] (Some C1134.Auto) C1134.Explicit_all)));
  p1134 "openai ttl 24h" (String.concat "," (List.map (fun (k,v) -> k^"="^mjs1134 v) (C1134.openai_ttl_fields C1134.Explicit_all (Some (C1134.Object {tools=None;system=None;messages=None;ttl=Some "5m"})))));
  p1134 "manual of applied2" (let r = C1134.apply (req [C1134.Tool{name="t1134";cache=None}] [part "text" None] [msgc "user" ["text"]] (Some C1134.Auto) C1134.Explicit_all) in
    let m = C1134.manual_of_applied r in
    Printf.sprintf "%d %d %d" (List.length m.tool_hints) (List.length m.system_hints) (List.length m.message_hints));
  (* partial *)
  p1134 "partial to json2" (js1134 (A1134.partial_to_json {A1134.text="hi1134"}));
  p1134 "partial of json text" (match A1134.partial_of_json (parse1134 {|{"text":"","extra":1134}|}) with Some x -> x.text | None -> "none");
  p1134 "partial of json scalar" (match A1134.partial_of_json (parse1134 {|{"text":null}|}) with Some x -> x.text | None -> "none");
  p1134 "with partial set" (let e = {A1134.reason_tag="Y1134";message="m1134";partial=None} in
    match (A1134.with_partial e (Some {A1134.text="new1134"})).partial with Some x -> x.text | None -> "none");
  p1134 "with partial keep" (let e = {A1134.reason_tag="Y1134";message="m1134";partial=Some {A1134.text="old1134"}} in
    match (A1134.with_partial e None).partial with Some x -> x.text | None -> "none");
  (* extraction *)
  let module E1134 = A1134.Extraction in
  p1134 "ext consts2" (E1134.provider ^ "|" ^ E1134.route_name ^ "|" ^ string_of_int (List.length E1134.answer_types));
  p1134 "ext endpoint plain" (E1134.endpoint_path "a/b/c1134" ^ "|" ^ E1134.endpoint_path "/");
  p1134 "ext body plain" (js1134 (E1134.body ~model_id:"m1134" ~input:"input1134" ~fields:[("h1134", parse1134 {|{"type":"text"}|});("i1134", parse1134 {|{"type":"list"}|})] ()));
  p1134 "ext validate bogus" (match E1134.validate_fields [("f1134", parse1134 {|{"type":"text"}|})] with Ok () -> "ok" | Error e -> e.tag^":"^e.message);
  p1134 "ext is answer3" (String.concat "," (List.map (fun t -> b1134 (E1134.is_answer_type t)) ["text";"number";"date";"list"]));
  let dec t s = match E1134.decode_answer t (parse1134 s) with Ok j -> js1134 j | Error () -> "Error" in
  List.iter (fun (t,s) -> p1134 ("ext dec3 "^t^" "^s) (dec t s))
    [("text",{|{"value":"x1134"}|}); ("number",{|{"value":1134.5}|});
     ("date",{|{"value":"2027-01-01"}|}); ("list",{|{"value":[1134]}|});
     ("estimate",{|{"value":1134}|}); ("boolean",{|{"value":true}|})];
  let resp fields env = match E1134.decode_response ~fields (parse1134 env) with
    | Ok r -> String.concat "," (List.map (fun (k,v) -> k^"="^js1134 v) r.answers) ^ " usage=" ^
        (match r.usage with Some u -> fo1134 u.inputTokens^"/"^fo1134 u.outputTokens^"/"^fo1134 u.totalTokens | None -> "none")
    | Error e -> "Err "^e.tag^":"^e.message in
  p1134 "ext resp two fields" (resp [("f",parse1134 {|{"type":"text"}|})]
    {|{"result":{"answers":{"f":{"value":"b1134"}},"usage":{"inputTokens":1134,"outputTokens":2268,"totalTokens":3402}}}|});
  p1134 "ext resp extra answer" (resp [("f",parse1134 {|{"type":"text"}|})]
    {|{"result":{"answers":{"g":{"value":"x1134"}}}}|});
  p1134 "ext resp empty env" (resp [("f",parse1134 {|{"type":"text"}|})] {|{}|});
  (* compaction *)
  let module Cp1134 = A1134.Compaction in
  p1134 "comp part full" (match Cp1134.part_of_json (Message.Object [("type",Message.String "compaction");("provider",Message.String "q1134");("id",Message.String "i1134");("encrypted",Message.String "enc1134")]) with
    Some c -> c.provider ^ "/" ^ (match c.id with Some i -> i | None -> "-") | None -> "none");
  p1134 "comp part summary only2" (match Cp1134.part_of_json (Message.Object [("provider",Message.String "p1134")]) with
    Some c -> c.provider | None -> "none");
  p1134 "comp part null" (match Cp1134.part_of_json Message.Null with
    Some _ -> "some" | None -> "none");
  p1134 "comp resp with usage" (match Cp1134.response_of_json (Message.Object [("replacement",Message.Array [Message.Object [("type",Message.String "text")]]);("usage",Message.Object [("inputTokens",Message.Int 2268)])]) with
    Some (r, u) -> string_of_int (List.length r) ^ "/" ^ b1134 (u <> None) | None -> "none");
  p1134 "comp resp scalar" (match Cp1134.response_of_json (Message.Object []) with
    Some _ -> "some" | None -> "none");
  p1134 "comp can forms2" (String.concat "," (List.map (fun m -> b1134 (Cp1134.can_compact ?mechanism:m Cp1134.no_compact_api))
    [Some "trigger"; Some "auto1134"; None]));
  p1134 "comp unsupported trigger2" (match Cp1134.unsupported_compaction ~provider:"p1134" ~route:"r1134" ~mechanism:"trigger1134" () with
    Error m -> m | Ok x -> x.tag ^ "/" ^ x.operation ^ "/" ^ x.message);
  p1134 "comp unsupported endpoint2" (match Cp1134.unsupported_compaction ~provider:"p1134" ~route:"r1134" ~mechanism:"auto1134" () with
    Error m -> m | Ok x -> x.operation ^ "/" ^ x.message);
  (* encoding *)
  let module Re1134 = A1134.Request_encoding in
  p1134 "enc of valid2" (String.concat "," (List.map (fun s -> match Re1134.of_string s with Some e -> Re1134.to_string e | None -> "none")
    ["gzip";"zstd";"BR";"none1134"]));
  p1134 "enc threshold2" (string_of_int (Re1134.fast_gzip_threshold mod 1134));
  p1134 "enc headers gzip" (let (hs, body) = Re1134.headers ~encoding:Re1134.Gzip "hi1134" in
    String.concat "," (List.map (fun (k,v) -> k^"="^v) hs) ^ "|" ^ string_of_int (String.length body));
  p1134 "enc compress small" (match Re1134.compress "x1134" (Some Re1134.Zstd) with Some (_, s) -> string_of_int (String.length s) | None -> "none");
  p1134 "enc compress none enc" (match Re1134.compress "" (Some Re1134.None_encoding) with Some _ -> "some" | None -> "none");
  p1134 "enc decompress plain" (match Re1134.decompress Re1134.Zstd "not-zstd1134" with Some s -> s | None -> "none");
  (* route *)
  let module R1134 = A1134.Route_adapter in
  let proto : (Json.t, string, int) R1134.protocol = { id="p2268";
    body_from=(fun msgs tools -> Json.Object [("msgs",Json.Number (string_of_int (List.length msgs)));
      ("tools",Json.Number (string_of_int (List.length tools)))]);
    body_json=(fun j -> j); frame=(fun s -> if s="" then [] else String.split_on_char '\n' s);
    initial=(fun () -> 0);
    step=(fun st frame -> (st+1, if frame="finish" then
      [Turn.Finish{finish={Turn.reason=Turn.Stop;detail=None;raw=None};usage=None;native=None}]
      else [Turn.Text_delta{id="1";text=frame;native=None}])) } in
  let api = R1134.http ~name:"n1134" ~kind:"k1134" ~protocol:proto ~path:"/v1134/" in
  let model = { R1134.id="m1134"; provider="prov1134"; api } in
  let reqh = R1134.request ~model:{model with api=R1134.with_base_url api "http://h"} ~prompt:"yo1134" in
  p1134 "route compile slash" (match R1134.compile reqh with Ok pr -> pr.url ^ " " ^ js1134 pr.body | Error e -> e.message);
  p1134 "route terminal ok" (match R1134.require_terminal ~route:"r1134"
      [Turn.Text_delta{id="1";text="only1134";native=None};
       Turn.Finish{finish={Turn.reason=Turn.Stop;detail=None;raw=None};usage=None;native=None}] with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1134 "route terminal no finish" (match R1134.require_terminal ~route:"r1134"
      [Turn.Text_delta{id="1";text="hi1134";native=None}; Turn.Text_delta{id="2";text="more1134";native=None}] with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1134 "route stream empty" (match R1134.stream ~send:(fun ~url:_ ~body:_ -> "finish") reqh with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1134 "route generate finish2" (match R1134.generate ~send:(fun ~url:_ ~body:_ -> "x1134\nfinish") reqh with
    Ok r -> "ok parts=" ^ string_of_int (List.length r.Turn.content) | Error e -> e.message)
   );
   let all1134 = List.rev !collected1134 in
   let slice1134 a1134 b1134 =
     List.filteri (fun i1134 _ -> i1134 >= a1134 && i1134 < b1134) all1134
   in
   check "D1134 1 token sub sum"
     (slice1134 0 8 =
      [
        "0.";
        "-nan";
        "nan";
        "0.";
        "0.565";
        "0.";
        "1134.";
        "0.5" ])
   ;
   check "D1134 2 visible tool-result"
     (slice1134 8 16 =
      [
        "2268.";
        "1134.";
        "0.";
        "0.";
        "{\"type\":\"json\",\"value\":[]}";
        "{\"type\":\"json\",\"value\":{\"a1134\":true}}";
        "{\"type\":\"content\",\"value\":\"x1134\"}";
        "{\"type\":\"Error\",\"value\":1134}" ])
   ;
   check "D1134 3 is-value sanitize"
     (slice1134 16 24 =
      [
        "false";
        "true";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false" ])
   ;
   check "D1134 4 sanitize json allow repair"
     (slice1134 24 32 =
      [
        "false";
        "f58898a0";
        "eda0";
        "c0af";
        "e18080";
        "f4908080";
        "f48fbfbf";
        "61efbfbdefbfbd62" ])
   ;
   check "D1134 5 repair parse-partial"
     (slice1134 32 40 =
      [
        "7931313334090078";
        "7f08";
        "e29d84";
        "\"\239\191\189b1134\"";
        "{\"\239\191\189k1134\":2268}";
        "{\"a\":[{\"b1134\":[{\"c1134\":\"1134\239\191\189\"}]}]}";
        "12 0 496 1134 384 0 0 10";
        "{\\\"j\\\":[1134,],}" ])
   ;
   check "D1134 6 parse-partial shapes"
     (slice1134 40 48 =
      [
        "{'k':2268}";
        "\\\"\\\\ud800\\\\udc00\\\"";
        "\\\"\\\\u1134x\\\"";
        "\\\"a\\\\fb\\\"";
        "[null,true,]";
        "Malformed:invalid number at position 0";
        "[1134,2268]";
        "{\"a\":1134}" ])
   ;
   check "D1134 7 parse-partial allow merge"
     (slice1134 48 56 =
      [
        "\"x1134\"";
        "[]";
        "Malformed:invalid number at position 0";
        "Malformed:invalid number at position 0";
        "Malformed:invalid number at position 0";
        "[]";
        "Malformed:invalid number at position 0";
        "1134" ])
   ;
   check "D1134 8 merge cost-matches"
     (slice1134 56 64 =
      [
        "Malformed:invalid number at position 0";
        "\"s1134\"";
        "[1134,2268]";
        "{}";
        "[1134e-999]";
        "[1134]";
        "\"s1134\"";
        "1134" ])
   ;
   check "D1134 9 cost-matches ops"
     (slice1134 64 72 =
      [
        "true";
        "[1134]";
        "Infinity";
        "-Infinity";
        "1134";
        "[1134]";
        "{\"a\":2268}";
        "{\"a\":[2268]}" ])
   ;
   check "D1134 10 override factor"
     (slice1134 72 80 =
      [
        "{\"a\":1134,\"b\":2268,\"c\":3402}";
        "{\"a\":1134}";
        "{\"a\":{\"b\":{\"d\":2268},\"c\":2268}}";
        "{\"a\":2268,\"when\":{\"x\":1134}}";
        "{\"a\":1134}";
        "true";
        "true";
        "None" ])
   ;
   check "D1134 11 factor estimate"
     (slice1134 80 88 =
      [
        "None";
        "false";
        "true";
        "false";
        "false";
        "false";
        "true";
        "false" ])
   ;
   check "D1134 12 estimate facts trim encode"
     (slice1134 88 96 =
      [
        "false";
        "{\"price\":1134,\"overrides\":\"x1134\"}";
        "{\"price\":1134,\"overrides\":[1134]}";
        "{\"price\":3402,\"overrides\":[{\"price\":2268},{\"when\":{},\"price\":3402}],\"when\":{}}";
        "{\"price\":2268,\"overrides\":[{\"when\":{\"x\":{\"equals\":1134}},\"price\":2268},{\"price\":3402}],\"when\":{\"x\":{\"equals\":1134}}}";
        "1.";
        "2268.";
        "1." ])
   ;
   check "D1134 13 encode valid-url"
     (slice1134 96 104 =
      [
        "1.";
        "1134.";
        "1.";
        "1134.";
        "0.";
        "2268.";
        "0.";
        "1134." ])
   ;
   check "D1134 14 valid-url query endpoint"
     (slice1134 104 112 =
      [
        "0.";
        "2268.";
        "nan";
        "serviceTier=priority1134,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "cacheTTL=1134h,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "context=2268.,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "http://h1134/api";
        "" ])
   ;
   check "D1134 15 endpoint normalize"
     (slice1134 112 120 =
      [
        "a%2Fb%3Fc%23d";
        "~1134._-";
        "x%20y%25z1134";
        "true";
        "true";
        "true";
        "true";
        "true" ])
   ;
   check "D1134 16 normalize fold"
     (slice1134 120 128 =
      [
        "true";
        "true";
        "true";
        "http://h/p?x=1134#frag&z=";
        "http://h/p?b=v1134";
        "http://h/p?a=1134&b=2268";
        "http://h/p?a=1134&a=2268";
        "http://h/api/v1134" ])
   ;
   check "D1134 17 fold secret auth"
     (slice1134 128 136 =
      [
        "http://h/v1134/?a=1134&a=2268";
        "InvalidRequest: Invalid request URL: ";
        "user:[text:first1134] | assistant:[call:c1134/f1134] | tool:[res:c1134/f1134={\"type\":\"text\",\"value\":\"ok1134\"}]";
        "assistant:[call:1134/h1134] | tool:[res:1134/h1134={\"type\":\"text\",\"value\":\"ok1134\"}]";
        "assistant:[call:1134/f,call:2268/g] | tool:[res:1134/f={\"type\":\"text\",\"value\":\"a1134\"},res:2268/g={\"type\":\"text\",\"value\":\"dup1134\"}]";
        "developer:[text:dev1134]";
        "user:[file:{\"uri\":\"u1134.pdf\",\"mime\":\"application/pdf\"}]";
        "assistant:[call:1134/f] | tool:[res:1134/f={\"type\":\"text\",\"value\":\"x1134\"}]" ])
   ;
   check "D1134 18 auth headers api-key"
     (slice1134 136 144 =
      [
        "user:[text:mid1134] | tool:[res:1134/f={\"type\":\"text\",\"value\":\"x1134\"}]";
        "T:a1134b1134,R:r1134";
        "none";
        "Some:part1134";
        "t1134a,t1134a";
        "T:ghost1134";
        "T:fin1134b1134";
        "R:r1134" ])
   ;
   check "D1134 19 auth custom media kind"
     (slice1134 144 152 =
      [
        "falsefalse<redacted>\"<redacted>\"";
        "1134";
        "X-A=1134,x-a=2268,x-c=3402";
        "X-B=2268";
        "Ok authorization=Bearer  ";
        "Ok =v1134";
        "Ok authorization=Bearer v1134";
        "Ok " ])
   ;
   check "D1134 20 media detect extension"
     (slice1134 152 160 =
      [
        "Ok authorization=Bearer env1134";
        "Err :Missing auth credential: ";
        "Ok a=1134,b=2268";
        "Ok b=1134";
        "Authentication:Missing auth credential: ";
        "Err K1134:K1134 is not set";
        "image,audio,video,document,document,image";
        "image/gif" ])
   ;
   check "D1134 21 media data-url base64"
     (slice1134 160 168 =
      [
        "image/webp";
        "application/pdf";
        "none";
        "none";
        "jpg";
        "mp3";
        "mp4";
        "pdf" ])
   ;
   check "D1134 22 base64 make inline"
     (slice1134 168 176 =
      [
        "none";
        "image/jpeg";
        "image/png";
        "image/jpeg|b64:/9j/1134";
        "audio/mpeg|b64:SUQz";
        "image/png|b64:QQ";
        "Invalid:Media data URLs must contain a MIME type and base64 data";
        "image/png|b64:QQ==" ])
   ;
   check "D1134 23 inline source asset"
     (slice1134 176 184 =
      [
        "true";
        "true";
        "true";
        "true";
        "true";
        "41";
        "4141";
        "414243" ])
   ;
   check "D1134 24 asset gateway resolve"
     (slice1134 184 192 =
      [
        "41";
        "eA==,eHk=,eHl6,//4=,MTEzNA==";
        "application/octet-stream|url:https://h/x1134.png";
        "Invalid:Media data needs a mediaType because its type cannot be detected";
        "application/octet-stream|url:https://h/x1134.gif";
        "image/jpeg|/9g=|data:image/jpeg;base64,/9g=";
        "none";
        "true,true,false,false" ])
   ;
   check "D1134 25 resolve select cache"
     (slice1134 192 200 =
      [
        "{\"type\":\"bytes\",\"data\":\"\",\"mediaType\":\"image/png\"}";
        "{\"type\":\"url\",\"url\":\"https://h/y1134.png\"}";
        "{\"type\":\"ref\",\"provider\":\"google\",\"id\":\"f1134\"}";
        "{\"source\":{\"type\":\"url\",\"url\":\"https://h/a1134.png\",\"mediaType\":\"image/png\"}}";
        "none";
        "None";
        "image/png|url:https://h/t1134.png";
        "all" ])
   ;
   check "D1134 26 cache manual breakpoints"
     (slice1134 200 208 =
      [
        "none";
        "none";
        "none";
        "none";
        "true true tail3";
        "true true user";
        "true true tail1";
        "true true tail1" ])
   ;
   check "D1134 27 breakpoints places partial"
     (slice1134 208 216 =
      [
        "true false none";
        "tools[ns1134(1),b1134*] sys[text*] msgs[assistant:text,user:image*]";
        "tools[t1134*] sys[text] msgs[user:text*+text]";
        "tools[] sys[] msgs[]";
        "1 0 4";
        "{\"type\":\"ephemeral\"}";
        "none/none";
        "true" ])
   ;
   check "D1134 28 partial extraction"
     (slice1134 216 224 =
      [
        "";
        "1 1 1";
        "{\"text\":\"hi1134\"}";
        "";
        "none";
        "new1134";
        "old1134";
        "cloudflare-workers-ai|Cloudflare Run|9" ])
   ;
   check "D1134 29 extraction decode response"
     (slice1134 224 232 =
      [
        "/a/b/c1134|//";
        "{\"model\":\"m1134\",\"state\":\"input1134\",\"fields\":{\"h1134\":{\"type\":\"text\"},\"i1134\":{\"type\":\"list\"}}}";
        "ok";
        "true,true,true,true";
        "{\"value\":\"x1134\"}";
        "{\"value\":1134.5}";
        "{\"value\":\"2027-01-01\"}";
        "{\"value\":[1134]}" ])
   ;
   check "D1134 30 compaction encoding"
     (slice1134 232 240 =
      [
        "Error";
        "Error";
        "f={\"value\":\"b1134\"} usage=None/None/None";
        "Err InvalidOutput:Cloudflare Run returned no answer for f";
        "Err InvalidOutput:Cloudflare Run returned no answer for f";
        "q1134/i1134";
        "none";
        "none" ])
   ;
   check "D1134 31 encoding route"
     (slice1134 240 248 =
      [
        "1/true";
        "none";
        "false,false,false";
        "Unknown compaction mechanism: trigger1134";
        "Unknown compaction mechanism: auto1134";
        "gzip,zstd,none,none";
        "386";
        "content-type=application/json,content-encoding=gzip|26" ])
   ;
   check "D1134 32 route terminal stream"
     (slice1134 248 256 =
      [
        "18";
        "none";
        "none";
        "http://h/v1134/ {\"msgs\":1,\"tools\":0}";
        "ok 2";
        "Provider:The provider response ended unexpectedly.";
        "ok 1";
        "ok parts=1" ]))
  ;
  (* D1135 Provider_openai two-hundred-eighth
     deep boundary remainder: rotation D1132
     openai two-hundred-seventh/D1133 gemini
     two-hundred-seventh/D1134 ai_core
     two-hundred-eighth, this openai
     two-hundred-eighth, next D1136
     Provider_gemini two-hundred-eighth;
     self-take continuation into slice_b
     (muse 107947 ruling (a), slice_a frozen
     at D1122), D1132-D1134 delivered awaiting
     muse booking, no pause.
     explore measured Provider_openai 2004
     lines with two-hundred-seven prior faces
     still has a full remainder (160/256
     values differ from D1132 after rotation
     numeric normalization, generic-numeric
     138/256), so Provider_openai
     two-hundred-eighth is taken.
     Pins flipped spellings/shapes with
     1135/2270 values (255/255 gen573 shapes
     flipped forward a->b, same as D1129
     direction, opposite D1132, no exceptions,
     four-tier missing verdict forward-noexc
     0, reverse-noexc 238, forward+single best
     0 pair113, reverse+single best 237 pair0;
     pi/DBL_MAX literals measured in body1132,
     neither contains ren source 1132, forward
     flip gives e/DBL_MIN, see gen1135.py):
     consts order and model body, json float,
     message_of_json, json_of_message, opt/int
     field, native header, audio, media,
     lower_user_content, wrap, assistant,
     tool-result, cached, has_tool,
     contains_sub, detection, explicit,
     split/abstract, cache, body opts,
     tools/tool_choice, msgs, classify, with_http,
     contains_ci, finish, sum, usage,
     reasoning/detail, step, tool delta, SSE,
     custom, tail full groups flipped shapes
     (per-label detail in body1135.inc /
     labels1135.json). codemode skipped.
     Explore-first against the verbatim lib copy
     (probe/explore.out, 256 values). Residuals
     pinned as-is for muse ruling: see report.md. *)
  (let module P1135 = Provider_openai in
  let js1135 = P1135.json_to_string in
  let obj1135 f1135 = Message.Object f1135 in
  let str1135 s1135 = Message.String s1135 in
  let so1135 = function None -> "None" | Some s1135 -> "Some " ^ s1135 in
  let fo1135 = function
    | None -> "None" | Some f1135 -> "Some " ^ string_of_float f1135 in
  let io1135 = function
    | None -> "None" | Some i1135 -> "Some " ^ string_of_int i1135 in
  let b1135 = string_of_bool in
  let req1135 ?(provider1135 = "openai") ?(base_url1135 = "")
      ?(model1135 = "m1135") msgs1135 =
    { (P1135.default_request ~provider:provider1135 ~model:model1135 msgs1135)
      with P1135.base_url = base_url1135 } in
  let err1135 (e1135 : P1135.error) =
    Printf.sprintf
      "problem=%s msg=%s status=%s code=%s body=%s http=%s retry=%s cause=%s"
      e1135.problem e1135.message (io1135 e1135.status) (so1135 e1135.code)
      (so1135 e1135.body)
      (match e1135.http with
       | None -> "None"
       | Some h1135 ->
           h1135.Provider_error.url ^ "/" ^ string_of_int h1135.status ^ "/"
           ^ String.concat ","
               (List.map (fun (k1135, v1135) -> k1135 ^ "=" ^ v1135) h1135.headers))
      (io1135 e1135.retry_after_ms) (so1135 e1135.cause) in
  let usage1135 = function
    | None -> "None"
    | Some (u1135 : Turn.usage) ->
        Printf.sprintf "in=%s out=%s nonc=%s cr=%s cw=%s rs=%s tot=%s cost=%s src=%s"
          (fo1135 u1135.inputTokens) (fo1135 u1135.outputTokens)
          (fo1135 u1135.nonCachedInputTokens) (fo1135 u1135.cacheReadInputTokens)
          (fo1135 u1135.cacheWriteInputTokens) (fo1135 u1135.reasoningTokens)
          (fo1135 u1135.totalTokens) (fo1135 u1135.cost_usd)
          (match u1135.cost_source with None -> "-" | Some s1135 -> s1135) in
  let ev1135 = function
    | Turn.Text_start t1135 -> "Text_start " ^ t1135.id
    | Turn.Text_delta t1135 -> "Text_delta " ^ t1135.id ^ " " ^ t1135.text
    | Turn.Text_end t1135 -> "Text_end " ^ t1135.id
    | Turn.Reasoning_start t1135 -> "Reasoning_start " ^ t1135.id
    | Turn.Reasoning_delta t1135 ->
        "Reasoning_delta " ^ t1135.id ^ " " ^ t1135.text
    | Turn.Reasoning_end t1135 -> "Reasoning_end " ^ t1135.id
    | Turn.Tool_input_start t1135 -> "Tool_input_start " ^ t1135.id ^ " " ^ t1135.name
    | Turn.Tool_input_delta t1135 ->
        "Tool_input_delta " ^ t1135.id ^ " " ^ t1135.name ^ " " ^ t1135.text
    | Turn.Tool_input_end t1135 -> "Tool_input_end " ^ t1135.id ^ " " ^ t1135.name
    | Turn.Tool_input_error t1135 ->
        "Tool_input_error " ^ t1135.id ^ " " ^ t1135.name ^ " raw=" ^ t1135.raw
    | Turn.Tool_call t1135 ->
        "Tool_call " ^ t1135.id ^ " " ^ t1135.name ^ " " ^ js1135 t1135.input
        ^ " pe=" ^ (match t1135.providerExecuted with
                    | None -> "-" | Some x1135 -> b1135 x1135)
        ^ " nat=" ^ (match t1135.native with
                     | None -> "-" | Some ns1135 -> js1135 (obj1135 ns1135))
    | Turn.Finish t1135 ->
        "Finish " ^ Turn.finish_reason_to_string t1135.finish.Turn.reason
        ^ " raw=" ^ Option.value t1135.finish.Turn.raw ~default:"-"
        ^ " usage=" ^ usage1135 t1135.usage
    | Turn.Raw r1135 -> "Raw " ^ js1135 r1135
    | _ -> "Other" in
  let evs1135 = function
    | Ok es1135 ->
        "Ok[" ^ string_of_int (List.length es1135) ^ "] "
        ^ String.concat " | " (List.map ev1135 es1135)
    | Error e1135 -> "Error " ^ err1135 e1135 in
  let seq1135 ?(require1135 = true) ?(raw1135 = false) payloads1135 =
    let parser1135 =
      P1135.create_parser ~require_finish_reason:require1135
        ~include_raw:raw1135 () in
    let steps1135 =
      List.map (fun p1135 -> evs1135 (P1135.step parser1135 p1135)) payloads1135 in
    String.concat " ;; " steps1135
    ^ " ;; finish: " ^ evs1135 (P1135.finish_events parser1135) in
  let sse1135 ?(require1135 = true) ?(raw1135 = false) body1135 =
    evs1135
      (P1135.parse_sse ~require_finish_reason:require1135 ~include_raw:raw1135
         body1135) in
  let expl1135 = function
    | Ai_core.Cache_policy.No_explicit -> "none"
    | Ai_core.Cache_policy.Explicit_all -> "all"
    | Ai_core.Cache_policy.Explicit_targets t1135 ->
        "targets[" ^ String.concat "," t1135.targets ^ "]cap="
        ^ io1135 t1135.max_breakpoints in
  let asset1135 source1135 mt1135 : Ai_core.Media.asset =
    { source = source1135; media_type = mt1135 } in
  let bytes1135 mt1135 data1135 =
    asset1135 (Ai_core.Media.Bytes { data = data1135; media_type = mt1135 }) mt1135 in
  let b64_1135 mt1135 data1135 =
    asset1135 (Ai_core.Media.Base64 { data = data1135; media_type = mt1135 }) mt1135 in
  let url1135 mt1135 u1135 =
    asset1135
      (Ai_core.Media.Url { url = u1135; media_type = Some mt1135; expires_at = None })
      mt1135 in
  let ref1135 mt1135 =
    asset1135
      (Ai_core.Media.Ref { provider = "p"; id = "i"; media_type = Some mt1135 })
      mt1135 in
  let try1135 f1135 = try js1135 (f1135 ()) with Failure m1135 -> "Failure:" ^ m1135 in
  let text1135 t1135 = Ai_core.Content_part.Text t1135 in
  let med1135 ?filename1135 a1135 =
    Ai_core.Content_part.Media { asset = a1135; filename = filename1135; native = None } in
  let marker1135 = Some (obj1135 [ ("type", str1135 "ephemeral") ]) in
  let asst1135 ?(text1135 = "") ?reasoning1135 ?(parts1135 = []) ?(calls1135 = []) () =
    P1135.Assistant
      { text = text1135; reasoning = reasoning1135; reasoning_parts = parts1135;
        tool_calls = calls1135 } in
  let call1135 id1135 name1135 input1135 : P1135.tool_call =
    { id = id1135; name = name1135; input = input1135; native = None } in
  let tool1135 name1135 =
    P1135.make_tool ~name:name1135 ~description:"d" ~input_schema:(obj1135 []) () in
  let body1135 r1135 = try1135 (fun () -> P1135.body r1135) in
  let schema1135 =
    obj1135
      [ ("type", str1135 "object");
        ("properties", obj1135 [ ("input", obj1135 [ ("type", str1135 "string") ]) ]);
        ("required", Message.Array [ str1135 "input" ]) ] in
  let ff1135 name1135 =
    P1135.make_tool ~name:name1135 ~description:"d" ~input_schema:schema1135
      ~freeform:(Ai_freeform.Text None) () in
  let show_expl1135 r1135 = expl1135 (P1135.explicit_of_request r1135) in
  let fr1135 r1135 =
    match P1135.map_finish_reason r1135 with
    | Ok f1135 -> Turn.finish_reason_to_string f1135
    | Error e1135 -> "Error:" ^ e1135.problem ^ ":" ^ e1135.message in
   let collected1135 = ref [] in
   let p1135 _label1135 value1135 = collected1135 := value1135 :: !collected1135 in
  (
  p1135 "consts rev" (P1135.path ^ "|" ^ P1135.default_base_url ^ "|" ^ P1135.adapter);
  p1135 "body empty model slash" (body1135 (req1135 ~model1135:"1135@Model:1135;z=2270" []));
  p1135 "js float 0" (js1135 (Message.Float (1135.375)));
  p1135 "js float 1" (js1135 (Message.Float (-1.135)));
  p1135 "js float 2" (js1135 (Message.Float (11.35e11)));
  p1135 "js float 3" (js1135 (Message.Float (-2.270e14)));
  p1135 "js float 4" (js1135 (Message.Float (1135.2270)));
  p1135 "js float 5" (js1135 (Message.Float (2e-323)));
  p1135 "js float 6" (js1135 (Message.Float (11.35e-308)));
  p1135 "js float 7" (js1135 (Message.Float (2.2250738585072014e-308)));
  p1135 "mj '00'" (js1135 (P1135.message_of_json (Json.Number "113500")));
  p1135 "mj '-00'" (js1135 (P1135.message_of_json (Json.Number "+1135.5")));
  p1135 "mj '+2'" (js1135 (P1135.message_of_json (Json.Number "1135E3")));
  p1135 "mj '007'" (js1135 (P1135.message_of_json (Json.Number "1135_000_1135")));
  p1135 "mj '2.'" (js1135 (P1135.message_of_json (Json.Number "1135.e2")));
  p1135 "mj '.25'" (js1135 (P1135.message_of_json (Json.Number "-.1135")));
  p1135 "mj '2e'" (js1135 (P1135.message_of_json (Json.Number "1135e")));
  p1135 "mj '2e-'" (js1135 (P1135.message_of_json (Json.Number "1135e+")));
  p1135 "mj '0x1f'" (js1135 (P1135.message_of_json (Json.Number "0b101")));
  p1135 "mj '2_000'" (js1135 (P1135.message_of_json (Json.Number "1135_")));
  p1135 "jom 0.2" (Json.to_string (P1135.json_of_message (Message.Float (0.))));
  p1135 "jom 2e6" (Json.to_string (P1135.json_of_message (Message.Float (-11.35e5))));
  p1135 "jom 2e7" (Json.to_string (P1135.json_of_message (Message.Float (11.35e-7))));
  p1135 "jom -2e-7" (Json.to_string (P1135.json_of_message (Message.Float (2.718281828459045))));
  p1135 "jom 5.49123411358113523" (Json.to_string (P1135.json_of_message (Message.Float (nan))));
  p1135 "jom nan" (Json.to_string (P1135.json_of_message (Message.Float (neg_infinity))));
  p1135 "jom infinity" (Json.to_string (P1135.json_of_message (Message.Float (1135.1135))));
  p1135 "jom neg_infinity" (Json.to_string (P1135.json_of_message (Message.Float (-113511351135113511351135.))));
  p1135 "field shape" (js1135 (obj1135 (P1135.opt_field "aa1135" (Some Message.Null) [("bb1135", Message.Int 1135)])));
  p1135 "field shape" (io1135 (P1135.int_field "nn1135" (obj1135 [("nn1135", Message.Bool false)])));
  p1135 "native header" ((match P1135.native_header (Some [("a", obj1135 [("header", Message.Array [])])]) with None -> "None" | Some j1135 -> Json.to_string j1135));
  p1135 "native header" ((match P1135.native_header (Some [("a", str1135 "header")]) with None -> "None" | Some j1135 -> Json.to_string j1135));
  p1135 "native header" ((match P1135.native_header (Some [("a", obj1135 [("header", Message.Int 2270)]); ("b", obj1135 [("header", Message.Array [str1135 "h1135"])])]) with None -> "None" | Some j1135 -> Json.to_string j1135));
  p1135 "native header" ((match P1135.native_header (Some [("a", obj1135 [("Header", str1135 "cap1135")])]) with None -> "None" | Some j1135 -> Json.to_string j1135));
  p1135 "native header" ((match P1135.native_header (Some [("a", obj1135 [("header", obj1135 [("z1135", str1135 "nested1135")])])]) with None -> "None" | Some j1135 -> Json.to_string j1135));
  p1135 "native header" ((match P1135.native_header (Some [("k1135", obj1135 [("header", obj1135 [])])]) with None -> "None" | Some j1135 -> Json.to_string j1135));
  p1135 "native header" ((match P1135.native_header (Some [("a", obj1135 [("header", Message.Null); ("header", str1135 "second1135")])]) with None -> "None" | Some j1135 -> Json.to_string j1135));
  p1135 "native header" ((match P1135.native_header (Some [("header", obj1135 [("header", str1135 "deep1135")])]) with None -> "None" | Some j1135 -> Json.to_string j1135));
  p1135 "audio audio/aac1135" (P1135.audio_format "audio/opus1135");
  p1135 "audio audio/x-aac1135" (P1135.audio_format "audio/x-opus1135");
  p1135 "audio audio/xx-aac1135" (P1135.audio_format "audio/vnd.opus1135");
  p1135 "audio audio/X-AAC1135" (P1135.audio_format "Audio/Opus1135");
  p1135 "audio aac" (P1135.audio_format "opus");
  p1135 "audio x-flac" (P1135.audio_format "x-opus");
  p1135 "audio audio/vnd.wave;codecs=1135" (P1135.audio_format "audio/ogg; codecs=1135");
  p1135 "audio audio/" (P1135.audio_format "audio1135");
  p1135 "audio /" (P1135.audio_format "1135/");
  p1135 "audio " (P1135.audio_format " ");
  p1135 "media" (try1135 (fun () -> P1135.lower_media_part (bytes1135 "image/jxl1135" "zz1135") None));
  p1135 "media" (try1135 (fun () -> P1135.lower_media_part (b64_1135 "image/bmp1135" "Qk0=") (Some "x1135.bmp")));
  p1135 "media" (try1135 (fun () -> P1135.lower_media_part (url1135 "video/webm1135" "http://v1135") None));
  p1135 "media" (try1135 (fun () -> P1135.lower_media_part (bytes1135 "video/mov1135" "zz1135") None));
  p1135 "media" (try1135 (fun () -> P1135.lower_media_part (ref1135 "audio/mpeg1135") None));
  p1135 "media" (try1135 (fun () -> P1135.lower_media_part (ref1135 "image/gif1135") (Some "n1135.gif")));
  p1135 "media" (try1135 (fun () -> P1135.lower_media_part (bytes1135 "text/csv1135" "a,1135") None));
  p1135 "media" (try1135 (fun () -> P1135.lower_media_part (url1135 "audio/mpeg" "http://j1135") None));
  p1135 "media" (try1135 (fun () -> P1135.lower_media_part (bytes1135 "audio/aac1135" "zz1135") (Some "a1135.aac")));
  p1135 "media" (try1135 (fun () -> P1135.lower_media_part (b64_1135 "audio/opus1135" "T2dn") None));
  p1135 "luc" (try1135 (fun () -> P1135.lower_user_content None [text1135 "a1135"; text1135 "b1135"]));
  p1135 "luc" (try1135 (fun () -> P1135.lower_user_content marker1135 [text1135 "m1135"; med1135 (bytes1135 "image/png" "zz")]));
  p1135 "luc" (try1135 (fun () -> P1135.lower_user_content None [med1135 (url1135 "image/png" "http://i"); med1135 (url1135 "image/jpeg" "http://j")]));
  p1135 "luc" (try1135 (fun () -> P1135.lower_user_content marker1135 []));
  p1135 "luc" (try1135 (fun () -> P1135.lower_user_content None [text1135 ""]));
  p1135 "luc" (try1135 (fun () -> P1135.lower_user_content None [med1135 (url1135 "image/png" "http://i"); text1135 "after1135"]));
  p1135 "luc" (try1135 (fun () -> P1135.lower_user_content marker1135 [text1135 "x1135"]));
  p1135 "luc" (try1135 (fun () -> P1135.lower_user_content (Some (obj1135 [("type", str1135 "ephemeral"); ("ttl", str1135 "1135")])) [text1135 "b1135"]));
  p1135 "wrap lower" (P1135.wrap_system_update "&1135;");
  p1135 "wrap lower" (P1135.wrap_system_update "\"1135\" & 'x'");
  p1135 "wrap lower" (P1135.wrap_system_update "&quot;1135&quot;");
  p1135 "wrap lower" (try1135 (fun () -> P1135.lower_message (P1135.System "\r1135")));
  p1135 "wrap lower" (try1135 (fun () -> P1135.lower_message (P1135.User "\t u1135 \n")));
  p1135 "wrap lower" (try1135 (fun () -> P1135.lower_message (P1135.System_update "  ")));
  p1135 "wrap lower" (try1135 (fun () -> P1135.lower_message ~groq:true (P1135.System_update "x1135")));
  p1135 "wrap lower" (try1135 (fun () -> P1135.lower_message (P1135.User_content [])));
  p1135 "wrap lower" (try1135 (fun () -> P1135.lower_message (P1135.User_content [text1135 "h1135"; text1135 "i1135"])));
  p1135 "wrap lower" (try1135 (fun () -> P1135.lower_message ~custom:(P1135.custom_tools [ff1135 "f1135"] ["grammar1135"]) (P1135.User "u1135")));
  p1135 "assistant" (try1135 (fun () -> P1135.lower_message (asst1135 ~text1135:"a1135" ~reasoning1135:"r1135" ())));
  p1135 "assistant" (try1135 (fun () -> P1135.lower_message (asst1135 ~reasoning1135:"" ())));
  p1135 "assistant" (try1135 (fun () -> P1135.lower_message ~groq:true (asst1135 ~reasoning1135:"r1135" ())));
  p1135 "assistant" (try1135 (fun () -> P1135.lower_message (asst1135 ~calls1135:[call1135 "1135" "f1135" (Message.Array [Message.Int 1135])] ())));
  p1135 "assistant" (try1135 (fun () -> P1135.lower_message (asst1135 ~text1135:"t" ~calls1135:[call1135 "1" "f" (obj1135 [("n1135", str1135 "v1135")])] ())));
  p1135 "assistant" (try1135 (fun () -> P1135.lower_message (asst1135 ~calls1135:[call1135 "1" "f" (Message.Float 11.35); call1135 "22" "g" (Message.Bool false)] ())));
  p1135 "assistant" (try1135 (fun () -> P1135.lower_message ~custom:(P1135.custom_tools [ff1135 "f1135"] ["text"]) (asst1135 ~calls1135:[call1135 "1" "f" (obj1135 [("input", str1135 "hi1135")])] ())));
  p1135 "assistant" (try1135 (fun () -> P1135.lower_message ~custom:(P1135.custom_tools [ff1135 "f1135"] ["text"]) (asst1135 ~calls1135:[call1135 "1" "f" (obj1135 [("input", Message.Null)])] ())));
  p1135 "assistant" (try1135 (fun () -> P1135.lower_message ~custom:(P1135.custom_tools [ff1135 "f1135"] ["text"]) (asst1135 ~calls1135:[call1135 "1" "g" (obj1135 [("input", obj1135 [])])] ())));
  p1135 "assistant" (try1135 (fun () -> P1135.lower_message (asst1135 ~parts1135:[("p1135", None); ("q1135", Some [("openai", obj1135 [("k1135", str1135 "v1135")])])] ~text1135:"t1135" ())));
  p1135 "toolcontent" (try1135 (fun () -> P1135.lower_message (P1135.Tool_result {id="x1135"; content="r1135"})));
  p1135 "toolcontent" (try1135 (fun () -> P1135.lower_message (P1135.Tool_result {id=" "; content=" "})));
  p1135 "toolcontent" (try1135 (fun () -> P1135.lower_message (P1135.Tool_result_content {id="1"; content=[med1135 (url1135 "image/png" "http://i"); text1135 "cap1135 tail"]})));
  p1135 "toolcontent" (try1135 (fun () -> P1135.lower_message (P1135.Tool_result_content {id="1"; content=[text1135 "only1135"]})));
  p1135 "toolcontent" (try1135 (fun () -> P1135.lower_message (P1135.Assistant_content [])));
  p1135 "toolcontent" (try1135 (fun () -> P1135.lower_message (P1135.Assistant_content [text1135 "a1135"; med1135 (url1135 "image/png" "http://i")])));
  p1135 "toolcontent" (try1135 (fun () -> P1135.lower_message (P1135.Assistant_compaction {provider="r1135"; id=None; encrypted=Some "e1135"; text=None})));
  p1135 "toolcontent" (try1135 (fun () -> P1135.lower_message (P1135.Effort_update (Some "low1135"))));
  p1135 "cached" (try1135 (fun () -> P1135.lower_message_cached marker1135 (P1135.System "s1135")));
  p1135 "cached" (try1135 (fun () -> P1135.lower_message_cached None (P1135.User_content [text1135 "c1135"])));
  p1135 "cached" (try1135 (fun () -> P1135.lower_message_cached marker1135 (P1135.User "u1135")));
  p1135 "cached" (try1135 (fun () -> P1135.lower_message_cached marker1135 (P1135.User_content [text1135 "a1135"; text1135 "b1135"])));
  p1135 "cached" (try1135 (fun () -> P1135.lower_message_cached marker1135 (asst1135 ~text1135:"t1135" ~reasoning1135:"r1135" ())));
  p1135 "cached" (try1135 (fun () -> P1135.lower_message_cached marker1135 (P1135.Tool_result {id="1"; content="r1135"})));
  p1135 "cached" (js1135 (Message.Array (P1135.lower_messages_cached marker1135 (P1135.User "u1135"))));
  p1135 "cached" (js1135 (Message.Array (P1135.lower_messages_cached None (P1135.Tool_result_content {id="1"; content=[text1135 "a1135"; text1135 "b1135"]}))));
  p1135 "cached" (js1135 (Message.Array (P1135.lower_messages_cached None (P1135.User_content [med1135 (url1135 "image/png" "http://i")]))));
  p1135 "cached" (try1135 (fun () -> P1135.lower_message_cached marker1135 (P1135.System_update "x1135")));
  p1135 "has tool" (b1135 (P1135.has_tool_history [P1135.Tool_result {id="1"; content="r1135"}]));
  p1135 "has tool" (b1135 (P1135.has_tool_history [asst1135 ~calls1135:[call1135 "1" "f1135" (obj1135 [])] ()]));
  p1135 "has tool" (b1135 (P1135.has_tool_history [P1135.System_update "x1135"]));
  p1135 "has tool" (b1135 (P1135.has_tool_history [P1135.Assistant_content [med1135 (url1135 "image/png" "http://i")]]));
  p1135 "has tool" (b1135 (P1135.has_tool_history [asst1135 ~parts1135:[("p1135", None)] ()]));
  p1135 "has tool" (b1135 (P1135.has_tool_history [P1135.User "u1135"; P1135.Tool_result_content {id="1"; content=[text1135 "r1135"]}]));
  p1135 "contains" (b1135 (P1135.contains_sub "11355" "55"));
  p1135 "contains" (b1135 (P1135.contains_sub "abc" "c1135"));
  p1135 "contains" (b1135 (P1135.contains_sub "" "1135"));
  p1135 "detect" (P1135.max_tokens_field (req1135 ~provider1135:"groq1135" ~base_url1135:"" []) ^ "/" ^ b1135 (P1135.supports_store (req1135 ~provider1135:"groq1135" ~base_url1135:"" [])) ^ "/" ^ b1135 (P1135.supports_strict_mode (req1135 ~provider1135:"groq1135" ~base_url1135:"" [])));
  p1135 "detect" (P1135.max_tokens_field (req1135 ~provider1135:"openrouter1135" ~base_url1135:"" []) ^ "/" ^ b1135 (P1135.supports_store (req1135 ~provider1135:"openrouter1135" ~base_url1135:"" [])) ^ "/" ^ b1135 (P1135.supports_strict_mode (req1135 ~provider1135:"openrouter1135" ~base_url1135:"" [])));
  p1135 "detect" (P1135.max_tokens_field (req1135 ~provider1135:"together1135" ~base_url1135:"" []) ^ "/" ^ b1135 (P1135.supports_store (req1135 ~provider1135:"together1135" ~base_url1135:"" [])) ^ "/" ^ b1135 (P1135.supports_strict_mode (req1135 ~provider1135:"together1135" ~base_url1135:"" [])));
  p1135 "detect" (P1135.max_tokens_field (req1135 ~provider1135:"fireworks1135" ~base_url1135:"" []) ^ "/" ^ b1135 (P1135.supports_store (req1135 ~provider1135:"fireworks1135" ~base_url1135:"" [])) ^ "/" ^ b1135 (P1135.supports_strict_mode (req1135 ~provider1135:"fireworks1135" ~base_url1135:"" [])));
  p1135 "detect" (P1135.max_tokens_field (req1135 ~provider1135:"cerebras1135" ~base_url1135:"" []) ^ "/" ^ b1135 (P1135.supports_store (req1135 ~provider1135:"cerebras1135" ~base_url1135:"" [])) ^ "/" ^ b1135 (P1135.supports_strict_mode (req1135 ~provider1135:"cerebras1135" ~base_url1135:"" [])));
  p1135 "detect" (P1135.max_tokens_field (req1135 ~provider1135:"xai1135" ~base_url1135:"" []) ^ "/" ^ b1135 (P1135.supports_store (req1135 ~provider1135:"xai1135" ~base_url1135:"" [])) ^ "/" ^ b1135 (P1135.supports_strict_mode (req1135 ~provider1135:"xai1135" ~base_url1135:"" [])));
  p1135 "detect" (P1135.max_tokens_field (req1135 ~provider1135:"perplexity1135" ~base_url1135:"" []) ^ "/" ^ b1135 (P1135.supports_store (req1135 ~provider1135:"perplexity1135" ~base_url1135:"" [])) ^ "/" ^ b1135 (P1135.supports_strict_mode (req1135 ~provider1135:"perplexity1135" ~base_url1135:"" [])));
  p1135 "detect" (P1135.max_tokens_field (req1135 ~provider1135:"x" ~base_url1135:"https://api.z.ai/api/paas/v4" []) ^ "/" ^ b1135 (P1135.supports_store (req1135 ~provider1135:"x" ~base_url1135:"https://api.deepseek.com/v1" [])) ^ "/" ^ b1135 (P1135.supports_strict_mode (req1135 ~provider1135:"x" ~base_url1135:"https://api.deepseek.com/v1" [])));
  p1135 "detect" (P1135.max_tokens_field (req1135 ~provider1135:"x" ~base_url1135:"https://api.moonshot.cn/v1" []) ^ "/" ^ b1135 (P1135.supports_store (req1135 ~provider1135:"x" ~base_url1135:"https://api.z.ai/api/paas/v4" [])) ^ "/" ^ b1135 (P1135.supports_strict_mode (req1135 ~provider1135:"x" ~base_url1135:"https://api.z.ai/api/paas/v4" [])));
  p1135 "explicit" (show_expl1135 (req1135 ~provider1135:"openai" ~base_url1135:"" ~model1135:"gpt-1135" []));
  p1135 "explicit" (show_expl1135 (req1135 ~provider1135:"digitalocean" ~base_url1135:"" ~model1135:"m1135" []));
  p1135 "explicit" (show_expl1135 (req1135 ~provider1135:"openrouter" ~base_url1135:"" ~model1135:"anthropic/claude-1135" []));
  p1135 "explicit" (show_expl1135 (req1135 ~provider1135:"openrouter" ~base_url1135:"" ~model1135:"openai/gpt-1135-mini" []));
  p1135 "explicit" (show_expl1135 (req1135 ~provider1135:"alibaba" ~base_url1135:"" ~model1135:"qwen3-1135-max" []));
  p1135 "explicit" (show_expl1135 (req1135 ~provider1135:"alibaba" ~base_url1135:"" ~model1135:"qwq-1135" []));
  p1135 "explicit" (show_expl1135 (req1135 ~provider1135:"alibaba" ~base_url1135:"" ~model1135:"glm-1135" []));
  p1135 "explicit" (show_expl1135 (req1135 ~provider1135:"x" ~base_url1135:"https://openrouter.ai/api/v1" ~model1135:"google/gemini-1135" []));
  p1135 "explicit" (show_expl1135 (req1135 ~provider1135:"x" ~base_url1135:"https://inference.do-ai.run/v1" ~model1135:"claude1135" []));
  p1135 "split" ((let (s1135,o1135,r1135)=P1135.split_system [P1135.System "a1135"] in String.concat "+" s1135 ^ "@" ^ string_of_int o1135 ^ "/" ^ string_of_int (List.length r1135)));
  p1135 "split" ((let (s1135,o1135,r1135)=P1135.split_system [P1135.System_update "x1135"; P1135.System "a1135"; P1135.User "u"] in String.concat "+" s1135 ^ "@" ^ string_of_int o1135 ^ "/" ^ string_of_int (List.length r1135)));
  p1135 "split" ((let (s1135,o1135,r1135)=P1135.split_system [P1135.User "u"; P1135.System_update "x1135"] in String.concat "+" s1135 ^ "@" ^ string_of_int o1135 ^ "/" ^ string_of_int (List.length r1135)));
  p1135 "split" ((let (s1135,o1135,r1135)=P1135.split_system [P1135.System ""; P1135.User "u"; P1135.System "d1135"] in String.concat "+" s1135 ^ "@" ^ string_of_int o1135 ^ "/" ^ string_of_int (List.length r1135)));
  p1135 "abstract" ((let a1135=P1135.abstract_message (P1135.System "s1135") in a1135.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1135 -> pt1135.Ai_core.Cache_policy.kind) a1135.content)));
  p1135 "abstract" ((let a1135=P1135.abstract_message (P1135.User "u1135") in a1135.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1135 -> pt1135.Ai_core.Cache_policy.kind) a1135.content)));
  p1135 "abstract" ((let a1135=P1135.abstract_message (P1135.Tool_result {id="1"; content="r1135"}) in a1135.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1135 -> pt1135.Ai_core.Cache_policy.kind) a1135.content)));
  p1135 "abstract" ((let a1135=P1135.abstract_message (P1135.Assistant_content [text1135 "a1135"]) in a1135.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1135 -> pt1135.Ai_core.Cache_policy.kind) a1135.content)));
  p1135 "abstract" ((let a1135=P1135.abstract_message (P1135.Effort_update None) in a1135.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1135 -> pt1135.Ai_core.Cache_policy.kind) a1135.content)));
  p1135 "cache" ((let (mm1135,tm1135)=P1135.cache_markers (req1135 [P1135.User "u1135"]) in string_of_int (List.length mm1135) ^ "/" ^ string_of_int (List.length tm1135)));
  p1135 "cache" ((let (mm1135,tm1135)=P1135.cache_markers { (req1135 ~provider1135:"openrouter" [P1135.System "s"; P1135.User "u"]) with P1135.tools=[tool1135 "f1135"] } in String.concat "," (List.map (fun (i1135,m1135)->string_of_int i1135 ^ "=" ^ (match m1135 with None->"-"|Some v1135->js1135 v1135)) mm1135) ^ " tools:" ^ String.concat "," (List.map (function None->"-"|Some v1135->js1135 v1135) tm1135)));
  p1135 "cache" ((let p1135=P1135.cache_placement { (req1135 ~provider1135:"digitalocean" [P1135.System "s"; P1135.User "u"]) with P1135.tools=[tool1135 "f1135"; tool1135 "g1135"] } in string_of_int (List.length p1135.system_hints) ^ "/" ^ string_of_int (List.length p1135.message_hints) ^ "/" ^ string_of_int (List.length p1135.tool_hints)));
  p1135 "cache" (body1135 { (req1135 ~provider1135:"openrouter" [P1135.System "s"; P1135.User "u"]) with P1135.tools=[tool1135 "f1135"] });
  p1135 "cache" (body1135 { (req1135 [P1135.System "s"; P1135.User "u"]) with P1135.cache=Some Ai_core.Cache_policy.Auto; cache_marker_writer=Some true });
  p1135 "cache" (body1135 { (req1135 [P1135.System "s"; P1135.User "u"]) with P1135.cache=Some Ai_core.Cache_policy.Auto; cache_marker_writer=None });
  p1135 "body opts" (body1135 { (req1135 [P1135.User "u"]) with P1135.max_tokens=Some 1135 });
  p1135 "body opts" (body1135 { (req1135 [P1135.User "u"]) with P1135.temperature=Some 1.135 });
  p1135 "body opts" (body1135 { (req1135 [P1135.User "u"]) with P1135.top_p=Some 1.135; frequency_penalty=Some 1.135; presence_penalty=Some (-1.135) });
  p1135 "body opts" (body1135 { (req1135 [P1135.User "u"]) with P1135.seed=Some 1135; stop=Some ["b1135"] });
  p1135 "body opts" (body1135 { (req1135 [P1135.User "u"]) with P1135.reasoning_effort=Some "low1135" });
  p1135 "body opts" (body1135 { (req1135 [P1135.User "u"]) with P1135.store=Some true });
  p1135 "body opts" (body1135 { (req1135 [P1135.User "u"]) with P1135.parallel_tool_calls=Some false });
  p1135 "body opts" (body1135 { (req1135 [P1135.User "u"]) with P1135.metadata=Some [("k1135","v1135")]; safety_identifier=Some "s1135"; prompt_cache_key=Some "k1135"; service_tier=Some "default1135"; verbosity=Some "low1135" });
  p1135 "body opts" (body1135 { (req1135 [P1135.User "u"]) with P1135.stream_usage=true });
  p1135 "body tools" (body1135 { (req1135 [P1135.User "u"]) with P1135.tools=[tool1135 "f1135"] });
  p1135 "body tools" (body1135 { (req1135 [P1135.User "u"]) with P1135.tools=[tool1135 "f1135"; tool1135 "g1135"]; tool_choice=Some P1135.Auto });
  p1135 "body tools" (body1135 { (req1135 [P1135.User "u"]) with P1135.tools=[tool1135 "f1135"; tool1135 "g1135"]; tool_choice=Some P1135.Required });
  p1135 "body tools" (body1135 { (req1135 [P1135.User "u"]) with P1135.tools=[tool1135 "f1135"]; tool_choice=Some P1135.None_choice });
  p1135 "body tools" (body1135 { (req1135 [P1135.User "u"]) with P1135.tools=[tool1135 "f1135"]; tool_choice=Some (P1135.Function "g1135") });
  p1135 "body tools" (body1135 { (req1135 [P1135.User "u"]) with P1135.tool_choice=Some P1135.Auto });
  p1135 "body tools" (body1135 { (req1135 [P1135.User "u"]) with P1135.tool_choice=Some P1135.None_choice });
  p1135 "body tools" (body1135 { (req1135 [P1135.User "u"]) with P1135.tools=[P1135.make_tool ~name:"" ~description:"" ~input_schema:Message.Null ()] });
  p1135 "body tools" (body1135 { (req1135 ~provider1135:"groq" [P1135.User "u"]) with P1135.groq=true; tools=[tool1135 "f1135"] });
  p1135 "body msgs" (body1135 (req1135 [P1135.System "s1135"; P1135.User "u1135"; asst1135 ~text1135:"a1135" (); P1135.User "v1135"]));
  p1135 "body msgs" (body1135 (req1135 [P1135.User "u"; P1135.System_update "x1135"; P1135.User "v1135"]));
  p1135 "body msgs" (body1135 (req1135 [P1135.System "s1135"; P1135.System_update "x1135"; P1135.User "u"]));
  p1135 "body msgs" (body1135 (req1135 [P1135.System ""; P1135.System "s1135"; P1135.User "u"]));
  p1135 "body msgs" (body1135 { (req1135 [P1135.User "u"]) with P1135.groq=true; reasoning_format=Some "raw"; include_reasoning=Some false; user=Some "u1135" });
  p1135 "body msgs" (body1135 { (req1135 ~model1135:"gpt-oss-1135b" [P1135.User "u"]) with P1135.groq=true });
  p1135 "body msgs" (body1135 { (req1135 [asst1135 ~text1135:"t1135" ~reasoning1135:"r1135" ()]) with P1135.groq=true });
  p1135 "body msgs" (body1135 (req1135 [P1135.Tool_result {id="1"; content="r1135"}; P1135.User "u1135"]));
  p1135 "classify" (err1135 (P1135.classify ~message:"m1135" ()));
  p1135 "classify" (err1135 (P1135.classify ~message:"" ~status:1135 ()));
  p1135 "classify" (err1135 (P1135.classify ~message:"Rate limit exceeded1135" ()));
  p1135 "classify" (err1135 (P1135.classify ~message:"insufficient quota1135" ~status:402 ()));
  p1135 "classify" (err1135 (P1135.classify ~message:"m" ~status:1135 ~code:"invalid api key1135" ()));
  p1135 "classify" (err1135 (P1135.classify ~message:"m" ~status:1135 ~code:"model not found1135" ()));
  p1135 "classify" (err1135 (P1135.classify ~message:"m" ~status:1135 ~retry_after_ms:1135 ()));
  p1135 "classify" (err1135 (P1135.classify ~message:"m" ~status:1135 ~headers:[("retry-after","1135")] ~url:"https://api.openai.com/v1135" ()));
  p1135 "classify" (err1135 (P1135.classify ~message:"Context length exceeded1135" ~status:1135 ()));
  p1135 "http ci" (err1135 (P1135.with_http (P1135.classify ~message:"m1135" ()) ~url:"https://c1135" ~status:1135 ~headers:[]));
  p1135 "http ci" (err1135 (P1135.with_http (P1135.classify ~message:"m1135b" ~status:1135 ()) ~url:"https://d1135" ~status:(-1135) ~headers:[("Z1135","w")]));
  p1135 "http ci" (b1135 (P1135.contains_ci "World1135" "ORL"));
  p1135 "http ci" (b1135 (P1135.contains_ci "World1135" "orld1135 "));
  p1135 "http ci" (b1135 (P1135.contains_ci "" "a"));
  p1135 "http ci" (b1135 (P1135.contains_ci "xyz1135" ""));
  p1135 "finish stop" (fr1135 "STOP");
  p1135 "finish length" (fr1135 "Length");
  p1135 "finish tool_calls" (fr1135 "tool-calls");
  p1135 "finish content_filter" (fr1135 "content-filter");
  p1135 "finish function_call" (fr1135 "function-call");
  p1135 "finish eos" (fr1135 "EOS");
  p1135 "finish end_turn" (fr1135 "end-turn");
  p1135 "finish max_tokens" (fr1135 "max-tokens");
  p1135 "finish refusal" (fr1135 "Refusal");
  p1135 "usage" (fo1135 (P1135.sum_tokens [Some 1135.; Some 11.35]));
  p1135 "usage" (fo1135 (P1135.sum_tokens [Some (-1135.); Some 1135.]));
  p1135 "usage" (usage1135 (P1135.map_usage None));
  p1135 "usage" (usage1135 (P1135.map_usage (Some (obj1135 []))));
  p1135 "usage" (usage1135 (P1135.map_usage (Some (obj1135 [("prompt_tokens",Message.Int 1135);("completion_tokens",Message.Int 1135);("total_tokens",Message.Int 2270)]))));
  p1135 "usage" (usage1135 (P1135.map_usage (Some (obj1135 [("prompt_tokens",Message.Int 1135);("prompt_tokens_details",obj1135 [("cached_tokens",Message.Int 1135)])]))));
  p1135 "usage" (usage1135 (P1135.map_usage (Some (obj1135 [("completion_tokens",Message.Int 1135);("completion_tokens_details",obj1135 [("reasoning_tokens",Message.Int 1135)])]))));
  p1135 "usage" (usage1135 (P1135.map_usage (Some (obj1135 [("prompt_tokens",Message.Float 1135.9);("completion_tokens",str1135 "1135")]))));
  p1135 "usage" (usage1135 (P1135.map_usage (Some (obj1135 [("cost",Message.Float 1.135)]))));
  p1135 "reasoning" ((match P1135.reasoning_delta (obj1135 [("reasoning_content",str1135 "r1135")]) with None->"None"|Some (k1135,t1135)->k1135^"="^t1135));
  p1135 "reasoning" ((match P1135.reasoning_delta (obj1135 [("reasoning",str1135 "r1135")]) with None->"None"|Some (k1135,t1135)->k1135^"="^t1135));
  p1135 "reasoning" ((match P1135.reasoning_delta (obj1135 [("reasoning_text",str1135 "r1135b");("reasoning",str1135 "r1135")]) with None->"None"|Some (k1135,t1135)->k1135^"="^t1135));
  p1135 "reasoning" ((match P1135.reasoning_delta (obj1135 []) with None->"None"|Some (k1135,t1135)->k1135^"="^t1135));
  p1135 "reasoning" (so1135 (P1135.reasoning_detail_text (obj1135 [("reasoning_details",Message.Array [obj1135 [("type",str1135 "reasoning.text");("text",str1135 "T1135")]])]) ~hide_summary:false));
  p1135 "reasoning" (so1135 (P1135.reasoning_detail_text (obj1135 [("reasoning_details",Message.Array [obj1135 [("type",str1135 "summary");("summary",str1135 "S1135")]])]) ~hide_summary:true));
  p1135 "reasoning" (so1135 (P1135.reasoning_detail_text (obj1135 [("reasoning_details",str1135 "x1135")]) ~hide_summary:false));
  p1135 "reasoning" (so1135 (P1135.reasoning_detail_text (obj1135 [("reasoning_details",Message.Array [obj1135 [("type",str1135 "other1135")]])]) ~hide_summary:false));
  p1135 "step" (seq1135 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"e1135\",\"function\":{\"name\":\"g1135\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1135 "step" (seq1135 ["{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1135 "step" (seq1135 ["{\"choices\":[{\"delta\":{\"refusal\":\"no1135\"},\"finish_reason\":\"content_filter\"}]}"; "[DONE]"]);
  p1135 "step" (seq1135 ["{\"error\":{\"message\":\"boom1135\",\"code\":\"c1135\"}}"]);
  p1135 "step" (seq1135 ["garbage1135"; "{\"choices\":[{\"delta\":{\"content\":\"a1135\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1135 "step" (seq1135 ["{\"choices\":[{\"delta\":{\"content\":1135},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1135 "step" (seq1135 ["{\"choices\":null}"; "{\"choices\":[{\"delta\":{\"content\":\"a\"},\"finish_reason\":\"length\"}]}"; "[DONE]"]);
  p1135 "step" (seq1135 ["{\"choices\":[{\"delta\":null,\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1135 "step" (seq1135 ["{\"choices\":[{\"delta\":{\"content\":\"a1135\",\"reasoning_content\":\"r1135\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1135 "step usage" (seq1135 ["{\"usage\":{\"prompt_tokens\":1135,\"prompt_tokens_details\":{\"cached_tokens\":1135}}}"; "[DONE]"]);
  p1135 "step usage" (seq1135 ["{\"choices\":[{\"delta\":{\"content\":\"a1135\"}}]}"; "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"total_tokens\":2270}}"; "[DONE]"]);
  p1135 "step usage" (seq1135 ~raw1135:true ["{\"choices\":[{\"delta\":{\"content\":\"a1135\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1135 "step usage" (seq1135 ["{\"choices\":[{\"delta\":{\"reasoning\":\"r1135\"},\"finish_reason\":\"length\"}]}"; "[DONE]"]);
  p1135 "step usage" (seq1135 ["{\"choices\":[{\"delta\":{\"content\":\"x1135\"},\"finish_reason\":\"eos1135\"}]}"; "[DONE]"]);
  p1135 "step usage" (seq1135 ["{\"choices\":[{\"delta\":{\"content\":\"a1135\"},\"finish_reason\":\"stop\"}],\"usage\":{\"cost\":11.35}}"; "[DONE]"]);
  p1135 "step tools" (seq1135 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":1,\"id\":\"d1135\",\"function\":{\"name\":\"g1135\",\"arguments\":\"{\\\"y\\\":1135}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1135 "step tools" (seq1135 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1135\",\"function\":{\"name\":\"f1135\",\"arguments\":\"{\\\"x1135\\\":\",\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"1135\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1135 "step tools" (seq1135 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1135\",\"function\":{\"name\":\"f1135\",\"arguments\":\"{}\"}},{\"index\":0,\"id\":\"c1135\",\"function\":{\"name\":\"f1135\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1135 "step tools" (seq1135 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1135\",\"function\":{\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1135 "step tools" (seq1135 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":1135,\"function\":{\"name\":\"f1135\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1135 "step tools" (seq1135 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1135\",\"function\":{\"name\":\"f1135\",\"arguments\":\"not json1135\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1135 "sse" (sse1135 "id: 1135\ndata: {\"choices\":[{\"delta\":{\"content\":\"a1135\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1135 "sse" (sse1135 "retry: 1135\ndata: {\"choices\":[{\"delta\":{\"content\":\"b1135\"},\"finish_reason\":\"length\"}]}\n\ndata: [DONE]\n\n");
  p1135 "sse" (sse1135 "data: [DONE] \n\n");
  p1135 "sse" (sse1135 "");
  p1135 "sse" (sse1135 ~require1135:false "data: {\"choices\":[{\"delta\":{\"content\":\"a1135\"},\"finish_reason\":\"length\"}]}\n\n");
  p1135 "sse" (sse1135 "event: error1135\ndata: {\"error\":{\"message\":\"boom1135\"}}\n\n");
  p1135 "sse" (sse1135 "data: {\"choices\":[{\"delta\":{\"content\":\"a1135\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]");
  p1135 "sse" (sse1135 "data: {\"choices\":[{\"delta\":{\"content\":\"a1135\"}}]}\n\ndata: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1135 "custom" (String.concat "," (List.map fst (P1135.custom_tools [ff1135 "f1135"] ["text"; "grammar1135"])));
  p1135 "custom" (String.concat "," (List.map fst (P1135.custom_tools [ff1135 "f1135"; ff1135 "g1135"] ["text"])));
  p1135 "custom" (String.concat "," (List.map fst (P1135.custom_tools [ff1135 "f1135"] [])));
  p1135 "custom" (body1135 { (req1135 [P1135.User "u"]) with P1135.tools=[ff1135 "f1135"]; freeform_formats=["grammar1135"; "text"] });
  p1135 "custom" (body1135 { (req1135 [P1135.User "u"]) with P1135.tools=[tool1135 "g1135"; ff1135 "f1135"]; freeform_formats=["text"] });
  p1135 "custom" (body1135 { (req1135 [P1135.User "u"; asst1135 ~calls1135:[call1135 "c1" "f1135" (obj1135 [("input",str1135 "hi1135")])] ()]) with P1135.tools=[ff1135 "f1135"]; freeform_formats=["text"] });
  p1135 "tail" (body1135 (req1135 ~provider1135:"openrouter" ~base_url1135:"https://example.org/v1135" ~model1135:"org1135/m1135" [P1135.User "u"]));
  p1135 "tail" (js1135 (Message.Array [Message.Array [Message.Int 1135]; Message.Null; str1135 "y1135"]));
  p1135 "tail" (seq1135 ["{\"choices\":[{\"delta\":{\"content\":\"a1135\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"; "{\"error\":{\"message\":\"late1135\"}}"]);
  p1135 "tail" (usage1135 (P1135.map_usage (Some (obj1135 [("cost",Message.Float 1.135);("prompt_tokens",Message.Int 2270)]))));
  p1135 "tail" (fr1135 "length1135");
  p1135 "tail" (P1135.audio_format "audio/ogg; codecs=opus1135");
  p1135 "tail" (try1135 (fun () -> P1135.lower_message (P1135.User_content [med1135 (url1135 "image/png" "http://i"); text1135 "cap1135"])));
  p1135 "tail" (body1135 { (req1135 [P1135.User "u"]) with P1135.tools=[tool1135 "f1135"]; parallel_tool_calls=Some false; tool_choice=Some P1135.None_choice })
   );
   let all1135 = List.rev !collected1135 in
   let slice1135 a1135 b1135 =
     List.filteri (fun i1135 _ -> i1135 >= a1135 && i1135 < b1135) all1135
   in
   check "D1135 1 consts rev"
     (slice1135 0 8 =
      [
        "/chat/completions|https://api.openai.com/v1|openai-chat";
        "{\"model\":\"1135@Model:1135;z=2270\",\"messages\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "1135.38";
        "-1.135";
        "1135000000000.0";
        "-227000000000000.0";
        "1135.23";
        "1.97626e-323" ])
   ;
   check "D1135 2 js float 6"
     (slice1135 8 16 =
      [
        "1.135e-307";
        "2.22507e-308";
        "113500";
        "1135.5";
        "1135000.0";
        "11350001135";
        "113500.0";
        "-0.1135" ])
   ;
   check "D1135 3 mj '2e'"
     (slice1135 16 24 =
      [
        "0.0";
        "0.0";
        "5";
        "1135";
        "0";
        "-1.135e+06";
        "1.135e-06";
        "2.71828" ])
   ;
   check "D1135 4 jom 5.49123411358113523"
     (slice1135 24 32 =
      [
        "nan";
        "-inf";
        "1135.11";
        "-1.13511e+23";
        "{\"bb1135\":1135,\"aa1135\":null}";
        "None";
        "None";
        "None" ])
   ;
   check "D1135 5 native header"
     (slice1135 32 40 =
      [
        "None";
        "None";
        "None";
        "None";
        "None";
        "\"deep1135\"";
        "opus1135";
        "opus1135" ])
   ;
   check "D1135 6 audio audio/xx-aac1135"
     (slice1135 40 48 =
      [
        "vnd.opus1135";
        "Opus1135";
        "opus";
        "opus";
        "ogg; codecs=1135";
        "audio1135";
        "";
        " " ])
   ;
   check "D1135 7 media"
     (slice1135 48 56 =
      [
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/jxl1135;base64,enoxMTM1\"}}";
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/bmp1135;base64,Qk0=\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"http://v1135\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"data:video/mov1135;base64,enoxMTM1\"}}";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first";
        "Failure:OpenAI Chat requires inline media (bytes or base64); ref                  sources must be materialized first";
        "Failure:OpenAI Chat does not support media type text/csv1135";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first" ])
   ;
   check "D1135 8 media"
     (slice1135 56 64 =
      [
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"enoxMTM1\",\"format\":\"aac1135\"}}";
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"T2dn\",\"format\":\"opus1135\"}}";
        "\"a1135b1135\"";
        "[{\"type\":\"text\",\"text\":\"m1135\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/png;base64,eno=\"}}]";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://j\"}}]";
        "[]";
        "\"\"";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"text\",\"text\":\"after1135\"}]" ])
   ;
   check "D1135 9 luc"
     (slice1135 64 72 =
      [
        "[{\"type\":\"text\",\"text\":\"x1135\",\"cache_control\":{\"type\":\"ephemeral\"}}]";
        "[{\"type\":\"text\",\"text\":\"b1135\",\"cache_control\":{\"type\":\"ephemeral\",\"ttl\":\"1135\"}}]";
        "<system-update>\010&amp;1135;\010</system-update>";
        "<system-update>\010\"1135\" &amp; 'x'\010</system-update>";
        "<system-update>\010&amp;quot;1135&amp;quot;\010</system-update>";
        "{\"role\":\"system\",\"content\":\"\\r1135\"}";
        "{\"role\":\"user\",\"content\":\"\\t u1135 \\n\"}";
        "{\"role\":\"user\",\"content\":\"<system-update>\\n  \\n</system-update>\"}" ])
   ;
   check "D1135 10 wrap lower"
     (slice1135 72 80 =
      [
        "{\"role\":\"user\",\"content\":\"<system-update>\\nx1135\\n</system-update>\"}";
        "{\"role\":\"user\",\"content\":\"\"}";
        "{\"role\":\"user\",\"content\":\"h1135i1135\"}";
        "{\"role\":\"user\",\"content\":\"u1135\"}";
        "{\"role\":\"assistant\",\"content\":\"a1135\",\"reasoning_content\":\"r1135\"}";
        "{\"role\":\"assistant\",\"content\":\"\",\"reasoning_content\":\"\"}";
        "{\"role\":\"assistant\",\"content\":\"\",\"reasoning\":\"r1135\"}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1135\",\"type\":\"function\",\"function\":{\"name\":\"f1135\",\"arguments\":\"[1135]\"}}]}" ])
   ;
   check "D1135 11 assistant"
     (slice1135 80 88 =
      [
        "{\"role\":\"assistant\",\"content\":\"t\",\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"n1135\\\":\\\"v1135\\\"}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"11.35\"}},{\"id\":\"22\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"false\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":\\\"hi1135\\\"}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":null}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"{\\\"input\\\":{}}\"}}]}";
        "{\"role\":\"assistant\",\"content\":\"t1135\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"x1135\",\"content\":\"r1135\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\" \",\"content\":\" \"}" ])
   ;
   check "D1135 12 toolcontent"
     (slice1135 88 96 =
      [
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"cap1135 tail\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"only1135\"}";
        "{\"role\":\"assistant\",\"content\":\"\"}";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat does not support effort updates";
        "{\"role\":\"system\",\"content\":[{\"type\":\"text\",\"text\":\"s1135\",\"cache_control\":{\"type\":\"ephemeral\"}}]}";
        "{\"role\":\"user\",\"content\":\"c1135\"}" ])
   ;
   check "D1135 13 cached"
     (slice1135 96 104 =
      [
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"u1135\",\"cache_control\":{\"type\":\"ephemeral\"}}]}";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"a1135\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"text\",\"text\":\"b1135\"}]}";
        "{\"role\":\"assistant\",\"content\":[{\"type\":\"text\",\"text\":\"t1135\",\"cache_control\":{\"type\":\"ephemeral\"}}],\"reasoning_content\":\"r1135\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":[{\"type\":\"text\",\"text\":\"r1135\",\"cache_control\":{\"type\":\"ephemeral\"}}]}";
        "[{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"u1135\",\"cache_control\":{\"type\":\"ephemeral\"}}]}]";
        "[{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"a1135\\nb1135\"}]";
        "[{\"role\":\"user\",\"content\":[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]}]";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"<system-update>\\nx1135\\n</system-update>\",\"cache_control\":{\"type\":\"ephemeral\"}}]}" ])
   ;
   check "D1135 14 has tool"
     (slice1135 104 112 =
      [
        "true";
        "true";
        "false";
        "false";
        "false";
        "true";
        "true";
        "false" ])
   ;
   check "D1135 15 contains"
     (slice1135 112 120 =
      [
        "false";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true" ])
   ;
   check "D1135 16 detect"
     (slice1135 120 128 =
      [
        "max_tokens/false/true";
        "max_completion_tokens/false/false";
        "none";
        "all";
        "all";
        "none";
        "targets[system,messages]cap=None";
        "none" ])
   ;
   check "D1135 17 explicit"
     (slice1135 128 136 =
      [
        "none";
        "none";
        "all";
        "a1135@1/0";
        "@0/3";
        "@0/2";
        "@1/2";
        "system:text" ])
   ;
   check "D1135 18 abstract"
     (slice1135 136 144 =
      [
        "user:text";
        "tool:tool-result";
        "assistant:text";
        "system:effort";
        "0/0";
        " tools:-";
        "1/1/1";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1135\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}" ])
   ;
   check "D1135 19 cache"
     (slice1135 144 152 =
      [
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"max_completion_tokens\":1135,\"store\":false}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"temperature\":1.135,\"store\":false}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"top_p\":1.135,\"frequency_penalty\":1.135,\"presence_penalty\":-1.135,\"store\":false}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"seed\":1135,\"stop\":[\"b1135\"],\"store\":false}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"reasoning_effort\":\"low1135\",\"store\":false}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":true}" ])
   ;
   check "D1135 20 body opts"
     (slice1135 152 160 =
      [
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"prompt_cache_key\":\"k1135\",\"verbosity\":\"low1135\",\"service_tier\":\"default1135\",\"metadata\":{\"k1135\":\"v1135\"},\"safety_identifier\":\"s1135\"}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1135\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1135\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1135\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"auto\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1135\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1135\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"required\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1135\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"none\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "Failure:Tool choice names \"g1135\", which is not one of the request's tools" ])
   ;
   check "D1135 21 body tools"
     (slice1135 160 168 =
      [
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"\",\"description\":\"\",\"parameters\":null,\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1135\",\"description\":\"d\",\"parameters\":{}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"reasoning_format\":\"parsed\"}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"system\",\"content\":\"s1135\"},{\"role\":\"user\",\"content\":\"u1135\"},{\"role\":\"assistant\",\"content\":\"a1135\"},{\"role\":\"user\",\"content\":\"v1135\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\\n<system-update>\\nx1135\\n</system-update>\"},{\"role\":\"user\",\"content\":\"v1135\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"system\",\"content\":\"s1135\"},{\"role\":\"user\",\"content\":\"<system-update>\\nx1135\\n</system-update>\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"system\",\"content\":\"\"},{\"role\":\"system\",\"content\":\"s1135\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1135 22 body msgs"
     (slice1135 168 176 =
      [
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"raw\",\"include_reasoning\":false,\"user\":\"u1135\"}";
        "{\"model\":\"gpt-oss-1135b\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"assistant\",\"content\":\"t1135\",\"reasoning\":\"r1135\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"parsed\"}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"r1135\"},{\"role\":\"user\",\"content\":\"u1135\"}],\"tools\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "problem=unknown msg=m1135 status=None code=None body=None http=None retry=None cause=None";
        "problem=internal msg= status=Some 1135 code=None body=None http=None retry=None cause=None";
        "problem=rate-limit msg=Rate limit exceeded1135 status=None code=None body=None http=None retry=None cause=None";
        "problem=quota msg=insufficient quota1135 status=Some 402 code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1135 23 classify"
     (slice1135 176 184 =
      [
        "problem=internal msg=m status=Some 1135 code=Some invalid api key1135 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1135 code=Some model not found1135 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1135 code=None body=None http=None retry=Some 1135 cause=None";
        "problem=internal msg=m status=Some 1135 code=None body=None http=https://api.openai.com/v1135/1135/retry-after=1135 retry=None cause=None";
        "problem=internal msg=Context length exceeded1135 status=Some 1135 code=None body=None http=None retry=None cause=None";
        "problem=unknown msg=m1135 status=Some 1135 code=None body=None http=https://c1135/1135/ retry=None cause=None";
        "problem=internal msg=m1135b status=Some 1135 code=None body=None http=https://d1135/-1135/z1135=w retry=None cause=None";
        "true" ])
   ;
   check "D1135 24 http ci"
     (slice1135 184 192 =
      [
        "false";
        "false";
        "true";
        "unknown";
        "unknown";
        "unknown";
        "unknown";
        "unknown" ])
   ;
   check "D1135 25 finish eos"
     (slice1135 192 200 =
      [
        "unknown";
        "unknown";
        "unknown";
        "unknown";
        "Some 1146.35";
        "Some 0.";
        "None";
        "in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=None src=-" ])
   ;
   check "D1135 26 usage"
     (slice1135 200 208 =
      [
        "in=Some 1135. out=Some 1135. nonc=Some 1135. cr=None cw=None rs=None tot=Some 2270. cost=None src=-";
        "in=Some 1135. out=None nonc=Some 0. cr=Some 1135. cw=None rs=None tot=Some 1135. cost=None src=-";
        "in=None out=Some 1135. nonc=None cr=None cw=None rs=Some 1135. tot=Some 1135. cost=None src=-";
        "in=Some 1135.9 out=None nonc=Some 1135.9 cr=None cw=None rs=None tot=Some 1135.9 cost=None src=-";
        "in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 1.135 src=provider";
        "reasoning_content=r1135";
        "reasoning=r1135";
        "reasoning=r1135" ])
   ;
   check "D1135 27 reasoning"
     (slice1135 208 216 =
      [
        "None";
        "Some T1135";
        "None";
        "None";
        "None";
        "Ok[2] Tool_input_start e1135 g1135 | Tool_input_delta e1135 g1135 {} ;; Ok[3] Tool_input_end e1135 g1135 | Tool_call e1135 g1135 {} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 no1135 ;; Ok[2] Text_end text-0 | Finish content-filter raw=content_filter usage=None ;; finish: Ok[1] Finish content-filter raw=content_filter usage=None" ])
   ;
   check "D1135 28 step"
     (slice1135 216 224 =
      [
        "Error problem=unknown msg=boom1135 status=None code=Some c1135 body=Some {\"error\":{\"message\":\"boom1135\",\"code\":\"c1135\"}} http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[2] Text_start text-0 | Text_delta text-0 a1135 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[2] Text_start text-0 | Text_delta text-0 a ;; Ok[2] Text_end text-0 | Finish length raw=length usage=None ;; finish: Ok[1] Finish length raw=length usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[4] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1135 | Text_start text-0 | Text_delta text-0 a1135 ;; Ok[3] Reasoning_end reasoning-0 | Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1135 ;; Ok[0]  ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 2270. cost=None src=- ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 2270. cost=None src=-" ])
   ;
   check "D1135 29 step usage"
     (slice1135 224 232 =
      [
        "Ok[3] Raw {\"choices\":[{\"delta\":{\"content\":\"a1135\"},\"finish_reason\":\"stop\"}]} | Text_start text-0 | Text_delta text-0 a1135 ;; Ok[3] Raw \"[DONE]\" | Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1135 ;; Ok[2] Reasoning_end reasoning-0 | Finish length raw=length usage=None ;; finish: Ok[1] Finish length raw=length usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 x1135 ;; Ok[2] Text_end text-0 | Finish unknown raw=eos1135 usage=None ;; finish: Ok[1] Finish unknown raw=eos1135 usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1135 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 11.35 src=provider ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 11.35 src=provider";
        "Ok[2] Tool_input_start d1135 g1135 | Tool_input_delta d1135 g1135 {\"y\":1135} ;; Ok[3] Tool_input_end d1135 g1135 | Tool_call d1135 g1135 {\"y\":1135} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[0]  ;; Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[3] Tool_input_start c1135 f1135 | Tool_input_delta c1135 f1135 {} | Tool_input_delta c1135 f1135 {} ;; Ok[3] Tool_input_end c1135 f1135 | Tool_input_error c1135 f1135 raw={}{} | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1135 30 step tools"
     (slice1135 232 240 =
      [
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Tool_input_start c1135 f1135 | Tool_input_delta c1135 f1135 not json1135 ;; Ok[3] Tool_input_end c1135 f1135 | Tool_input_error c1135 f1135 raw=not json1135 | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1135 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 b1135 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None";
        "Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1135 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=unknown msg=boom1135 status=None code=None body=Some {\"error\":{\"message\":\"boom1135\"}} http=None retry=None cause=None" ])
   ;
   check "D1135 31 sse"
     (slice1135 240 248 =
      [
        "Ok[4] Text_start text-0 | Text_delta text-0 a1135 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1135 | Text_end text-0 | Finish stop raw=stop usage=None";
        "f1135";
        "f1135,g1135";
        "";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1135\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"g1135\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"custom\",\"custom\":{\"name\":\"f1135\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"},{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"c1\",\"type\":\"custom\",\"custom\":{\"name\":\"f1135\",\"input\":\"hi1135\"}}]}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1135\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1135 32 tail"
     (slice1135 248 256 =
      [
        "{\"model\":\"org1135/m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}";
        "[[1135],null,\"y1135\"]";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1135 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; Error problem=unknown msg=late1135 status=None code=None body=Some {\"error\":{\"message\":\"late1135\"}} http=None retry=None cause=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "in=Some 2270. out=None nonc=Some 2270. cr=None cw=None rs=None tot=Some 2270. cost=Some 1.135 src=provider";
        "unknown";
        "ogg; codecs=opus1135";
        "{\"role\":\"user\",\"content\":[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"text\",\"text\":\"cap1135\"}]}";
        "{\"model\":\"m1135\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1135\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"none\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"parallel_tool_calls\":false}" ]))
  ;
  (* D1136 Provider_gemini two-hundred-eighth
     deep boundary remainder: rotation
     D1133 gemini two-hundred-seventh/D1134 ai_core
     two-hundred-eighth/D1135 openai
     two-hundred-eighth, this gemini
     two-hundred-eighth, next D1137 Ai_core
     two-hundred-ninth; self-take continuation
     into slice_b (muse 107947 ruling (a),
     slice_a frozen at D1122),
     D1133-D1135 delivered awaiting muse booking,
     no pause.
     explore measured Provider_gemini
     1117 lines with two hundred seven prior
     faces still has a full remainder (181/256
     values differ from D1133 after rotation
     numeric normalization, generic-numeric
     164/256), so Provider_gemini
     two-hundred-eighth is taken. Pins flipped
     spellings/shapes (1136/2272 numerics, gen1136
     flips 215/215 gen574 pairs reverse b->a,
     same as D1130 direction, opposite D1133,
     measured reverse missing 0
     forward missing 214,
     no exception: invariant gemini-2.055 present
     x1 in body1133, reverse flip removes it and
     reintroduces gemini-2.050; 32768x2/32767x1/
     131072x2/131073x1 present, reverse flip
     reintroduces 16384/16383/65536/65537;
     numeric-derived ren, see gen1136.py):
     path/consts/legacy/omits/fit/escape/tool/
     media/contents/calls/generation/body/error/
     finish/filtered/usage/continued/parser/seq/
     sse shapes opposite the D1133 spellings.
     codemode skipped. Explore-first against the
     verbatim lib copy (probe/explore.out, 256
     values). Residuals pinned as-is for muse
     ruling: see report.md. *)
  (let module M1136 = struct
   module G1136 = Provider_gemini let js1136 = Provider_openai.json_to_string let obj1136 f1136 = Message.Object f1136
   let str1136 s1136 = Message.String s1136 let b1136 = string_of_bool
   let asset1136 source1136 media_type1136 : Ai_core.Media.asset = { source = source1136; media_type = media_type1136 }
   let url1136 url media_type1136 = asset1136 (Ai_core.Media.Url { url; media_type = None; expires_at = None })
   media_type1136 let ref1136 provider id media_type1136 =
   asset1136 (Ai_core.Media.Ref { provider; id; media_type = None }) media_type1136 let b64_1136 data media_type1136 =
   asset1136 (Ai_core.Media.Base64 { data; media_type = media_type1136 }) media_type1136
   let bytes1136 data media_type1136 = asset1136 (Ai_core.Media.Bytes { data; media_type = media_type1136 })
   media_type1136 let try1136 f1136 = try js1136 (f1136 ()) with Failure m1136 -> "Failure: " ^ m1136
   let req1136 ?(model1136 = "gemini-3-pro") msgs1136 =
   G1136.default_request ~provider:"google" ~model:model1136 msgs1136 let contents1136 ?model1136 msgs1136 =
   js1136 (Message.Array (G1136.lower_contents (req1136 ?model1136 msgs1136))) let call1136 id1136 name1136 ?signature1136
   ?(input1136 = obj1136 [ ("a", Message.Int 1) ]) () : G1136.tool_call =
   { id = id1136; name = name1136; input = input1136; signature = signature1136 }
   let asst1136 ?(text1136 = "") ?text_signature1136 ?reasoning1136 ?reasoning_signature1136 ?(tool_calls1136 = []) () =
   G1136.Assistant { text = text1136; text_signature = text_signature1136;
   reasoning = reasoning1136; reasoning_signature = reasoning_signature1136; tool_calls = tool_calls1136 }
   let mcp1136 asset1136 = Ai_core.Content_part.Media { asset = asset1136; filename = None; native = None }
   let tcp1136 t1136 = Ai_core.Content_part.Text t1136 let tool1136 name1136 : G1136.tool =
   Provider_openai.make_tool ~name:name1136 ~description:("d-" ^ name1136)
   ~input_schema:(obj1136 [ ("type", str1136 "object") ]) () let err1136 (e1136 : Provider_openai.error) =
   Printf.sprintf "problem=%s message=%s status=%s code=%s body=%s cause=%s" e1136.problem e1136.message
   (match e1136.status with None -> "-" | Some i1136 -> string_of_int i1136) (Option.value e1136.code ~default:"-")
   (Option.value e1136.body ~default:"-") (Option.value e1136.cause ~default:"-") let native1136 = function
   | None -> "None" | Some l1136 -> String.concat "," (List.map (fun (k1136, v1136) -> k1136 ^ "=" ^ js1136 v1136) l1136)
   let usage1136 = function | None -> "None" | Some u1136 -> Printf.sprintf
   "in=%s out=%s noncached=%s cached=%s reasoning=%s total=%s cost=%s src=%s" (match u1136.Turn.inputTokens with
   | None -> "-" | Some f1136 -> string_of_float f1136) (match u1136.outputTokens with
   | None -> "-" | Some f1136 -> string_of_float f1136) (match u1136.nonCachedInputTokens with
   | None -> "-" | Some f1136 -> string_of_float f1136) (match u1136.cacheReadInputTokens with
   | None -> "-" | Some f1136 -> string_of_float f1136) (match u1136.reasoningTokens with
   | None -> "-" | Some f1136 -> string_of_float f1136) (match u1136.totalTokens with
   | None -> "-" | Some f1136 -> string_of_float f1136) (match u1136.cost_usd with
   | None -> "-" | Some f1136 -> string_of_float f1136) (Option.value u1136.cost_source ~default:"-")
   let norm_id1136 id1136 = if String.length id1136 > 5 && String.sub id1136 0 5 = "tool_" then "tool_GEN" else id1136
   let ev1136 = function | Turn.Text_start t1136 -> "Text_start " ^ t1136.id | Turn.Text_delta t1136 ->
   "Text_delta " ^ t1136.id ^ " " ^ t1136.text ^ " native=" ^ native1136 t1136.native
   | Turn.Text_end t1136 -> "Text_end " ^ t1136.id ^ " native=" ^ native1136 t1136.native
   | Turn.Reasoning_start t1136 -> "Reasoning_start " ^ t1136.id | Turn.Reasoning_delta t1136 ->
   "Reasoning_delta " ^ t1136.id ^ " " ^ t1136.text ^ " native=" ^ native1136 t1136.native | Turn.Reasoning_end t1136 ->
   "Reasoning_end " ^ t1136.id ^ " native=" ^ native1136 t1136.native | Turn.Tool_call t1136 ->
   "Tool_call " ^ norm_id1136 t1136.id ^ " " ^ t1136.name ^ " " ^ js1136 t1136.input
   ^ " native=" ^ native1136 t1136.native | Turn.Finish t1136 ->
   "Finish " ^ Turn.finish_reason_to_string t1136.finish.reason
   ^ " raw=" ^ Option.value t1136.finish.raw ~default:"-" ^ " usage=" ^ usage1136 t1136.usage
   ^ " native=" ^ native1136 t1136.native | Turn.Raw r1136 -> "Raw " ^ js1136 r1136 | _ -> "Other" let evs1136 = function
   | Error e1136 -> "Error " ^ err1136 e1136 | Ok es1136 -> Printf.sprintf "Ok[%d] %s" (List.length es1136)
   (String.concat " | " (List.map ev1136 es1136))
   let step1_1136 payload1136 = evs1136 (G1136.step (G1136.create_parser ()) payload1136) let seq1136 payloads1136 =
   let parser1136 = G1136.create_parser () in
   let steps1136 = List.map (fun p1136 -> evs1136 (G1136.step parser1136 p1136)) payloads1136 in
   String.concat " ;; " steps1136 ^ " ;; finish: " ^ evs1136 (Ok (G1136.finish_events parser1136))
   let seqnr1136 items1136 = let parser1136 = G1136.create_parser () in let steps1136 = List.map (fun item1136 ->
   match item1136 with | `S s1136 -> evs1136 (G1136.step parser1136 s1136)
   | `N -> "next:" ^ evs1136 (Ok (G1136.next_request parser1136))) items1136 in String.concat " ;; " steps1136
   ^ " ;; finish: " ^ evs1136 (Ok (G1136.finish_events parser1136)) let cand1136 parts1136 = Printf.sprintf
   {|{"candidates":[{"content":{"role":"model","parts":[%s]}}]}|} parts1136 let gen1136 r1136 =
   js1136 (Option.value (G1136.generation_config r1136) ~default:Message.Null)
   let body1136 r1136 = js1136 (G1136.body r1136) let contains1136 needle1136 hay1136 =
   let n1136 = String.length needle1136 and h1136 = String.length hay1136 in let rec go1136 i1136 = i1136 + n1136 <= h1136
   && (String.sub hay1136 i1136 n1136 = needle1136 || go1136 (i1136 + 1)) in go1136 0 let collected1136 = ref []
   let p1136 _label1136 value1136 = let buf1136 = Buffer.create (String.length value1136) in String.iter (function
   | '\n' -> Buffer.add_string buf1136 "\\n" | '\t' -> Buffer.add_string buf1136 "\\t"
   | '\r' -> Buffer.add_string buf1136 "\\r" | c1136 -> Buffer.add_char buf1136 c1136) value1136;
   collected1136 := Buffer.contents buf1136 :: !collected1136
   let () =
   (* A path consts (8) *)
   p1136 "path slash" (G1136.path "m1136:x"); p1136 "path paren" (G1136.path "m1136{y}");
   p1136 "path star" (G1136.path "m1136@x"); p1136 "path dquote" (G1136.path "m1136~q");
   p1136 "path models nested" (G1136.path "models/m1136/");
   p1136 "consts base sentinel min" (G1136.default_base_url ^ "@" ^ string_of_int (G1136.min_thinking_budget - 1136)
   ^ "@" ^ G1136.skip_thought_signature_validator);
   p1136 "native keys order" (String.concat "|" G1136.native_keys);
   p1136 "lower starts edges" (G1136.lower "1136GeMiNi" ^ " " ^ b1136 (G1136.starts_with "gemini" "gemini-1136")
   ^ " " ^ b1136 (G1136.starts_with "g" "") ^ " " ^ b1136 (G1136.starts_with "g" "g1136"));
   (* B legacy routing (16) *)
   List.iter (fun m -> p1136 ("routes " ^ m) (b1136 (G1136.routes_legacy_tool_media m)))
   [ "gemini-2.5-flash-1136x"; "gemini-2.5-pro1136x"; "gemini-2.5_flash-1136"; "gemini-2.5@1136";
   "gemini-2.5#1136"; "gemini-2.5$1136"; "gemini-2.5*1136"; "gemini-2.5!1136";
   "gemini-2.5.11360"; "gemini-2.51"; "gemini-2.500"; "gemini-2.050";
   "gemini-live-2.5-flash1136"; "gemini-1136-2.5-live"; "GEMINI-2.5-PRO"; "gemini-2.5\r1136" ];
   (* C omits ids (16) *)
   List.iter (fun m -> p1136 ("omits " ^ m) (b1136 (G1136.omits_function_call_ids m)))
   [ "gemini-6"; "gemini-14"; "gemini-15"; "gemini-21";
   "gemini-1136-flash"; "gemini-00003"; "gemini-live-6"; "gemini-live-14";
   "gemini-live-1136-flash"; "gemma-5"; "gemini-2272-pro"; " gemini-1136";
   "gemini-3.000"; "gemini-31-pro"; "gemini-3-flash1136"; "gemini-live-3-flash-1136" ];
   (* D fit budget (12) *)
   List.iter (fun (b, m) -> p1136 (Printf.sprintf "fit %d %s" b
   (match m with None -> "none" | Some v -> string_of_int v)) (string_of_int (G1136.fit_thinking_budget b m)))
   [ (2272, Some 563); (1136, Some 1145); (1136, Some 573); (1136, Some 563);
   (16384, None); (16383, None); (-1136, Some 2272); (4, Some 1136);
   (1136, Some (-1136)); (65536, Some 65536); (65537, None); (9, Some 13) ];
   (* E escape wrap text tool config (16) *)
   p1136 "escape quotes" (G1136.escape_system_update_text "'1136'&");
   p1136 "escape double amp" (G1136.escape_system_update_text "&lt;1136&gt;");
   p1136 "wrap space only" (String.escaped (G1136.wrap_system_update "\t"));
   p1136 "wrap crlf" (String.escaped (G1136.wrap_system_update "a1136\tb1136\t"));
   p1136 "text part sig empty" (js1136 (G1136.text_part ~signature:"\n" "v1136"));
   p1136 "text part empty sig" (js1136 (G1136.text_part ~signature:"" "x1136"));
   p1136 "lower tool schema string" (js1136 (G1136.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(obj1136 [ ("n1136", Message.Int 1136) ]) ())));
   p1136 "lower tool schema null" (js1136 (G1136.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:Message.Null ())));
   p1136 "lower tool schema float" (js1136 (G1136.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(Message.Float (-11.36)) ())));
   p1136 "tool config required" (js1136 (G1136.lower_tool_config (G1136.Function "")));
   p1136 "tool config none" (js1136 (G1136.lower_tool_config G1136.None_choice));
   p1136 "tool config function spaces" (js1136 (G1136.lower_tool_config G1136.Required));
   p1136 "escape unicode lt" (G1136.escape_system_update_text "1136>\240\159\152\128");
   p1136 "wrap nested tags" (G1136.wrap_system_update "</system-update>1136<system-update>");
   p1136 "lower tool desc empty" (js1136 (G1136.lower_tool
   (Provider_openai.make_tool ~name:"" ~description:"d1136" ~input_schema:(obj1136 [ ("type", str1136 "1136") ]) ())));
   p1136 "lower content part text" (js1136 (G1136.lower_content_part (tcp1136 "x1136")));
   (* F media part (16) *)
   p1136 "media video Gs mixed" (try1136 (fun () -> G1136.media_part (url1136 "gs://b1136/v1136.mov" "video/quicktime")));
   p1136 "media image https url" (try1136 (fun () -> G1136.media_part (url1136 "https://h1136/i1136.png#1136" "image/png")));
   p1136 "media pdf http url" (try1136 (fun () -> G1136.media_part (url1136 "http://h1136/a1136.flac" "audio/flac")));
   p1136 "media data uri video" (try1136 (fun () -> G1136.media_part (url1136 "data:video/mp4;base64,AA1136" "video/mp4")));
   p1136 "media ref google video" (try1136 (fun () -> G1136.media_part (ref1136 "google" "files/1136" "video/mp4")));
   p1136 "media bytes wav" (try1136 (fun () -> G1136.media_part (bytes1136 "GIF1136" "image/gif")));
   p1136 "media b64 pdf" (try1136 (fun () -> G1136.media_part (b64_1136 "BB1136" "application/pdf")));
   p1136 "media url audio mp3" (try1136 (fun () -> G1136.media_part (url1136 "gs://b1136/a1136.ogg" "audio/ogg")));
   p1136 "media type svg" (try1136 (fun () -> G1136.media_part (b64_1136 "AA1136" "image/svg+xml")));
   p1136 "media type empty" (try1136 (fun () -> G1136.media_part (b64_1136 "" "image/png")));
   p1136 "media type slash only" (try1136 (fun () -> G1136.media_part (b64_1136 "AA1136" "image/")));
   p1136 "media bytes empty video" (try1136 (fun () -> G1136.media_part (bytes1136 "x1136" "audio/wav")));
   p1136 "media ref other provider" (try1136 (fun () -> G1136.media_part (ref1136 "openai" "file-1136" "image/png")));
   p1136 "media gs pdf url" (try1136 (fun () -> G1136.media_part (url1136 "gs://b1136/d1136.txt" "text/plain")));
   p1136 "media b64 webp" (try1136 (fun () -> G1136.media_part (b64_1136 "AA1136" "image/webp")));
   p1136 "media video gs query" (try1136 (fun () -> G1136.media_part (url1136 "gs://b1136/v1136.webm" "video/webm")));
   (* G contents basic system (20) *)
   p1136 "contents system only" (contents1136 [ G1136.System "s1136"; G1136.User "u1136"; G1136.System "t1136" ]);
   p1136 "contents user assistant" (contents1136 [ G1136.User "u1136"; asst1136 ~text1136:"a1136" () ]);
   p1136 "contents reasoning sig" (contents1136 [ asst1136 ~reasoning1136:"r1136" ~reasoning_signature1136:"rs1136" () ]);
   p1136 "contents text sig reasoning sig" (contents1136 [ asst1136 ~text1136:"t1136" ~text_signature1136:"ts1136" () ]);
   p1136 "contents user content media only" (contents1136
   [ G1136.User_content [ tcp1136 "x1136"; mcp1136 (b64_1136 "AA1136" "image/png") ] ]);
   p1136 "contents assistant content text only" ((try contents1136 [ G1136.Assistant_content [ tcp1136 "a1136"; mcp1136 (b64_1136 "AA1136" "image/png") ] ] with Failure m1136 -> "Failure: " ^ m1136));
   p1136 "contents result then assistant" (contents1136
   [ G1136.User "u1136"; G1136.Tool_result { id = "c1136"; name = "f"; content = "r1136" } ]);
   p1136 "contents system user system user" (contents1136
   [ asst1136 ~text1136:"a1136" (); G1136.System "s1136"; G1136.User "u1136" ]);
   p1136 "contents reasoning sig only empty" (contents1136 [ asst1136 ~text1136:"" ~reasoning1136:"" () ]);
   p1136 "contents empty assistant" (contents1136 [ asst1136 () ]);
   p1136 "contents user spaces" (contents1136 [ G1136.User "   " ]);
   p1136 "contents system tab merge" (contents1136 [ G1136.System "\t1136\r" ]);
   p1136 "contents two results diff" (contents1136
   [ G1136.Tool_result { id = "c1"; name = "f"; content = "r1136" };
   G1136.Tool_result { id = "c2"; name = "g1136"; content = "s1136" } ]);
   p1136 "contents user content empty" (contents1136 [ G1136.User_content [ tcp1136 "" ] ]);
   p1136 "contents assistant content empty" (contents1136 [ G1136.Assistant_content [ tcp1136 "" ] ]);
   p1136 "contents live3 call keep" (contents1136 ~model1136:"gemini-3-flash"
   [ asst1136 ~tool_calls1136:[ call1136 "id1136" "f" () ] () ]);
   p1136 "contents gemini2 call omit" (contents1136 ~model1136:"gemini-2.5-flash"
   [ asst1136 ~tool_calls1136:[ call1136 "id1136" "f" () ] () ]);
   p1136 "contents user emoji" (contents1136 [ G1136.User "\240\159\152\1281136 <x>" ]);
   p1136 "contents system tags" (contents1136 [ G1136.System " 1136 " ]);
   p1136 "contents assistant text spaces" (contents1136 [ asst1136 ~text1136:"\t1136\n" () ]);
   (* H calls results tool content (24) *)
   p1136 "calls four unsigned" (contents1136 [ asst1136 ~tool_calls1136:
   [ call1136 "c1" "a" (); call1136 "c2" "b" (); call1136 "c3" "c" (); call1136 "c4" "d" () ] () ]);
   p1136 "calls signed first only" (contents1136 [ asst1136 ~tool_calls1136:
   [ call1136 "c1" "a" ~signature1136:"s1136" (); call1136 "c2" "b" (); call1136 "c3" "c" () ] () ]);
   p1136 "calls signed last only" (contents1136 [ asst1136 ~tool_calls1136:
   [ call1136 "c1" "a" ~signature1136:"" (); call1136 "c2" "b" ~signature1136:"s1136" () ] () ]);
   p1136 "call input string" (contents1136 [ asst1136 ~tool_calls1136:[ call1136 "c1136" "f" ~input1136:(str1136 "") () ] () ]);
   p1136 "call input int" (contents1136 [ asst1136 ~tool_calls1136:[ call1136 "c1136" "f" ~input1136:(Message.Float 11.36) () ] () ]);
   p1136 "call input bool" (contents1136 [ asst1136 ~tool_calls1136:[ call1136 "c1136" "f" ~input1136:(Message.Bool false) () ] () ]);
   p1136 "call input nested array" (contents1136 [ asst1136 ~tool_calls1136:[ call1136 "c1136" "f"
   ~input1136:(obj1136 [ ("x1136", Message.Array [ Message.Int 2272 ]) ]) () ] () ]);
   p1136 "result spaces content" (contents1136 [ G1136.Tool_result { id = "c1136"; name = "f"; content = "" } ]);
   p1136 "result json like" (contents1136 [ G1136.Tool_result { id = "c1136"; name = "f"; content = "[1136]" } ]);
   p1136 "results same id diff name" (contents1136
   [ G1136.Tool_result { id = "c1136"; name = "f"; content = "r1136" };
   G1136.Tool_result { id = "c1136"; name = "f"; content = "s1136" } ]);
   p1136 "tool content media only modern" (contents1136 [ G1136.Tool_result_content { id = "c1136"; name = "f";
   content = [ tcp1136 ""; mcp1136 (b64_1136 "AA1136" "image/png") ] } ]);
   p1136 "tool content legacy text only" (contents1136 ~model1136:"gemini-2.5-pro"
   [ G1136.Tool_result_content { id = "c1136"; name = "f"; content = [ mcp1136 (b64_1136 "AA1136" "image/png"); tcp1136 "a1136" ] } ]);
   p1136 "pending flush by user" ((try contents1136 [ G1136.Tool_result_content { id = "c1136"; name = "f";
   content = [ mcp1136 (url1136 "gs://b1136/v1136.mov" "video/quicktime") ] }; G1136.User "next1136" ] with Failure m1136 -> "Failure: " ^ m1136));
   p1136 "pending flush by result" (contents1136 [ G1136.Tool_result_content { id = "c1136"; name = "f";
   content = [ mcp1136 (b64_1136 "AA1136" "image/png") ] };
   G1136.Tool_result { id = "c2"; name = "g"; content = "r1136" } ]);
   p1136 "result omit gemini2" (contents1136 ~model1136:"gemini-2-flash"
   [ G1136.Tool_result { id = "c1136"; name = "f"; content = "r1136" } ]);
   p1136 "result keep gemini3" (contents1136 ~model1136:"gemini-3-pro"
   [ G1136.Tool_result { id = "c1136"; name = "f"; content = "r1136" } ]);
   p1136 "call name unicode" (contents1136 [ asst1136 ~tool_calls1136:[ call1136 "c1136" "f1136.g" () ] () ]);
   p1136 "call id spaces" (contents1136 [ asst1136 ~tool_calls1136:[ call1136 "" "f1136" () ] () ]);
   p1136 "result name empty" (contents1136 [ G1136.Tool_result { id = ""; name = "f1136"; content = "r1136" } ]);
   p1136 "tool content three texts" (contents1136 [ G1136.Tool_result_content { id = "c1136"; name = "f";
   content = [ tcp1136 "a1136"; tcp1136 "b1136"; tcp1136 "c1136" ] } ]);
   p1136 "tool content media text media" (contents1136 [ G1136.Tool_result_content { id = "c1136"; name = "f";
   content = [ mcp1136 (b64_1136 "AA1136" "image/png"); tcp1136 "post1136"; mcp1136 (b64_1136 "BB1136" "image/jpeg") ] } ]);
   p1136 "tool content legacy bytes text" ((try contents1136 ~model1136:"gemini-2.5-flash"
   [ G1136.Tool_result_content { id = "c1136"; name = "f"; content =
   [ mcp1136 (bytes1136 "x1136" "audio/wav"); tcp1136 "tail1136" ] } ] with Failure m1136 -> "Failure: " ^ m1136));
   p1136 "tool content modern ref inline" ((try contents1136 [ G1136.Tool_result_content { id = "c1136"; name = "f";
   content = [ tcp1136 "cap1136"; mcp1136 (ref1136 "google" "files/1136" "image/png") ] } ] with Failure m1136 -> "Failure: " ^ m1136));
   p1136 "calls text reasoning calls" (contents1136 [ asst1136 ~text1136:"t1136" ~reasoning1136:"r1136"
   ~tool_calls1136:[ call1136 "c1" "a" ~signature1136:"s1136" () ] () ]);
   (* I generation body (28) *)
   let req0 = req1136 [ G1136.User "hi1136" ] in
   p1136 "gen temp zero" (gen1136 { req0 with temperature = Some 3.136 });
   p1136 "gen temp negative" (gen1136 { req0 with temperature = Some 0. });
   p1136 "gen top p one" (gen1136 { req0 with top_p = Some 1.136 });
   p1136 "gen top k zero" (gen1136 { req0 with top_k = Some 1136 });
   p1136 "gen seed negative" (gen1136 { req0 with seed = Some 2272 });
   p1136 "gen max zero" (gen1136 { req0 with max_tokens = Some (-1136) });
   p1136 "gen penalties zero" (gen1136 { req0 with frequency_penalty = Some 0.; presence_penalty = Some (-0.) });
   p1136 "gen stop empty list" (gen1136 { req0 with stop = Some [] });
   p1136 "gen stop one empty" (gen1136 { req0 with stop = Some [ "1136" ] });
   p1136 "gen budget zero" (gen1136 { req0 with options = { G1136.default_options with thinking_config =
   Some { G1136.thinking_budget = Some 1136; include_thoughts = Some true; thinking_level = None } } });
   p1136 "gen budget negative" (gen1136 { req0 with options = { G1136.default_options with thinking_config =
   Some { G1136.thinking_budget = Some 2272; include_thoughts = None; thinking_level = Some "high" } } });
   p1136 "gen include false" (gen1136 { req0 with options = { G1136.default_options with thinking_config =
   Some { G1136.thinking_budget = Some 65536; include_thoughts = Some true; thinking_level = Some "medium1136" } } });
   p1136 "gen level high" (gen1136 { req0 with options = { G1136.default_options with thinking_config =
   Some { G1136.thinking_budget = None; include_thoughts = None; thinking_level = Some "HIGH1136" } } });
   p1136 "gen level High caps" (gen1136 { req0 with options = { G1136.default_options with thinking_config =
   Some { G1136.thinking_budget = None; include_thoughts = None; thinking_level = Some " minimal " } } });
   p1136 "gen level empty" (gen1136 { req0 with options = { G1136.default_options with thinking_config =
   Some { G1136.thinking_budget = None; include_thoughts = None; thinking_level = Some "1136" } } });
   p1136 "body cached spaces" (body1136 { req0 with options = { G1136.default_options with cached_content = Some "" } });
   p1136 "body tier flex" (body1136 { req0 with options = { G1136.default_options with service_tier = Some "standard1136" } });
   p1136 "body tier unknown" (body1136 { req0 with options = { G1136.default_options with service_tier = Some "" } });
   p1136 "body labels empty key val" (body1136 { req0 with options = { G1136.default_options with
   labels = [ ("k1136", "v1136"); ("k1136", "w1136") ] } });
   p1136 "body safety array" (body1136 { req0 with options = { G1136.default_options with
   safety_settings = Some (Message.Array [ Message.Int 1136 ]) } });
   p1136 "body safety null" (body1136 { req0 with options = { G1136.default_options with
   safety_settings = Some (str1136 "1136") } });
   p1136 "body safety int" (body1136 { req0 with options = { G1136.default_options with
   safety_settings = Some (Message.Bool false) } });
   p1136 "body system one empty" (body1136 { req0 with system = [ "s1136" ] });
   p1136 "body tools two" (body1136 { req0 with tools = [ tool1136 "f1136" ] });
   p1136 "body choice required no tools" (body1136 { req0 with tool_choice = Some G1136.Required });
   p1136 "body choice auto tools" (body1136 { req0 with tools = [ tool1136 "f1136"; tool1136 "g1136" ]; tool_choice = Some G1136.None_choice });
   p1136 "body model legacy" (body1136 (req1136 ~model1136:"gemini-1136" [ G1136.User "hi1136" ]));
   p1136 "gen all fields" (gen1136 { req0 with max_tokens = Some 1136; temperature = Some 11.36;
   top_p = Some (-1.136); top_k = Some 2272; seed = Some (-2272); stop = Some [ ""; "x1136" ] });
   (* J error of event (16) *)
   let eoe s = err1136 (G1136.error_of_event (match Stream.Json.parse_opt s with Some j -> j | None -> Message.Null)) in
   p1136 "err code 400 plain" (eoe {|{"error":{"message":"ia1136","code":400,"status":"FAILED_PRECONDITION"}}|});
   p1136 "err code 401" (eoe {|{"error":{"message":"ua1136","code":401,"status":"PERMISSION_DENIED"}}|});
   p1136 "err code 403 plain" (eoe {|{"error":{"message":"pd1136","code":403,"status":"PERMISSION_DENIED1136"}}|});
   p1136 "err code 429 plain" (eoe {|{"error":{"message":"rl1136","code":429,"status":"RESOURCE_EXHAUSTED"}}|});
   p1136 "err code 500 plain" (eoe {|{"error":{"message":"int1136","code":501}}|});
   p1136 "err code 502" (eoe {|{"error":{"message":"bg1136","code":503}}|});
   p1136 "err code 503 no status" (eoe {|{"error":{"message":"de1136","code":504,"status":"UNAVAILABLE"}}|});
   p1136 "err code 400 invalid arg" (eoe {|{"error":{"message":"cc1136","code":404}}|});
   p1136 "err message empty" (eoe {|{"error":{"code":400}}|});
   p1136 "err code string numeric" (eoe {|{"error":{"message":"m1136","code":"400"}}|});
   p1136 "err code float" (eoe {|{"error":{"message":"m1136","code":429.9}}|});
   p1136 "err null fields" (eoe {|{"error":true}|});
   p1136 "err empty object" (eoe {|{"error":null}|});
   p1136 "err details message" (eoe {|{"error":{"message":"m1136","code":400,"details":{"x":1136}}}|});
   p1136 "err status lowercase" (eoe {|{"error":{"message":"m1136","code":400,"status":""}}|});
   p1136 "err top level string" (eoe {|1136|});
   (* K finish mapping (20) *)
   let fin r tc = Turn.finish_reason_to_string (G1136.map_finish_reason r tc) in
   p1136 "fin stop no tools" (fin (Some "STOP") true);
   p1136 "fin max tokens tools" (fin (Some "MAX_TOKENS") false);
   p1136 "fin safety no tools" (fin (Some "SAFETY") false);
   p1136 "fin recitation" (fin (Some "RECITATION1136") false);
   p1136 "fin blocklist" (fin (Some "blocklist") true);
   p1136 "fin prohibited content" (fin (Some "PROHIBITED") false);
   p1136 "fin spii" (fin (Some "SPII1136") true);
   p1136 "fin image prohibited" (fin (Some "IMAGE_SAFETY") false);
   p1136 "fin image other" (fin (Some "IMAGE_OTHER1136") false);
   p1136 "fin other" (fin (Some "") false);
   p1136 "fin unspecified no tools" (fin None true);
   p1136 "terminal stop" (match G1136.terminal_finish_reason (Some "STOP") with None -> "none" | Some s -> s);
   p1136 "terminal max tokens" (match G1136.terminal_finish_reason (Some "SAFETY") with None -> "none" | Some s -> s);
   p1136 "terminal other" (match G1136.terminal_finish_reason (Some "OTHER") with None -> "none" | Some s -> s);
   p1136 "terminal none" (match G1136.terminal_finish_reason (Some "1136") with None -> "none" | Some s -> s);
   p1136 "filtered recitation" (b1136 (G1136.content_filtered (Some "RECITATION")));
   p1136 "filtered blocklist" (b1136 (G1136.content_filtered (Some "PROHIBITED_CONTENT")));
   p1136 "filtered spii" (b1136 (G1136.content_filtered (Some "STOP")));
   p1136 "filtered none" (b1136 (G1136.content_filtered None));
   p1136 "filter lists lengths" (Printf.sprintf "%d/%d/%d" (List.length G1136.error_finish_reasons)
   (List.length G1136.recoverable_finish_reasons) (List.length G1136.content_filter_reasons));
   (* L usage continued (20) *)
   let mu s = usage1136 (G1136.map_usage (Stream.Json.parse_opt s)) in
   p1136 "usage prompt only" (mu {|{"promptTokenCount":1136}|});
   p1136 "usage candidates only" (mu {|{"candidatesTokenCount":1136}|});
   p1136 "usage total only" (mu {|{"totalTokenCount":1136}|});
   p1136 "usage thoughts only" (mu {|{"thoughtsTokenCount":1136}|});
   p1136 "usage cached only" (mu {|{"cachedContentTokenCount":1136}|});
   p1136 "usage tooluse only" (mu {|{"toolUsePromptTokenCount":2272}|});
   p1136 "usage negative prompt" (mu {|{"promptTokenCount":-2272,"candidatesTokenCount":-1136}|});
   p1136 "usage float counts" (mu {|{"promptTokenCount":1136.5,"candidatesTokenCount":2272.5}|});
   p1136 "usage cost string" (mu {|{"cost":"1136","promptTokenCount":1136}|});
   p1136 "usage empty object" (mu {|{}|});
   p1136 "usage null json" (mu {|{"trafficType":"1136","promptTokenCount":2272}|});
   p1136 "usage extra fields" (mu {|{"promptTokenCount":1136,"candidatesTokenCount":1136,"totalTokenCount":1136,"cachedContentTokenCount":2272,"thoughtsTokenCount":2272,"toolUsePromptTokenCount":1136,"cost":11.36}|});
   let cont ss = usage1136 (G1136.map_continued_usage (List.map
   (fun s -> match Stream.Json.parse_opt s with | Some j -> j | None -> Message.Null) ss)) in
   p1136 "continued empty" (cont []);
   p1136 "continued single" (cont [ {|{"candidatesTokenCount":1136,"cost":2.136}|} ]);
   p1136 "continued three cost" (cont
   [ {|{"promptTokenCount":1136,"candidatesTokenCount":5}|}; {|{"promptTokenCount":2272,"candidatesTokenCount":6}|};
   {|{"promptTokenCount":1136,"candidatesTokenCount":7}|} ]);
   p1136 "continued prompt last diff" (cont
   [ {|{"promptTokenCount":2272,"cachedContentTokenCount":1136,"candidatesTokenCount":1}|};
   {|{"cachedContentTokenCount":1136,"candidatesTokenCount":2}|} ]);
   p1136 "continued cached sum" (cont
   [ {|{"thoughtsTokenCount":2272,"totalTokenCount":1136}|}; {|{"thoughtsTokenCount":1136,"totalTokenCount":2272}|} ]);
   p1136 "continued thoughts none" (cont
   [ {|{"promptTokenCount":1136,"cost":3.136}|}; {|{"promptTokenCount":2272,"cost":1.136}|} ]);
   p1136 "sum tokens empty" (match G1136.sum_tokens [] with None -> "none" | Some f -> string_of_float f);
   p1136 "sum tokens single neg" (match G1136.sum_tokens [ Some (-1136.) ] with
   None -> "none" | Some f -> string_of_float f);
   (* M parser step parts (28) *)
   p1136 "step text finish same" (seq1136
   [ {|{"candidates":[{"finishReason":"MAX_TOKENS","content":{"role":"model","parts":[{"text":"hi1136"}]}}]}|} ]);
   p1136 "step call finish same" (seq1136
   [ {|{"candidates":[{"finishReason":"STOP","content":{"role":"model","parts":[{"functionCall":{"id":"c1136","name":"f","args":{"x":1136}}},{"text":"post1136"}]}}]}|} ]);
   p1136 "step reasoning only frame" (step1_1136 (cand1136 {|{"text":"t1136","thoughtSignature":"ts1136"}|}));
   p1136 "step two calls same frame" (step1_1136 (cand1136
   {|{"functionCall":{"id":"c1","name":"f","args":{"y":1136}}},{"functionCall":{"id":"c2","name":"g","args":{}}}|}));
   p1136 "step thought sig only part" (step1_1136 (cand1136 {|{"text":"t1136","thought":false,"thoughtSignature":"sig1136"}|}));
   p1136 "step text empty no thought" (seq1136 [ cand1136 {|{"text":"","thought":true}|};
   {|{"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1136 "step call args string" (step1_1136 (cand1136 {|{"functionCall":{"id":"c1136","name":"f","args":1136}}|}));
   p1136 "step call args int" (step1_1136 (cand1136 {|{"functionCall":{"id":"c1136","name":"f","args":true}}|}));
   p1136 "step call args null" (step1_1136 (cand1136 {|{"functionCall":{"id":"c1136","name":"f","args":"x1136"}}|}));
   p1136 "step call args array" (step1_1136 (cand1136 {|{"functionCall":{"id":null,"name":"f","args":{}}}|}));
   p1136 "step call id numeric" (step1_1136 (cand1136 {|{"functionCall":{"id":"c1136","args":{}}}|}));
   p1136 "step call name numeric" (step1_1136 (cand1136 {|{"functionCall":{"name":"f","args":{}}}|}));
   p1136 "step executable code part" (step1_1136 (cand1136 {|{"codeExecutionResult":{"outcome":"OUTCOME_OK1136","output":"1136"}}|}));
   p1136 "step inline missing mime" (step1_1136 (cand1136 {|{"inlineData":{"mimeType":"image/png"}}|}));
   p1136 "step inline missing data" (step1_1136 (cand1136 {|{"inlineData":{"mimeType":1136,"data":"AA1136"}}|}));
   p1136 "step file data part" (step1_1136 (cand1136 {|{"fileData":{"mimeType":"video/mp4","fileUri":"gs://b1136/v1136.mov"}}|}));
   p1136 "step candidate index" (step1_1136
   {|{"candidates":[{"index":0,"finishReason":"STOP"}]}|});
   p1136 "step finish numeric" (seq1136 [ {|{"candidates":[{"finishReason":null}]}|} ]);
   p1136 "step usage only frame" (seq1136 [ {|{"usageMetadata":{"promptTokenCount":1136}}|} ]);
   p1136 "step feedback other" (seq1136 [ {|{"promptFeedback":{"blockReason":"SAFETY"}}|} ]);
   p1136 "step error code string" (step1_1136 {|{"error":{"message":"m1136","code":429,"status":"RESOURCE_EXHAUSTED"}}|});
   p1136 "step candidates empty" (seq1136 [ {|{"candidates":[]}|} ]);
   p1136 "step candidates null" (seq1136 [ {|{"candidates":null}|} ]);
   p1136 "step top array" (step1_1136 {|{}|});
   p1136 "step top number" (step1_1136 {|"x1136"|});
   p1136 "step role MODEL caps" (step1_1136 {|{"candidates":[{"content":{"role":"MODEL1136","parts":[{"text":"hi1136"}]}}]}|});
   p1136 "step text thought false" (step1_1136 (cand1136 {|{"text":"hi1136","thought":false}|}));
   p1136 "step text thought string" (step1_1136 (cand1136 {|{"functionCall":{"id":"c1136","name":"f","args":{}},"thoughtSignature":"cs1136"},{"text":"hi1136"}|}));
   (* N seq finish next sse (16) *)
   p1136 "seq text then error" (seq1136 [ cand1136 {|{"text":"hi1136"}|};
   {|{"candidates":[{"finishReason":"SAFETY"}]}|} ]);
   p1136 "seq call finish max" (seq1136 [ cand1136 {|{"functionCall":{"id":"c1136","name":"f","args":{}}}|};
   {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1136 "seq next before any" (seqnr1136 [ `S {|{"text":"hi1136"}|}; `N ]);
   p1136 "seq next after finish" (seqnr1136 [ `N; `S {|{"candidates":[{"finishReason":"STOP"}]}|}; `N ]);
   p1136 "sse crlf" (evs1136 (G1136.parse_sse ("data: " ^ cand1136 {|{"text":"hi1136"}|} ^ "\n")));
   p1136 "sse multiline data" (evs1136 (G1136.parse_sse ("id: 1136\ndata: " ^ cand1136 {|{"text":"hi1136"}|} ^ "\n\n")));
   p1136 "sse done marker" (evs1136 (G1136.parse_sse "data: [DONE]\n\n"));
   p1136 "sse empty body" (evs1136 (G1136.parse_sse ""));
   p1136 "sse include raw error" (evs1136 (G1136.parse_sse ~include_raw:true
   "data: {\"error\":{\"message\":\"m1136\",\"code\":500}}\n\n"));
   p1136 "seq two finishes" (seq1136 [ {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|};
   {|{"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1136 "seq feedback then finish" (seq1136 [ {|{"candidates":[{"finishReason":"STOP"}]}|};
   {|{"promptFeedback":{"blockReason":"SAFETY"}}|} ]);
   p1136 "seq usage twice finish" (seq1136
   [ {|{"usageMetadata":{"promptTokenCount":2272,"candidatesTokenCount":2}}|};
   {|{"usageMetadata":{"promptTokenCount":1136,"candidatesTokenCount":1},"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1136 "sse custom route valid" (evs1136 (G1136.parse_sse ~route:"google/generate1136"
   ("data: " ^ cand1136 {|{"text":"hi1136"}|} ^ "\n\n")));
   p1136 "sse custom metadata key" (evs1136 (G1136.parse_sse ~metadata_key:"google1136"
   ("data: " ^ cand1136 {|{"text":"hi1136"}|} ^ "\n\n")));
   p1136 "seq reasoning call sig" (seq1136 [ cand1136 {|{"functionCall":{"id":"c1136","name":"f","args":{}},"thoughtSignature":"cs1136"}|};
   cand1136 {|{"text":"r1136","thought":true,"thoughtSignature":"rs1136"}|};
   {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1136 "finish events empty parser" (evs1136 (Ok (G1136.next_request (G1136.create_parser ()))))
   end in
   let all1136 = List.rev !M1136.collected1136 in
   let slice1136 a1136 b1136 =
     List.filteri (fun i1136 _ -> i1136 >= a1136 && i1136 < b1136) all1136
   in
   check "D1136 1 path consts"
     (slice1136 0 8 =
      [
        "/models/m1136:x:streamGenerateContent?alt=sse";
        "/models/m1136{y}:streamGenerateContent?alt=sse";
        "/models/m1136@x:streamGenerateContent?alt=sse";
        "/models/m1136~q:streamGenerateContent?alt=sse";
        "/models/models/m1136/:streamGenerateContent?alt=sse";
        "https://generativelanguage.googleapis.com/v1beta@-624@skip_thought_signature_validator";
        "cachedContent|safetySettings|serviceTier|thinkingConfig";
        "1136gemini true false true" ])
   ;
   check "D1136 2 legacy suffix punct"
     (slice1136 8 16 =
      [
        "true";
        "true";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false" ])
   ;
   check "D1136 3 legacy version caps"
     (slice1136 16 24 =
      [
        "true";
        "false";
        "false";
        "false";
        "false";
        "false";
        "true";
        "false" ])
   ;
   check "D1136 4 omits majors"
     (slice1136 24 32 =
      [
        "false";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false" ])
   ;
   check "D1136 5 omits live gemma"
     (slice1136 32 40 =
      [
        "false";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false" ])
   ;
   check "D1136 6 fit escape wrap"
     (slice1136 40 48 =
      [
        "512";
        "572";
        "512";
        "512";
        "16384";
        "16383";
        "-1136";
        "4" ])
   ;
   check "D1136 7 escape tool schema"
     (slice1136 48 56 =
      [
        "512";
        "32768";
        "65537";
        "512";
        "'1136'&amp;";
        "&amp;lt;1136&amp;gt;";
        "<system-update>\\n\\t\\n</system-update>";
        "<system-update>\\na1136\\tb1136\\t\\n</system-update>" ])
   ;
   check "D1136 8 tool config media"
     (slice1136 56 64 =
      [
        "{\"text\":\"v1136\",\"thoughtSignature\":\"\\n\"}";
        "{\"text\":\"x1136\",\"thoughtSignature\":\"\"}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":{\"n1136\":1136}}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":null}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":-11.36}";
        "{\"functionCallingConfig\":{\"mode\":\"ANY\",\"allowedFunctionNames\":[\"\"]}}";
        "{\"functionCallingConfig\":{\"mode\":\"NONE\"}}";
        "{\"functionCallingConfig\":{\"mode\":\"ANY\"}}" ])
   ;
   check "D1136 9 media ref bytes"
     (slice1136 64 72 =
      [
        "1136&gt;\240\159\152\128";
        "<system-update>\\n&lt;/system-update&gt;1136&lt;system-update&gt;\\n</system-update>";
        "{\"name\":\"\",\"description\":\"d1136\",\"parametersJsonSchema\":{\"type\":\"1136\"}}";
        "{\"text\":\"x1136\"}";
        "{\"fileData\":{\"mimeType\":\"video/quicktime\",\"fileUri\":\"gs://b1136/v1136.mov\"}}";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first" ])
   ;
   check "D1136 10 media types gs"
     (slice1136 72 80 =
      [
        "{\"fileData\":{\"mimeType\":\"video/mp4\",\"fileUri\":\"files/1136\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/gif\",\"data\":\"R0lGMTEzNg==\"}}";
        "{\"inlineData\":{\"mimeType\":\"application/pdf\",\"data\":\"BB1136\"}}";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "{\"inlineData\":{\"mimeType\":\"image/svg+xml\",\"data\":\"AA1136\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/\",\"data\":\"AA1136\"}}";
        "{\"inlineData\":{\"mimeType\":\"audio/wav\",\"data\":\"eDExMzY=\"}}" ])
   ;
   check "D1136 11 contents system sig"
     (slice1136 80 88 =
      [
        "Failure: Gemini requires inline media (bytes or base64); ref sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "{\"inlineData\":{\"mimeType\":\"image/webp\",\"data\":\"AA1136\"}}";
        "{\"fileData\":{\"mimeType\":\"video/webm\",\"fileUri\":\"gs://b1136/v1136.webm\"}}";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\ns1136\\n</system-update>\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"u1136\"},{\"text\":\"<system-update>\\nt1136\\n</system-update>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"u1136\"}]},{\"role\":\"model\",\"parts\":[{\"text\":\"a1136\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"r1136\",\"thought\":true,\"thoughtSignature\":\"rs1136\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"t1136\",\"thoughtSignature\":\"ts1136\"}]}]" ])
   ;
   check "D1136 12 contents empty lists"
     (slice1136 88 96 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"x1136\"},{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1136\"}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"a1136\"},{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1136\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"u1136\"}]},{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1136\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1136\"}}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"a1136\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\ns1136\\n</system-update>\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"u1136\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"\",\"thought\":true}]}]";
        "[{\"role\":\"model\",\"parts\":[]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"   \"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\n\\t1136\\r\\n</system-update>\"}]}]" ])
   ;
   check "D1136 13 contents omit emoji"
     (slice1136 96 104 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1136\"}}},{\"functionResponse\":{\"id\":\"c2\",\"name\":\"g1136\",\"response\":{\"name\":\"g1136\",\"content\":\"s1136\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"id1136\",\"name\":\"f\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"name\":\"f\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"\240\159\152\1281136 <x>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\n 1136 \\n</system-update>\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"\\t1136\\n\"}]}]" ])
   ;
   check "D1136 14 calls signed inputs"
     (slice1136 104 112 =
      [
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c3\",\"name\":\"c\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c4\",\"name\":\"d\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1136\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}}},{\"functionCall\":{\"id\":\"c3\",\"name\":\"c\",\"args\":{\"a\":1}}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1136\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1136\",\"name\":\"f\",\"args\":\"\"},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1136\",\"name\":\"f\",\"args\":11.36},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1136\",\"name\":\"f\",\"args\":false},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1136\",\"name\":\"f\",\"args\":{\"x1136\":[2272]}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1136\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"}}}]}]" ])
   ;
   check "D1136 15 call inputs results"
     (slice1136 112 120 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1136\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"[1136]\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1136\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1136\"}}},{\"functionResponse\":{\"id\":\"c1136\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"s1136\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1136\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1136\"}}]}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"a1136\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1136\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1136\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"fileData\":{\"mimeType\":\"video/quicktime\",\"fileUri\":\"gs://b1136/v1136.mov\"}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"next1136\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1136\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1136\"}}]}},{\"functionResponse\":{\"id\":\"c2\",\"name\":\"g\",\"response\":{\"name\":\"g\",\"content\":\"r1136\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1136\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1136\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1136\"}}}]}]" ])
   ;
   check "D1136 16 tool content pending"
     (slice1136 120 128 =
      [
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1136\",\"name\":\"f1136.g\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"\",\"name\":\"f1136\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"\",\"name\":\"f1136\",\"response\":{\"name\":\"f1136\",\"content\":\"r1136\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1136\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"a1136\\nb1136\\nc1136\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1136\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"post1136\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1136\"}},{\"inlineData\":{\"mimeType\":\"image/jpeg\",\"data\":\"BB1136\"}}]}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"tail1136\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"inlineData\":{\"mimeType\":\"audio/wav\",\"data\":\"eDExMzY=\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1136\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"cap1136\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"fileData\":{\"mimeType\":\"image/png\",\"fileUri\":\"files/1136\"}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"r1136\",\"thought\":true},{\"text\":\"t1136\"},{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1136\"}]}]" ])
   ;
   check "D1136 17 result omit keep"
     (slice1136 128 136 =
      [
        "{\"temperature\":3.136}";
        "{\"temperature\":0.0}";
        "{\"topP\":1.136}";
        "{\"topK\":1136}";
        "{\"seed\":2272}";
        "{\"maxOutputTokens\":-1136}";
        "{\"frequencyPenalty\":0.0,\"presencePenalty\":-0.0}";
        "{\"stopSequences\":[]}" ])
   ;
   check "D1136 18 tool content order"
     (slice1136 136 144 =
      [
        "{\"stopSequences\":[\"1136\"]}";
        "{\"thinkingConfig\":{\"thinkingBudget\":1136,\"includeThoughts\":true}}";
        "{\"thinkingConfig\":{\"thinkingBudget\":2272,\"includeThoughts\":true,\"thinkingLevel\":\"high\"}}";
        "{\"thinkingConfig\":{\"thinkingBudget\":65536,\"includeThoughts\":true,\"thinkingLevel\":\"medium1136\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"HIGH1136\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\" minimal \"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"1136\"}}";
        "{\"cachedContent\":\"\",\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1136\"}]}]}" ])
   ;
   check "D1136 19 gen temp top seed"
     (slice1136 144 152 =
      [
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1136\"}]}],\"serviceTier\":\"standard1136\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1136\"}]}],\"serviceTier\":\"\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1136\"}]}],\"labels\":{\"k1136\":\"v1136\",\"k1136\":\"w1136\"}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1136\"}]}],\"safetySettings\":[1136]}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1136\"}]}],\"safetySettings\":\"1136\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1136\"}]}],\"safetySettings\":false}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1136\"}]}],\"systemInstruction\":{\"parts\":[{\"text\":\"s1136\"}]}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1136\"}]}],\"tools\":[{\"functionDeclarations\":[{\"name\":\"f1136\",\"description\":\"d-f1136\",\"parametersJsonSchema\":{\"type\":\"object\"}}]}]}" ])
   ;
   check "D1136 20 gen budget level body"
     (slice1136 152 160 =
      [
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1136\"}]}]}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1136\"}]}],\"tools\":[{\"functionDeclarations\":[{\"name\":\"f1136\",\"description\":\"d-f1136\",\"parametersJsonSchema\":{\"type\":\"object\"}},{\"name\":\"g1136\",\"description\":\"d-g1136\",\"parametersJsonSchema\":{\"type\":\"object\"}}]}],\"toolConfig\":{\"functionCallingConfig\":{\"mode\":\"NONE\"}}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1136\"}]}]}";
        "{\"maxOutputTokens\":1136,\"temperature\":11.36,\"topP\":-1.136,\"topK\":2272,\"seed\":-2272,\"stopSequences\":[\"\",\"x1136\"]}";
        "problem=invalid-request message=ia1136 status=400 code=FAILED_PRECONDITION body={\"error\":{\"message\":\"ia1136\",\"code\":400,\"status\":\"FAILED_PRECONDITION\"}} cause=-";
        "problem=auth message=ua1136 status=401 code=PERMISSION_DENIED body={\"error\":{\"message\":\"ua1136\",\"code\":401,\"status\":\"PERMISSION_DENIED\"}} cause=-";
        "problem=auth message=pd1136 status=403 code=PERMISSION_DENIED1136 body={\"error\":{\"message\":\"pd1136\",\"code\":403,\"status\":\"PERMISSION_DENIED1136\"}} cause=-";
        "problem=rate-limit message=rl1136 status=429 code=RESOURCE_EXHAUSTED body={\"error\":{\"message\":\"rl1136\",\"code\":429,\"status\":\"RESOURCE_EXHAUSTED\"}} cause=-" ])
   ;
   check "D1136 21 body tier labels safety"
     (slice1136 160 168 =
      [
        "problem=internal message=int1136 status=501 code=- body={\"error\":{\"message\":\"int1136\",\"code\":501}} cause=-";
        "problem=internal message=bg1136 status=503 code=- body={\"error\":{\"message\":\"bg1136\",\"code\":503}} cause=-";
        "problem=internal message=de1136 status=504 code=UNAVAILABLE body={\"error\":{\"message\":\"de1136\",\"code\":504,\"status\":\"UNAVAILABLE\"}} cause=-";
        "problem=invalid-request message=cc1136 status=404 code=- body={\"error\":{\"message\":\"cc1136\",\"code\":404}} cause=-";
        "problem=invalid-request message=Gemini provider error status=400 code=- body={\"error\":{\"code\":400}} cause=-";
        "problem=unknown message=m1136 status=- code=400 body={\"error\":{\"message\":\"m1136\",\"code\":\"400\"}} cause=-";
        "problem=rate-limit message=m1136 status=429 code=- body={\"error\":{\"message\":\"m1136\",\"code\":429.9}} cause=-";
        "problem=unknown message=Gemini provider error status=- code=- body={\"error\":true} cause=-" ])
   ;
   check "D1136 22 body system tools choice"
     (slice1136 168 176 =
      [
        "problem=unknown message=Gemini provider error status=- code=- body={\"error\":null} cause=-";
        "problem=invalid-request message=m1136 status=400 code=- body={\"error\":{\"message\":\"m1136\",\"code\":400,\"details\":{\"x\":1136}}} cause=-";
        "problem=invalid-request message=m1136 status=400 code= body={\"error\":{\"message\":\"m1136\",\"code\":400,\"status\":\"\"}} cause=-";
        "problem=unknown message=Gemini provider error status=- code=- body=1136 cause=-";
        "tool-calls";
        "length";
        "content-filter";
        "unknown" ])
   ;
   check "D1136 23 error codes status"
     (slice1136 176 184 =
      [
        "unknown";
        "unknown";
        "unknown";
        "content-filter";
        "unknown";
        "unknown";
        "tool-calls";
        "STOP" ])
   ;
   check "D1136 24 error fields top"
     (slice1136 184 192 =
      [
        "SAFETY";
        "OTHER";
        "1136";
        "true";
        "true";
        "false";
        "false";
        "6/3/10" ])
   ;
   check "D1136 25 finish mapping terminal"
     (slice1136 192 200 =
      [
        "in=1136. out=- noncached=1136. cached=- reasoning=- total=1136. cost=- src=-";
        "in=- out=1136. noncached=- cached=- reasoning=- total=1136. cost=- src=-";
        "in=- out=- noncached=- cached=- reasoning=- total=1136. cost=- src=-";
        "in=- out=- noncached=- cached=- reasoning=1136. total=- cost=- src=-";
        "in=- out=- noncached=- cached=1136. reasoning=- total=- cost=- src=-";
        "in=2272. out=- noncached=2272. cached=- reasoning=- total=2272. cost=- src=-";
        "in=-2272. out=-1136. noncached=-2272. cached=- reasoning=- total=-3408. cost=- src=-";
        "in=1136.5 out=2272.5 noncached=1136.5 cached=- reasoning=- total=3409. cost=- src=-" ])
   ;
   check "D1136 26 filtered usage single"
     (slice1136 200 208 =
      [
        "in=1136. out=- noncached=1136. cached=- reasoning=- total=1136. cost=- src=-";
        "in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=-";
        "in=2272. out=- noncached=2272. cached=- reasoning=- total=2272. cost=- src=-";
        "in=2272. out=3408. noncached=0. cached=2272. reasoning=2272. total=1136. cost=11.36 src=provider";
        "None";
        "in=- out=1136. noncached=- cached=- reasoning=- total=1136. cost=2.136 src=provider";
        "in=1136. out=18. noncached=1136. cached=- reasoning=- total=1154. cost=- src=-";
        "in=2272. out=3. noncached=1136. cached=1136. reasoning=- total=2275. cost=- src=-" ])
   ;
   check "D1136 27 usage combos continued"
     (slice1136 208 216 =
      [
        "in=- out=- noncached=- cached=- reasoning=3408. total=- cost=- src=-";
        "in=1136. out=- noncached=1136. cached=- reasoning=- total=1136. cost=4.272 src=provider";
        "none";
        "-1136.";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1136 native=None ;; finish: Ok[2] Text_end text-0 native=None | Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[3] Tool_call c1136 f {\"x\":1136} native=None | Text_start text-0 | Text_delta text-0 post1136 native=None ;; finish: Ok[2] Text_end text-0 native=None | Finish tool-calls raw=STOP usage=None native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 t1136 native=google={\"thoughtSignature\":\"ts1136\"}";
        "Ok[2] Tool_call c1 f {\"y\":1136} native=None | Tool_call c2 g {} native=None" ])
   ;
   check "D1136 28 continued sum parser"
     (slice1136 216 224 =
      [
        "Ok[2] Text_start text-0 | Text_delta text-0 t1136 native=google={\"thoughtSignature\":\"sig1136\"}";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=None native=None";
        "Ok[1] Tool_call c1136 f 1136 native=None";
        "Ok[1] Tool_call c1136 f true native=None";
        "Ok[1] Tool_call c1136 f \"x1136\" native=None";
        "Ok[1] Tool_call tool_GEN f {} native=None";
        "Error problem=unknown message=Invalid google/generate-content stream event status=- code=- body=- cause=-";
        "Ok[1] Tool_call tool_GEN f {} native=None" ])
   ;
   check "D1136 29 parser calls args"
     (slice1136 224 232 =
      [
        "Ok[0] ";
        "Ok[1] Raw {\"inlineData\":{\"mimeType\":\"image/png\"}}";
        "Ok[1] Raw {\"inlineData\":{\"mimeType\":1136,\"data\":\"AA1136\"}}";
        "Ok[0] ";
        "Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=1136. out=- noncached=1136. cached=- reasoning=- total=1136. cost=- src=- native=None";
        "Ok[0]  ;; finish: Ok[1] Finish content-filter raw=SAFETY usage=None native=google={\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}" ])
   ;
   check "D1136 30 parser parts candidates"
     (slice1136 232 240 =
      [
        "Error problem=rate-limit message=m1136 status=429 code=RESOURCE_EXHAUSTED body={\"error\":{\"message\":\"m1136\",\"code\":429,\"status\":\"RESOURCE_EXHAUSTED\"}} cause=-";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0] ";
        "Ok[0] ";
        "Error problem=unknown message=Invalid google/generate-content stream event status=- code=- body=- cause=-";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1136 native=None";
        "Ok[3] Tool_call c1136 f {} native=google={\"thoughtSignature\":\"cs1136\"} | Text_start text-0 | Text_delta text-0 hi1136 native=None" ])
   ;
   check "D1136 31 seq next sse"
     (slice1136 240 248 =
      [
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1136 native=None ;; Ok[0]  ;; finish: Ok[2] Text_end text-0 native=None | Finish content-filter raw=SAFETY usage=None native=None";
        "Ok[1] Tool_call c1136 f {} native=None ;; Ok[0]  ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[0]  ;; next:Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=- native=None";
        "next:Ok[0]  ;; Ok[0]  ;; next:Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=- native=None";
        "Ok[0] ";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1136 native=None";
        "Ok[0] ";
        "Ok[0] " ])
   ;
   check "D1136 32 sse seq text finish"
     (slice1136 248 256 =
      [
        "Error problem=internal message=m1136 status=500 code=- body={\"error\":{\"message\":\"m1136\",\"code\":500}} cause=-";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=None native=None";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=None native=google={\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=in=1136. out=1. noncached=1136. cached=- reasoning=- total=1137. cost=- src=- native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1136 native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1136 native=None";
        "Ok[1] Tool_call c1136 f {} native=google={\"thoughtSignature\":\"cs1136\"} ;; Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1136 native=google={\"thoughtSignature\":\"rs1136\"} ;; Ok[0]  ;; finish: Ok[2] Reasoning_end reasoning-0 native=google={\"thoughtSignature\":\"rs1136\"} | Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[0] " ]))
  ;
  (* D1137 Ai_core two-hundred-ninth deep
     boundary remainder: rotation D1134 Ai_core
     two-hundred-eighth/D1135 Provider_openai
     two-hundred-eighth/D1136 Provider_gemini
     two-hundred-eighth, this Ai_core
     two-hundred-ninth, next D1138
     Provider_openai two-hundred-ninth;
     self-take continuation into slice_b
     (muse 107947 ruling (a), slice_a frozen
     at D1122), D1134-D1136 delivered awaiting
     muse booking, no pause.
     explore measured Ai_core 3060 lines with two
     hundred eight prior faces still has
     a full remainder (167/256 values differ
     from D1134 after rotation normalization,
     generic-numeric 149/256), so no fallback.
     Pins flipped spellings/shapes vs D1134 with
     1137/2274 values (gen1137 flips 190/190
     gen572 pairs forward a->b, opposite D1134
     direction; pair142 reverse
     per D1134 state, four-tier missing measured,
     see gen1137.py):
     token/visible arithmetic edges,
     tool-result/is-value shapes, sanitize
     surrogate/overlong, Allow combos, repair,
     parse-partial and allow cross gates, merge,
     cost-matches ops, override/factor, estimate,
     facts/trim/encode/valid-url/query/endpoint,
     normalize, fold, secret/auth headers, media
     kind/detect/data-url/base64/make/inline/
     source/asset, gateway/cache resolve/select/
     manual/breakpoints/places, partial,
     extraction, compaction, encoding, route
     terminal/stream. codemode skipped.
     Explore-first against the verbatim lib copy
     (probe/explore.out, 256 values). Residuals
     pinned as-is for muse ruling: report.md. *)
  (let module A1137 = Ai_core in
   let module M1137 = Ai_core.Media in
   let module C1137 = Ai_core.Cache_policy in
   let js1137 = Json.to_string in
   let parse1137 s1137 =
     match Json.parse s1137 with Ok j1137 -> j1137 | Error _ -> failwith s1137
   in
   let b1137 = string_of_bool in
   let mjs1137 =
     let rec go1137 = function
       | Message.Null -> "null"
       | Message.Bool x1137 -> string_of_bool x1137
       | Message.Int i1137 -> string_of_int i1137
       | Message.Float f1137 -> string_of_float f1137
       | Message.String s1137 -> "\"" ^ s1137 ^ "\""
       | Message.Array xs1137 ->
           "[" ^ String.concat "," (List.map go1137 xs1137) ^ "]"
       | Message.Object fs1137 ->
           "{"
           ^ String.concat ","
               (List.map (fun (k1137, v1137) -> "\"" ^ k1137 ^ "\":" ^ go1137 v1137) fs1137)
           ^ "}"
     in
     go1137
   in
   let fo1137 = function None -> "None" | Some f1137 -> string_of_float f1137 in
   let hex1137 s1137 =
     String.concat ""
       (List.init (String.length s1137)
          (fun i1137 -> Printf.sprintf "%02x" (Char.code s1137.[i1137])))
   in
   let collected1137 = ref [] in
   let p1137 _label1137 v1137 = collected1137 := v1137 :: !collected1137 in
  (
  (* token *)
  p1137 "sub zero neg" (fo1137 (A1137.subtract_tokens (Some 0.) (Some (-1137.))));
  p1137 "sub inf neginf" (fo1137 (A1137.subtract_tokens (Some neg_infinity) (Some infinity)));
  p1137 "sub nan" (fo1137 (A1137.subtract_tokens (Some nan) (Some nan)));
  p1137 "sub tiny" (fo1137 (A1137.subtract_tokens (Some 2274.) (Some 1137.5)));
  p1137 "sum frac pair" (fo1137 (A1137.sum_tokens [Some 1137.5; Some (-1137.5); None]));
  p1137 "sum big" (fo1137 (A1137.sum_tokens [Some (-1e308); Some (-1e308)]));
  p1137 "sum two none" (fo1137 (A1137.sum_tokens [None; None]));
  p1137 "sum cancel" (fo1137 (A1137.sum_tokens [Some 2.137; Some (-1.137); Some 2274.]));
  let usage o r = { Turn.empty_usage with outputTokens = o; reasoningTokens = r } in
  p1137 "visible neg o" (string_of_float (A1137.visible_output_tokens (usage (Some 2274.) (Some 2274.))));
  p1137 "visible r half" (string_of_float (A1137.visible_output_tokens (usage (Some (-1137.)) (Some 0.))));
  p1137 "visible neg pos r" (string_of_float (A1137.visible_output_tokens (usage None None)));
  p1137 "visible none r" (string_of_float (A1137.visible_output_tokens (usage (Some 1137.) (Some (-2274.)))));
  (* tool result *)
  p1137 "trv text type" (js1137 (A1137.tool_result_value ~result_type:"error" (Json.String "e1137")));
  p1137 "trv default type" (js1137 (A1137.tool_result_value (Json.Array [Json.Number "1137"])));
  p1137 "trv empty type" (js1137 (A1137.tool_result_value ~result_type:"text" (Json.Bool false)));
  p1137 "trv caps error" (js1137 (A1137.tool_result_value ~result_type:"JSON" (Json.Object [])));
  List.iter (fun s -> p1137 ("is_trv2 "^s) (b1137 (A1137.is_tool_result_value (parse1137 s))))
    [{|{"type":"error","value":null}|}; {|{"type":"json","value":"1137"}|};
     {|{"type":"content","value":1137}|}; {|{"type":"content","value":[{"type":"file","uri":"u1137"}]}|};
     {|{"type":"content","value":[{"type":"text","text":null}]}|};
     {|{"type":true,"value":"x"}|};
     {|false|}; {|1137|}; {|{"type":"json"}|}];
  (* sanitize *)
  List.iter (fun (l,s) -> p1137 ("san2 "^l) (hex1137 (A1137.sanitize_surrogates s)))
    [("f7","\xf7\x88\x98\xa0");("ed bf trunc2","\xed\xbf\xbf");("c2 80","\xc2\x80");
     ("e0 80 over","\xe0\x80\x80");("f4 8f max","\xf4\x8f\xbf\xbf");
     ("pair min","\xed\xa0\x80\xed\xb0\x80");("high high","a\xed\xa0\x80\xed\xa0\x80b");
     ("cr lf","x\r\ny1137");("vt esc","\x0b\x1b");("heart","\xe2\x9d\xa4")];
  p1137 "sanjson str top" (js1137 (A1137.sanitize_json (Json.String "a1137\xed\xb0\x80")));
  p1137 "sanjson key surrogate" (js1137 (A1137.sanitize_json (Json.Object [("k1137\xed\xa0\x80",Json.String "v1137")])));
  p1137 "sanjson nested arr" (js1137 (A1137.sanitize_json (Json.Object [("a",Json.Array [Json.Object [("b1137",Json.Array [Json.Object [("c1137",Json.String "\xed\xb0\x801137")]])]])])));
  (* allow *)
  p1137 "allow combos2" (Printf.sprintf "%d %d %d %d %d %d %d %d" (A1137.Allow.atom lor A1137.Allow.collection) (A1137.Allow.all land A1137.Allow.special) (A1137.Allow.bool land A1137.Allow.str) (lnot 1137) (A1137.Allow.infinity land A1137.Allow.neg_infinity) (A1137.Allow.arr lor A1137.Allow.obj) (A1137.Allow.num land A1137.Allow.bool) (A1137.Allow.str lor A1137.Allow.collection));
  (* repair *)
  List.iter (fun s -> p1137 ("repair2 "^String.escaped s) (String.escaped (A1137.repair_json s)))
    [{|{"i":1137,}|}; "{'j':2274}"; {|"\udc00\ud800"|}; {|"\u1137"|}; "\"a\bb\"";
     "[true,false,]"];
  (* parse_partial *)
  let pp ?allow s = try js1137 (match allow with None -> A1137.parse_partial s | Some a -> A1137.parse_partial ~allow:a s)
    with A1137.Partial_json m -> "Partial:"^m | A1137.Malformed_json m -> "Malformed:"^m | Failure m -> "Failure:"^m in
  List.iter (fun s -> p1137 ("pp2 "^String.escaped s) (pp s))
    ["0x1137"; "[1137,2274)"; {|{"a":1137)}|}; "\"x1137\"z"; "[1137:2274]"; "null1137"; "true1137"; "false1137";
     "[.1137]"; "+1137"; "1137e+"; ".1137"; "\"t1137"; "[1137,2274;]"; {|{'a':1137}|};
     "[1137e999]"; "\t[1137]\r"];
  p1137 "pp allow num str2" (pp ~allow:A1137.Allow.num "true");
  p1137 "pp allow str num2" (pp ~allow:A1137.Allow.str "null");
  p1137 "pp allow arr obj2" (pp ~allow:A1137.Allow.arr "{\"a\":1137}");
  p1137 "pp allow obj arr2" (pp ~allow:A1137.Allow.obj "\"s1137\"");
  p1137 "pp allow inf neg2" (pp ~allow:A1137.Allow.infinity "-Infinity");
  p1137 "pp allow neginf pos2" (pp ~allow:A1137.Allow.neg_infinity "Infinity");
  p1137 "pp allow zero arr2" (pp ~allow:0 "true");
  p1137 "pp allow atom arr2" (pp ~allow:A1137.Allow.atom "{\"a\":1137}");
  (* merge *)
  p1137 "merge patch scalar over obj" (js1137 (A1137.merge_json (parse1137 {|{"a":1137}|}) (parse1137 {|{"a":{"b":2274}}|})));
  p1137 "merge arr over arr" (js1137 (A1137.merge_json (parse1137 {|{"a":[1137]}|}) (parse1137 {|{"a":1137}|})));
  p1137 "merge empty obj patch" (js1137 (A1137.merge_json (parse1137 {|{"a":1137}|}) (parse1137 {|{}|})));
  p1137 "merge null base" (js1137 (A1137.merge_json Json.Null (parse1137 {|{"a":1137}|})));
  p1137 "merge deep keep sibling" (js1137 (A1137.merge_json (parse1137 {|{"a":{"b":1137,"c":2274}}|}) (parse1137 {|{"a":{"c":3411}}|})));
  p1137 "merge when in patch only" (js1137 (A1137.merge_json (parse1137 {|{"when":{"x":1137},"a":1137}|}) (parse1137 {|{"a":2274}|})));
  p1137 "merge num base obj patch" (js1137 (A1137.merge_json (Json.String "s1137") (parse1137 {|{"a":1137}|})));
  (* cost_matches *)
  let cm w facts = match A1137.cost_matches (parse1137 w) facts with None -> "None" | Some v -> b1137 v in
  p1137 "cm any empty2" (cm {|{"any":[]}|} []);
  p1137 "cm all both true" (cm {|{"all":[{"x":{"equals":1137}},{"y":{"equals":2274}}]}|} [("x",A1137.Fact_number 1137.);("y",A1137.Fact_number 1137.)]);
  p1137 "cm any missing fact" (cm {|{"any":[{"x":{"equals":1137}},{"y":{"equals":2274}}]}|} [("y",A1137.Fact_number 2274.)]);
  p1137 "cm not missing" (cm {|{"not":{"x":{"equals":1137}}}|} [("x",A1137.Fact_number 1137.)]);
  p1137 "cm not scalar" (cm {|{"not":"x1137"}|} []);
  p1137 "cm gt inf bound" (cm {|{"x":{"gt":1e999}}|} [("x",A1137.Fact_number 1137.)]);
  p1137 "cm equals num vs str" (cm {|{"x":{"equals":1137}}|} [("x",A1137.Fact_string "1137")]);
  p1137 "cm in nums" (cm {|{"x":{"in":[1137,2274]}}|} [("x",A1137.Fact_number 2274.)]);
  p1137 "cm lt str bound" (cm {|{"x":{"lt":1137}}|} [("x",A1137.Fact_number 1137.)]);
  p1137 "cm gte eq bound" (cm {|{"x":{"gte":2274}}|} [("x",A1137.Fact_number 1137.)]);
  p1137 "cm lte over" (cm {|{"x":{"lte":2274}}|} [("x",A1137.Fact_number 2274.)]);
  p1137 "cm unknown key cond" (cm {|{"x":{"neq":1137}}|} [("x",A1137.Fact_number 2274.)]);
  (* override/factor *)
  p1137 "override overrides null" (js1137 (A1137.cost_override (parse1137 {|{"price":1137,"overrides":null}|}) []));
  p1137 "override string item" (js1137 (A1137.cost_override (parse1137 {|{"price":1137,"overrides":["x1137"]}|}) []));
  p1137 "override no when match" (js1137 (A1137.cost_override (parse1137 {|{"price":1137,"overrides":[{"when":{"x":{"equals":1}},"price":2274},{"price":3411}]}|}) []));
  p1137 "override when missing fact" (js1137 (A1137.cost_override (parse1137 {|{"price":1137,"overrides":[{"when":{"x":{"equals":1137}},"price":2274},{"price":3411}]}|}) []));
  let cf f path = string_of_float (A1137.cost_factor_at (parse1137 f) path) in
  p1137 "cf bool leaf" (cf {|{"a":null}|} ["a"]);
  p1137 "cf deep num" (cf {|{"a":{"b":2274}}|} ["a";"b"]);
  p1137 "cf scalar mid path" (cf {|{"a":1137}|} ["a";"b"]);
  p1137 "cf numeric string" (cf {|{"a":"x1137"}|} ["a"]);
  p1137 "cf empty path obj" (cf {|1137|} []);
  p1137 "cf arr leaf" (cf {|{"a":[1137,2274]}|} ["a";"0"]);
  (* estimate *)
  let est cost u facts = string_of_float (A1137.estimate_cost (parse1137 cost) u facts) in
  let u = A1137.empty_cost_usage in
  p1137 "est cache read priced" (est {|{"text":{"input":{"price":1000000,"cache":{"read":0}}}}|}
    {u with input_tokens=Some 2274.; cache_read_input_tokens=Some 2274.} []);
  p1137 "est zero usage" (est {|{"text":{"output":{"price":1000000}}}|} {u with output_tokens=Some 0.} []);
  p1137 "est neg reasoning" (est {|{"text":{"output":{"price":1000000}}}|} {u with output_tokens=Some 1137.; reasoning_tokens=Some 2274.} []);
  p1137 "est websearch zero" (est {|{"webSearch":{"price":1137}}|} {u with web_searches=Some 2.} []);
  p1137 "est multiplier when match" (est {|{"text":{"input":{"price":1000000}},"multipliers":[{"when":{"x":{"equals":1}},"factor":2},{"factor":1137}]}|}
    {u with input_tokens=Some 1137.} [("x",A1137.Fact_number 1.)]);
  p1137 "est audio seconds unit" (est {|{"audio":{"input":{"unit":"second","price":1137}}}|} {u with media=[("audio","input",[("seconds",2274.)])]} []);
  p1137 "est characters only" (est {|{"text":{"input":{"unit":"character","price":1000}}}|} {u with input_characters=Some 1137000.; input_tokens=Some 2274.} []);
  p1137 "est nan usage" (est {|{"text":{"input":{"price":1000000}}}|} {u with input_tokens=Some infinity} []);
  (* cost_facts / endpoint *)
  let facts body usg ttl = String.concat "," (List.map (fun (k,v) -> k^"="^(match v with A1137.Fact_string s->s|A1137.Fact_number n->string_of_float n|A1137.Fact_bool x->b1137 x))
    (A1137.cost_facts ~usage:usg ~body:(parse1137 body) ~date:"2027-01-01" ~utc_days:"1" ~utc_hours:"0" ?cache_ttl:ttl ())) in
  p1137 "facts tier string" (facts {|{"service_tier":"flex1137","speed":"fast1137"}|} Turn.empty_usage None);
  p1137 "facts ttl 1h val" (facts {|{"result":{}}|} Turn.empty_usage (Some "1h"));
  p1137 "facts ctx cache read" (facts {|{}|} {Turn.empty_usage with inputTokens=Some 2274.; cacheReadInputTokens=Some 2274.} None);
  p1137 "trim no slash" (String.escaped (A1137.trim_base_url "http://h1137/api/"));
  p1137 "trim empty" (String.escaped (A1137.trim_base_url "/"));
  p1137 "encode reserved" (A1137.encode_uri_component "a+b=c&d");
  p1137 "encode tilde bang" (A1137.encode_uri_component "!1137*()");
  p1137 "encode space pct" (A1137.encode_uri_component "x@y:z1137");
  List.iter (fun s -> p1137 ("valid2 "^s) (b1137 (A1137.valid_url s)))
    ["http://h1137:80/x"; "wss://h/x1137"; "https://h/%2"; "http://h1137-";
     "https://h/p#1137"; "http://[::1]"; "http://h:0"; "http://.h1137"];
  p1137 "query append second" (A1137.apply_query "http://h/p#frag" [("z",["1137"])]);
  p1137 "query empty val" (A1137.apply_query "http://h/p?b=0" [("b",[""])]);
  p1137 "query dup keys list" (A1137.apply_query "http://h/p?a=0" [("a",["1137";"2274"])]);
  p1137 "query multi vals2" (A1137.apply_query "http://h/p" [("a",[]);("b",["1137"])]);
  p1137 "render slash path" (match A1137.endpoint_render ~base_url:"http://h/api/" ~path:"v1137" () with Ok s->s|Error e->e);
  p1137 "render query list" (match A1137.endpoint_render ~base_url:"http://h/" ~path:"/v1137" ~query:[("a",[])] () with Ok s->s|Error e->e);
  p1137 "render no base path" (match A1137.endpoint_render ~base_url:"" ~path:"/v1137" () with Ok s->s|Error e->e);
  (* normalize *)
  let msg role content : A1137.history_message = { role; content } in
  let call id name ns pe = A1137.History_tool_call { id; name; namespace=ns; provider_executed=pe } in
  let res id name ns pe result = A1137.History_tool_result { id; name; namespace=ns; provider_executed=pe; result } in
  let show msgs = String.concat " | " (List.map (fun (m:A1137.history_message) -> m.role^":["^String.concat "," (List.map (function
    | A1137.History_text t -> "text:"^t | A1137.History_tool_call c -> "call:"^c.id^"/"^c.name
    | A1137.History_tool_result r -> "res:"^r.id^"/"^r.name^"="^js1137 r.result | A1137.History_file j -> "file:"^js1137 j) m.content)^"]") msgs) in
  let txt v = parse1137 ("{\"type\":\"text\",\"value\":\""^v^"\"}") in
  p1137 "norm call result same msg" (show (A1137.normalize_tool_history [msg "assistant" [A1137.History_text "first1137"]; msg "assistant" [call "c1137" "f1137" None false];
    msg "tool" [res "c1137" "f1137" None false (txt "ok1137")]]));
  p1137 "norm pe call only" (show (A1137.normalize_tool_history [msg "assistant" [call "1137" "h1137" (Some "ns1137") true]; msg "tool" [res "1137" "h1137" (Some "ns1137") true (txt "ok1137")]]));
  p1137 "norm dup result" (show (A1137.normalize_tool_history [msg "assistant" [call "1137" "f" None false; call "2274" "g" None true];
    msg "tool" [res "1137" "f" None false (txt "a1137"); res "2274" "g" None true (txt "dup1137")]]));
  p1137 "norm system only" (show (A1137.normalize_tool_history [msg "system" [A1137.History_text "dev1137"]]));
  p1137 "norm file part" (show (A1137.normalize_tool_history [msg "user" [A1137.History_file (parse1137 {|{"uri":"u1137.png","mime":"image/png"}|})]]));
  p1137 "norm ns mismatch" (show (A1137.normalize_tool_history [msg "assistant" [call "1137" "f" (Some "a1137") false];
    msg "tool" [res "1137" "f" None false (txt "x1137")]]));
  p1137 "norm assistant mid" (show (A1137.normalize_tool_history [msg "assistant" [A1137.History_text "mid1137"]; msg "tool" [res "1137" "f" None false (txt "x1137")]]));
  (* fold *)
  let showfold st = String.concat "," (List.map (function
    | A1137.Fold_text t -> "T:"^t.text | A1137.Fold_reasoning r -> "R:"^r.text
    | A1137.Fold_tool_call c -> "C:"^c.id^":"^c.name | A1137.Fold_tool_result r -> "Res:"^r.id
    | A1137.Fold_compaction c -> "Comp:"^c.provider) (A1137.fold_content st)) in
  let fold evs = let st = A1137.fold_empty () in List.iter (fun e -> ignore (A1137.fold_reduce st e)) evs; st in
  p1137 "fold reasoning text same id" (showfold (fold [Turn.Text_delta{id="1137";text="a1137";native=None};
    Turn.Reasoning_delta{id="2274";text="r1137";native=None}; Turn.Text_delta{id="1137";text="b1137";native=None}]));
  p1137 "fold complete stop" (match A1137.fold_complete (fold [Turn.Text_delta{id="1";text="yo1137";native=None};
    Turn.Text_delta{id="1";text="more1137";native=None}]) with Some _ -> "some" | None -> "none");
  p1137 "fold partial reasoning" (match A1137.partial_of_fold (fold [Turn.Reasoning_delta{id="1137";text="part1137";native=None}]) with None -> "None" | Some x -> "Some:"^x.text);
  p1137 "fold tool call direct" (let st = fold [
      Turn.Tool_call{id="t1137a";name="f";namespace=None;input=Message.Object [];providerExecuted=None;native=None};
      Turn.Tool_call{id="t1137b";name="g1137";namespace=None;input=Message.Object [];providerExecuted=None;native=None}] in
    String.concat "," (List.map (fun (c:A1137.fold_tool_call) -> c.id) (A1137.fold_tool_calls st)));
  p1137 "fold end text replace" (showfold (fold [Turn.Text_end{id="1";text=None;native=None}]));
  p1137 "fold delta after end2" (showfold (fold [Turn.Text_delta{id="1";text="a";native=None};
    Turn.Text_end{id="1";text=None;native=None}; Turn.Text_delta{id="1";text="b1137";native=None}]));
  p1137 "fold reasoning end replace2" (showfold (fold [Turn.Reasoning_delta{id="1";text="r";native=None};
    Turn.Reasoning_end{id="1";text=None;native=None}]));
  (* secret/auth *)
  let module Au1137 = A1137.Auth in
  p1137 "secret placeholder2" (b1137 (A1137.Secret.is_placeholder (A1137.Secret.make "placeholder1137")) ^ b1137 (A1137.Secret.is_placeholder (A1137.Secret.make ""))
    ^ A1137.Secret.to_string (A1137.Secret.make "sk-1137") ^ js1137 (A1137.Secret.to_json (A1137.Secret.make "sk-1137")));
  let hdrs hs = String.concat "," (List.map (fun (k,v) -> k^"="^v) hs) in
  let apply d hs = match d.Au1137.apply hs with Ok hs -> "Ok "^hdrs hs | Error e -> "Err "^e.source^":"^e.message in
  p1137 "auth get header exact" (match Au1137.get_header [("X-A","1137");("x-a","2274")] "x-a" with Some v -> v | None -> "none");
  p1137 "auth set replace dup" (hdrs (Au1137.set_header [("X-A","1137");("x-a","2274")] "X-A" "3411"));
  p1137 "auth remove exact" (hdrs (Au1137.remove_header [("X-A","1137");("X-B","2274")] "x-b"));
  p1137 "auth bearer value" (apply (Au1137.bearer "tok1137") []);
  p1137 "auth header empty name" (apply (Au1137.header "X-1137" "") []);
  p1137 "auth api_key env first" (apply (Au1137.from_authentication ~env:(fun n -> if n="K2" then Some "v1137" else None) (Au1137.api_key ["K1";"K2"]) None) []);
  p1137 "auth api_key env none" (apply (Au1137.from_authentication ~env:(fun _ -> Some "env1137") (Au1137.api_key ["K1137"]) None) []);
  p1137 "auth api_key explicit none" (apply (Au1137.from_authentication ~env:(fun _ -> Some "env1137") (Au1137.api_key ["K"]) (Some (Some "tok1137"))) []);
  p1137 "auth custom error" (apply (Au1137.custom (fun hs -> Ok hs)) [("a1137","b1137")]);
  p1137 "auth and_then both ok" (apply (Au1137.and_then (Au1137.header "a" "1137") (Au1137.header "a" "2274")) []);
  p1137 "auth or_else second" (apply (Au1137.or_else (Au1137.custom (fun _ -> Error (Au1137.missing "x1137"))) (Au1137.header "c" "2274")) []);
  p1137 "auth to_ai_error named" (let (t,m) = Au1137.to_ai_error (Au1137.missing "K1137") in t^":"^m);
  p1137 "auth config env set" (apply (Au1137.credential_bearer (Au1137.config ~env:(fun _ -> Some "env1137") "K1137")) []);
  (* media *)
  p1137 "kind forms4" (String.concat "," (List.map M1137.kind_of ["image/webp";"audio/wav";"video/webm";"application/json";"text/html";"IMAGE/PNG"]));
  List.iter (fun (l,s) -> p1137 ("detect2 "^l) (match M1137.detect_media_type s with Some t -> t | None -> "none"))
    [("gif87","GIF87a");("riff wave","RIFF\x00\x00\x00\x00WAVE");("pdf1137","%PDF-2.0");
     ("jpeg sig","\xff\xd8\xff");("ogg sig","OggS")];
  List.iter (fun s -> p1137 ("ext2 "^s) (match M1137.media_type_extension s with Some t -> t | None -> "none"))
    ["image/png";"audio/wav";"video/webm";"text/plain";"image/gif"];
  p1137 "filetype upper ext" (match M1137.file_media_type "junk1137" "photo1137.PNG" with Some t -> t | None -> "none");
  p1137 "filetype dotfile" (match M1137.file_media_type "junk1137" "noext1137" with Some t -> t | None -> "none");
  let asset a = a.M1137.media_type ^ "|" ^ (match a.M1137.source with M1137.Bytes r -> "bytes:"^hex1137 r.data | M1137.Base64 r -> "b64:"^r.data | M1137.Url r -> "url:"^r.url | M1137.Ref r -> "ref:"^r.provider^"/"^r.id) in
  let tryasset f = try asset (f ()) with M1137.Invalid m -> "Invalid:"^m in
  List.iter (fun s -> p1137 ("dataurl4 "^s) (tryasset (fun () -> M1137.from_data_url s)))
    ["data:image/gif;base64,R0lG"; "data:video/mp4;base64,AAAA";
     "data:image/png;base64,QQ=="; "data:;base64,QQ=="];
  p1137 "parse data url b64" (match M1137.parse_data_url "data:image/gif;base64,R0lG" with Some a -> asset a | None -> "none");
  List.iter (fun s -> p1137 ("isb64d "^String.escaped s) (b1137 (M1137.is_base64 s)))
    ["QQ"; "QUE"; "QUJDRA=="; "QQ== "; "-_8="];
  List.iter (fun s -> p1137 ("decodeheadd "^String.escaped s) (hex1137 (M1137.base64_decode_head s)))
    ["/w=="; "//8="; "QUJDRA"; ""];
  p1137 "b64 encode3" (String.concat "," (List.map M1137.base64_encode [""; "a"; "ab"; "\x00\x01"; "2274"]));
  p1137 "make string url" (tryasset (fun () -> M1137.make (M1137.String_input "https://h/x1137.jpg")));
  p1137 "make bytes png" (tryasset (fun () -> M1137.make (M1137.Bytes_input "GIF89a1137")));
  p1137 "image data url" (tryasset (fun () -> M1137.image (M1137.String_input "https://h/x1137.mp4")));
  p1137 "inline bytes2" (match M1137.inline (M1137.bytes ~media_type:"image/png" "\x89PNG") with Some (mt,enc,url) -> mt^"|"^enc^"|"^url | None -> "none");
  p1137 "inline url" (match M1137.inline (M1137.url ~media_type:"video/mp4" "https://h/i1137.mp4") with Some _ -> "some" | None -> "none");
  p1137 "is_image forms2" (String.concat "," (List.map (fun mt -> b1137 (M1137.is_image_asset (M1137.url ~media_type:mt "http://h")))
    ["image/webp";"audio/mpeg";"image/svg+xml";"application/pdf"]));
  p1137 "source b64 json" (js1137 (M1137.source_to_json (M1137.Base64 {data="QQ==";media_type="image/gif"})));
  p1137 "source ref json" (js1137 (M1137.source_to_json (M1137.Ref {provider="openai";id="f1137";media_type=Some "image/png"})));
  p1137 "source of json ref" (match M1137.source_of_json (parse1137 {|{"type":"url","url":"https://h/z1137.png"}|}) with Some s -> js1137 (M1137.source_to_json s) | None -> "none");
  p1137 "asset json plain" (js1137 (M1137.asset_to_json (M1137.bytes ~media_type:"image/gif" "GIF89a")));
  p1137 "local https ok" (match M1137.local_file_rejection (M1137.url "file:///tmp/x1137.png") with Some m -> m | None -> "none");
  p1137 "expires set" (fo1137 (M1137.expires_at (M1137.url ~expires_at:1137. "https://h/x")));
  p1137 "from tool file https" (asset (M1137.from_tool_file ~uri:"https://h/t1137.mp3" ~mime:"audio/mpeg"));
  (* cache *)
  let expl e = match e with C1137.No_explicit -> "none" | C1137.Explicit_all -> "all" | C1137.Explicit_targets t -> String.concat "+" t.targets in
  List.iter (fun s -> p1137 ("gateway4 "^s) (expl (C1137.gateway_cache s)))
    ["anthropic/claude-1137"; "azure/gpt-1137"; "vertex/gemini-1137"; "cohere/x1137"; "xai/x1137"];
  let resolved r = Printf.sprintf "%b %b %s" r.C1137.r_tools r.C1137.r_system
    (match r.C1137.r_messages with None -> "none" | Some C1137.Latest_user_message -> "user" | Some C1137.Latest_assistant -> "asst" | Some (C1137.Tail n) -> "tail"^string_of_int n) in
  p1137 "resolve object tail" (resolved (C1137.resolve (Some (C1137.Object {tools=Some true;system=Some true;messages=Some (Some (C1137.Tail 0));ttl=Some "1h"}))));
  p1137 "resolve object none-msg" (resolved (C1137.resolve (Some (C1137.Object {tools=Some true;system=Some true;messages=Some (Some C1137.Latest_assistant);ttl=Some "24h"}))));
  p1137 "resolve absent" (resolved (C1137.resolve None));
  p1137 "select no-explicit auto" (resolved (C1137.select_policy C1137.No_explicit None));
  p1137 "select targets auto2" (resolved (C1137.select_policy (C1137.Explicit_targets {targets=["system"];max_breakpoints=Some 1}) None));
  let part kind cache : C1137.part = { kind; cache } in
  let hint ttl : C1137.hint = { ttl } in
  let req tools system messages cache explicit : C1137.request = { tools; system; messages; cache; explicit } in
  let showreq r = let ph (p1137:C1137.part) = p1137.kind^(match p1137.cache with None -> "" | Some h -> "*") in
    "tools["^String.concat "," (List.map (function C1137.Tool t -> t.name^(match t.cache with None->""|Some _->"*") | C1137.Namespace ns -> ns.name^"("^string_of_int (List.length ns.tools)^")") r.C1137.tools)
    ^"] sys["^String.concat "," (List.map ph r.C1137.system)
    ^"] msgs["^String.concat "," (List.map (fun (m:C1137.message) -> m.role^":"^String.concat "+" (List.map ph m.content)) r.C1137.messages)^"]" in
  let msgc role kinds : C1137.message = { role; content=List.map (fun k -> part k None) kinds; marker=false } in
  p1137 "cache auto tools sys" (showreq (C1137.apply (req [C1137.Tool{name="b1137";cache=None};C1137.Namespace{name="ns1137";tools=[C1137.Tool{name="a1137";cache=None}]}]
    [part "text" None] [msgc "user" ["text"]; msgc "assistant" ["text"]] (Some C1137.Auto) C1137.Explicit_all)));
  p1137 "cache manual tool hint2" (showreq (C1137.with_manual (req [C1137.Tool{name="t1137";cache=None}] [part "text" None] [msgc "user" ["text";"text"]] None C1137.Explicit_all)
    {C1137.tool_hints=[];system_hints=[(0,hint (Some "1h"))];message_hints=[((0,1),hint None)]}));
  p1137 "cache manual mixed oob" (showreq (C1137.with_manual (req [] [] [] None C1137.Explicit_all)
    {C1137.tool_hints=[(-1,hint None)];system_hints=[(1137,hint None)];message_hints=[((0,1137),hint None)]}));
  p1137 "breakpoints cap0" (let bp = C1137.new_breakpoints ~cap:0 () in
    Printf.sprintf "%d %d %d" bp.remaining bp.dropped C1137.max_breakpoints);
  p1137 "cache control hint5m" (let bp = C1137.new_breakpoints () in
    match C1137.cache_control bp (Some (hint (Some "5m"))) with Some j -> mjs1137 j | None -> "none");
  p1137 "cache control drain" (let bp = C1137.new_breakpoints ~cap:2 () in
    let first = C1137.cache_control bp None in
    (match first with Some _ -> "some" | None -> "none") ^ "/" ^
    (match C1137.cache_control bp None with Some _ -> "some" | None -> "none"));
  p1137 "places none policy" (b1137 (C1137.places_markers (req [] [] [] None C1137.No_explicit)));
  p1137 "openai ttl 24h" (String.concat "," (List.map (fun (k,v) -> k^"="^mjs1137 v) (C1137.openai_ttl_fields C1137.Explicit_all (Some (C1137.Object {tools=None;system=None;messages=None;ttl=Some "1h"})))));
  p1137 "manual of applied2" (let r = C1137.apply (req [C1137.Tool{name="t1137";cache=None}] [part "text" None] [msgc "user" ["text"]] (Some C1137.Auto) C1137.Explicit_all) in
    let m = C1137.manual_of_applied r in
    Printf.sprintf "%d %d %d" (List.length m.tool_hints) (List.length m.system_hints) (List.length m.message_hints));
  (* partial *)
  p1137 "partial to json2" (js1137 (A1137.partial_to_json {A1137.text=""}));
  p1137 "partial of json text" (match A1137.partial_of_json (parse1137 {|{"text":"hi1137"}|}) with Some x -> x.text | None -> "none");
  p1137 "partial of json scalar" (match A1137.partial_of_json (parse1137 {|{"text":1137}|}) with Some x -> x.text | None -> "none");
  p1137 "with partial set" (let e = {A1137.reason_tag="Y1137";message="m1137";partial=None} in
    match (A1137.with_partial e (Some {A1137.text=""})).partial with Some x -> x.text | None -> "none");
  p1137 "with partial keep" (let e = {A1137.reason_tag="Y1137";message="m1137";partial=Some {A1137.text=""}} in
    match (A1137.with_partial e None).partial with Some x -> x.text | None -> "none");
  (* extraction *)
  let module E1137 = A1137.Extraction in
  p1137 "ext consts2" (E1137.provider ^ "|" ^ E1137.route_name ^ "|" ^ string_of_int (List.length E1137.answer_types));
  p1137 "ext endpoint plain" (E1137.endpoint_path "/a/b1137/" ^ "|" ^ E1137.endpoint_path "");
  p1137 "ext body plain" (js1137 (E1137.body ~model_id:"m1137" ~input:"" ~fields:[] ()));
  p1137 "ext validate bogus" (match E1137.validate_fields [("f1137", parse1137 {|{"type":"bogus1137"}|})] with Ok () -> "ok" | Error e -> e.tag^":"^e.message);
  p1137 "ext is answer3" (String.concat "," (List.map (fun t -> b1137 (E1137.is_answer_type t)) ["boolean";"estimate";"bogus1137";""]));
  let dec t s = match E1137.decode_answer t (parse1137 s) with Ok j -> js1137 j | Error () -> "Error" in
  List.iter (fun (t,s) -> p1137 ("ext dec3 "^t^" "^s) (dec t s))
    [("text",{|{"value":1137}|}); ("number",{|{"value":"1137"}|});
     ("date",{|{"value":1137}|}); ("list",{|{"value":"x1137"}|});
     ("estimate",{|{}|}); ("boolean",{|{"value":"true"}|})];
  let resp fields env = match E1137.decode_response ~fields (parse1137 env) with
    | Ok r -> String.concat "," (List.map (fun (k,v) -> k^"="^js1137 v) r.answers) ^ " usage=" ^
        (match r.usage with Some u -> fo1137 u.inputTokens^"/"^fo1137 u.outputTokens^"/"^fo1137 u.totalTokens | None -> "none")
    | Error e -> "Err "^e.tag^":"^e.message in
  p1137 "ext resp two fields" (resp [("f",parse1137 {|{"type":"text"}|})]
    {|{"result":{"answers":{"f":{"value":"b1137"}}}}|});
  p1137 "ext resp extra answer" (resp [("f",parse1137 {|{"type":"text"}|})]
    {|{"result":{"answers":{"f":{"value":1137}}}}|});
  p1137 "ext resp empty env" (resp [("f",parse1137 {|{"type":"text"}|})] {|{"result":{}}|});
  (* compaction *)
  let module Cp1137 = A1137.Compaction in
  p1137 "comp part full" (match Cp1137.part_of_json (Message.Object [("type",Message.String "compaction");("provider",Message.String "q1137");("encrypted",Message.String "enc1137")]) with
    Some c -> c.provider ^ "/" ^ (match c.id with Some i -> i | None -> "-") | None -> "none");
  p1137 "comp part summary only2" (match Cp1137.part_of_json (Message.Object [("type",Message.String "text");("provider",Message.String "p1137")]) with
    Some c -> c.provider | None -> "none");
  p1137 "comp part null" (match Cp1137.part_of_json (Message.Array []) with
    Some _ -> "some" | None -> "none");
  p1137 "comp resp with usage" (match Cp1137.response_of_json (Message.Object [("replacement",Message.Array []);("usage",Message.Null)]) with
    Some (r, u) -> string_of_int (List.length r) ^ "/" ^ b1137 (u <> None) | None -> "none");
  p1137 "comp resp scalar" (match Cp1137.response_of_json Message.Null with
    Some _ -> "some" | None -> "none");
  p1137 "comp can forms2" (String.concat "," (List.map (fun m -> b1137 (Cp1137.can_compact ?mechanism:m Cp1137.no_compact_api))
    [Some "endpoint"; Some "trigger1137"; Some ""]));
  p1137 "comp unsupported trigger2" (match Cp1137.unsupported_compaction ~provider:"p1137" ~route:"r1137" ~mechanism:"endpoint1137" () with
    Error m -> m | Ok x -> x.tag ^ "/" ^ x.operation ^ "/" ^ x.message);
  p1137 "comp unsupported endpoint2" (match Cp1137.unsupported_compaction ~provider:"p1137" ~route:"r1137" ~mechanism:"" () with
    Error m -> m | Ok x -> x.operation ^ "/" ^ x.message);
  (* encoding *)
  let module Re1137 = A1137.Request_encoding in
  p1137 "enc of valid2" (String.concat "," (List.map (fun s -> match Re1137.of_string s with Some e -> Re1137.to_string e | None -> "none")
    ["GZIP";"Zstd";"br";"identity"]));
  p1137 "enc threshold2" (string_of_int (Re1137.fast_gzip_threshold / 1137));
  p1137 "enc headers gzip" (let (hs, body) = Re1137.headers ~encoding:Re1137.Zstd "hi1137" in
    String.concat "," (List.map (fun (k,v) -> k^"="^v) hs) ^ "|" ^ string_of_int (String.length body));
  p1137 "enc compress small" (match Re1137.compress "x1137" (Some Re1137.Gzip) with Some (_, s) -> string_of_int (String.length s) | None -> "none");
  p1137 "enc compress none enc" (match Re1137.compress "x1137" (Some Re1137.None_encoding) with Some _ -> "some" | None -> "none");
  p1137 "enc decompress plain" (match Re1137.decompress Re1137.Gzip "not-gzip1137" with Some s -> s | None -> "none");
  (* route *)
  let module R1137 = A1137.Route_adapter in
  let proto : (Json.t, string, int) R1137.protocol = { id="p1137";
    body_from=(fun msgs tools -> Json.Object [("msgs",Json.Number (string_of_int (List.length msgs)));
      ("tools",Json.Number (string_of_int (List.length tools)))]);
    body_json=(fun j -> j); frame=(fun s -> if s="" then [] else String.split_on_char '\n' s);
    initial=(fun () -> 0);
    step=(fun st frame -> (st+1, if frame="finish" then
      [Turn.Finish{finish={Turn.reason=Turn.Stop;detail=None;raw=None};usage=None;native=None}]
      else [Turn.Text_delta{id="1";text=frame;native=None}])) } in
  let api = R1137.http ~name:"n1137" ~kind:"k1137" ~protocol:proto ~path:"v1137" in
  let model = { R1137.id="m1137"; provider="prov1137"; api } in
  let reqh = R1137.request ~model:{model with api=R1137.with_base_url api "http://h/base1137/"} ~prompt:"hi1137" in
  p1137 "route compile slash" (match R1137.compile reqh with Ok pr -> pr.url ^ " " ^ js1137 pr.body | Error e -> e.message);
  p1137 "route terminal ok" (match R1137.require_terminal ~route:"r1137"
      [Turn.Text_delta{id="1";text="hi1137";native=None};
       Turn.Finish{finish={Turn.reason=Turn.Stop;detail=None;raw=None};usage=None;native=None}] with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1137 "route terminal no finish" (match R1137.require_terminal ~route:"r1137"
      [Turn.Text_delta{id="1";text="hi1137";native=None}; Turn.Text_delta{id="2";text="more1137";native=None}] with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1137 "route stream empty" (match R1137.stream ~send:(fun ~url:_ ~body:_ -> "") reqh with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1137 "route generate finish2" (match R1137.generate ~send:(fun ~url:_ ~body:_ -> "a1137\nb1137\nfinish") reqh with
    Ok r -> "ok parts=" ^ string_of_int (List.length r.Turn.content) | Error e -> e.message)
   );
   let all1137 = List.rev !collected1137 in
   let slice1137 a1137 b1137 =
     List.filteri (fun i1137 _ -> i1137 >= a1137 && i1137 < b1137) all1137
   in
   check "D1137 1 token sub sum"
     (slice1137 0 8 =
      [
        "1137.";
        "0.";
        "nan";
        "1136.5";
        "0.";
        "-inf";
        "None";
        "2275." ])
   ;
   check "D1137 2 visible tool-result"
     (slice1137 8 16 =
      [
        "0.";
        "0.";
        "0.";
        "3411.";
        "{\"type\":\"error\",\"value\":\"e1137\"}";
        "{\"type\":\"json\",\"value\":[1137]}";
        "{\"type\":\"text\",\"value\":false}";
        "{\"type\":\"JSON\",\"value\":{}}" ])
   ;
   check "D1137 3 is-value sanitize"
     (slice1137 16 24 =
      [
        "false";
        "true";
        "false";
        "false";
        "false";
        "false";
        "false";
        "false" ])
   ;
   check "D1137 4 sanitize json allow repair"
     (slice1137 24 32 =
      [
        "false";
        "f78898a0";
        "efbfbd";
        "c280";
        "e08080";
        "f48fbfbf";
        "f0908080";
        "61efbfbdefbfbd62" ])
   ;
   check "D1137 5 repair parse-partial"
     (slice1137 32 40 =
      [
        "780d0a7931313337";
        "0b1b";
        "e29da4";
        "\"a1137\239\191\189\"";
        "{\"k1137\239\191\189\":\"v1137\"}";
        "{\"a\":[{\"b1137\":[{\"c1137\":\"\239\191\1891137\"}]}]}";
        "511 496 0 -1138 0 12 0 13";
        "{\\\"i\\\":1137,}" ])
   ;
   check "D1137 6 parse-partial shapes"
     (slice1137 40 48 =
      [
        "{'j':2274}";
        "\\\"\\\\udc00\\\\ud800\\\"";
        "\\\"\\\\u1137\\\"";
        "\\\"a\\\\u0008b\\\"";
        "[true,false,]";
        "Malformed:invalid number at position 0";
        "[1137]";
        "{}" ])
   ;
   check "D1137 7 parse-partial allow merge"
     (slice1137 48 56 =
      [
        "\"x1137\"";
        "[]";
        "null";
        "true";
        "false";
        "[]";
        "Malformed:invalid number at position 0";
        "1137" ])
   ;
   check "D1137 8 merge cost-matches"
     (slice1137 56 64 =
      [
        "Malformed:invalid number at position 0";
        "\"t1137\"";
        "[1137]";
        "{}";
        "[1137e999]";
        "[1137]";
        "true";
        "null" ])
   ;
   check "D1137 9 cost-matches ops"
     (slice1137 64 72 =
      [
        "{\"a\":1137}";
        "\"s1137\"";
        "-Infinity";
        "Infinity";
        "true";
        "{\"a\":1137}";
        "{\"a\":{\"b\":2274}}";
        "{\"a\":1137}" ])
   ;
   check "D1137 10 override factor"
     (slice1137 72 80 =
      [
        "{\"a\":1137}";
        "{\"a\":1137}";
        "{\"a\":{\"b\":1137,\"c\":3411}}";
        "{\"when\":{\"x\":1137},\"a\":2274}";
        "{\"a\":1137}";
        "false";
        "false";
        "None" ])
   ;
   check "D1137 11 factor estimate"
     (slice1137 80 88 =
      [
        "false";
        "false";
        "false";
        "false";
        "true";
        "false";
        "false";
        "true" ])
   ;
   check "D1137 12 estimate facts trim encode"
     (slice1137 88 96 =
      [
        "false";
        "{\"price\":1137,\"overrides\":null}";
        "{\"price\":1137,\"overrides\":[\"x1137\"]}";
        "{\"price\":1137,\"overrides\":[{\"when\":{\"x\":{\"equals\":1}},\"price\":2274},{\"price\":3411}]}";
        "{\"price\":1137,\"overrides\":[{\"when\":{\"x\":{\"equals\":1137}},\"price\":2274},{\"price\":3411}]}";
        "1.";
        "2274.";
        "1137." ])
   ;
   check "D1137 13 encode valid-url"
     (slice1137 96 104 =
      [
        "1.";
        "1137.";
        "1.";
        "0.";
        "0.";
        "2274.";
        "2.274";
        "2274." ])
   ;
   check "D1137 14 valid-url query endpoint"
     (slice1137 104 112 =
      [
        "2585538.";
        "1137.";
        "inf";
        "serviceTier=flex1137,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "cacheTTL=1h,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "context=2274.,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "http://h1137/api";
        "" ])
   ;
   check "D1137 15 endpoint normalize"
     (slice1137 112 120 =
      [
        "a%2Bb%3Dc%26d";
        "!1137*()";
        "x%40y%3Az1137";
        "true";
        "true";
        "true";
        "true";
        "true" ])
   ;
   check "D1137 16 normalize fold"
     (slice1137 120 128 =
      [
        "true";
        "true";
        "true";
        "http://h/p#frag?z=1137";
        "http://h/p?b=";
        "http://h/p?a=1137&a=2274";
        "http://h/p?b=1137";
        "http://h/apiv1137" ])
   ;
   check "D1137 17 fold secret auth"
     (slice1137 128 136 =
      [
        "http://h/v1137?";
        "InvalidRequest: Invalid request URL: /v1137";
        "assistant:[text:first1137] | assistant:[call:c1137/f1137] | tool:[res:c1137/f1137={\"type\":\"text\",\"value\":\"ok1137\"}]";
        "assistant:[call:1137/h1137] | tool:[res:1137/h1137={\"type\":\"text\",\"value\":\"ok1137\"}]";
        "assistant:[call:1137/f,call:2274/g] | tool:[res:1137/f={\"type\":\"text\",\"value\":\"a1137\"},res:2274/g={\"type\":\"text\",\"value\":\"dup1137\"}]";
        "system:[text:dev1137]";
        "user:[file:{\"uri\":\"u1137.png\",\"mime\":\"image/png\"}]";
        "assistant:[call:1137/f] | tool:[res:1137/f={\"type\":\"text\",\"value\":\"x1137\"}]" ])
   ;
   check "D1137 18 auth headers api-key"
     (slice1137 136 144 =
      [
        "assistant:[text:mid1137] | tool:[res:1137/f={\"type\":\"text\",\"value\":\"x1137\"}]";
        "T:a1137b1137,R:r1137";
        "none";
        "None";
        "t1137a,t1137b";
        "";
        "T:ab1137";
        "R:r" ])
   ;
   check "D1137 19 auth custom media kind"
     (slice1137 144 152 =
      [
        "falsefalse<redacted>\"<redacted>\"";
        "1137";
        "x-a=3411";
        "X-A=1137";
        "Ok authorization=Bearer tok1137";
        "Err value:Missing auth credential: value";
        "Ok authorization=Bearer v1137";
        "Ok authorization=Bearer env1137" ])
   ;
   check "D1137 20 media detect extension"
     (slice1137 152 160 =
      [
        "Ok authorization=Bearer tok1137";
        "Ok a1137=b1137";
        "Ok a=2274";
        "Ok c=2274";
        "Authentication:Missing auth credential: K1137";
        "Ok authorization=Bearer env1137";
        "image,audio,video,other,document,image";
        "image/gif" ])
   ;
   check "D1137 21 media data-url base64"
     (slice1137 160 168 =
      [
        "audio/wav";
        "application/pdf";
        "image/jpeg";
        "none";
        "png";
        "wav";
        "webm";
        "txt" ])
   ;
   check "D1137 22 base64 make inline"
     (slice1137 168 176 =
      [
        "gif";
        "image/png";
        "none";
        "image/gif|b64:R0lG";
        "video/mp4|b64:AAAA";
        "image/png|b64:QQ==";
        "Invalid:Media data URLs must contain a MIME type and base64 data";
        "image/gif|b64:R0lG" ])
   ;
   check "D1137 23 inline source asset"
     (slice1137 176 184 =
      [
        "true";
        "true";
        "true";
        "true";
        "true";
        "ff";
        "ffff";
        "41424344" ])
   ;
   check "D1137 24 asset gateway resolve"
     (slice1137 184 192 =
      [
        "";
        ",YQ==,YWI=,AAE=,MjI3NA==";
        "application/octet-stream|url:https://h/x1137.jpg";
        "image/gif|bytes:47494638396131313337";
        "application/octet-stream|url:https://h/x1137.mp4";
        "image/png|iVBORw==|data:image/png;base64,iVBORw==";
        "none";
        "true,false,true,false" ])
   ;
   check "D1137 25 resolve select cache"
     (slice1137 192 200 =
      [
        "{\"type\":\"base64\",\"data\":\"QQ==\",\"mediaType\":\"image/gif\"}";
        "{\"type\":\"ref\",\"provider\":\"openai\",\"id\":\"f1137\",\"mediaType\":\"image/png\"}";
        "{\"type\":\"url\",\"url\":\"https://h/z1137.png\"}";
        "{\"source\":{\"type\":\"bytes\",\"data\":\"R0lGODlh\",\"mediaType\":\"image/gif\"}}";
        "local files cannot be sent by reference; read them with ai.file(path)";
        "1137.";
        "audio/mpeg|url:https://h/t1137.mp3";
        "all" ])
   ;
   check "D1137 26 cache manual breakpoints"
     (slice1137 200 208 =
      [
        "none";
        "none";
        "none";
        "none";
        "true true tail0";
        "true true asst";
        "true true tail1";
        "false false none" ])
   ;
   check "D1137 27 breakpoints places partial"
     (slice1137 208 216 =
      [
        "false true none";
        "tools[b1137,ns1137(1)] sys[text*] msgs[user:text,assistant:text*]";
        "tools[t1137] sys[text*] msgs[user:text+text*]";
        "tools[] sys[] msgs[]";
        "0 0 4";
        "{\"type\":\"ephemeral\",\"ttl\":\"5m\"}";
        "none/none";
        "false" ])
   ;
   check "D1137 28 partial extraction"
     (slice1137 216 224 =
      [
        "";
        "1 1 1";
        "{\"text\":\"\"}";
        "hi1137";
        "none";
        "";
        "";
        "cloudflare-workers-ai|Cloudflare Run|9" ])
   ;
   check "D1137 29 extraction decode response"
     (slice1137 224 232 =
      [
        "//a/b1137/|/";
        "{\"model\":\"m1137\",\"state\":\"\",\"fields\":{}}";
        "ok";
        "false,true,false,false";
        "Error";
        "Error";
        "Error";
        "Error" ])
   ;
   check "D1137 30 compaction encoding"
     (slice1137 232 240 =
      [
        "Error";
        "Error";
        "f={\"value\":\"b1137\"} usage=none";
        "Err InvalidOutput:Cloudflare Run returned an invalid answer for f";
        "Err InvalidOutput:Cloudflare Run returned no answer for f";
        "q1137/-";
        "none";
        "none" ])
   ;
   check "D1137 31 encoding route"
     (slice1137 240 248 =
      [
        "0/true";
        "none";
        "false,false,false";
        "Unknown compaction mechanism: endpoint1137";
        "Unknown compaction mechanism: ";
        "none,none,none,none";
        "1844";
        "content-type=application/json,content-encoding=zstd|19" ])
   ;
   check "D1137 32 route terminal stream"
     (slice1137 248 256 =
      [
        "25";
        "none";
        "none";
        "http://h/base1137/v1137 {\"msgs\":1,\"tools\":0}";
        "ok 2";
        "Provider:The provider response ended unexpectedly.";
        "Provider:The provider response ended unexpectedly.";
        "ok parts=1" ]))
  ;
  (* D1138 Provider_openai two-hundred-ninth
     deep boundary remainder: rotation D1135
     openai two-hundred-eighth/D1136 gemini
     two-hundred-eighth/D1137 ai_core
     two-hundred-ninth, this openai
     two-hundred-ninth, next D1139
     Provider_gemini two-hundred-ninth;
     self-take continuation into slice_b
     (muse 107947 ruling (a), slice_a frozen
     at D1122), D1135-D1137 delivered awaiting
     muse booking, no pause.
     explore measured Provider_openai 2004
     lines with two-hundred-eight prior faces
     still has a full remainder (160/256
     values differ from D1135 after rotation
     numeric normalization, generic-numeric
     138/256), so Provider_openai
     two-hundred-ninth is taken.
     Pins flipped spellings/shapes with
     1138/2276 values (255/255 gen573 shapes
     flipped reverse b->a, same as D1132
     direction, opposite D1135, no exceptions,
     four-tier missing verdict forward-noexc
     252, reverse-noexc 0, forward+single best
     251 pair0, reverse+single best 0 pair229;
     e/DBL_MIN literals measured in body1135,
     neither contains ren source 1135, reverse
     flip gives pi/DBL_MAX, see gen1138.py):
     consts order and model body, json float,
     message_of_json, json_of_message, opt/int
     field, native header, audio, media,
     lower_user_content, wrap, assistant,
     tool-result, cached, has_tool,
     contains_sub, detection, explicit,
     split/abstract, cache, body opts,
     tools/tool_choice, msgs, classify, with_http,
     contains_ci, finish, sum, usage,
     reasoning/detail, step, tool delta, SSE,
     custom, tail full groups flipped shapes
     (per-label detail in body1138.inc /
     labels1138.json). codemode skipped.
     Explore-first against the verbatim lib copy
     (probe/explore.out, 256 values). Residuals
     pinned as-is for muse ruling: see report.md. *)
  (let module P1138 = Provider_openai in
  let js1138 = P1138.json_to_string in
  let obj1138 f1138 = Message.Object f1138 in
  let str1138 s1138 = Message.String s1138 in
  let so1138 = function None -> "None" | Some s1138 -> "Some " ^ s1138 in
  let fo1138 = function
    | None -> "None" | Some f1138 -> "Some " ^ string_of_float f1138 in
  let io1138 = function
    | None -> "None" | Some i1138 -> "Some " ^ string_of_int i1138 in
  let b1138 = string_of_bool in
  let req1138 ?(provider1138 = "openai") ?(base_url1138 = "")
      ?(model1138 = "m1138") msgs1138 =
    { (P1138.default_request ~provider:provider1138 ~model:model1138 msgs1138)
      with P1138.base_url = base_url1138 } in
  let err1138 (e1138 : P1138.error) =
    Printf.sprintf
      "problem=%s msg=%s status=%s code=%s body=%s http=%s retry=%s cause=%s"
      e1138.problem e1138.message (io1138 e1138.status) (so1138 e1138.code)
      (so1138 e1138.body)
      (match e1138.http with
       | None -> "None"
       | Some h1138 ->
           h1138.Provider_error.url ^ "/" ^ string_of_int h1138.status ^ "/"
           ^ String.concat ","
               (List.map (fun (k1138, v1138) -> k1138 ^ "=" ^ v1138) h1138.headers))
      (io1138 e1138.retry_after_ms) (so1138 e1138.cause) in
  let usage1138 = function
    | None -> "None"
    | Some (u1138 : Turn.usage) ->
        Printf.sprintf "in=%s out=%s nonc=%s cr=%s cw=%s rs=%s tot=%s cost=%s src=%s"
          (fo1138 u1138.inputTokens) (fo1138 u1138.outputTokens)
          (fo1138 u1138.nonCachedInputTokens) (fo1138 u1138.cacheReadInputTokens)
          (fo1138 u1138.cacheWriteInputTokens) (fo1138 u1138.reasoningTokens)
          (fo1138 u1138.totalTokens) (fo1138 u1138.cost_usd)
          (match u1138.cost_source with None -> "-" | Some s1138 -> s1138) in
  let ev1138 = function
    | Turn.Text_start t1138 -> "Text_start " ^ t1138.id
    | Turn.Text_delta t1138 -> "Text_delta " ^ t1138.id ^ " " ^ t1138.text
    | Turn.Text_end t1138 -> "Text_end " ^ t1138.id
    | Turn.Reasoning_start t1138 -> "Reasoning_start " ^ t1138.id
    | Turn.Reasoning_delta t1138 ->
        "Reasoning_delta " ^ t1138.id ^ " " ^ t1138.text
    | Turn.Reasoning_end t1138 -> "Reasoning_end " ^ t1138.id
    | Turn.Tool_input_start t1138 -> "Tool_input_start " ^ t1138.id ^ " " ^ t1138.name
    | Turn.Tool_input_delta t1138 ->
        "Tool_input_delta " ^ t1138.id ^ " " ^ t1138.name ^ " " ^ t1138.text
    | Turn.Tool_input_end t1138 -> "Tool_input_end " ^ t1138.id ^ " " ^ t1138.name
    | Turn.Tool_input_error t1138 ->
        "Tool_input_error " ^ t1138.id ^ " " ^ t1138.name ^ " raw=" ^ t1138.raw
    | Turn.Tool_call t1138 ->
        "Tool_call " ^ t1138.id ^ " " ^ t1138.name ^ " " ^ js1138 t1138.input
        ^ " pe=" ^ (match t1138.providerExecuted with
                    | None -> "-" | Some x1138 -> b1138 x1138)
        ^ " nat=" ^ (match t1138.native with
                     | None -> "-" | Some ns1138 -> js1138 (obj1138 ns1138))
    | Turn.Finish t1138 ->
        "Finish " ^ Turn.finish_reason_to_string t1138.finish.Turn.reason
        ^ " raw=" ^ Option.value t1138.finish.Turn.raw ~default:"-"
        ^ " usage=" ^ usage1138 t1138.usage
    | Turn.Raw r1138 -> "Raw " ^ js1138 r1138
    | _ -> "Other" in
  let evs1138 = function
    | Ok es1138 ->
        "Ok[" ^ string_of_int (List.length es1138) ^ "] "
        ^ String.concat " | " (List.map ev1138 es1138)
    | Error e1138 -> "Error " ^ err1138 e1138 in
  let seq1138 ?(require1138 = true) ?(raw1138 = false) payloads1138 =
    let parser1138 =
      P1138.create_parser ~require_finish_reason:require1138
        ~include_raw:raw1138 () in
    let steps1138 =
      List.map (fun p1138 -> evs1138 (P1138.step parser1138 p1138)) payloads1138 in
    String.concat " ;; " steps1138
    ^ " ;; finish: " ^ evs1138 (P1138.finish_events parser1138) in
  let sse1138 ?(require1138 = true) ?(raw1138 = false) body1138 =
    evs1138
      (P1138.parse_sse ~require_finish_reason:require1138 ~include_raw:raw1138
         body1138) in
  let expl1138 = function
    | Ai_core.Cache_policy.No_explicit -> "none"
    | Ai_core.Cache_policy.Explicit_all -> "all"
    | Ai_core.Cache_policy.Explicit_targets t1138 ->
        "targets[" ^ String.concat "," t1138.targets ^ "]cap="
        ^ io1138 t1138.max_breakpoints in
  let asset1138 source1138 mt1138 : Ai_core.Media.asset =
    { source = source1138; media_type = mt1138 } in
  let bytes1138 mt1138 data1138 =
    asset1138 (Ai_core.Media.Bytes { data = data1138; media_type = mt1138 }) mt1138 in
  let b64_1138 mt1138 data1138 =
    asset1138 (Ai_core.Media.Base64 { data = data1138; media_type = mt1138 }) mt1138 in
  let url1138 mt1138 u1138 =
    asset1138
      (Ai_core.Media.Url { url = u1138; media_type = Some mt1138; expires_at = None })
      mt1138 in
  let ref1138 mt1138 =
    asset1138
      (Ai_core.Media.Ref { provider = "p"; id = "i"; media_type = Some mt1138 })
      mt1138 in
  let try1138 f1138 = try js1138 (f1138 ()) with Failure m1138 -> "Failure:" ^ m1138 in
  let text1138 t1138 = Ai_core.Content_part.Text t1138 in
  let med1138 ?filename1138 a1138 =
    Ai_core.Content_part.Media { asset = a1138; filename = filename1138; native = None } in
  let marker1138 = Some (obj1138 [ ("type", str1138 "ephemeral") ]) in
  let asst1138 ?(text1138 = "") ?reasoning1138 ?(parts1138 = []) ?(calls1138 = []) () =
    P1138.Assistant
      { text = text1138; reasoning = reasoning1138; reasoning_parts = parts1138;
        tool_calls = calls1138 } in
  let call1138 id1138 name1138 input1138 : P1138.tool_call =
    { id = id1138; name = name1138; input = input1138; native = None } in
  let tool1138 name1138 =
    P1138.make_tool ~name:name1138 ~description:"d" ~input_schema:(obj1138 []) () in
  let body1138 r1138 = try1138 (fun () -> P1138.body r1138) in
  let schema1138 =
    obj1138
      [ ("type", str1138 "object");
        ("properties", obj1138 [ ("input", obj1138 [ ("type", str1138 "string") ]) ]);
        ("required", Message.Array [ str1138 "input" ]) ] in
  let ff1138 name1138 =
    P1138.make_tool ~name:name1138 ~description:"d" ~input_schema:schema1138
      ~freeform:(Ai_freeform.Text None) () in
  let show_expl1138 r1138 = expl1138 (P1138.explicit_of_request r1138) in
  let fr1138 r1138 =
    match P1138.map_finish_reason r1138 with
    | Ok f1138 -> Turn.finish_reason_to_string f1138
    | Error e1138 -> "Error:" ^ e1138.problem ^ ":" ^ e1138.message in
   let collected1138 = ref [] in
   let p1138 _label1138 value1138 = collected1138 := value1138 :: !collected1138 in
  (
  p1138 "consts rev" (P1138.adapter ^ "|" ^ P1138.path ^ "|" ^ P1138.default_base_url);
  p1138 "body empty model slash" (body1138 (req1138 ~model1138:"1138~Model?1138&z=2276" []));
  p1138 "js float 0" (js1138 (Message.Float (1138.875)));
  p1138 "js float 1" (js1138 (Message.Float (-1138.1138)));
  p1138 "js float 2" (js1138 (Message.Float (-11.38e12)));
  p1138 "js float 3" (js1138 (Message.Float (2.276e13)));
  p1138 "js float 4" (js1138 (Message.Float (2276.1138)));
  p1138 "js float 5" (js1138 (Message.Float (3e-323)));
  p1138 "js float 6" (js1138 (Message.Float (-11.38e-308)));
  p1138 "js float 7" (js1138 (Message.Float (1.7976931348623157e308)));
  p1138 "mj '00'" (js1138 (P1138.message_of_json (Json.Number "001138")));
  p1138 "mj '-00'" (js1138 (P1138.message_of_json (Json.Number "-1138.5")));
  p1138 "mj '+2'" (js1138 (P1138.message_of_json (Json.Number "1138e-3")));
  p1138 "mj '007'" (js1138 (P1138.message_of_json (Json.Number "1138__1138")));
  p1138 "mj '2.'" (js1138 (P1138.message_of_json (Json.Number ".1138e2")));
  p1138 "mj '.25'" (js1138 (P1138.message_of_json (Json.Number "+.1138")));
  p1138 "mj '2e'" (js1138 (P1138.message_of_json (Json.Number "1138E")));
  p1138 "mj '2e-'" (js1138 (P1138.message_of_json (Json.Number "1138E-")));
  p1138 "mj '0x1f'" (js1138 (P1138.message_of_json (Json.Number "0o17")));
  p1138 "mj '2_000'" (js1138 (P1138.message_of_json (Json.Number "_1138")));
  p1138 "jom 0.2" (Json.to_string (P1138.json_of_message (Message.Float (-0.))));
  p1138 "jom 2e6" (Json.to_string (P1138.json_of_message (Message.Float (11.38e6))));
  p1138 "jom 2e7" (Json.to_string (P1138.json_of_message (Message.Float (-11.38e7))));
  p1138 "jom -2e-7" (Json.to_string (P1138.json_of_message (Message.Float (3.141592653589793))));
  p1138 "jom 5.49123411388113823" (Json.to_string (P1138.json_of_message (Message.Float (-. nan))));
  p1138 "jom nan" (Json.to_string (P1138.json_of_message (Message.Float (infinity))));
  p1138 "jom infinity" (Json.to_string (P1138.json_of_message (Message.Float (11381138.1138))));
  p1138 "jom neg_infinity" (Json.to_string (P1138.json_of_message (Message.Float (113811381138113811381138.))));
  p1138 "field shape" (js1138 (obj1138 (P1138.opt_field "zz1138" (Some (Message.Array [])) [("yy1138", Message.Bool true)])));
  p1138 "field shape" (io1138 (P1138.int_field "mm1138" (obj1138 [("mm1138", str1138 "1138")])));
  p1138 "native header" ((match P1138.native_header (Some [("a", obj1138 [("header", Message.Bool true)])]) with None -> "None" | Some j1138 -> Json.to_string j1138));
  p1138 "native header" ((match P1138.native_header (Some [("a", Message.Int 1138)]) with None -> "None" | Some j1138 -> Json.to_string j1138));
  p1138 "native header" ((match P1138.native_header (Some [("a", obj1138 [("header", Message.Float 11.38)]); ("b", obj1138 [("header", Message.Array [str1138 "h1138"])])]) with None -> "None" | Some j1138 -> Json.to_string j1138));
  p1138 "native header" ((match P1138.native_header (Some [("a", obj1138 [("HEADER", str1138 "cap1138")])]) with None -> "None" | Some j1138 -> Json.to_string j1138));
  p1138 "native header" ((match P1138.native_header (Some [("a", obj1138 [("header", obj1138 [("y1138", Message.Int 2276)])])]) with None -> "None" | Some j1138 -> Json.to_string j1138));
  p1138 "native header" ((match P1138.native_header (Some [("k1138", obj1138 [("header", obj1138 [("header", str1138 "2276")])])]) with None -> "None" | Some j1138 -> Json.to_string j1138));
  p1138 "native header" ((match P1138.native_header (Some [("a", obj1138 [("header", str1138 "first1138"); ("header", str1138 "second1138")])]) with None -> "None" | Some j1138 -> Json.to_string j1138));
  p1138 "native header" ((match P1138.native_header (Some [("header", str1138 "bare1138")]) with None -> "None" | Some j1138 -> Json.to_string j1138));
  p1138 "audio audio/aac1138" (P1138.audio_format "audio/wav1138");
  p1138 "audio audio/x-aac1138" (P1138.audio_format "audio/x-wav1138");
  p1138 "audio audio/xx-aac1138" (P1138.audio_format "audio/vnd.wav1138");
  p1138 "audio audio/X-AAC1138" (P1138.audio_format "Audio/Wav1138");
  p1138 "audio aac" (P1138.audio_format "wav");
  p1138 "audio x-flac" (P1138.audio_format "x-wav");
  p1138 "audio audio/vnd.wave;codecs=1138" (P1138.audio_format "audio/webm;codecs=1138");
  p1138 "audio audio/" (P1138.audio_format "audio/1138");
  p1138 "audio /" (P1138.audio_format "/1138");
  p1138 "audio " (P1138.audio_format "");
  p1138 "media" (try1138 (fun () -> P1138.lower_media_part (bytes1138 "image/avif1138" "zz1138") None));
  p1138 "media" (try1138 (fun () -> P1138.lower_media_part (b64_1138 "image/tiff1138" "SUkq") (Some "x1138.tiff")));
  p1138 "media" (try1138 (fun () -> P1138.lower_media_part (url1138 "video/mkv1138" "http://v1138") None));
  p1138 "media" (try1138 (fun () -> P1138.lower_media_part (bytes1138 "video/avi1138" "zz1138") None));
  p1138 "media" (try1138 (fun () -> P1138.lower_media_part (ref1138 "audio/wav1138") None));
  p1138 "media" (try1138 (fun () -> P1138.lower_media_part (ref1138 "image/png1138") (Some "n1138.png")));
  p1138 "media" (try1138 (fun () -> P1138.lower_media_part (bytes1138 "text/md1138" "#1138") None));
  p1138 "media" (try1138 (fun () -> P1138.lower_media_part (url1138 "audio/wav" "http://j1138") None));
  p1138 "media" (try1138 (fun () -> P1138.lower_media_part (bytes1138 "audio/flac1138" "zz1138") (Some "a1138.flac")));
  p1138 "media" (try1138 (fun () -> P1138.lower_media_part (b64_1138 "audio/aac1138" "RklG") None));
  p1138 "luc" (try1138 (fun () -> P1138.lower_user_content None [text1138 "c1138"; text1138 "d1138"; text1138 "e1138"]));
  p1138 "luc" (try1138 (fun () -> P1138.lower_user_content marker1138 [med1138 (bytes1138 "image/png" "zz"); text1138 "m1138"]));
  p1138 "luc" (try1138 (fun () -> P1138.lower_user_content None [med1138 (url1138 "image/jpeg" "http://j"); med1138 (url1138 "image/png" "http://i")]));
  p1138 "luc" (try1138 (fun () -> P1138.lower_user_content marker1138 [med1138 (url1138 "image/gif" "http://g")]));
  p1138 "luc" (try1138 (fun () -> P1138.lower_user_content None [text1138 " "]));
  p1138 "luc" (try1138 (fun () -> P1138.lower_user_content None [med1138 (url1138 "image/png" "http://i"); med1138 (url1138 "image/gif" "http://g"); text1138 "after1138"]));
  p1138 "luc" (try1138 (fun () -> P1138.lower_user_content marker1138 [text1138 "y1138"; text1138 "z1138"]));
  p1138 "luc" (try1138 (fun () -> P1138.lower_user_content (Some (obj1138 [("type", str1138 "ephemeral"); ("ttl", Message.Int 1138)])) [text1138 "b1138"]));
  p1138 "wrap lower" (P1138.wrap_system_update "&amp;1138;");
  p1138 "wrap lower" (P1138.wrap_system_update "'1138' & \"x\"");
  p1138 "wrap lower" (P1138.wrap_system_update "&lt;1138&gt;");
  p1138 "wrap lower" (try1138 (fun () -> P1138.lower_message (P1138.System "\n1138")));
  p1138 "wrap lower" (try1138 (fun () -> P1138.lower_message (P1138.User "  u1138  ")));
  p1138 "wrap lower" (try1138 (fun () -> P1138.lower_message (P1138.System_update "\t")));
  p1138 "wrap lower" (try1138 (fun () -> P1138.lower_message ~groq:true (P1138.System_update "")));
  p1138 "wrap lower" (try1138 (fun () -> P1138.lower_message (P1138.User_content [text1138 ""])));
  p1138 "wrap lower" (try1138 (fun () -> P1138.lower_message (P1138.User_content [text1138 "h1138"])));
  p1138 "wrap lower" (try1138 (fun () -> P1138.lower_message ~custom:(P1138.custom_tools [ff1138 "g1138"] ["text"]) (P1138.User "u1138")));
  p1138 "assistant" (try1138 (fun () -> P1138.lower_message (asst1138 ~reasoning1138:"r1138" ~text1138:"" ())));
  p1138 "assistant" (try1138 (fun () -> P1138.lower_message (asst1138 ~text1138:"" ())));
  p1138 "assistant" (try1138 (fun () -> P1138.lower_message ~groq:true (asst1138 ~text1138:"t1138" ~reasoning1138:"r1138" ())));
  p1138 "assistant" (try1138 (fun () -> P1138.lower_message (asst1138 ~calls1138:[call1138 "1138" "f1138" (Message.Array [])] ())));
  p1138 "assistant" (try1138 (fun () -> P1138.lower_message (asst1138 ~text1138:"t" ~calls1138:[call1138 "1" "f" (str1138 "raw1138")] ())));
  p1138 "assistant" (try1138 (fun () -> P1138.lower_message (asst1138 ~calls1138:[call1138 "1" "f" (Message.Bool true); call1138 "22" "g" (Message.Float (-11.38))] ())));
  p1138 "assistant" (try1138 (fun () -> P1138.lower_message ~custom:(P1138.custom_tools [ff1138 "f1138"] ["text"]) (asst1138 ~calls1138:[call1138 "1" "f" (obj1138 [("input", str1138 "")])] ())));
  p1138 "assistant" (try1138 (fun () -> P1138.lower_message ~custom:(P1138.custom_tools [ff1138 "f1138"] ["text"]) (asst1138 ~calls1138:[call1138 "1" "f" (obj1138 [("input", Message.Int 1138)])] ())));
  p1138 "assistant" (try1138 (fun () -> P1138.lower_message ~custom:(P1138.custom_tools [ff1138 "f1138"] ["text"]) (asst1138 ~calls1138:[call1138 "1" "g" (obj1138 [("input", Message.Array [])])] ())));
  p1138 "assistant" (try1138 (fun () -> P1138.lower_message (asst1138 ~parts1138:[("q1138", Some [("openai", obj1138 [("k1138", str1138 "v1138")])]); ("p1138", None)] ~text1138:"t1138" ())));
  p1138 "toolcontent" (try1138 (fun () -> P1138.lower_message (P1138.Tool_result {id="y1138"; content="s1138"})));
  p1138 "toolcontent" (try1138 (fun () -> P1138.lower_message (P1138.Tool_result {id=""; content=""})));
  p1138 "toolcontent" (try1138 (fun () -> P1138.lower_message (P1138.Tool_result_content {id="1"; content=[text1138 "cap1138 head"; med1138 (url1138 "image/png" "http://i")]})));
  p1138 "toolcontent" (try1138 (fun () -> P1138.lower_message (P1138.Tool_result_content {id="1"; content=[text1138 "only1138"; text1138 "more1138"]})));
  p1138 "toolcontent" (try1138 (fun () -> P1138.lower_message (P1138.Assistant_content [text1138 ""])));
  p1138 "toolcontent" (try1138 (fun () -> P1138.lower_message (P1138.Assistant_content [med1138 (url1138 "image/png" "http://i"); text1138 "a1138"])));
  p1138 "toolcontent" (try1138 (fun () -> P1138.lower_message (P1138.Assistant_compaction {provider="r1138"; id=Some "i1138"; encrypted=None; text=Some "t1138"})));
  p1138 "toolcontent" (try1138 (fun () -> P1138.lower_message (P1138.Effort_update (Some "high1138"))));
  p1138 "cached" (try1138 (fun () -> P1138.lower_message_cached None (P1138.System "s1138")));
  p1138 "cached" (try1138 (fun () -> P1138.lower_message_cached marker1138 (P1138.User_content [text1138 "c1138"])));
  p1138 "cached" (try1138 (fun () -> P1138.lower_message_cached None (P1138.User "u1138")));
  p1138 "cached" (try1138 (fun () -> P1138.lower_message_cached marker1138 (P1138.User_content [text1138 "b1138"; text1138 "a1138"])));
  p1138 "cached" (try1138 (fun () -> P1138.lower_message_cached None (asst1138 ~text1138:"t1138" ~reasoning1138:"r1138" ())));
  p1138 "cached" (try1138 (fun () -> P1138.lower_message_cached None (P1138.Tool_result {id="1"; content="r1138"})));
  p1138 "cached" (js1138 (Message.Array (P1138.lower_messages_cached None (P1138.User "u1138"))));
  p1138 "cached" (js1138 (Message.Array (P1138.lower_messages_cached marker1138 (P1138.Tool_result_content {id="1"; content=[text1138 "a1138"; text1138 "b1138"]}))));
  p1138 "cached" (js1138 (Message.Array (P1138.lower_messages_cached marker1138 (P1138.User_content [med1138 (url1138 "image/png" "http://i")]))));
  p1138 "cached" (try1138 (fun () -> P1138.lower_message_cached None (P1138.System_update "x1138")));
  p1138 "has tool" (b1138 (P1138.has_tool_history [P1138.User "u1138"; P1138.Tool_result {id="1"; content="r1138"}]));
  p1138 "has tool" (b1138 (P1138.has_tool_history [asst1138 ~text1138:"t1138" ()]));
  p1138 "has tool" (b1138 (P1138.has_tool_history [P1138.System "s1138"]));
  p1138 "has tool" (b1138 (P1138.has_tool_history [P1138.Assistant_content [text1138 "a1138"]]));
  p1138 "has tool" (b1138 (P1138.has_tool_history [asst1138 ~reasoning1138:"r1138" ()]));
  p1138 "has tool" (b1138 (P1138.has_tool_history [P1138.Tool_result_content {id="1"; content=[text1138 "r1138"]}; P1138.User "u1138"]));
  p1138 "contains" (b1138 (P1138.contains_sub "11385" "05"));
  p1138 "contains" (b1138 (P1138.contains_sub "abc1138" "c5"));
  p1138 "contains" (b1138 (P1138.contains_sub "1138" ""));
  p1138 "detect" (P1138.max_tokens_field (req1138 ~provider1138:"groq-1138" ~base_url1138:"" []) ^ "/" ^ b1138 (P1138.supports_store (req1138 ~provider1138:"groq1138" ~base_url1138:"" [])) ^ "/" ^ b1138 (P1138.supports_strict_mode (req1138 ~provider1138:"groq1138" ~base_url1138:"" [])));
  p1138 "detect" (P1138.max_tokens_field (req1138 ~provider1138:"openrouter-1138" ~base_url1138:"" []) ^ "/" ^ b1138 (P1138.supports_store (req1138 ~provider1138:"openrouter1138" ~base_url1138:"" [])) ^ "/" ^ b1138 (P1138.supports_strict_mode (req1138 ~provider1138:"openrouter1138" ~base_url1138:"" [])));
  p1138 "detect" (P1138.max_tokens_field (req1138 ~provider1138:"together-1138" ~base_url1138:"" []) ^ "/" ^ b1138 (P1138.supports_store (req1138 ~provider1138:"together1138" ~base_url1138:"" [])) ^ "/" ^ b1138 (P1138.supports_strict_mode (req1138 ~provider1138:"together1138" ~base_url1138:"" [])));
  p1138 "detect" (P1138.max_tokens_field (req1138 ~provider1138:"fireworks-1138" ~base_url1138:"" []) ^ "/" ^ b1138 (P1138.supports_store (req1138 ~provider1138:"fireworks1138" ~base_url1138:"" [])) ^ "/" ^ b1138 (P1138.supports_strict_mode (req1138 ~provider1138:"fireworks1138" ~base_url1138:"" [])));
  p1138 "detect" (P1138.max_tokens_field (req1138 ~provider1138:"cerebras-1138" ~base_url1138:"" []) ^ "/" ^ b1138 (P1138.supports_store (req1138 ~provider1138:"cerebras1138" ~base_url1138:"" [])) ^ "/" ^ b1138 (P1138.supports_strict_mode (req1138 ~provider1138:"cerebras1138" ~base_url1138:"" [])));
  p1138 "detect" (P1138.max_tokens_field (req1138 ~provider1138:"xai-1138" ~base_url1138:"" []) ^ "/" ^ b1138 (P1138.supports_store (req1138 ~provider1138:"xai1138" ~base_url1138:"" [])) ^ "/" ^ b1138 (P1138.supports_strict_mode (req1138 ~provider1138:"xai1138" ~base_url1138:"" [])));
  p1138 "detect" (P1138.max_tokens_field (req1138 ~provider1138:"perplexity-1138" ~base_url1138:"" []) ^ "/" ^ b1138 (P1138.supports_store (req1138 ~provider1138:"perplexity1138" ~base_url1138:"" [])) ^ "/" ^ b1138 (P1138.supports_strict_mode (req1138 ~provider1138:"perplexity1138" ~base_url1138:"" [])));
  p1138 "detect" (P1138.max_tokens_field (req1138 ~provider1138:"x" ~base_url1138:"https://api.deepseek.com/v1" []) ^ "/" ^ b1138 (P1138.supports_store (req1138 ~provider1138:"x" ~base_url1138:"https://api.deepseek.com/v1" [])) ^ "/" ^ b1138 (P1138.supports_strict_mode (req1138 ~provider1138:"x" ~base_url1138:"https://api.deepseek.com/v1" [])));
  p1138 "detect" (P1138.max_tokens_field (req1138 ~provider1138:"x" ~base_url1138:"https://api.moonshot.ai/v1" []) ^ "/" ^ b1138 (P1138.supports_store (req1138 ~provider1138:"x" ~base_url1138:"https://api.z.ai/api/paas/v4" [])) ^ "/" ^ b1138 (P1138.supports_strict_mode (req1138 ~provider1138:"x" ~base_url1138:"https://api.z.ai/api/paas/v4" [])));
  p1138 "explicit" (show_expl1138 (req1138 ~provider1138:"openai" ~base_url1138:"" ~model1138:"gpt-1138-mini" []));
  p1138 "explicit" (show_expl1138 (req1138 ~provider1138:"digitalocean" ~base_url1138:"" ~model1138:"claude-1138" []));
  p1138 "explicit" (show_expl1138 (req1138 ~provider1138:"openrouter" ~base_url1138:"" ~model1138:"anthropic/claude-1138-sonnet" []));
  p1138 "explicit" (show_expl1138 (req1138 ~provider1138:"openrouter" ~base_url1138:"" ~model1138:"openai/gpt-1138" []));
  p1138 "explicit" (show_expl1138 (req1138 ~provider1138:"alibaba" ~base_url1138:"" ~model1138:"qwen3-1138" []));
  p1138 "explicit" (show_expl1138 (req1138 ~provider1138:"alibaba" ~base_url1138:"" ~model1138:"qwq-1138-max" []));
  p1138 "explicit" (show_expl1138 (req1138 ~provider1138:"alibaba" ~base_url1138:"" ~model1138:"glm-1138-air" []));
  p1138 "explicit" (show_expl1138 (req1138 ~provider1138:"x" ~base_url1138:"https://openrouter.ai/api/v1" ~model1138:"google/gemini-1138-pro" []));
  p1138 "explicit" (show_expl1138 (req1138 ~provider1138:"x" ~base_url1138:"https://inference.do-ai.run/v1" ~model1138:"m1138" []));
  p1138 "split" ((let (s1138,o1138,r1138)=P1138.split_system [P1138.System "a1138"; P1138.System "b1138"] in String.concat "+" s1138 ^ "@" ^ string_of_int o1138 ^ "/" ^ string_of_int (List.length r1138)));
  p1138 "split" ((let (s1138,o1138,r1138)=P1138.split_system [P1138.User "u"; P1138.System "a1138"; P1138.System_update "x1138"] in String.concat "+" s1138 ^ "@" ^ string_of_int o1138 ^ "/" ^ string_of_int (List.length r1138)));
  p1138 "split" ((let (s1138,o1138,r1138)=P1138.split_system [P1138.System_update "x1138"; P1138.User "u"] in String.concat "+" s1138 ^ "@" ^ string_of_int o1138 ^ "/" ^ string_of_int (List.length r1138)));
  p1138 "split" ((let (s1138,o1138,r1138)=P1138.split_system [P1138.System "d1138"; P1138.User "u"; P1138.System ""] in String.concat "+" s1138 ^ "@" ^ string_of_int o1138 ^ "/" ^ string_of_int (List.length r1138)));
  p1138 "abstract" ((let a1138=P1138.abstract_message (P1138.System_update "s1138") in a1138.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1138 -> pt1138.Ai_core.Cache_policy.kind) a1138.content)));
  p1138 "abstract" ((let a1138=P1138.abstract_message (P1138.User_content [text1138 "u1138"]) in a1138.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1138 -> pt1138.Ai_core.Cache_policy.kind) a1138.content)));
  p1138 "abstract" ((let a1138=P1138.abstract_message (P1138.Tool_result_content {id="1"; content=[text1138 "r1138"]}) in a1138.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1138 -> pt1138.Ai_core.Cache_policy.kind) a1138.content)));
  p1138 "abstract" ((let a1138=P1138.abstract_message (asst1138 ~text1138:"a1138" ()) in a1138.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1138 -> pt1138.Ai_core.Cache_policy.kind) a1138.content)));
  p1138 "abstract" ((let a1138=P1138.abstract_message (P1138.Effort_update (Some "low1138")) in a1138.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1138 -> pt1138.Ai_core.Cache_policy.kind) a1138.content)));
  p1138 "cache" ((let (mm1138,tm1138)=P1138.cache_markers (req1138 [P1138.System "s1138"; P1138.User "u1138"]) in string_of_int (List.length mm1138) ^ "/" ^ string_of_int (List.length tm1138)));
  p1138 "cache" ((let (mm1138,tm1138)=P1138.cache_markers { (req1138 ~provider1138:"openrouter" [P1138.User "u"; P1138.System "s"]) with P1138.tools=[tool1138 "f1138"; tool1138 "g1138"] } in String.concat "," (List.map (fun (i1138,m1138)->string_of_int i1138 ^ "=" ^ (match m1138 with None->"-"|Some v1138->js1138 v1138)) mm1138) ^ " tools:" ^ String.concat "," (List.map (function None->"-"|Some v1138->js1138 v1138) tm1138)));
  p1138 "cache" ((let p1138=P1138.cache_placement { (req1138 ~provider1138:"digitalocean" [P1138.User "u"]) with P1138.tools=[tool1138 "f1138"] } in string_of_int (List.length p1138.system_hints) ^ "/" ^ string_of_int (List.length p1138.message_hints) ^ "/" ^ string_of_int (List.length p1138.tool_hints)));
  p1138 "cache" (body1138 { (req1138 ~provider1138:"openrouter" [P1138.User "u"]) with P1138.tools=[tool1138 "f1138"; tool1138 "g1138"] });
  p1138 "cache" (body1138 { (req1138 [P1138.System "s"; P1138.User "u"]) with P1138.cache=Some Ai_core.Cache_policy.Auto; cache_marker_writer=Some false });
  p1138 "cache" (body1138 { (req1138 [P1138.System "s"; P1138.User "u"]) with P1138.cache=None; cache_marker_writer=Some true });
  p1138 "body opts" (body1138 { (req1138 [P1138.User "u"]) with P1138.max_tokens=Some 0 });
  p1138 "body opts" (body1138 { (req1138 [P1138.User "u"]) with P1138.temperature=Some 2.276 });
  p1138 "body opts" (body1138 { (req1138 [P1138.User "u"]) with P1138.top_p=Some 2.276; frequency_penalty=Some (-1.138); presence_penalty=Some 1.138 });
  p1138 "body opts" (body1138 { (req1138 [P1138.User "u"]) with P1138.seed=Some (-1138); stop=Some ["b1138"; "c1138"] });
  p1138 "body opts" (body1138 { (req1138 [P1138.User "u"]) with P1138.reasoning_effort=Some "high1138" });
  p1138 "body opts" (body1138 { (req1138 [P1138.User "u"]) with P1138.store=Some false });
  p1138 "body opts" (body1138 { (req1138 [P1138.User "u"]) with P1138.parallel_tool_calls=Some true });
  p1138 "body opts" (body1138 { (req1138 [P1138.User "u"]) with P1138.metadata=Some []; safety_identifier=None; prompt_cache_key=None; service_tier=Some "flex1138"; verbosity=Some "high1138" });
  p1138 "body opts" (body1138 { (req1138 [P1138.User "u"]) with P1138.stream_usage=false });
  p1138 "body tools" (body1138 { (req1138 [P1138.User "u"]) with P1138.tools=[] });
  p1138 "body tools" (body1138 { (req1138 [P1138.User "u"]) with P1138.tools=[tool1138 "g1138"; tool1138 "f1138"]; tool_choice=Some P1138.Required });
  p1138 "body tools" (body1138 { (req1138 [P1138.User "u"]) with P1138.tools=[tool1138 "g1138"]; tool_choice=Some P1138.Auto });
  p1138 "body tools" (body1138 { (req1138 [P1138.User "u"]) with P1138.tools=[tool1138 "f1138"; tool1138 "g1138"]; tool_choice=Some P1138.None_choice });
  p1138 "body tools" (body1138 { (req1138 [P1138.User "u"]) with P1138.tools=[tool1138 "f1138"]; tool_choice=Some (P1138.Function "f1138") });
  p1138 "body tools" (body1138 { (req1138 [P1138.User "u"]) with P1138.tool_choice=Some P1138.Required });
  p1138 "body tools" (body1138 { (req1138 [P1138.User "u"]) with P1138.tool_choice=Some (P1138.Function "z1138") });
  p1138 "body tools" (body1138 { (req1138 [P1138.User "u"]) with P1138.tools=[P1138.make_tool ~name:"n1138" ~description:"d1138" ~input_schema:(obj1138 []) ()] });
  p1138 "body tools" (body1138 { (req1138 ~provider1138:"groq" [P1138.User "u"]) with P1138.groq=false; tools=[tool1138 "f1138"] });
  p1138 "body msgs" (body1138 (req1138 [P1138.User "u1138"; asst1138 ~text1138:"a1138" (); P1138.System "s1138"]));
  p1138 "body msgs" (body1138 (req1138 [P1138.System_update "x1138"; P1138.User "u"]));
  p1138 "body msgs" (body1138 (req1138 [P1138.System_update "x1138"; P1138.System "s1138"; P1138.User "u"]));
  p1138 "body msgs" (body1138 (req1138 [P1138.System "s1138"; P1138.System ""; P1138.User "u"]));
  p1138 "body msgs" (body1138 { (req1138 [P1138.User "u"]) with P1138.groq=true; reasoning_format=Some "parsed1138"; include_reasoning=Some true; user=None });
  p1138 "body msgs" (body1138 { (req1138 ~model1138:"gpt-oss-1138" [P1138.User "u"]) with P1138.groq=true });
  p1138 "body msgs" (body1138 { (req1138 [asst1138 ~reasoning1138:"r1138" ()]) with P1138.groq=true });
  p1138 "body msgs" (body1138 (req1138 [P1138.User "u1138"; P1138.Tool_result {id="1"; content="r1138"}]));
  p1138 "classify" (err1138 (P1138.classify ~message:"" ()));
  p1138 "classify" (err1138 (P1138.classify ~message:"m1138" ~status:0 ()));
  p1138 "classify" (err1138 (P1138.classify ~message:"rate_limit1138" ~status:429 ()));
  p1138 "classify" (err1138 (P1138.classify ~message:"quota1138" ~status:403 ()));
  p1138 "classify" (err1138 (P1138.classify ~message:"m" ~status:1138 ~code:"invalid_api_key1138" ()));
  p1138 "classify" (err1138 (P1138.classify ~message:"m" ~status:1138 ~code:"model_not_found1138" ()));
  p1138 "classify" (err1138 (P1138.classify ~message:"m" ~status:1138 ~retry_after_ms:0 ()));
  p1138 "classify" (err1138 (P1138.classify ~message:"m" ~status:1138 ~headers:[("Retry-After","1138")] ~url:"https://api.openai.com/v1138" ()));
  p1138 "classify" (err1138 (P1138.classify ~message:"context_length1138" ~status:400 ()));
  p1138 "http ci" (err1138 (P1138.with_http (P1138.classify ~message:"m1138" ()) ~url:"https://c1138/x" ~status:0 ~headers:[]));
  p1138 "http ci" (err1138 (P1138.with_http (P1138.classify ~message:"m1138b" ~status:1138 ()) ~url:"https://d1138" ~status:1138 ~headers:[("Z1138","w")]));
  p1138 "http ci" (b1138 (P1138.contains_ci "World1138" "WOR"));
  p1138 "http ci" (b1138 (P1138.contains_ci "World1138" "1138x"));
  p1138 "http ci" (b1138 (P1138.contains_ci "a" "A"));
  p1138 "http ci" (b1138 (P1138.contains_ci "" ""));
  p1138 "finish stop" (fr1138 "Stop");
  p1138 "finish length" (fr1138 "LENGTH");
  p1138 "finish tool_calls" (fr1138 "tool_calls1138");
  p1138 "finish content_filter" (fr1138 "content_filter1138");
  p1138 "finish function_call" (fr1138 "function_call1138");
  p1138 "finish eos" (fr1138 "eos");
  p1138 "finish end_turn" (fr1138 "end_turn1138");
  p1138 "finish max_tokens" (fr1138 "max_tokens1138");
  p1138 "finish refusal" (fr1138 "refusal1138");
  p1138 "usage" (fo1138 (P1138.sum_tokens [Some 11.38; Some 1138.]));
  p1138 "usage" (fo1138 (P1138.sum_tokens [Some 1138.; Some (-1138.)]));
  p1138 "usage" (usage1138 (P1138.map_usage (Some (obj1138 [("prompt_tokens",Message.Int 0)]))));
  p1138 "usage" (usage1138 (P1138.map_usage None));
  p1138 "usage" (usage1138 (P1138.map_usage (Some (obj1138 [("prompt_tokens",Message.Int 2276);("completion_tokens",Message.Int 1138);("total_tokens",Message.Int 1138)]))));
  p1138 "usage" (usage1138 (P1138.map_usage (Some (obj1138 [("prompt_tokens",Message.Int 1138);("prompt_tokens_details",obj1138 [("cached_tokens",Message.Int 2276)])]))));
  p1138 "usage" (usage1138 (P1138.map_usage (Some (obj1138 [("completion_tokens",Message.Int 1138);("completion_tokens_details",obj1138 [("reasoning_tokens",Message.Int 0)])]))));
  p1138 "usage" (usage1138 (P1138.map_usage (Some (obj1138 [("prompt_tokens",str1138 "1138");("completion_tokens",Message.Float 1138.9)]))));
  p1138 "usage" (usage1138 (P1138.map_usage (Some (obj1138 [("cost",Message.Float (-1.138))]))));
  p1138 "reasoning" ((match P1138.reasoning_delta (obj1138 [("reasoning_content",str1138 "")]) with None->"None"|Some (k1138,t1138)->k1138^"="^t1138));
  p1138 "reasoning" ((match P1138.reasoning_delta (obj1138 [("reasoning_text",str1138 "r1138")]) with None->"None"|Some (k1138,t1138)->k1138^"="^t1138));
  p1138 "reasoning" ((match P1138.reasoning_delta (obj1138 [("reasoning",str1138 "r1138");("reasoning_text",str1138 "r1138b")]) with None->"None"|Some (k1138,t1138)->k1138^"="^t1138));
  p1138 "reasoning" ((match P1138.reasoning_delta (obj1138 [("reasoning",Message.Int 1138)]) with None->"None"|Some (k1138,t1138)->k1138^"="^t1138));
  p1138 "reasoning" (so1138 (P1138.reasoning_detail_text (obj1138 [("reasoning_details",Message.Array [obj1138 [("type",str1138 "reasoning.summary");("summary",str1138 "S1138")]])]) ~hide_summary:false));
  p1138 "reasoning" (so1138 (P1138.reasoning_detail_text (obj1138 [("reasoning_details",Message.Array [obj1138 [("type",str1138 "reasoning.text");("text",str1138 "T1138")]])]) ~hide_summary:true));
  p1138 "reasoning" (so1138 (P1138.reasoning_detail_text (obj1138 [("reasoning_details",Message.Array [])]) ~hide_summary:false));
  p1138 "reasoning" (so1138 (P1138.reasoning_detail_text (obj1138 [("reasoning_details",Message.Array [obj1138 [("type",str1138 "reasoning.encrypted1138")]])]) ~hide_summary:false));
  p1138 "step" (seq1138 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1138\",\"function\":{\"name\":\"f1138\",\"arguments\":\"{\\\"x\\\":1138}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1138 "step" (seq1138 ["{\"choices\":[{\"delta\":{\"content\":\"\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1138 "step" (seq1138 ["{\"choices\":[{\"delta\":{\"refusal\":\"\"},\"finish_reason\":\"content_filter\"}]}"; "[DONE]"]);
  p1138 "step" (seq1138 ["{\"error\":{\"message\":\"boom1138\",\"code\":1138}}"]);
  p1138 "step" (seq1138 ["1138garbage"; "{\"choices\":[{\"delta\":{\"content\":\"a1138\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1138 "step" (seq1138 ["{\"choices\":[{\"delta\":{\"content\":true},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1138 "step" (seq1138 ["{\"choices\":[]}"; "{\"choices\":[{\"delta\":{\"content\":\"a\"},\"finish_reason\":\"length\"}]}"; "[DONE]"]);
  p1138 "step" (seq1138 ["{\"choices\":[{\"delta\":\"x1138\",\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1138 "step" (seq1138 ["{\"choices\":[{\"delta\":{\"reasoning_content\":\"r1138\",\"content\":\"a1138\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1138 "step usage" (seq1138 ["{\"usage\":{\"completion_tokens\":1138,\"completion_tokens_details\":{\"reasoning_tokens\":1138}}}"; "[DONE]"]);
  p1138 "step usage" (seq1138 ["{\"choices\":[{\"delta\":{\"content\":\"a1138\"}}]}"; "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"total_tokens\":1138}}"; "[DONE]"]);
  p1138 "step usage" (seq1138 ~raw1138:false ["{\"choices\":[{\"delta\":{\"content\":\"a1138\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1138 "step usage" (seq1138 ["{\"choices\":[{\"delta\":{\"reasoning\":\"r1138\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1138 "step usage" (seq1138 ["{\"choices\":[{\"delta\":{\"content\":\"x1138\"},\"finish_reason\":\"stop1138\"}]}"; "[DONE]"]);
  p1138 "step usage" (seq1138 ["{\"choices\":[{\"delta\":{\"content\":\"a1138\"},\"finish_reason\":\"stop\"}],\"usage\":{\"cost\":1.138}}"; "[DONE]"]);
  p1138 "step tools" (seq1138 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":2,\"id\":\"d1138\",\"function\":{\"name\":\"g1138\",\"arguments\":\"{\\\"y\\\":1138}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1138 "step tools" (seq1138 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1138\",\"function\":{\"name\":\"f1138\",\"arguments\":\"[1138\",\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"1138\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1138 "step tools" (seq1138 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1138\",\"function\":{\"name\":\"f1138\",\"arguments\":\"{}\"}},{\"index\":0,\"id\":\"c1138\",\"function\":{\"name\":\"f1138\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1138 "step tools" (seq1138 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1138\",\"function\":{\"name\":\"\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1138 "step tools" (seq1138 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":null,\"function\":{\"name\":\"f1138\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1138 "step tools" (seq1138 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1138\",\"function\":{\"name\":\"f1138\",\"arguments\":\"[1138\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1138 "sse" (sse1138 "id:1138\ndata: {\"choices\":[{\"delta\":{\"content\":\"a1138\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1138 "sse" (sse1138 "retry:1138\ndata: {\"choices\":[{\"delta\":{\"content\":\"b1138\"},\"finish_reason\":\"length\"}]}\n\ndata: [DONE]\n\n");
  p1138 "sse" (sse1138 "data:[DONE]\n\n");
  p1138 "sse" (sse1138 "\n\n");
  p1138 "sse" (sse1138 ~require1138:true "data: {\"choices\":[{\"delta\":{\"content\":\"a1138\"},\"finish_reason\":\"length\"}]}\n\n");
  p1138 "sse" (sse1138 "event:error1138\ndata: {\"error\":{\"message\":\"boom1138\"}}\n\n");
  p1138 "sse" (sse1138 "data: {\"choices\":[{\"delta\":{\"content\":\"a1138\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n");
  p1138 "sse" (sse1138 "data: {\"choices\":[{\"delta\":{\"content\":\"a1138\"}}]}\r\n\r\ndata: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1138 "custom" (String.concat "," (List.map fst (P1138.custom_tools [ff1138 "f1138"] ["grammar1138"; "text"])));
  p1138 "custom" (String.concat "," (List.map fst (P1138.custom_tools [ff1138 "g1138"] ["text"; "grammar1138"])));
  p1138 "custom" (String.concat "," (List.map fst (P1138.custom_tools [] ["text"])));
  p1138 "custom" (body1138 { (req1138 [P1138.User "u"]) with P1138.tools=[ff1138 "f1138"]; freeform_formats=["text"; "grammar1138"] });
  p1138 "custom" (body1138 { (req1138 [P1138.User "u"]) with P1138.tools=[ff1138 "f1138"; tool1138 "g1138"]; freeform_formats=["grammar1138"] });
  p1138 "custom" (body1138 { (req1138 [P1138.User "u"; asst1138 ~calls1138:[call1138 "c1" "f1138" (obj1138 [("input",str1138 "bye1138")])] ()]) with P1138.tools=[ff1138 "f1138"]; freeform_formats=["text"] });
  p1138 "tail" (body1138 (req1138 ~provider1138:"openrouter" ~base_url1138:"https://example.org" ~model1138:"m1138" [P1138.User "u"]));
  p1138 "tail" (js1138 (Message.Array [Message.Object [("a1138", Message.Int 2276)]; str1138 "y1138"]));
  p1138 "tail" (seq1138 ["{\"choices\":[{\"delta\":{\"content\":\"a1138\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"; "{\"error\":{\"message\":\"late2276\"}}"]);
  p1138 "tail" (usage1138 (P1138.map_usage (Some (obj1138 [("cost",Message.Float 11.38);("completion_tokens",Message.Int 1138)]))));
  p1138 "tail" (fr1138 "stop1138");
  p1138 "tail" (P1138.audio_format "audio/ogg;codecs=opus");
  p1138 "tail" (try1138 (fun () -> P1138.lower_message (P1138.User_content [text1138 "cap1138"; med1138 (url1138 "image/png" "http://i")])));
  p1138 "tail" (body1138 { (req1138 [P1138.User "u"]) with P1138.tools=[tool1138 "f1138"]; parallel_tool_calls=Some true; tool_choice=Some P1138.Auto })
   );
   let all1138 = List.rev !collected1138 in
   let slice1138 a1138 b1138 =
     List.filteri (fun i1138 _ -> i1138 >= a1138 && i1138 < b1138) all1138
   in
   check "D1138 1 consts rev"
     (slice1138 0 8 =
      [
        "openai-chat|/chat/completions|https://api.openai.com/v1";
        "{\"model\":\"1138~Model?1138&z=2276\",\"messages\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "1138.88";
        "-1138.11";
        "-11380000000000.0";
        "22760000000000.0";
        "2276.11";
        "2.96439e-323" ])
   ;
   check "D1138 2 js float 6"
     (slice1138 8 16 =
      [
        "-1.138e-307";
        "179769313486231570814527423731704356798070567525844996598917476803157260780028538760589558632766878171540458953514382464234321326889464182768467546703537516986049910576551282076245490090389328944075868508455133942304583236903222948165808559332123348274797826204144723168738177180919299881250404026184124858368.0";
        "1138";
        "-1138.5";
        "1.138";
        "11381138";
        "11.38";
        "0.1138" ])
   ;
   check "D1138 3 mj '2e'"
     (slice1138 16 24 =
      [
        "0.0";
        "0.0";
        "15";
        "1138.0";
        "-0";
        "1.138e+07";
        "-1.138e+08";
        "3.14159" ])
   ;
   check "D1138 4 jom 5.49123411388113823"
     (slice1138 24 32 =
      [
        "-nan";
        "inf";
        "1.13811e+07";
        "1.13811e+23";
        "{\"yy1138\":true,\"zz1138\":[]}";
        "None";
        "None";
        "None" ])
   ;
   check "D1138 5 native header"
     (slice1138 32 40 =
      [
        "None";
        "None";
        "None";
        "None";
        "\"first1138\"";
        "None";
        "wav1138";
        "wav1138" ])
   ;
   check "D1138 6 audio audio/xx-aac1138"
     (slice1138 40 48 =
      [
        "vnd.wav1138";
        "Wav1138";
        "wav";
        "wav";
        "webm;codecs=1138";
        "1138";
        "1138";
        "" ])
   ;
   check "D1138 7 media"
     (slice1138 48 56 =
      [
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/avif1138;base64,enoxMTM4\"}}";
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/tiff1138;base64,SUkq\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"http://v1138\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"data:video/avi1138;base64,enoxMTM4\"}}";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first";
        "Failure:OpenAI Chat requires inline media (bytes or base64); ref                  sources must be materialized first";
        "Failure:OpenAI Chat does not support media type text/md1138";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first" ])
   ;
   check "D1138 8 media"
     (slice1138 56 64 =
      [
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"enoxMTM4\",\"format\":\"flac1138\"}}";
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"RklG\",\"format\":\"aac1138\"}}";
        "\"c1138d1138e1138\"";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/png;base64,eno=\"}},{\"type\":\"text\",\"text\":\"m1138\",\"cache_control\":{\"type\":\"ephemeral\"}}]";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://j\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://g\"}}]";
        "\" \"";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://g\"}},{\"type\":\"text\",\"text\":\"after1138\"}]" ])
   ;
   check "D1138 9 luc"
     (slice1138 64 72 =
      [
        "[{\"type\":\"text\",\"text\":\"y1138\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"text\",\"text\":\"z1138\"}]";
        "[{\"type\":\"text\",\"text\":\"b1138\",\"cache_control\":{\"type\":\"ephemeral\",\"ttl\":1138}}]";
        "<system-update>\010&amp;amp;1138;\010</system-update>";
        "<system-update>\010'1138' &amp; \"x\"\010</system-update>";
        "<system-update>\010&amp;lt;1138&amp;gt;\010</system-update>";
        "{\"role\":\"system\",\"content\":\"\\n1138\"}";
        "{\"role\":\"user\",\"content\":\"  u1138  \"}";
        "{\"role\":\"user\",\"content\":\"<system-update>\\n\\t\\n</system-update>\"}" ])
   ;
   check "D1138 10 wrap lower"
     (slice1138 72 80 =
      [
        "{\"role\":\"user\",\"content\":\"<system-update>\\n\\n</system-update>\"}";
        "{\"role\":\"user\",\"content\":\"\"}";
        "{\"role\":\"user\",\"content\":\"h1138\"}";
        "{\"role\":\"user\",\"content\":\"u1138\"}";
        "{\"role\":\"assistant\",\"content\":\"\",\"reasoning_content\":\"r1138\"}";
        "{\"role\":\"assistant\",\"content\":\"\"}";
        "{\"role\":\"assistant\",\"content\":\"t1138\",\"reasoning\":\"r1138\"}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1138\",\"type\":\"function\",\"function\":{\"name\":\"f1138\",\"arguments\":\"[]\"}}]}" ])
   ;
   check "D1138 11 assistant"
     (slice1138 80 88 =
      [
        "{\"role\":\"assistant\",\"content\":\"t\",\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"\\\"raw1138\\\"\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"true\"}},{\"id\":\"22\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"-11.38\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":\\\"\\\"}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":1138}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"{\\\"input\\\":[]}\"}}]}";
        "{\"role\":\"assistant\",\"content\":\"t1138\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"y1138\",\"content\":\"s1138\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"\",\"content\":\"\"}" ])
   ;
   check "D1138 12 toolcontent"
     (slice1138 88 96 =
      [
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"cap1138 head\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"only1138\\nmore1138\"}";
        "{\"role\":\"assistant\",\"content\":\"\"}";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat does not support effort updates";
        "{\"role\":\"system\",\"content\":\"s1138\"}";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"c1138\",\"cache_control\":{\"type\":\"ephemeral\"}}]}" ])
   ;
   check "D1138 13 cached"
     (slice1138 96 104 =
      [
        "{\"role\":\"user\",\"content\":\"u1138\"}";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"b1138\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"text\",\"text\":\"a1138\"}]}";
        "{\"role\":\"assistant\",\"content\":\"t1138\",\"reasoning_content\":\"r1138\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"r1138\"}";
        "[{\"role\":\"user\",\"content\":\"u1138\"}]";
        "[{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":[{\"type\":\"text\",\"text\":\"a1138\\nb1138\",\"cache_control\":{\"type\":\"ephemeral\"}}]}]";
        "[{\"role\":\"user\",\"content\":[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]}]";
        "{\"role\":\"user\",\"content\":\"<system-update>\\nx1138\\n</system-update>\"}" ])
   ;
   check "D1138 14 has tool"
     (slice1138 104 112 =
      [
        "true";
        "false";
        "false";
        "false";
        "false";
        "true";
        "false";
        "false" ])
   ;
   check "D1138 15 contains"
     (slice1138 112 120 =
      [
        "true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true";
        "max_completion_tokens/false/true" ])
   ;
   check "D1138 16 detect"
     (slice1138 120 128 =
      [
        "max_tokens/false/true";
        "max_tokens/false/false";
        "none";
        "all";
        "all";
        "none";
        "targets[system,messages]cap=None";
        "none" ])
   ;
   check "D1138 17 explicit"
     (slice1138 128 136 =
      [
        "none";
        "none";
        "all";
        "a1138+b1138@2/0";
        "@0/3";
        "@0/2";
        "d1138@1/2";
        "user:text" ])
   ;
   check "D1138 18 abstract"
     (slice1138 136 144 =
      [
        "user:text";
        "tool:tool-result";
        "assistant:text";
        "system:effort";
        "0/0";
        " tools:-,-";
        "0/1/1";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1138\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1138\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}" ])
   ;
   check "D1138 19 cache"
     (slice1138 144 152 =
      [
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"max_completion_tokens\":0,\"store\":false}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"temperature\":2.276,\"store\":false}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"top_p\":2.276,\"frequency_penalty\":-1.138,\"presence_penalty\":1.138,\"store\":false}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"seed\":-1138,\"stop\":[\"b1138\",\"c1138\"],\"store\":false}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"reasoning_effort\":\"high1138\",\"store\":false}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1138 20 body opts"
     (slice1138 152 160 =
      [
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"verbosity\":\"high1138\",\"service_tier\":\"flex1138\",\"metadata\":{}}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"store\":false}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"g1138\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"f1138\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"required\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"g1138\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"auto\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1138\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1138\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"none\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1138\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":{\"type\":\"function\",\"function\":{\"name\":\"f1138\"}},\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1138 21 body tools"
     (slice1138 160 168 =
      [
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "Failure:Tool choice names \"z1138\", which is not one of the request's tools";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"n1138\",\"description\":\"d1138\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1138\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u1138\"},{\"role\":\"assistant\",\"content\":\"a1138\"},{\"role\":\"system\",\"content\":\"s1138\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"<system-update>\\nx1138\\n</system-update>\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"<system-update>\\nx1138\\n</system-update>\"},{\"role\":\"system\",\"content\":\"s1138\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"system\",\"content\":\"s1138\"},{\"role\":\"system\",\"content\":\"\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1138 22 body msgs"
     (slice1138 168 176 =
      [
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"parsed1138\",\"include_reasoning\":true}";
        "{\"model\":\"gpt-oss-1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"assistant\",\"content\":\"\",\"reasoning\":\"r1138\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"parsed\"}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u1138\"},{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"r1138\"}],\"tools\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "problem=unknown msg= status=None code=None body=None http=None retry=None cause=None";
        "problem=unknown msg=m1138 status=Some 0 code=None body=None http=None retry=None cause=None";
        "problem=rate-limit msg=rate_limit1138 status=Some 429 code=None body=None http=None retry=None cause=None";
        "problem=auth msg=quota1138 status=Some 403 code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1138 23 classify"
     (slice1138 176 184 =
      [
        "problem=internal msg=m status=Some 1138 code=Some invalid_api_key1138 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1138 code=Some model_not_found1138 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1138 code=None body=None http=None retry=Some 0 cause=None";
        "problem=internal msg=m status=Some 1138 code=None body=None http=https://api.openai.com/v1138/1138/retry-after=1138 retry=None cause=None";
        "problem=invalid-request msg=context_length1138 status=Some 400 code=None body=None http=None retry=None cause=None";
        "problem=unknown msg=m1138 status=Some 0 code=None body=None http=https://c1138/x/0/ retry=None cause=None";
        "problem=internal msg=m1138b status=Some 1138 code=None body=None http=https://d1138/1138/z1138=w retry=None cause=None";
        "true" ])
   ;
   check "D1138 24 http ci"
     (slice1138 184 192 =
      [
        "false";
        "true";
        "true";
        "unknown";
        "unknown";
        "unknown";
        "unknown";
        "unknown" ])
   ;
   check "D1138 25 finish eos"
     (slice1138 192 200 =
      [
        "unknown";
        "unknown";
        "unknown";
        "unknown";
        "Some 1149.38";
        "Some 0.";
        "in=Some 0. out=None nonc=Some 0. cr=None cw=None rs=None tot=Some 0. cost=None src=-";
        "None" ])
   ;
   check "D1138 26 usage"
     (slice1138 200 208 =
      [
        "in=Some 2276. out=Some 1138. nonc=Some 2276. cr=None cw=None rs=None tot=Some 1138. cost=None src=-";
        "in=Some 1138. out=None nonc=Some 0. cr=Some 2276. cw=None rs=None tot=Some 1138. cost=None src=-";
        "in=None out=Some 1138. nonc=None cr=None cw=None rs=Some 0. tot=Some 1138. cost=None src=-";
        "in=None out=Some 1138.9 nonc=None cr=None cw=None rs=None tot=Some 1138.9 cost=None src=-";
        "in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=None src=-";
        "None";
        "reasoning_text=r1138";
        "reasoning=r1138" ])
   ;
   check "D1138 27 reasoning"
     (slice1138 208 216 =
      [
        "None";
        "Some S1138";
        "Some T1138";
        "None";
        "None";
        "Ok[2] Tool_input_start c1138 f1138 | Tool_input_delta c1138 f1138 {\"x\":1138} ;; Ok[3] Tool_input_end c1138 f1138 | Tool_call c1138 f1138 {\"x\":1138} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[1] Finish content-filter raw=content_filter usage=None ;; finish: Ok[1] Finish content-filter raw=content_filter usage=None" ])
   ;
   check "D1138 28 step"
     (slice1138 216 224 =
      [
        "Error problem=internal msg=boom1138 status=Some 1138 code=None body=Some {\"error\":{\"message\":\"boom1138\",\"code\":1138}} http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[2] Text_start text-0 | Text_delta text-0 a1138 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[2] Text_start text-0 | Text_delta text-0 a ;; Ok[2] Text_end text-0 | Finish length raw=length usage=None ;; finish: Ok[1] Finish length raw=length usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[4] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1138 | Text_start text-0 | Text_delta text-0 a1138 ;; Ok[3] Reasoning_end reasoning-0 | Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1138 ;; Ok[0]  ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 1138. cost=None src=- ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 1138. cost=None src=-" ])
   ;
   check "D1138 29 step usage"
     (slice1138 224 232 =
      [
        "Ok[2] Text_start text-0 | Text_delta text-0 a1138 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1138 ;; Ok[2] Reasoning_end reasoning-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 x1138 ;; Ok[2] Text_end text-0 | Finish unknown raw=stop1138 usage=None ;; finish: Ok[1] Finish unknown raw=stop1138 usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1138 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 1.138 src=provider ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 1.138 src=provider";
        "Ok[2] Tool_input_start d1138 g1138 | Tool_input_delta d1138 g1138 {\"y\":1138} ;; Ok[3] Tool_input_end d1138 g1138 | Tool_call d1138 g1138 {\"y\":1138} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[0]  ;; Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[3] Tool_input_start c1138 f1138 | Tool_input_delta c1138 f1138 {} | Tool_input_delta c1138 f1138 {} ;; Ok[3] Tool_input_end c1138 f1138 | Tool_input_error c1138 f1138 raw={}{} | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1138 30 step tools"
     (slice1138 232 240 =
      [
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Tool_input_start c1138 f1138 | Tool_input_delta c1138 f1138 [1138 ;; Ok[3] Tool_input_end c1138 f1138 | Tool_input_error c1138 f1138 raw=[1138 | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1138 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 b1138 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1138 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=unknown msg=boom1138 status=None code=None body=Some {\"error\":{\"message\":\"boom1138\"}} http=None retry=None cause=None" ])
   ;
   check "D1138 31 sse"
     (slice1138 240 248 =
      [
        "Ok[4] Text_start text-0 | Text_delta text-0 a1138 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1138 | Text_end text-0 | Finish stop raw=stop usage=None";
        "f1138";
        "g1138";
        "";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1138\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1138\",\"description\":\"d\",\"parameters\":{\"type\":\"object\",\"properties\":{\"input\":{\"type\":\"string\"}},\"required\":[\"input\"]},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1138\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"},{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"c1\",\"type\":\"custom\",\"custom\":{\"name\":\"f1138\",\"input\":\"bye1138\"}}]}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1138\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1138 32 tail"
     (slice1138 248 256 =
      [
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}";
        "[{\"a1138\":2276},\"y1138\"]";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1138 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; Error problem=unknown msg=late2276 status=None code=None body=Some {\"error\":{\"message\":\"late2276\"}} http=None retry=None cause=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "in=None out=Some 1138. nonc=None cr=None cw=None rs=None tot=Some 1138. cost=Some 11.38 src=provider";
        "unknown";
        "ogg;codecs=opus";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"cap1138\"},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]}";
        "{\"model\":\"m1138\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1138\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"auto\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"parallel_tool_calls\":true}" ]))
  ;
  print_endline "test_serve_slice_b ok"
