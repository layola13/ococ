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
  print_endline "test_serve_slice_b ok"
