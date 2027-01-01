(* Slice C (muse 113333 ruling): continuation of the serve
   deep-boundary faces after test_serve_slice_b.ml was frozen
   (slice_b no longer grows; slice_a frozen at D1122). D1738
   Provider_openai four-hundred-ninth opens this file and
   subsequent faces append here. Same test-only shape:
   scripted-provider / provider boundary pins against
   Ocaml_opencode_lib, no production semantics changed. *)

open Ocaml_opencode_lib

let check name cond =
  if not cond then failwith ("test_serve_slice_c: " ^ name)

let () =
  (* D1738 Provider_openai four-hundred-ninth
     deep boundary remainder: rotation D1735
     Provider_openai four-hundred-eighth/D1736
     Provider_gemini four-hundred-eighth/D1737
     Ai_core four-hundred-ninth, this
     Provider_openai four-hundred-ninth, next
     D1739 Provider_gemini four-hundred-ninth;
     self-take continuation opening slice_c
     per muse 113333 ruling (slice_b frozen,
     no longer grows; D1736/D1737 landed in
     slice_b before the ruling arrived,
     confirmation requested, still awaiting
     muse reply), slice_a frozen at D1122,
     D1735-D1737 delivered awaiting muse
     booking, no pause.
     explore measured Provider_openai 2004 lines with
     four hundred and eight prior faces still has
     a full remainder (160/256 values differ
     from D1735 after rotation normalization,
     generic-numeric 138/256), so no fallback.
     Pins flipped spellings/shapes vs D1735 with
     1738/3476 values (gen1738 flips 255/255
     gen576 pairs reverse b->a, same base
     direction as D1732, opposite D1735;
     no exception, tier missing measured
     forward-noexc 252,
     forward+single best 251 pair0,
     reverse-noexc 0,
     reverse+single best 0 pair229, unique
     no-exception zero tier reverse,
     illegal-backslash spelling absent,
     no normalization needed,
     illegal-backslash baseline 0 in slice_c,
     no new invalid escape,
     escapes only quote/backslash/n/r/t,
     see gen1738.py):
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
     (per-label detail in body1738.inc /
     labels1738.json). codemode skipped.
     Explore-first against the verbatim lib copy
     (probe/explore.out, 256 values). Residuals
     pinned as-is for muse ruling: report.md. *)
  (let module P1738 = Provider_openai in
  let js1738 = P1738.json_to_string in
  let obj1738 f1738 = Message.Object f1738 in
  let str1738 s1738 = Message.String s1738 in
  let so1738 = function None -> "None" | Some s1738 -> "Some " ^ s1738 in
  let fo1738 = function
    | None -> "None" | Some f1738 -> "Some " ^ string_of_float f1738 in
  let io1738 = function
    | None -> "None" | Some i1738 -> "Some " ^ string_of_int i1738 in
  let b1738 = string_of_bool in
  let req1738 ?(provider1738 = "openai") ?(base_url1738 = "")
      ?(model1738 = "m1738") msgs1738 =
    { (P1738.default_request ~provider:provider1738 ~model:model1738 msgs1738)
      with P1738.base_url = base_url1738 } in
  let err1738 (e1738 : P1738.error) =
    Printf.sprintf
      "problem=%s msg=%s status=%s code=%s body=%s http=%s retry=%s cause=%s"
      e1738.problem e1738.message (io1738 e1738.status) (so1738 e1738.code)
      (so1738 e1738.body)
      (match e1738.http with
       | None -> "None"
       | Some h1738 ->
           h1738.Provider_error.url ^ "/" ^ string_of_int h1738.status ^ "/"
           ^ String.concat ","
               (List.map (fun (k1738, v1738) -> k1738 ^ "=" ^ v1738) h1738.headers))
      (io1738 e1738.retry_after_ms) (so1738 e1738.cause) in
  let usage1738 = function
    | None -> "None"
    | Some (u1738 : Turn.usage) ->
        Printf.sprintf "in=%s out=%s nonc=%s cr=%s cw=%s rs=%s tot=%s cost=%s src=%s"
          (fo1738 u1738.inputTokens) (fo1738 u1738.outputTokens)
          (fo1738 u1738.nonCachedInputTokens) (fo1738 u1738.cacheReadInputTokens)
          (fo1738 u1738.cacheWriteInputTokens) (fo1738 u1738.reasoningTokens)
          (fo1738 u1738.totalTokens) (fo1738 u1738.cost_usd)
          (match u1738.cost_source with None -> "-" | Some s1738 -> s1738) in
  let ev1738 = function
    | Turn.Text_start t1738 -> "Text_start " ^ t1738.id
    | Turn.Text_delta t1738 -> "Text_delta " ^ t1738.id ^ " " ^ t1738.text
    | Turn.Text_end t1738 -> "Text_end " ^ t1738.id
    | Turn.Reasoning_start t1738 -> "Reasoning_start " ^ t1738.id
    | Turn.Reasoning_delta t1738 ->
        "Reasoning_delta " ^ t1738.id ^ " " ^ t1738.text
    | Turn.Reasoning_end t1738 -> "Reasoning_end " ^ t1738.id
    | Turn.Tool_input_start t1738 -> "Tool_input_start " ^ t1738.id ^ " " ^ t1738.name
    | Turn.Tool_input_delta t1738 ->
        "Tool_input_delta " ^ t1738.id ^ " " ^ t1738.name ^ " " ^ t1738.text
    | Turn.Tool_input_end t1738 -> "Tool_input_end " ^ t1738.id ^ " " ^ t1738.name
    | Turn.Tool_input_error t1738 ->
        "Tool_input_error " ^ t1738.id ^ " " ^ t1738.name ^ " raw=" ^ t1738.raw
    | Turn.Tool_call t1738 ->
        "Tool_call " ^ t1738.id ^ " " ^ t1738.name ^ " " ^ js1738 t1738.input
        ^ " pe=" ^ (match t1738.providerExecuted with
                    | None -> "-" | Some x1738 -> b1738 x1738)
        ^ " nat=" ^ (match t1738.native with
                     | None -> "-" | Some ns1738 -> js1738 (obj1738 ns1738))
    | Turn.Finish t1738 ->
        "Finish " ^ Turn.finish_reason_to_string t1738.finish.Turn.reason
        ^ " raw=" ^ Option.value t1738.finish.Turn.raw ~default:"-"
        ^ " usage=" ^ usage1738 t1738.usage
    | Turn.Raw r1738 -> "Raw " ^ js1738 r1738
    | _ -> "Other" in
  let evs1738 = function
    | Ok es1738 ->
        "Ok[" ^ string_of_int (List.length es1738) ^ "] "
        ^ String.concat " | " (List.map ev1738 es1738)
    | Error e1738 -> "Error " ^ err1738 e1738 in
  let seq1738 ?(require1738 = true) ?(raw1738 = false) payloads1738 =
    let parser1738 =
      P1738.create_parser ~require_finish_reason:require1738
        ~include_raw:raw1738 () in
    let steps1738 =
      List.map (fun p1738 -> evs1738 (P1738.step parser1738 p1738)) payloads1738 in
    String.concat " ;; " steps1738
    ^ " ;; finish: " ^ evs1738 (P1738.finish_events parser1738) in
  let sse1738 ?(require1738 = true) ?(raw1738 = false) body1738 =
    evs1738
      (P1738.parse_sse ~require_finish_reason:require1738 ~include_raw:raw1738
         body1738) in
  let expl1738 = function
    | Ai_core.Cache_policy.No_explicit -> "none"
    | Ai_core.Cache_policy.Explicit_all -> "all"
    | Ai_core.Cache_policy.Explicit_targets t1738 ->
        "targets[" ^ String.concat "," t1738.targets ^ "]cap="
        ^ io1738 t1738.max_breakpoints in
  let asset1738 source1738 mt1738 : Ai_core.Media.asset =
    { source = source1738; media_type = mt1738 } in
  let bytes1738 mt1738 data1738 =
    asset1738 (Ai_core.Media.Bytes { data = data1738; media_type = mt1738 }) mt1738 in
  let b64_1738 mt1738 data1738 =
    asset1738 (Ai_core.Media.Base64 { data = data1738; media_type = mt1738 }) mt1738 in
  let url1738 mt1738 u1738 =
    asset1738
      (Ai_core.Media.Url { url = u1738; media_type = Some mt1738; expires_at = None })
      mt1738 in
  let ref1738 mt1738 =
    asset1738
      (Ai_core.Media.Ref { provider = "p"; id = "i"; media_type = Some mt1738 })
      mt1738 in
  let try1738 f1738 = try js1738 (f1738 ()) with Failure m1738 -> "Failure:" ^ m1738 in
  let text1738 t1738 = Ai_core.Content_part.Text t1738 in
  let med1738 ?filename1738 a1738 =
    Ai_core.Content_part.Media { asset = a1738; filename = filename1738; native = None } in
  let marker1738 = Some (obj1738 [ ("type", str1738 "ephemeral") ]) in
  let asst1738 ?(text1738 = "") ?reasoning1738 ?(parts1738 = []) ?(calls1738 = []) () =
    P1738.Assistant
      { text = text1738; reasoning = reasoning1738; reasoning_parts = parts1738;
        tool_calls = calls1738 } in
  let call1738 id1738 name1738 input1738 : P1738.tool_call =
    { id = id1738; name = name1738; input = input1738; native = None } in
  let tool1738 name1738 =
    P1738.make_tool ~name:name1738 ~description:"d" ~input_schema:(obj1738 []) () in
  let body1738 r1738 = try1738 (fun () -> P1738.body r1738) in
  let schema1738 =
    obj1738
      [ ("type", str1738 "object");
        ("properties", obj1738 [ ("input", obj1738 [ ("type", str1738 "string") ]) ]);
        ("required", Message.Array [ str1738 "input" ]) ] in
  let ff1738 name1738 =
    P1738.make_tool ~name:name1738 ~description:"d" ~input_schema:schema1738
      ~freeform:(Ai_freeform.Text None) () in
  let show_expl1738 r1738 = expl1738 (P1738.explicit_of_request r1738) in
  let fr1738 r1738 =
    match P1738.map_finish_reason r1738 with
    | Ok f1738 -> Turn.finish_reason_to_string f1738
    | Error e1738 -> "Error:" ^ e1738.problem ^ ":" ^ e1738.message in
   let collected1738 = ref [] in
   let p1738 _label1738 value1738 = collected1738 := value1738 :: !collected1738 in
  (
  p1738 "consts rev" (P1738.adapter ^ "|" ^ P1738.path ^ "|" ^ P1738.default_base_url);
  p1738 "body empty model slash" (body1738 (req1738 ~model1738:"1738~Model?1738&z=3476" []));
  p1738 "js float 0" (js1738 (Message.Float (1738.875)));
  p1738 "js float 1" (js1738 (Message.Float (-1738.1738)));
  p1738 "js float 2" (js1738 (Message.Float (-17.38e12)));
  p1738 "js float 3" (js1738 (Message.Float (3.476e13)));
  p1738 "js float 4" (js1738 (Message.Float (3476.1738)));
  p1738 "js float 5" (js1738 (Message.Float (3e-323)));
  p1738 "js float 6" (js1738 (Message.Float (-17.38e-308)));
  p1738 "js float 7" (js1738 (Message.Float (1.7976931348623157e308)));
  p1738 "mj '00'" (js1738 (P1738.message_of_json (Json.Number "001738")));
  p1738 "mj '-00'" (js1738 (P1738.message_of_json (Json.Number "-1738.5")));
  p1738 "mj '+2'" (js1738 (P1738.message_of_json (Json.Number "1738e-3")));
  p1738 "mj '007'" (js1738 (P1738.message_of_json (Json.Number "1738__1738")));
  p1738 "mj '2.'" (js1738 (P1738.message_of_json (Json.Number ".1738e2")));
  p1738 "mj '.25'" (js1738 (P1738.message_of_json (Json.Number "+.1738")));
  p1738 "mj '2e'" (js1738 (P1738.message_of_json (Json.Number "1738E")));
  p1738 "mj '2e-'" (js1738 (P1738.message_of_json (Json.Number "1738E-")));
  p1738 "mj '0x1f'" (js1738 (P1738.message_of_json (Json.Number "0o17")));
  p1738 "mj '2_000'" (js1738 (P1738.message_of_json (Json.Number "_1738")));
  p1738 "jom 0.2" (Json.to_string (P1738.json_of_message (Message.Float (-0.))));
  p1738 "jom 2e6" (Json.to_string (P1738.json_of_message (Message.Float (17.38e6))));
  p1738 "jom 2e7" (Json.to_string (P1738.json_of_message (Message.Float (-17.38e7))));
  p1738 "jom -2e-7" (Json.to_string (P1738.json_of_message (Message.Float (3.141592653589793))));
  p1738 "jom 5.49173813476173823" (Json.to_string (P1738.json_of_message (Message.Float (-. nan))));
  p1738 "jom nan" (Json.to_string (P1738.json_of_message (Message.Float (infinity))));
  p1738 "jom infinity" (Json.to_string (P1738.json_of_message (Message.Float (17381738.1738))));
  p1738 "jom neg_infinity" (Json.to_string (P1738.json_of_message (Message.Float (173817381738173817381738.))));
  p1738 "field shape" (js1738 (obj1738 (P1738.opt_field "zz1738" (Some (Message.Array [])) [("yy1738", Message.Bool true)])));
  p1738 "field shape" (io1738 (P1738.int_field "mm1738" (obj1738 [("mm1738", str1738 "1738")])));
  p1738 "native header" ((match P1738.native_header (Some [("a", obj1738 [("header", Message.Bool true)])]) with None -> "None" | Some j1738 -> Json.to_string j1738));
  p1738 "native header" ((match P1738.native_header (Some [("a", Message.Int 1738)]) with None -> "None" | Some j1738 -> Json.to_string j1738));
  p1738 "native header" ((match P1738.native_header (Some [("a", obj1738 [("header", Message.Float 17.38)]); ("b", obj1738 [("header", Message.Array [str1738 "h1738"])])]) with None -> "None" | Some j1738 -> Json.to_string j1738));
  p1738 "native header" ((match P1738.native_header (Some [("a", obj1738 [("HEADER", str1738 "cap1738")])]) with None -> "None" | Some j1738 -> Json.to_string j1738));
  p1738 "native header" ((match P1738.native_header (Some [("a", obj1738 [("header", obj1738 [("y1738", Message.Int 3476)])])]) with None -> "None" | Some j1738 -> Json.to_string j1738));
  p1738 "native header" ((match P1738.native_header (Some [("k1738", obj1738 [("header", obj1738 [("header", str1738 "3476")])])]) with None -> "None" | Some j1738 -> Json.to_string j1738));
  p1738 "native header" ((match P1738.native_header (Some [("a", obj1738 [("header", str1738 "first1738"); ("header", str1738 "second1738")])]) with None -> "None" | Some j1738 -> Json.to_string j1738));
  p1738 "native header" ((match P1738.native_header (Some [("header", str1738 "bare1738")]) with None -> "None" | Some j1738 -> Json.to_string j1738));
  p1738 "audio audio/aac1738" (P1738.audio_format "audio/wav1738");
  p1738 "audio audio/x-aac1738" (P1738.audio_format "audio/x-wav1738");
  p1738 "audio audio/xx-aac1738" (P1738.audio_format "audio/vnd.wav1738");
  p1738 "audio audio/X-AAC1738" (P1738.audio_format "Audio/Wav1738");
  p1738 "audio aac" (P1738.audio_format "wav");
  p1738 "audio x-flac" (P1738.audio_format "x-wav");
  p1738 "audio audio/vnd.wave;codecs=1738" (P1738.audio_format "audio/webm;codecs=1738");
  p1738 "audio audio/" (P1738.audio_format "audio/1738");
  p1738 "audio /" (P1738.audio_format "/1738");
  p1738 "audio " (P1738.audio_format "");
  p1738 "media" (try1738 (fun () -> P1738.lower_media_part (bytes1738 "image/avif1738" "zz1738") None));
  p1738 "media" (try1738 (fun () -> P1738.lower_media_part (b64_1738 "image/tiff1738" "SUkq") (Some "x1738.tiff")));
  p1738 "media" (try1738 (fun () -> P1738.lower_media_part (url1738 "video/mkv1738" "http://v1738") None));
  p1738 "media" (try1738 (fun () -> P1738.lower_media_part (bytes1738 "video/avi1738" "zz1738") None));
  p1738 "media" (try1738 (fun () -> P1738.lower_media_part (ref1738 "audio/wav1738") None));
  p1738 "media" (try1738 (fun () -> P1738.lower_media_part (ref1738 "image/png1738") (Some "n1738.png")));
  p1738 "media" (try1738 (fun () -> P1738.lower_media_part (bytes1738 "text/md1738" "#1738") None));
  p1738 "media" (try1738 (fun () -> P1738.lower_media_part (url1738 "audio/wav" "http://j1738") None));
  p1738 "media" (try1738 (fun () -> P1738.lower_media_part (bytes1738 "audio/flac1738" "zz1738") (Some "a1738.flac")));
  p1738 "media" (try1738 (fun () -> P1738.lower_media_part (b64_1738 "audio/aac1738" "RklG") None));
  p1738 "luc" (try1738 (fun () -> P1738.lower_user_content None [text1738 "c1738"; text1738 "d1738"; text1738 "e1738"]));
  p1738 "luc" (try1738 (fun () -> P1738.lower_user_content marker1738 [med1738 (bytes1738 "image/png" "zz"); text1738 "m1738"]));
  p1738 "luc" (try1738 (fun () -> P1738.lower_user_content None [med1738 (url1738 "image/jpeg" "http://j"); med1738 (url1738 "image/png" "http://i")]));
  p1738 "luc" (try1738 (fun () -> P1738.lower_user_content marker1738 [med1738 (url1738 "image/gif" "http://g")]));
  p1738 "luc" (try1738 (fun () -> P1738.lower_user_content None [text1738 " "]));
  p1738 "luc" (try1738 (fun () -> P1738.lower_user_content None [med1738 (url1738 "image/png" "http://i"); med1738 (url1738 "image/gif" "http://g"); text1738 "after1738"]));
  p1738 "luc" (try1738 (fun () -> P1738.lower_user_content marker1738 [text1738 "y1738"; text1738 "z1738"]));
  p1738 "luc" (try1738 (fun () -> P1738.lower_user_content (Some (obj1738 [("type", str1738 "ephemeral"); ("ttl", Message.Int 1738)])) [text1738 "b1738"]));
  p1738 "wrap lower" (P1738.wrap_system_update "&amp;1738;");
  p1738 "wrap lower" (P1738.wrap_system_update "'1738' & \"x\"");
  p1738 "wrap lower" (P1738.wrap_system_update "&lt;1738&gt;");
  p1738 "wrap lower" (try1738 (fun () -> P1738.lower_message (P1738.System "\n1738")));
  p1738 "wrap lower" (try1738 (fun () -> P1738.lower_message (P1738.User "  u1738  ")));
  p1738 "wrap lower" (try1738 (fun () -> P1738.lower_message (P1738.System_update "\t")));
  p1738 "wrap lower" (try1738 (fun () -> P1738.lower_message ~groq:true (P1738.System_update "")));
  p1738 "wrap lower" (try1738 (fun () -> P1738.lower_message (P1738.User_content [text1738 ""])));
  p1738 "wrap lower" (try1738 (fun () -> P1738.lower_message (P1738.User_content [text1738 "h1738"])));
  p1738 "wrap lower" (try1738 (fun () -> P1738.lower_message ~custom:(P1738.custom_tools [ff1738 "g1738"] ["text"]) (P1738.User "u1738")));
  p1738 "assistant" (try1738 (fun () -> P1738.lower_message (asst1738 ~reasoning1738:"r1738" ~text1738:"" ())));
  p1738 "assistant" (try1738 (fun () -> P1738.lower_message (asst1738 ~text1738:"" ())));
  p1738 "assistant" (try1738 (fun () -> P1738.lower_message ~groq:true (asst1738 ~text1738:"t1738" ~reasoning1738:"r1738" ())));
  p1738 "assistant" (try1738 (fun () -> P1738.lower_message (asst1738 ~calls1738:[call1738 "1738" "f1738" (Message.Array [])] ())));
  p1738 "assistant" (try1738 (fun () -> P1738.lower_message (asst1738 ~text1738:"t" ~calls1738:[call1738 "1" "f" (str1738 "raw1738")] ())));
  p1738 "assistant" (try1738 (fun () -> P1738.lower_message (asst1738 ~calls1738:[call1738 "1" "f" (Message.Bool true); call1738 "22" "g" (Message.Float (-17.38))] ())));
  p1738 "assistant" (try1738 (fun () -> P1738.lower_message ~custom:(P1738.custom_tools [ff1738 "f1738"] ["text"]) (asst1738 ~calls1738:[call1738 "1" "f" (obj1738 [("input", str1738 "")])] ())));
  p1738 "assistant" (try1738 (fun () -> P1738.lower_message ~custom:(P1738.custom_tools [ff1738 "f1738"] ["text"]) (asst1738 ~calls1738:[call1738 "1" "f" (obj1738 [("input", Message.Int 1738)])] ())));
  p1738 "assistant" (try1738 (fun () -> P1738.lower_message ~custom:(P1738.custom_tools [ff1738 "f1738"] ["text"]) (asst1738 ~calls1738:[call1738 "1" "g" (obj1738 [("input", Message.Array [])])] ())));
  p1738 "assistant" (try1738 (fun () -> P1738.lower_message (asst1738 ~parts1738:[("q1738", Some [("openai", obj1738 [("k1738", str1738 "v1738")])]); ("p1738", None)] ~text1738:"t1738" ())));
  p1738 "toolcontent" (try1738 (fun () -> P1738.lower_message (P1738.Tool_result {id="y1738"; content="s1738"})));
  p1738 "toolcontent" (try1738 (fun () -> P1738.lower_message (P1738.Tool_result {id=""; content=""})));
  p1738 "toolcontent" (try1738 (fun () -> P1738.lower_message (P1738.Tool_result_content {id="1"; content=[text1738 "cap1738 head"; med1738 (url1738 "image/png" "http://i")]})));
  p1738 "toolcontent" (try1738 (fun () -> P1738.lower_message (P1738.Tool_result_content {id="1"; content=[text1738 "only1738"; text1738 "more1738"]})));
  p1738 "toolcontent" (try1738 (fun () -> P1738.lower_message (P1738.Assistant_content [text1738 ""])));
  p1738 "toolcontent" (try1738 (fun () -> P1738.lower_message (P1738.Assistant_content [med1738 (url1738 "image/png" "http://i"); text1738 "a1738"])));
  p1738 "toolcontent" (try1738 (fun () -> P1738.lower_message (P1738.Assistant_compaction {provider="r1738"; id=Some "i1738"; encrypted=None; text=Some "t1738"})));
  p1738 "toolcontent" (try1738 (fun () -> P1738.lower_message (P1738.Effort_update (Some "high1738"))));
  p1738 "cached" (try1738 (fun () -> P1738.lower_message_cached None (P1738.System "s1738")));
  p1738 "cached" (try1738 (fun () -> P1738.lower_message_cached marker1738 (P1738.User_content [text1738 "c1738"])));
  p1738 "cached" (try1738 (fun () -> P1738.lower_message_cached None (P1738.User "u1738")));
  p1738 "cached" (try1738 (fun () -> P1738.lower_message_cached marker1738 (P1738.User_content [text1738 "b1738"; text1738 "a1738"])));
  p1738 "cached" (try1738 (fun () -> P1738.lower_message_cached None (asst1738 ~text1738:"t1738" ~reasoning1738:"r1738" ())));
  p1738 "cached" (try1738 (fun () -> P1738.lower_message_cached None (P1738.Tool_result {id="1"; content="r1738"})));
  p1738 "cached" (js1738 (Message.Array (P1738.lower_messages_cached None (P1738.User "u1738"))));
  p1738 "cached" (js1738 (Message.Array (P1738.lower_messages_cached marker1738 (P1738.Tool_result_content {id="1"; content=[text1738 "a1738"; text1738 "b1738"]}))));
  p1738 "cached" (js1738 (Message.Array (P1738.lower_messages_cached marker1738 (P1738.User_content [med1738 (url1738 "image/png" "http://i")]))));
  p1738 "cached" (try1738 (fun () -> P1738.lower_message_cached None (P1738.System_update "x1738")));
  p1738 "has tool" (b1738 (P1738.has_tool_history [P1738.User "u1738"; P1738.Tool_result {id="1"; content="r1738"}]));
  p1738 "has tool" (b1738 (P1738.has_tool_history [asst1738 ~text1738:"t1738" ()]));
  p1738 "has tool" (b1738 (P1738.has_tool_history [P1738.System "s1738"]));
  p1738 "has tool" (b1738 (P1738.has_tool_history [P1738.Assistant_content [text1738 "a1738"]]));
  p1738 "has tool" (b1738 (P1738.has_tool_history [asst1738 ~reasoning1738:"r1738" ()]));
  p1738 "has tool" (b1738 (P1738.has_tool_history [P1738.Tool_result_content {id="1"; content=[text1738 "r1738"]}; P1738.User "u1738"]));
  p1738 "contains" (b1738 (P1738.contains_sub "17385" "05"));
  p1738 "contains" (b1738 (P1738.contains_sub "abc1738" "c5"));
  p1738 "contains" (b1738 (P1738.contains_sub "1738" ""));
  p1738 "detect" (P1738.max_tokens_field (req1738 ~provider1738:"groq-1738" ~base_url1738:"" []) ^ "/" ^ b1738 (P1738.supports_store (req1738 ~provider1738:"groq1738" ~base_url1738:"" [])) ^ "/" ^ b1738 (P1738.supports_strict_mode (req1738 ~provider1738:"groq1738" ~base_url1738:"" [])));
  p1738 "detect" (P1738.max_tokens_field (req1738 ~provider1738:"openrouter-1738" ~base_url1738:"" []) ^ "/" ^ b1738 (P1738.supports_store (req1738 ~provider1738:"openrouter1738" ~base_url1738:"" [])) ^ "/" ^ b1738 (P1738.supports_strict_mode (req1738 ~provider1738:"openrouter1738" ~base_url1738:"" [])));
  p1738 "detect" (P1738.max_tokens_field (req1738 ~provider1738:"together-1738" ~base_url1738:"" []) ^ "/" ^ b1738 (P1738.supports_store (req1738 ~provider1738:"together1738" ~base_url1738:"" [])) ^ "/" ^ b1738 (P1738.supports_strict_mode (req1738 ~provider1738:"together1738" ~base_url1738:"" [])));
  p1738 "detect" (P1738.max_tokens_field (req1738 ~provider1738:"fireworks-1738" ~base_url1738:"" []) ^ "/" ^ b1738 (P1738.supports_store (req1738 ~provider1738:"fireworks1738" ~base_url1738:"" [])) ^ "/" ^ b1738 (P1738.supports_strict_mode (req1738 ~provider1738:"fireworks1738" ~base_url1738:"" [])));
  p1738 "detect" (P1738.max_tokens_field (req1738 ~provider1738:"cerebras-1738" ~base_url1738:"" []) ^ "/" ^ b1738 (P1738.supports_store (req1738 ~provider1738:"cerebras1738" ~base_url1738:"" [])) ^ "/" ^ b1738 (P1738.supports_strict_mode (req1738 ~provider1738:"cerebras1738" ~base_url1738:"" [])));
  p1738 "detect" (P1738.max_tokens_field (req1738 ~provider1738:"xai-1738" ~base_url1738:"" []) ^ "/" ^ b1738 (P1738.supports_store (req1738 ~provider1738:"xai1738" ~base_url1738:"" [])) ^ "/" ^ b1738 (P1738.supports_strict_mode (req1738 ~provider1738:"xai1738" ~base_url1738:"" [])));
  p1738 "detect" (P1738.max_tokens_field (req1738 ~provider1738:"perplexity-1738" ~base_url1738:"" []) ^ "/" ^ b1738 (P1738.supports_store (req1738 ~provider1738:"perplexity1738" ~base_url1738:"" [])) ^ "/" ^ b1738 (P1738.supports_strict_mode (req1738 ~provider1738:"perplexity1738" ~base_url1738:"" [])));
  p1738 "detect" (P1738.max_tokens_field (req1738 ~provider1738:"x" ~base_url1738:"https://api.deepseek.com/v1" []) ^ "/" ^ b1738 (P1738.supports_store (req1738 ~provider1738:"x" ~base_url1738:"https://api.deepseek.com/v1" [])) ^ "/" ^ b1738 (P1738.supports_strict_mode (req1738 ~provider1738:"x" ~base_url1738:"https://api.deepseek.com/v1" [])));
  p1738 "detect" (P1738.max_tokens_field (req1738 ~provider1738:"x" ~base_url1738:"https://api.moonshot.ai/v1" []) ^ "/" ^ b1738 (P1738.supports_store (req1738 ~provider1738:"x" ~base_url1738:"https://api.z.ai/api/paas/v4" [])) ^ "/" ^ b1738 (P1738.supports_strict_mode (req1738 ~provider1738:"x" ~base_url1738:"https://api.z.ai/api/paas/v4" [])));
  p1738 "explicit" (show_expl1738 (req1738 ~provider1738:"openai" ~base_url1738:"" ~model1738:"gpt-1738-mini" []));
  p1738 "explicit" (show_expl1738 (req1738 ~provider1738:"digitalocean" ~base_url1738:"" ~model1738:"claude-1738" []));
  p1738 "explicit" (show_expl1738 (req1738 ~provider1738:"openrouter" ~base_url1738:"" ~model1738:"anthropic/claude-1738-sonnet" []));
  p1738 "explicit" (show_expl1738 (req1738 ~provider1738:"openrouter" ~base_url1738:"" ~model1738:"openai/gpt-1738" []));
  p1738 "explicit" (show_expl1738 (req1738 ~provider1738:"alibaba" ~base_url1738:"" ~model1738:"qwen3-1738" []));
  p1738 "explicit" (show_expl1738 (req1738 ~provider1738:"alibaba" ~base_url1738:"" ~model1738:"qwq-1738-max" []));
  p1738 "explicit" (show_expl1738 (req1738 ~provider1738:"alibaba" ~base_url1738:"" ~model1738:"glm-1738-air" []));
  p1738 "explicit" (show_expl1738 (req1738 ~provider1738:"x" ~base_url1738:"https://openrouter.ai/api/v1" ~model1738:"google/gemini-1738-pro" []));
  p1738 "explicit" (show_expl1738 (req1738 ~provider1738:"x" ~base_url1738:"https://inference.do-ai.run/v1" ~model1738:"m1738" []));
  p1738 "split" ((let (s1738,o1738,r1738)=P1738.split_system [P1738.System "a1738"; P1738.System "b1738"] in String.concat "+" s1738 ^ "@" ^ string_of_int o1738 ^ "/" ^ string_of_int (List.length r1738)));
  p1738 "split" ((let (s1738,o1738,r1738)=P1738.split_system [P1738.User "u"; P1738.System "a1738"; P1738.System_update "x1738"] in String.concat "+" s1738 ^ "@" ^ string_of_int o1738 ^ "/" ^ string_of_int (List.length r1738)));
  p1738 "split" ((let (s1738,o1738,r1738)=P1738.split_system [P1738.System_update "x1738"; P1738.User "u"] in String.concat "+" s1738 ^ "@" ^ string_of_int o1738 ^ "/" ^ string_of_int (List.length r1738)));
  p1738 "split" ((let (s1738,o1738,r1738)=P1738.split_system [P1738.System "d1738"; P1738.User "u"; P1738.System ""] in String.concat "+" s1738 ^ "@" ^ string_of_int o1738 ^ "/" ^ string_of_int (List.length r1738)));
  p1738 "abstract" ((let a1738=P1738.abstract_message (P1738.System_update "s1738") in a1738.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1738 -> pt1738.Ai_core.Cache_policy.kind) a1738.content)));
  p1738 "abstract" ((let a1738=P1738.abstract_message (P1738.User_content [text1738 "u1738"]) in a1738.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1738 -> pt1738.Ai_core.Cache_policy.kind) a1738.content)));
  p1738 "abstract" ((let a1738=P1738.abstract_message (P1738.Tool_result_content {id="1"; content=[text1738 "r1738"]}) in a1738.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1738 -> pt1738.Ai_core.Cache_policy.kind) a1738.content)));
  p1738 "abstract" ((let a1738=P1738.abstract_message (asst1738 ~text1738:"a1738" ()) in a1738.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1738 -> pt1738.Ai_core.Cache_policy.kind) a1738.content)));
  p1738 "abstract" ((let a1738=P1738.abstract_message (P1738.Effort_update (Some "low1738")) in a1738.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1738 -> pt1738.Ai_core.Cache_policy.kind) a1738.content)));
  p1738 "cache" ((let (mm1738,tm1738)=P1738.cache_markers (req1738 [P1738.System "s1738"; P1738.User "u1738"]) in string_of_int (List.length mm1738) ^ "/" ^ string_of_int (List.length tm1738)));
  p1738 "cache" ((let (mm1738,tm1738)=P1738.cache_markers { (req1738 ~provider1738:"openrouter" [P1738.User "u"; P1738.System "s"]) with P1738.tools=[tool1738 "f1738"; tool1738 "g1738"] } in String.concat "," (List.map (fun (i1738,m1738)->string_of_int i1738 ^ "=" ^ (match m1738 with None->"-"|Some v1738->js1738 v1738)) mm1738) ^ " tools:" ^ String.concat "," (List.map (function None->"-"|Some v1738->js1738 v1738) tm1738)));
  p1738 "cache" ((let p1738=P1738.cache_placement { (req1738 ~provider1738:"digitalocean" [P1738.User "u"]) with P1738.tools=[tool1738 "f1738"] } in string_of_int (List.length p1738.system_hints) ^ "/" ^ string_of_int (List.length p1738.message_hints) ^ "/" ^ string_of_int (List.length p1738.tool_hints)));
  p1738 "cache" (body1738 { (req1738 ~provider1738:"openrouter" [P1738.User "u"]) with P1738.tools=[tool1738 "f1738"; tool1738 "g1738"] });
  p1738 "cache" (body1738 { (req1738 [P1738.System "s"; P1738.User "u"]) with P1738.cache=Some Ai_core.Cache_policy.Auto; cache_marker_writer=Some false });
  p1738 "cache" (body1738 { (req1738 [P1738.System "s"; P1738.User "u"]) with P1738.cache=None; cache_marker_writer=Some true });
  p1738 "body opts" (body1738 { (req1738 [P1738.User "u"]) with P1738.max_tokens=Some 0 });
  p1738 "body opts" (body1738 { (req1738 [P1738.User "u"]) with P1738.temperature=Some 3.476 });
  p1738 "body opts" (body1738 { (req1738 [P1738.User "u"]) with P1738.top_p=Some 3.476; frequency_penalty=Some (-1.738); presence_penalty=Some 1.738 });
  p1738 "body opts" (body1738 { (req1738 [P1738.User "u"]) with P1738.seed=Some (-1738); stop=Some ["b1738"; "c1738"] });
  p1738 "body opts" (body1738 { (req1738 [P1738.User "u"]) with P1738.reasoning_effort=Some "high1738" });
  p1738 "body opts" (body1738 { (req1738 [P1738.User "u"]) with P1738.store=Some false });
  p1738 "body opts" (body1738 { (req1738 [P1738.User "u"]) with P1738.parallel_tool_calls=Some true });
  p1738 "body opts" (body1738 { (req1738 [P1738.User "u"]) with P1738.metadata=Some []; safety_identifier=None; prompt_cache_key=None; service_tier=Some "flex1738"; verbosity=Some "high1738" });
  p1738 "body opts" (body1738 { (req1738 [P1738.User "u"]) with P1738.stream_usage=false });
  p1738 "body tools" (body1738 { (req1738 [P1738.User "u"]) with P1738.tools=[] });
  p1738 "body tools" (body1738 { (req1738 [P1738.User "u"]) with P1738.tools=[tool1738 "g1738"; tool1738 "f1738"]; tool_choice=Some P1738.Required });
  p1738 "body tools" (body1738 { (req1738 [P1738.User "u"]) with P1738.tools=[tool1738 "g1738"]; tool_choice=Some P1738.Auto });
  p1738 "body tools" (body1738 { (req1738 [P1738.User "u"]) with P1738.tools=[tool1738 "f1738"; tool1738 "g1738"]; tool_choice=Some P1738.None_choice });
  p1738 "body tools" (body1738 { (req1738 [P1738.User "u"]) with P1738.tools=[tool1738 "f1738"]; tool_choice=Some (P1738.Function "f1738") });
  p1738 "body tools" (body1738 { (req1738 [P1738.User "u"]) with P1738.tool_choice=Some P1738.Required });
  p1738 "body tools" (body1738 { (req1738 [P1738.User "u"]) with P1738.tool_choice=Some (P1738.Function "z1738") });
  p1738 "body tools" (body1738 { (req1738 [P1738.User "u"]) with P1738.tools=[P1738.make_tool ~name:"n1738" ~description:"d1738" ~input_schema:(obj1738 []) ()] });
  p1738 "body tools" (body1738 { (req1738 ~provider1738:"groq" [P1738.User "u"]) with P1738.groq=false; tools=[tool1738 "f1738"] });
  p1738 "body msgs" (body1738 (req1738 [P1738.User "u1738"; asst1738 ~text1738:"a1738" (); P1738.System "s1738"]));
  p1738 "body msgs" (body1738 (req1738 [P1738.System_update "x1738"; P1738.User "u"]));
  p1738 "body msgs" (body1738 (req1738 [P1738.System_update "x1738"; P1738.System "s1738"; P1738.User "u"]));
  p1738 "body msgs" (body1738 (req1738 [P1738.System "s1738"; P1738.System ""; P1738.User "u"]));
  p1738 "body msgs" (body1738 { (req1738 [P1738.User "u"]) with P1738.groq=true; reasoning_format=Some "parsed1738"; include_reasoning=Some true; user=None });
  p1738 "body msgs" (body1738 { (req1738 ~model1738:"gpt-oss-1738" [P1738.User "u"]) with P1738.groq=true });
  p1738 "body msgs" (body1738 { (req1738 [asst1738 ~reasoning1738:"r1738" ()]) with P1738.groq=true });
  p1738 "body msgs" (body1738 (req1738 [P1738.User "u1738"; P1738.Tool_result {id="1"; content="r1738"}]));
  p1738 "classify" (err1738 (P1738.classify ~message:"" ()));
  p1738 "classify" (err1738 (P1738.classify ~message:"m1738" ~status:0 ()));
  p1738 "classify" (err1738 (P1738.classify ~message:"rate_limit1738" ~status:429 ()));
  p1738 "classify" (err1738 (P1738.classify ~message:"quota1738" ~status:403 ()));
  p1738 "classify" (err1738 (P1738.classify ~message:"m" ~status:1738 ~code:"invalid_api_key1738" ()));
  p1738 "classify" (err1738 (P1738.classify ~message:"m" ~status:1738 ~code:"model_not_found1738" ()));
  p1738 "classify" (err1738 (P1738.classify ~message:"m" ~status:1738 ~retry_after_ms:0 ()));
  p1738 "classify" (err1738 (P1738.classify ~message:"m" ~status:1738 ~headers:[("Retry-After","1738")] ~url:"https://api.openai.com/v1738" ()));
  p1738 "classify" (err1738 (P1738.classify ~message:"context_length1738" ~status:400 ()));
  p1738 "http ci" (err1738 (P1738.with_http (P1738.classify ~message:"m1738" ()) ~url:"https://c1738/x" ~status:0 ~headers:[]));
  p1738 "http ci" (err1738 (P1738.with_http (P1738.classify ~message:"m1738b" ~status:1738 ()) ~url:"https://d1738" ~status:1738 ~headers:[("Z1738","w")]));
  p1738 "http ci" (b1738 (P1738.contains_ci "World1738" "WOR"));
  p1738 "http ci" (b1738 (P1738.contains_ci "World1738" "1738x"));
  p1738 "http ci" (b1738 (P1738.contains_ci "a" "A"));
  p1738 "http ci" (b1738 (P1738.contains_ci "" ""));
  p1738 "finish stop" (fr1738 "Stop");
  p1738 "finish length" (fr1738 "LENGTH");
  p1738 "finish tool_calls" (fr1738 "tool_calls1738");
  p1738 "finish content_filter" (fr1738 "content_filter1738");
  p1738 "finish function_call" (fr1738 "function_call1738");
  p1738 "finish eos" (fr1738 "eos");
  p1738 "finish end_turn" (fr1738 "end_turn1738");
  p1738 "finish max_tokens" (fr1738 "max_tokens1738");
  p1738 "finish refusal" (fr1738 "refusal1738");
  p1738 "usage" (fo1738 (P1738.sum_tokens [Some 17.38; Some 1738.]));
  p1738 "usage" (fo1738 (P1738.sum_tokens [Some 1738.; Some (-1738.)]));
  p1738 "usage" (usage1738 (P1738.map_usage (Some (obj1738 [("prompt_tokens",Message.Int 0)]))));
  p1738 "usage" (usage1738 (P1738.map_usage None));
  p1738 "usage" (usage1738 (P1738.map_usage (Some (obj1738 [("prompt_tokens",Message.Int 3476);("completion_tokens",Message.Int 1738);("total_tokens",Message.Int 1738)]))));
  p1738 "usage" (usage1738 (P1738.map_usage (Some (obj1738 [("prompt_tokens",Message.Int 1738);("prompt_tokens_details",obj1738 [("cached_tokens",Message.Int 3476)])]))));
  p1738 "usage" (usage1738 (P1738.map_usage (Some (obj1738 [("completion_tokens",Message.Int 1738);("completion_tokens_details",obj1738 [("reasoning_tokens",Message.Int 0)])]))));
  p1738 "usage" (usage1738 (P1738.map_usage (Some (obj1738 [("prompt_tokens",str1738 "1738");("completion_tokens",Message.Float 1738.9)]))));
  p1738 "usage" (usage1738 (P1738.map_usage (Some (obj1738 [("cost",Message.Float (-1.738))]))));
  p1738 "reasoning" ((match P1738.reasoning_delta (obj1738 [("reasoning_content",str1738 "")]) with None->"None"|Some (k1738,t1738)->k1738^"="^t1738));
  p1738 "reasoning" ((match P1738.reasoning_delta (obj1738 [("reasoning_text",str1738 "r1738")]) with None->"None"|Some (k1738,t1738)->k1738^"="^t1738));
  p1738 "reasoning" ((match P1738.reasoning_delta (obj1738 [("reasoning",str1738 "r1738");("reasoning_text",str1738 "r1738b")]) with None->"None"|Some (k1738,t1738)->k1738^"="^t1738));
  p1738 "reasoning" ((match P1738.reasoning_delta (obj1738 [("reasoning",Message.Int 1738)]) with None->"None"|Some (k1738,t1738)->k1738^"="^t1738));
  p1738 "reasoning" (so1738 (P1738.reasoning_detail_text (obj1738 [("reasoning_details",Message.Array [obj1738 [("type",str1738 "reasoning.summary");("summary",str1738 "S1738")]])]) ~hide_summary:false));
  p1738 "reasoning" (so1738 (P1738.reasoning_detail_text (obj1738 [("reasoning_details",Message.Array [obj1738 [("type",str1738 "reasoning.text");("text",str1738 "T1738")]])]) ~hide_summary:true));
  p1738 "reasoning" (so1738 (P1738.reasoning_detail_text (obj1738 [("reasoning_details",Message.Array [])]) ~hide_summary:false));
  p1738 "reasoning" (so1738 (P1738.reasoning_detail_text (obj1738 [("reasoning_details",Message.Array [obj1738 [("type",str1738 "reasoning.encrypted1738")]])]) ~hide_summary:false));
  p1738 "step" (seq1738 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1738\",\"function\":{\"name\":\"f1738\",\"arguments\":\"{\\\"x\\\":1738}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1738 "step" (seq1738 ["{\"choices\":[{\"delta\":{\"content\":\"\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1738 "step" (seq1738 ["{\"choices\":[{\"delta\":{\"refusal\":\"\"},\"finish_reason\":\"content_filter\"}]}"; "[DONE]"]);
  p1738 "step" (seq1738 ["{\"error\":{\"message\":\"boom1738\",\"code\":1738}}"]);
  p1738 "step" (seq1738 ["1738garbage"; "{\"choices\":[{\"delta\":{\"content\":\"a1738\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1738 "step" (seq1738 ["{\"choices\":[{\"delta\":{\"content\":true},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1738 "step" (seq1738 ["{\"choices\":[]}"; "{\"choices\":[{\"delta\":{\"content\":\"a\"},\"finish_reason\":\"length\"}]}"; "[DONE]"]);
  p1738 "step" (seq1738 ["{\"choices\":[{\"delta\":\"x1738\",\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1738 "step" (seq1738 ["{\"choices\":[{\"delta\":{\"reasoning_content\":\"r1738\",\"content\":\"a1738\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1738 "step usage" (seq1738 ["{\"usage\":{\"completion_tokens\":1738,\"completion_tokens_details\":{\"reasoning_tokens\":1738}}}"; "[DONE]"]);
  p1738 "step usage" (seq1738 ["{\"choices\":[{\"delta\":{\"content\":\"a1738\"}}]}"; "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"total_tokens\":1738}}"; "[DONE]"]);
  p1738 "step usage" (seq1738 ~raw1738:false ["{\"choices\":[{\"delta\":{\"content\":\"a1738\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1738 "step usage" (seq1738 ["{\"choices\":[{\"delta\":{\"reasoning\":\"r1738\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1738 "step usage" (seq1738 ["{\"choices\":[{\"delta\":{\"content\":\"x1738\"},\"finish_reason\":\"stop1738\"}]}"; "[DONE]"]);
  p1738 "step usage" (seq1738 ["{\"choices\":[{\"delta\":{\"content\":\"a1738\"},\"finish_reason\":\"stop\"}],\"usage\":{\"cost\":1.738}}"; "[DONE]"]);
  p1738 "step tools" (seq1738 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":2,\"id\":\"d1738\",\"function\":{\"name\":\"g1738\",\"arguments\":\"{\\\"y\\\":1738}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1738 "step tools" (seq1738 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1738\",\"function\":{\"name\":\"f1738\",\"arguments\":\"[1738\",\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"1738\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1738 "step tools" (seq1738 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1738\",\"function\":{\"name\":\"f1738\",\"arguments\":\"{}\"}},{\"index\":0,\"id\":\"c1738\",\"function\":{\"name\":\"f1738\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1738 "step tools" (seq1738 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1738\",\"function\":{\"name\":\"\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1738 "step tools" (seq1738 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":null,\"function\":{\"name\":\"f1738\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1738 "step tools" (seq1738 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1738\",\"function\":{\"name\":\"f1738\",\"arguments\":\"[1738\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1738 "sse" (sse1738 "id:1738\ndata: {\"choices\":[{\"delta\":{\"content\":\"a1738\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1738 "sse" (sse1738 "retry:1738\ndata: {\"choices\":[{\"delta\":{\"content\":\"b1738\"},\"finish_reason\":\"length\"}]}\n\ndata: [DONE]\n\n");
  p1738 "sse" (sse1738 "data:[DONE]\n\n");
  p1738 "sse" (sse1738 "\n\n");
  p1738 "sse" (sse1738 ~require1738:true "data: {\"choices\":[{\"delta\":{\"content\":\"a1738\"},\"finish_reason\":\"length\"}]}\n\n");
  p1738 "sse" (sse1738 "event:error1738\ndata: {\"error\":{\"message\":\"boom1738\"}}\n\n");
  p1738 "sse" (sse1738 "data: {\"choices\":[{\"delta\":{\"content\":\"a1738\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n");
  p1738 "sse" (sse1738 "data: {\"choices\":[{\"delta\":{\"content\":\"a1738\"}}]}\r\n\r\ndata: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1738 "custom" (String.concat "," (List.map fst (P1738.custom_tools [ff1738 "f1738"] ["grammar1738"; "text"])));
  p1738 "custom" (String.concat "," (List.map fst (P1738.custom_tools [ff1738 "g1738"] ["text"; "grammar1738"])));
  p1738 "custom" (String.concat "," (List.map fst (P1738.custom_tools [] ["text"])));
  p1738 "custom" (body1738 { (req1738 [P1738.User "u"]) with P1738.tools=[ff1738 "f1738"]; freeform_formats=["text"; "grammar1738"] });
  p1738 "custom" (body1738 { (req1738 [P1738.User "u"]) with P1738.tools=[ff1738 "f1738"; tool1738 "g1738"]; freeform_formats=["grammar1738"] });
  p1738 "custom" (body1738 { (req1738 [P1738.User "u"; asst1738 ~calls1738:[call1738 "c1" "f1738" (obj1738 [("input",str1738 "bye1738")])] ()]) with P1738.tools=[ff1738 "f1738"]; freeform_formats=["text"] });
  p1738 "tail" (body1738 (req1738 ~provider1738:"openrouter" ~base_url1738:"https://example.org" ~model1738:"m1738" [P1738.User "u"]));
  p1738 "tail" (js1738 (Message.Array [Message.Object [("a1738", Message.Int 3476)]; str1738 "y1738"]));
  p1738 "tail" (seq1738 ["{\"choices\":[{\"delta\":{\"content\":\"a1738\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"; "{\"error\":{\"message\":\"late3476\"}}"]);
  p1738 "tail" (usage1738 (P1738.map_usage (Some (obj1738 [("cost",Message.Float 17.38);("completion_tokens",Message.Int 1738)]))));
  p1738 "tail" (fr1738 "stop1738");
  p1738 "tail" (P1738.audio_format "audio/ogg;codecs=opus");
  p1738 "tail" (try1738 (fun () -> P1738.lower_message (P1738.User_content [text1738 "cap1738"; med1738 (url1738 "image/png" "http://i")])));
  p1738 "tail" (body1738 { (req1738 [P1738.User "u"]) with P1738.tools=[tool1738 "f1738"]; parallel_tool_calls=Some true; tool_choice=Some P1738.Auto })
   );
   let all1738 = List.rev !collected1738 in
   let slice1738 a1738 b1738 =
     List.filteri (fun i1738 _ -> i1738 >= a1738 && i1738 < b1738) all1738
   in
   check "D1738 1 consts rev"
     (slice1738 0 8 =
      [
        "openai-chat|/chat/completions|https://api.openai.com/v1";
        "{\"model\":\"1738~Model?1738&z=3476\",\"messages\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "1738.88";
        "-1738.17";
        "-17380000000000.0";
        "34760000000000.0";
        "3476.17";
        "2.96439e-323" ])
   ;
   check "D1738 2 js float 6"
     (slice1738 8 16 =
      [
        "-1.738e-307";
        "179769313486231570814527423731704356798070567525844996598917476803157260780028538760589558632766878171540458953514382464234321326889464182768467546703537516986049910576551282076245490090389328944075868508455133942304583236903222948165808559332123348274797826204144723168738177180919299881250404026184124858368.0";
        "1738";
        "-1738.5";
        "1.738";
        "17381738";
        "17.38";
        "0.1738" ])
   ;
   check "D1738 3 mj '2e'"
     (slice1738 16 24 =
      [
        "0.0";
        "0.0";
        "15";
        "1738.0";
        "-0";
        "1.738e+07";
        "-1.738e+08";
        "3.14159" ])
   ;
   check "D1738 4 jom 5.49173813476173823"
     (slice1738 24 32 =
      [
        "-nan";
        "inf";
        "1.73817e+07";
        "1.73817e+23";
        "{\"yy1738\":true,\"zz1738\":[]}";
        "None";
        "None";
        "None" ])
   ;
   check "D1738 5 native header"
     (slice1738 32 40 =
      [
        "None";
        "None";
        "None";
        "None";
        "\"first1738\"";
        "None";
        "wav1738";
        "wav1738" ])
   ;
   check "D1738 6 audio audio/xx-aac1738"
     (slice1738 40 48 =
      [
        "vnd.wav1738";
        "Wav1738";
        "wav";
        "wav";
        "webm;codecs=1738";
        "1738";
        "1738";
        "" ])
   ;
   check "D1738 7 media"
     (slice1738 48 56 =
      [
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/avif1738;base64,enoxNzM4\"}}";
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/tiff1738;base64,SUkq\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"http://v1738\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"data:video/avi1738;base64,enoxNzM4\"}}";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first";
        "Failure:OpenAI Chat requires inline media (bytes or base64); ref                  sources must be materialized first";
        "Failure:OpenAI Chat does not support media type text/md1738";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first" ])
   ;
   check "D1738 8 media"
     (slice1738 56 64 =
      [
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"enoxNzM4\",\"format\":\"flac1738\"}}";
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"RklG\",\"format\":\"aac1738\"}}";
        "\"c1738d1738e1738\"";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/png;base64,eno=\"}},{\"type\":\"text\",\"text\":\"m1738\",\"cache_control\":{\"type\":\"ephemeral\"}}]";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://j\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://g\"}}]";
        "\" \"";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://g\"}},{\"type\":\"text\",\"text\":\"after1738\"}]" ])
   ;
   check "D1738 9 luc"
     (slice1738 64 72 =
      [
        "[{\"type\":\"text\",\"text\":\"y1738\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"text\",\"text\":\"z1738\"}]";
        "[{\"type\":\"text\",\"text\":\"b1738\",\"cache_control\":{\"type\":\"ephemeral\",\"ttl\":1738}}]";
        "<system-update>\010&amp;amp;1738;\010</system-update>";
        "<system-update>\010'1738' &amp; \"x\"\010</system-update>";
        "<system-update>\010&amp;lt;1738&amp;gt;\010</system-update>";
        "{\"role\":\"system\",\"content\":\"\\n1738\"}";
        "{\"role\":\"user\",\"content\":\"  u1738  \"}";
        "{\"role\":\"user\",\"content\":\"<system-update>\\n\\t\\n</system-update>\"}" ])
   ;
   check "D1738 10 wrap lower"
     (slice1738 72 80 =
      [
        "{\"role\":\"user\",\"content\":\"<system-update>\\n\\n</system-update>\"}";
        "{\"role\":\"user\",\"content\":\"\"}";
        "{\"role\":\"user\",\"content\":\"h1738\"}";
        "{\"role\":\"user\",\"content\":\"u1738\"}";
        "{\"role\":\"assistant\",\"content\":\"\",\"reasoning_content\":\"r1738\"}";
        "{\"role\":\"assistant\",\"content\":\"\"}";
        "{\"role\":\"assistant\",\"content\":\"t1738\",\"reasoning\":\"r1738\"}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1738\",\"type\":\"function\",\"function\":{\"name\":\"f1738\",\"arguments\":\"[]\"}}]}" ])
   ;
   check "D1738 11 assistant"
     (slice1738 80 88 =
      [
        "{\"role\":\"assistant\",\"content\":\"t\",\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"\\\"raw1738\\\"\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"true\"}},{\"id\":\"22\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"-17.38\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":\\\"\\\"}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":1738}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"{\\\"input\\\":[]}\"}}]}";
        "{\"role\":\"assistant\",\"content\":\"t1738\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"y1738\",\"content\":\"s1738\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"\",\"content\":\"\"}" ])
   ;
   check "D1738 12 toolcontent"
     (slice1738 88 96 =
      [
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"cap1738 head\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"only1738\\nmore1738\"}";
        "{\"role\":\"assistant\",\"content\":\"\"}";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat does not support effort updates";
        "{\"role\":\"system\",\"content\":\"s1738\"}";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"c1738\",\"cache_control\":{\"type\":\"ephemeral\"}}]}" ])
   ;
   check "D1738 13 cached"
     (slice1738 96 104 =
      [
        "{\"role\":\"user\",\"content\":\"u1738\"}";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"b1738\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"text\",\"text\":\"a1738\"}]}";
        "{\"role\":\"assistant\",\"content\":\"t1738\",\"reasoning_content\":\"r1738\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"r1738\"}";
        "[{\"role\":\"user\",\"content\":\"u1738\"}]";
        "[{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":[{\"type\":\"text\",\"text\":\"a1738\\nb1738\",\"cache_control\":{\"type\":\"ephemeral\"}}]}]";
        "[{\"role\":\"user\",\"content\":[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]}]";
        "{\"role\":\"user\",\"content\":\"<system-update>\\nx1738\\n</system-update>\"}" ])
   ;
   check "D1738 14 has tool"
     (slice1738 104 112 =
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
   check "D1738 15 contains"
     (slice1738 112 120 =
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
   check "D1738 16 detect"
     (slice1738 120 128 =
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
   check "D1738 17 explicit"
     (slice1738 128 136 =
      [
        "none";
        "none";
        "all";
        "a1738+b1738@2/0";
        "@0/3";
        "@0/2";
        "d1738@1/2";
        "user:text" ])
   ;
   check "D1738 18 abstract"
     (slice1738 136 144 =
      [
        "user:text";
        "tool:tool-result";
        "assistant:text";
        "system:effort";
        "0/0";
        " tools:-,-";
        "0/1/1";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1738\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1738\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}" ])
   ;
   check "D1738 19 cache"
     (slice1738 144 152 =
      [
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"max_completion_tokens\":0,\"store\":false}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"temperature\":3.476,\"store\":false}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"top_p\":3.476,\"frequency_penalty\":-1.738,\"presence_penalty\":1.738,\"store\":false}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"seed\":-1738,\"stop\":[\"b1738\",\"c1738\"],\"store\":false}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"reasoning_effort\":\"high1738\",\"store\":false}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1738 20 body opts"
     (slice1738 152 160 =
      [
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"verbosity\":\"high1738\",\"service_tier\":\"flex1738\",\"metadata\":{}}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"store\":false}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"g1738\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"f1738\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"required\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"g1738\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"auto\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1738\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1738\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"none\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1738\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":{\"type\":\"function\",\"function\":{\"name\":\"f1738\"}},\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1738 21 body tools"
     (slice1738 160 168 =
      [
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "Failure:Tool choice names \"z1738\", which is not one of the request's tools";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"n1738\",\"description\":\"d1738\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1738\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u1738\"},{\"role\":\"assistant\",\"content\":\"a1738\"},{\"role\":\"system\",\"content\":\"s1738\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"<system-update>\\nx1738\\n</system-update>\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"<system-update>\\nx1738\\n</system-update>\"},{\"role\":\"system\",\"content\":\"s1738\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"system\",\"content\":\"s1738\"},{\"role\":\"system\",\"content\":\"\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1738 22 body msgs"
     (slice1738 168 176 =
      [
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"parsed1738\",\"include_reasoning\":true}";
        "{\"model\":\"gpt-oss-1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"assistant\",\"content\":\"\",\"reasoning\":\"r1738\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"parsed\"}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u1738\"},{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"r1738\"}],\"tools\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "problem=unknown msg= status=None code=None body=None http=None retry=None cause=None";
        "problem=unknown msg=m1738 status=Some 0 code=None body=None http=None retry=None cause=None";
        "problem=rate-limit msg=rate_limit1738 status=Some 429 code=None body=None http=None retry=None cause=None";
        "problem=auth msg=quota1738 status=Some 403 code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1738 23 classify"
     (slice1738 176 184 =
      [
        "problem=internal msg=m status=Some 1738 code=Some invalid_api_key1738 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1738 code=Some model_not_found1738 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1738 code=None body=None http=None retry=Some 0 cause=None";
        "problem=internal msg=m status=Some 1738 code=None body=None http=https://api.openai.com/v1738/1738/retry-after=1738 retry=None cause=None";
        "problem=invalid-request msg=context_length1738 status=Some 400 code=None body=None http=None retry=None cause=None";
        "problem=unknown msg=m1738 status=Some 0 code=None body=None http=https://c1738/x/0/ retry=None cause=None";
        "problem=internal msg=m1738b status=Some 1738 code=None body=None http=https://d1738/1738/z1738=w retry=None cause=None";
        "true" ])
   ;
   check "D1738 24 http ci"
     (slice1738 184 192 =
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
   check "D1738 25 finish eos"
     (slice1738 192 200 =
      [
        "unknown";
        "unknown";
        "unknown";
        "unknown";
        "Some 1755.38";
        "Some 0.";
        "in=Some 0. out=None nonc=Some 0. cr=None cw=None rs=None tot=Some 0. cost=None src=-";
        "None" ])
   ;
   check "D1738 26 usage"
     (slice1738 200 208 =
      [
        "in=Some 3476. out=Some 1738. nonc=Some 3476. cr=None cw=None rs=None tot=Some 1738. cost=None src=-";
        "in=Some 1738. out=None nonc=Some 0. cr=Some 3476. cw=None rs=None tot=Some 1738. cost=None src=-";
        "in=None out=Some 1738. nonc=None cr=None cw=None rs=Some 0. tot=Some 1738. cost=None src=-";
        "in=None out=Some 1738.9 nonc=None cr=None cw=None rs=None tot=Some 1738.9 cost=None src=-";
        "in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=None src=-";
        "None";
        "reasoning_text=r1738";
        "reasoning=r1738" ])
   ;
   check "D1738 27 reasoning"
     (slice1738 208 216 =
      [
        "None";
        "Some S1738";
        "Some T1738";
        "None";
        "None";
        "Ok[2] Tool_input_start c1738 f1738 | Tool_input_delta c1738 f1738 {\"x\":1738} ;; Ok[3] Tool_input_end c1738 f1738 | Tool_call c1738 f1738 {\"x\":1738} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[1] Finish content-filter raw=content_filter usage=None ;; finish: Ok[1] Finish content-filter raw=content_filter usage=None" ])
   ;
   check "D1738 28 step"
     (slice1738 216 224 =
      [
        "Error problem=internal msg=boom1738 status=Some 1738 code=None body=Some {\"error\":{\"message\":\"boom1738\",\"code\":1738}} http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[2] Text_start text-0 | Text_delta text-0 a1738 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[2] Text_start text-0 | Text_delta text-0 a ;; Ok[2] Text_end text-0 | Finish length raw=length usage=None ;; finish: Ok[1] Finish length raw=length usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[4] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1738 | Text_start text-0 | Text_delta text-0 a1738 ;; Ok[3] Reasoning_end reasoning-0 | Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1738 ;; Ok[0]  ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 1738. cost=None src=- ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 1738. cost=None src=-" ])
   ;
   check "D1738 29 step usage"
     (slice1738 224 232 =
      [
        "Ok[2] Text_start text-0 | Text_delta text-0 a1738 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1738 ;; Ok[2] Reasoning_end reasoning-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 x1738 ;; Ok[2] Text_end text-0 | Finish unknown raw=stop1738 usage=None ;; finish: Ok[1] Finish unknown raw=stop1738 usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1738 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 1.738 src=provider ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 1.738 src=provider";
        "Ok[2] Tool_input_start d1738 g1738 | Tool_input_delta d1738 g1738 {\"y\":1738} ;; Ok[3] Tool_input_end d1738 g1738 | Tool_call d1738 g1738 {\"y\":1738} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[0]  ;; Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[3] Tool_input_start c1738 f1738 | Tool_input_delta c1738 f1738 {} | Tool_input_delta c1738 f1738 {} ;; Ok[3] Tool_input_end c1738 f1738 | Tool_input_error c1738 f1738 raw={}{} | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1738 30 step tools"
     (slice1738 232 240 =
      [
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Tool_input_start c1738 f1738 | Tool_input_delta c1738 f1738 [1738 ;; Ok[3] Tool_input_end c1738 f1738 | Tool_input_error c1738 f1738 raw=[1738 | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1738 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 b1738 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1738 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=unknown msg=boom1738 status=None code=None body=Some {\"error\":{\"message\":\"boom1738\"}} http=None retry=None cause=None" ])
   ;
   check "D1738 31 sse"
     (slice1738 240 248 =
      [
        "Ok[4] Text_start text-0 | Text_delta text-0 a1738 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1738 | Text_end text-0 | Finish stop raw=stop usage=None";
        "f1738";
        "g1738";
        "";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1738\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1738\",\"description\":\"d\",\"parameters\":{\"type\":\"object\",\"properties\":{\"input\":{\"type\":\"string\"}},\"required\":[\"input\"]},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1738\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"},{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"c1\",\"type\":\"custom\",\"custom\":{\"name\":\"f1738\",\"input\":\"bye1738\"}}]}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1738\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1738 32 tail"
     (slice1738 248 256 =
      [
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}";
        "[{\"a1738\":3476},\"y1738\"]";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1738 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; Error problem=unknown msg=late3476 status=None code=None body=Some {\"error\":{\"message\":\"late3476\"}} http=None retry=None cause=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "in=None out=Some 1738. nonc=None cr=None cw=None rs=None tot=Some 1738. cost=Some 17.38 src=provider";
        "unknown";
        "ogg;codecs=opus";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"cap1738\"},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]}";
        "{\"model\":\"m1738\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1738\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"auto\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"parallel_tool_calls\":true}" ]))
  ;
  (* D1739 Provider_gemini four-hundred-ninth
     deep boundary remainder: rotation D1736
     Provider_gemini four-hundred-eighth/D1737
     Ai_core four-hundred-ninth/D1738
     Provider_openai four-hundred-ninth, this
     Provider_gemini four-hundred-ninth, next
     D1740 Ai_core four-hundred-tenth;
     self-take continuation into slice_c
     per muse 113333/113345 ruling (slice_b
     frozen untouched, slice_a frozen at
     D1122), D1736-D1738 delivered awaiting
     muse booking, no pause.
     explore measured Provider_gemini
     1117 lines with four hundred and eight prior
     faces still has a full remainder (181/256
     values differ from D1736 after rotation
     numeric normalization, generic-numeric
     164/256), so Provider_gemini
     four-hundred-ninth is taken. Pins flipped
     spellings/shapes (1739/3478 numerics, gen1739
     flips 215/215 gen574 pairs forward a->b,
     same base as D1733 direction, opposite D1736,
     measured forward missing 0
     reverse missing 212,
     four-tier forward+single best 0 pair89
     reverse+single best 211 pair0,
     unique no-exception zero tier forward,
     no-exception tier applied,
     no exception:
     gemini-2.050/gemini-2.500 present
     x1 each in body1736, forward flip removes them
     and reintroduces gemini-2.055/gemini-2.505;
     16384/16383/65536/65537 present, forward flip
     reintroduces 32768/32767/131072/131073;
     trailing gemini-2.5.17360 in body1736,
     ren+forward-flip lands gemini-2.5.17391;
     pi/e/DBL_MAX/DBL_MIN absent and
     placeholder-protected, compound 1736.1736
     and 3472.1736 forms placeholder-guarded in ren,
     illegal-backslash spelling absent,
     no normalization needed,
     illegal-backslash baseline 0 in slice_c,
     no new, no new invalid escape,
     escapes only quote/1/2/n/r/t,
     numeric-derived ren, see gen1739.py):
     path/consts/legacy/omits/fit/escape/tool/
     media/contents/calls/generation/body/error/
     finish/filtered/usage/continued/parser/seq/
     sse shapes opposite the D1736 spellings.
     (1739/3478 numerics pinned as-is).
     codemode skipped. Explore-first against the
     verbatim lib copy (probe/explore.out, 256 values).
     Residuals pinned as-is
     for muse ruling: report.md. *)
  (let module M1739 = struct
   module G1739 = Provider_gemini let js1739 = Provider_openai.json_to_string let obj1739 f1739 = Message.Object f1739
   let str1739 s1739 = Message.String s1739 let b1739 = string_of_bool
   let asset1739 source1739 media_type1739 : Ai_core.Media.asset = { source = source1739; media_type = media_type1739 }
   let url1739 url media_type1739 = asset1739 (Ai_core.Media.Url { url; media_type = None; expires_at = None })
   media_type1739 let ref1739 provider id media_type1739 =
   asset1739 (Ai_core.Media.Ref { provider; id; media_type = None }) media_type1739 let b64_1739 data media_type1739 =
   asset1739 (Ai_core.Media.Base64 { data; media_type = media_type1739 }) media_type1739
   let bytes1739 data media_type1739 = asset1739 (Ai_core.Media.Bytes { data; media_type = media_type1739 })
   media_type1739 let try1739 f1739 = try js1739 (f1739 ()) with Failure m1739 -> "Failure: " ^ m1739
   let req1739 ?(model1739 = "gemini-3-pro") msgs1739 =
   G1739.default_request ~provider:"google" ~model:model1739 msgs1739 let contents1739 ?model1739 msgs1739 =
   js1739 (Message.Array (G1739.lower_contents (req1739 ?model1739 msgs1739))) let call1739 id1739 name1739 ?signature1739
   ?(input1739 = obj1739 [ ("a", Message.Int 1) ]) () : G1739.tool_call =
   { id = id1739; name = name1739; input = input1739; signature = signature1739 }
   let asst1739 ?(text1739 = "") ?text_signature1739 ?reasoning1739 ?reasoning_signature1739 ?(tool_calls1739 = []) () =
   G1739.Assistant { text = text1739; text_signature = text_signature1739;
   reasoning = reasoning1739; reasoning_signature = reasoning_signature1739; tool_calls = tool_calls1739 }
   let mcp1739 asset1739 = Ai_core.Content_part.Media { asset = asset1739; filename = None; native = None }
   let tcp1739 t1739 = Ai_core.Content_part.Text t1739 let tool1739 name1739 : G1739.tool =
   Provider_openai.make_tool ~name:name1739 ~description:("d-" ^ name1739)
   ~input_schema:(obj1739 [ ("type", str1739 "object") ]) () let err1739 (e1739 : Provider_openai.error) =
   Printf.sprintf "problem=%s message=%s status=%s code=%s body=%s cause=%s" e1739.problem e1739.message
   (match e1739.status with None -> "-" | Some i1739 -> string_of_int i1739) (Option.value e1739.code ~default:"-")
   (Option.value e1739.body ~default:"-") (Option.value e1739.cause ~default:"-") let native1739 = function
   | None -> "None" | Some l1739 -> String.concat "," (List.map (fun (k1739, v1739) -> k1739 ^ "=" ^ js1739 v1739) l1739)
   let usage1739 = function | None -> "None" | Some u1739 -> Printf.sprintf
   "in=%s out=%s noncached=%s cached=%s reasoning=%s total=%s cost=%s src=%s" (match u1739.Turn.inputTokens with
   | None -> "-" | Some f1739 -> string_of_float f1739) (match u1739.outputTokens with
   | None -> "-" | Some f1739 -> string_of_float f1739) (match u1739.nonCachedInputTokens with
   | None -> "-" | Some f1739 -> string_of_float f1739) (match u1739.cacheReadInputTokens with
   | None -> "-" | Some f1739 -> string_of_float f1739) (match u1739.reasoningTokens with
   | None -> "-" | Some f1739 -> string_of_float f1739) (match u1739.totalTokens with
   | None -> "-" | Some f1739 -> string_of_float f1739) (match u1739.cost_usd with
   | None -> "-" | Some f1739 -> string_of_float f1739) (Option.value u1739.cost_source ~default:"-")
   let norm_id1739 id1739 = if String.length id1739 > 5 && String.sub id1739 0 5 = "tool_" then "tool_GEN" else id1739
   let ev1739 = function | Turn.Text_start t1739 -> "Text_start " ^ t1739.id | Turn.Text_delta t1739 ->
   "Text_delta " ^ t1739.id ^ " " ^ t1739.text ^ " native=" ^ native1739 t1739.native
   | Turn.Text_end t1739 -> "Text_end " ^ t1739.id ^ " native=" ^ native1739 t1739.native
   | Turn.Reasoning_start t1739 -> "Reasoning_start " ^ t1739.id | Turn.Reasoning_delta t1739 ->
   "Reasoning_delta " ^ t1739.id ^ " " ^ t1739.text ^ " native=" ^ native1739 t1739.native | Turn.Reasoning_end t1739 ->
   "Reasoning_end " ^ t1739.id ^ " native=" ^ native1739 t1739.native | Turn.Tool_call t1739 ->
   "Tool_call " ^ norm_id1739 t1739.id ^ " " ^ t1739.name ^ " " ^ js1739 t1739.input
   ^ " native=" ^ native1739 t1739.native | Turn.Finish t1739 ->
   "Finish " ^ Turn.finish_reason_to_string t1739.finish.reason
   ^ " raw=" ^ Option.value t1739.finish.raw ~default:"-" ^ " usage=" ^ usage1739 t1739.usage
   ^ " native=" ^ native1739 t1739.native | Turn.Raw r1739 -> "Raw " ^ js1739 r1739 | _ -> "Other" let evs1739 = function
   | Error e1739 -> "Error " ^ err1739 e1739 | Ok es1739 -> Printf.sprintf "Ok[%d] %s" (List.length es1739)
   (String.concat " | " (List.map ev1739 es1739))
   let step1_1739 payload1739 = evs1739 (G1739.step (G1739.create_parser ()) payload1739) let seq1739 payloads1739 =
   let parser1739 = G1739.create_parser () in
   let steps1739 = List.map (fun p1739 -> evs1739 (G1739.step parser1739 p1739)) payloads1739 in
   String.concat " ;; " steps1739 ^ " ;; finish: " ^ evs1739 (Ok (G1739.finish_events parser1739))
   let seqnr1739 items1739 = let parser1739 = G1739.create_parser () in let steps1739 = List.map (fun item1739 ->
   match item1739 with | `S s1739 -> evs1739 (G1739.step parser1739 s1739)
   | `N -> "next:" ^ evs1739 (Ok (G1739.next_request parser1739))) items1739 in String.concat " ;; " steps1739
   ^ " ;; finish: " ^ evs1739 (Ok (G1739.finish_events parser1739)) let cand1739 parts1739 = Printf.sprintf
   {|{"candidates":[{"content":{"role":"model","parts":[%s]}}]}|} parts1739 let gen1739 r1739 =
   js1739 (Option.value (G1739.generation_config r1739) ~default:Message.Null)
   let body1739 r1739 = js1739 (G1739.body r1739) let contains1739 needle1739 hay1739 =
   let n1739 = String.length needle1739 and h1739 = String.length hay1739 in let rec go1739 i1739 = i1739 + n1739 <= h1739
   && (String.sub hay1739 i1739 n1739 = needle1739 || go1739 (i1739 + 1)) in go1739 0 let collected1739 = ref []
   let p1739 _label1739 value1739 = let buf1739 = Buffer.create (String.length value1739) in String.iter (function
   | '\n' -> Buffer.add_string buf1739 "\\n" | '\t' -> Buffer.add_string buf1739 "\\t"
   | '\r' -> Buffer.add_string buf1739 "\\r" | c1739 -> Buffer.add_char buf1739 c1739) value1739;
   collected1739 := Buffer.contents buf1739 :: !collected1739
   let () =
   (* A path consts (8) *)
   p1739 "path slash" (G1739.path "m1739;x"); p1739 "path paren" (G1739.path "m1739(y)");
   p1739 "path star" (G1739.path "m1739&x"); p1739 "path dquote" (G1739.path "m1739%q");
   p1739 "path models nested" (G1739.path "models//m1739");
   p1739 "consts base sentinel min" (G1739.skip_thought_signature_validator ^ "|" ^ string_of_int (G1739.min_thinking_budget + 3478)
   ^ "|" ^ G1739.default_base_url);
   p1739 "native keys order" (String.concat ";" (List.rev G1739.native_keys));
   p1739 "lower starts edges" (G1739.lower "GeMiNi1739" ^ " " ^ b1739 (G1739.starts_with "gemini-1739" "gemini")
   ^ " " ^ b1739 (G1739.starts_with "" "") ^ " " ^ b1739 (G1739.starts_with "g1739" "g1739x"));
   (* B legacy routing (16) *)
   List.iter (fun m -> p1739 ("routes " ^ m) (b1739 (G1739.routes_legacy_tool_media m)))
   [ "gemini-2.5-flash.1739"; "gemini-2.5-pro-1739x"; "gemini-2.5-flash_1739"; "gemini-2.5;1739";
   "gemini-2.5,1739"; "gemini-2.5(1739)"; "gemini-2.5[1739]"; "gemini-2.5<1739>";
   "gemini-2.5.17391"; "gemini-2.52"; "gemini-2.505"; "gemini-2.055";
   "gemini-2.5-live-flash1739"; "gemini-live1739-2.5"; "Gemini-2.5-Pro1739"; "gemini-2.5\t1739" ];
   (* C omits ids (16) *)
   List.iter (fun m -> p1739 ("omits " ^ m) (b1739 (G1739.omits_function_call_ids m)))
   [ "gemini-7"; "gemini-16"; "gemini-17"; "gemini-22";
   "gemini-1739x"; "gemini-00004"; "gemini-live-7"; "gemini-live-15";
   "gemini-live-1739-pro"; "gemma-6"; "gemini-3478"; "gemini-1739 ";
   "gemini-3.0000"; "gemini-32-pro"; "gemini-3-pro1739"; "gemini-live-3-pro-1739" ];
   (* D fit budget (12) *)
   List.iter (fun (b, m) -> p1739 (Printf.sprintf "fit %d %s" b
   (match m with None -> "none" | Some v -> string_of_int v)) (string_of_int (G1739.fit_thinking_budget b m)))
   [ (3478, Some 1739); (1739, Some 3478); (1739, Some 576); (1739, Some 566);
   (32768, None); (32767, None); (-1739, Some 1739); (5, Some 1739);
   (1739, Some (-3478)); (131072, Some 131072); (131073, None); (11, Some 17) ];
   (* E escape wrap text tool config (16) *)
   p1739 "escape quotes" (G1739.escape_system_update_text "\"1739\"&<>");
   p1739 "escape double amp" (G1739.escape_system_update_text "&quot;1739&quot;");
   p1739 "wrap space only" (String.escaped (G1739.wrap_system_update " \t "));
   p1739 "wrap crlf" (String.escaped (G1739.wrap_system_update "\ra1739\nb1739"));
   p1739 "text part sig empty" (js1739 (G1739.text_part ~signature:" " "v1739 "));
   p1739 "text part empty sig" (js1739 (G1739.text_part ~signature:"s1739" ""));
   p1739 "lower tool schema string" (js1739 (G1739.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(Message.Array [ str1739 "1739" ]) ())));
   p1739 "lower tool schema null" (js1739 (G1739.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(Message.Bool false) ())));
   p1739 "lower tool schema float" (js1739 (G1739.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(str1739 "1739") ())));
   p1739 "tool config required" (js1739 (G1739.lower_tool_config (G1739.Function "f1739 ")));
   p1739 "tool config none" (js1739 (G1739.lower_tool_config G1739.Auto));
   p1739 "tool config function spaces" (js1739 (G1739.lower_tool_config (G1739.Function " f1739")));
   p1739 "escape unicode lt" (G1739.escape_system_update_text "\240\159\152\128&1739");
   p1739 "wrap nested tags" (G1739.wrap_system_update "<<1739>>");
   p1739 "lower tool desc empty" (js1739 (G1739.lower_tool
   (Provider_openai.make_tool ~name:"f1739" ~description:"" ~input_schema:(obj1739 [ ("type", str1739 "string1739") ]) ())));
   p1739 "lower content part text" (js1739 (G1739.lower_content_part (tcp1739 " ")));
   (* F media part (16) *)
   p1739 "media video Gs mixed" (try1739 (fun () -> G1739.media_part (url1739 "gs://b1739/v1739.avi" "video/x-msvideo")));
   p1739 "media image https url" (try1739 (fun () -> G1739.media_part (url1739 "https://h1739/i1739.gif?x=1739" "image/gif")));
   p1739 "media pdf http url" (try1739 (fun () -> G1739.media_part (url1739 "http://h1739/a1739.wav" "audio/wav")));
   p1739 "media data uri video" (try1739 (fun () -> G1739.media_part (url1739 "data:audio/mpeg;base64,AA1739" "audio/mpeg")));
   p1739 "media ref google video" (try1739 (fun () -> G1739.media_part (ref1739 "google" "files/1739" "image/png")));
   p1739 "media bytes wav" (try1739 (fun () -> G1739.media_part (bytes1739 "\137PNG1739" "image/png")));
   p1739 "media b64 pdf" (try1739 (fun () -> G1739.media_part (b64_1739 "AA1739" "application/json")));
   p1739 "media url audio mp3" (try1739 (fun () -> G1739.media_part (url1739 "gs://b1739/a1739.mp3" "audio/mpeg")));
   p1739 "media type svg" (try1739 (fun () -> G1739.media_part (b64_1739 "AA1739" "image/bmp")));
   p1739 "media type empty" (try1739 (fun () -> G1739.media_part (b64_1739 "====" "image/png")));
   p1739 "media type slash only" (try1739 (fun () -> G1739.media_part (b64_1739 "AA1739" "/png")));
   p1739 "media bytes empty video" (try1739 (fun () -> G1739.media_part (bytes1739 "" "audio/ogg")));
   p1739 "media ref other provider" (try1739 (fun () -> G1739.media_part (ref1739 "anthropic" "file-1739" "application/pdf")));
   p1739 "media gs pdf url" (try1739 (fun () -> G1739.media_part (url1739 "gs://b1739/d1739.csv" "text/csv")));
   p1739 "media b64 webp" (try1739 (fun () -> G1739.media_part (b64_1739 "AA1739" "image/x-icon")));
   p1739 "media video gs query" (try1739 (fun () -> G1739.media_part (url1739 "gs://b1739/v1739.mp4?x=1739#y" "video/mp4")));
   (* G contents basic system (20) *)
   p1739 "contents system only" (contents1739 [ G1739.System "s1739"; G1739.System "t1739"; G1739.System "u1739" ]);
   p1739 "contents user assistant" (contents1739 [ G1739.User "u1739"; G1739.User "v1739" ]);
   p1739 "contents reasoning sig" (contents1739 [ asst1739 ~reasoning1739:"r1739" () ]);
   p1739 "contents text sig reasoning sig" (contents1739 [ asst1739 ~text1739:"t1739" ~reasoning1739:"r1739" () ]);
   p1739 "contents user content media only" (contents1739
   [ G1739.User_content [ mcp1739 (b64_1739 "AA1739" "image/png"); tcp1739 "x1739" ] ]);
   p1739 "contents assistant content text only" ((try contents1739 [ G1739.Assistant_content [ mcp1739 (b64_1739 "AA1739" "image/png") ] ] with Failure m1739 -> "Failure: " ^ m1739));
   p1739 "contents result then assistant" (contents1739
   [ G1739.Tool_result { id = "c1739"; name = "f"; content = "r1739" }; asst1739 ~text1739:"a1739" () ]);
   p1739 "contents system user system user" (contents1739
   [ G1739.System "s1739"; asst1739 ~text1739:"a1739" (); G1739.System "t1739" ]);
   p1739 "contents reasoning sig only empty" (contents1739 [ asst1739 ~text_signature1739:"ts1739" ~reasoning_signature1739:"rs1739" () ]);
   p1739 "contents empty assistant" (contents1739 [ G1739.User "" ]);
   p1739 "contents user spaces" (contents1739 [ G1739.System "" ]);
   p1739 "contents system tab merge" (contents1739 [ G1739.User "\r1739\t" ]);
   p1739 "contents two results diff" (contents1739
   [ G1739.Tool_result { id = "c1"; name = "f"; content = "r1739" };
   G1739.Tool_result { id = "c2"; name = "f"; content = "s1739" } ]);
   p1739 "contents user content empty" (contents1739 [ G1739.User_content [] ]);
   p1739 "contents assistant content empty" (contents1739 [ G1739.Assistant_content [] ]);
   p1739 "contents live3 call keep" (contents1739 ~model1739:"gemini-4-pro"
   [ asst1739 ~tool_calls1739:[ call1739 "id1739" "f" () ] () ]);
   p1739 "contents gemini2 call omit" (contents1739 ~model1739:"gemini-2-flash"
   [ asst1739 ~tool_calls1739:[ call1739 "id1739" "f" () ] () ]);
   p1739 "contents user emoji" (contents1739 [ G1739.System "\240\159\152\1281739 & \"q\"" ]);
   p1739 "contents system tags" (contents1739 [ G1739.User " 1739 " ]);
   p1739 "contents assistant text spaces" (contents1739 [ asst1739 ~reasoning1739:"\n1739\t" () ]);
   (* H calls results tool content (24) *)
   p1739 "calls four unsigned" (contents1739 [ asst1739 ~tool_calls1739:
   [ call1739 "c1" "a" ~signature1739:"s1" (); call1739 "c2" "b" ~signature1739:"s2" () ] () ]);
   p1739 "calls signed first only" (contents1739 [ asst1739 ~tool_calls1739:
   [ call1739 "c1" "a" (); call1739 "c2" "b" (); call1739 "c3" "c" ~signature1739:"s1739" () ] () ]);
   p1739 "calls signed last only" (contents1739 [ asst1739 ~tool_calls1739:
   [ call1739 "c1" "a" ~signature1739:" " (); call1739 "c2" "b" ~signature1739:"\t" () ] () ]);
   p1739 "call input string" (contents1739 [ asst1739 ~tool_calls1739:[ call1739 "c1739" "f" ~input1739:(str1739 "1739") () ] () ]);
   p1739 "call input int" (contents1739 [ asst1739 ~tool_calls1739:[ call1739 "c1739" "f" ~input1739:(Message.Int 1739) () ] () ]);
   p1739 "call input bool" (contents1739 [ asst1739 ~tool_calls1739:[ call1739 "c1739" "f" ~input1739:(Message.Bool true) () ] () ]);
   p1739 "call input nested array" (contents1739 [ asst1739 ~tool_calls1739:[ call1739 "c1739" "f"
   ~input1739:(Message.Array [ Message.Int 1739; str1739 "x1739" ]) () ] () ]);
   p1739 "result spaces content" (contents1739 [ G1739.Tool_result { id = "c1739"; name = "f"; content = " " } ]);
   p1739 "result json like" (contents1739 [ G1739.Tool_result { id = "c1739"; name = "f"; content = "{\"x\":1739}" } ]);
   p1739 "results same id diff name" (contents1739
   [ G1739.Tool_result { id = "c1739"; name = "f"; content = "r1739" };
   G1739.Tool_result { id = "c1739"; name = "g"; content = "r1739" } ]);
   p1739 "tool content media only modern" (contents1739 [ G1739.Tool_result_content { id = "c1739"; name = "f";
   content = [ mcp1739 (b64_1739 "AA1739" "image/png") ] } ]);
   p1739 "tool content legacy text only" (contents1739 ~model1739:"gemini-2.5-pro"
   [ G1739.Tool_result_content { id = "c1739"; name = "f"; content = [ tcp1739 "a1739"; mcp1739 (b64_1739 "AA1739" "image/png") ] } ]);
   p1739 "pending flush by user" ((try contents1739 [ G1739.Tool_result_content { id = "c1739"; name = "f";
   content = [ mcp1739 (url1739 "gs://b1739/v1739.mp4" "video/mp4") ] }; asst1739 ~text1739:"next1739" () ] with Failure m1739 -> "Failure: " ^ m1739));
   p1739 "pending flush by result" (contents1739 [ G1739.Tool_result_content { id = "c1739"; name = "f";
   content = [ mcp1739 (b64_1739 "AA1739" "image/png") ] };
   G1739.User "u1739" ]);
   p1739 "result omit gemini2" (contents1739 ~model1739:"gemini-2.5-flash"
   [ G1739.Tool_result { id = "c1739"; name = "f"; content = "r1739" } ]);
   p1739 "result keep gemini3" (contents1739 ~model1739:"gemini-4-pro"
   [ G1739.Tool_result { id = "c1739"; name = "f"; content = "r1739" } ]);
   p1739 "call name unicode" (contents1739 [ asst1739 ~tool_calls1739:[ call1739 "c1739" "f1739/g" () ] () ]);
   p1739 "call id spaces" (contents1739 [ asst1739 ~tool_calls1739:[ call1739 " c1739 " "f1739" () ] () ]);
   p1739 "result name empty" (contents1739 [ G1739.Tool_result { id = "c1739"; name = ""; content = "r1739" } ]);
   p1739 "tool content three texts" (contents1739 [ G1739.Tool_result_content { id = "c1739"; name = "f";
   content = [ mcp1739 (b64_1739 "AA1739" "image/png"); mcp1739 (b64_1739 "BB1739" "image/jpeg") ] } ]);
   p1739 "tool content media text media" (contents1739 [ G1739.Tool_result_content { id = "c1739"; name = "f";
   content = [ tcp1739 "pre1739"; mcp1739 (b64_1739 "AA1739" "image/png") ] } ]);
   p1739 "tool content legacy bytes text" ((try contents1739 ~model1739:"gemini-2.5-flash"
   [ G1739.Tool_result_content { id = "c1739"; name = "f"; content =
   [ tcp1739 "head1739"; mcp1739 (url1739 "gs://b1739/a1739.mp3" "audio/mpeg") ] } ] with Failure m1739 -> "Failure: " ^ m1739));
   p1739 "tool content modern ref inline" ((try contents1739 [ G1739.Tool_result_content { id = "c1739"; name = "f";
   content = [ mcp1739 (ref1739 "google" "files/1739" "image/png"); tcp1739 "cap1739" ] } ] with Failure m1739 -> "Failure: " ^ m1739));
   p1739 "calls text reasoning calls" (contents1739 [ asst1739 ~text1739:"t1739"
   ~tool_calls1739:[ call1739 "c1" "a" () ] () ]);
   (* I generation body (28) *)
   let req0 = req1739 [ G1739.User "hi1739" ] in
   p1739 "gen temp zero" (gen1739 { req0 with temperature = Some 1.739 });
   p1739 "gen temp negative" (gen1739 { req0 with temperature = Some (-1.) });
   p1739 "gen top p one" (gen1739 { req0 with top_p = Some 1. });
   p1739 "gen top k zero" (gen1739 { req0 with top_k = Some 0 });
   p1739 "gen seed negative" (gen1739 { req0 with seed = Some (-1739) });
   p1739 "gen max zero" (gen1739 { req0 with max_tokens = Some 0 });
   p1739 "gen penalties zero" (gen1739 { req0 with frequency_penalty = Some (-1.739); presence_penalty = Some 1.739 });
   p1739 "gen stop empty list" (gen1739 { req0 with stop = Some [ ""; "" ] });
   p1739 "gen stop one empty" (gen1739 { req0 with stop = Some [ "a1739"; "a1739"; "b1739" ] });
   p1739 "gen budget zero" (gen1739 { req0 with options = { G1739.default_options with thinking_config =
   Some { G1739.thinking_budget = Some 0; include_thoughts = None; thinking_level = Some "low" } } });
   p1739 "gen budget negative" (gen1739 { req0 with options = { G1739.default_options with thinking_config =
   Some { G1739.thinking_budget = Some (-1739); include_thoughts = Some true; thinking_level = Some "medium" } } });
   p1739 "gen include false" (gen1739 { req0 with options = { G1739.default_options with thinking_config =
   Some { G1739.thinking_budget = Some 32768; include_thoughts = Some false; thinking_level = Some "minimal" } } });
   p1739 "gen level high" (gen1739 { req0 with options = { G1739.default_options with thinking_config =
   Some { G1739.thinking_budget = None; include_thoughts = None; thinking_level = Some "low1739" } } });
   p1739 "gen level High caps" (gen1739 { req0 with options = { G1739.default_options with thinking_config =
   Some { G1739.thinking_budget = None; include_thoughts = None; thinking_level = Some "LOW" } } });
   p1739 "gen level empty" (gen1739 { req0 with options = { G1739.default_options with thinking_config =
   Some { G1739.thinking_budget = None; include_thoughts = None; thinking_level = Some "" } } });
   p1739 "body cached spaces" (body1739 { req0 with options = { G1739.default_options with cached_content = Some "cachedContents/abc1739" } });
   p1739 "body tier flex" (body1739 { req0 with options = { G1739.default_options with service_tier = Some "flex1739" } });
   p1739 "body tier unknown" (body1739 { req0 with options = { G1739.default_options with service_tier = Some "priority" } });
   p1739 "body labels empty key val" (body1739 { req0 with options = { G1739.default_options with
   labels = [ ("", "v1739"); ("k1739", "") ] } });
   p1739 "body safety array" (body1739 { req0 with options = { G1739.default_options with
   safety_settings = Some (Message.Array []) } });
   p1739 "body safety null" (body1739 { req0 with options = { G1739.default_options with
   safety_settings = Some Message.Null } });
   p1739 "body safety int" (body1739 { req0 with options = { G1739.default_options with
   safety_settings = Some (Message.Int 1739) } });
   p1739 "body system one empty" (body1739 { req0 with system = [ ""; "" ] });
   p1739 "body tools two" (body1739 { req0 with tools = [ tool1739 "f1739"; tool1739 "g1739" ] });
   p1739 "body choice required no tools" (body1739 { req0 with tool_choice = Some G1739.Auto });
   p1739 "body choice auto tools" (body1739 { req0 with tools = [ tool1739 "f1739" ]; tool_choice = Some (G1739.Function "f1739") });
   p1739 "body model legacy" (body1739 (req1739 ~model1739:"gemini-2.0-flash" [ G1739.User "hi1739" ]));
   p1739 "gen all fields" (gen1739 { req0 with max_tokens = Some 3478; temperature = Some (-0.);
   top_p = Some 2.; top_k = Some (-1); seed = Some 1739; stop = Some [ "x1739" ] });
   (* J error of event (16) *)
   let eoe s = err1739 (G1739.error_of_event (match Stream.Json.parse_opt s with Some j -> j | None -> Message.Null)) in
   p1739 "err code 400 plain" (eoe {|{"error":{"message":"ia1739","code":400,"status":"INVALID_ARGUMENT"}}|});
   p1739 "err code 401" (eoe {|{"error":{"message":"ua1739","code":401,"status":"UNAUTHENTICATED"}}|});
   p1739 "err code 403 plain" (eoe {|{"error":{"message":"pd1739","code":403}}|});
   p1739 "err code 429 plain" (eoe {|{"error":{"message":"rl1739","code":429}}|});
   p1739 "err code 500 plain" (eoe {|{"error":{"message":"int1739","code":500}}|});
   p1739 "err code 502" (eoe {|{"error":{"message":"bg1739","code":502}}|});
   p1739 "err code 503 no status" (eoe {|{"error":{"message":"de1739","code":504,"status":"DEADLINE_EXCEEDED"}}|});
   p1739 "err code 400 invalid arg" (eoe {|{"error":{"message":"cc1739","code":499}}|});
   p1739 "err message empty" (eoe {|{"error":{"message":"","code":400}}|});
   p1739 "err code string numeric" (eoe {|{"error":{"message":"m1739","code":"429"}}|});
   p1739 "err code float" (eoe {|{"error":{"message":"m1739","code":400.5}}|});
   p1739 "err null fields" (eoe {|{"error":[]}|});
   p1739 "err empty object" (eoe {|{"error":1739}|});
   p1739 "err details message" (eoe {|{"error":{"message":"m1739","code":400,"details":[{"x":1739}]}}|});
   p1739 "err status lowercase" (eoe {|{"error":{"message":"m1739","code":400,"status":"invalid_argument"}}|});
   p1739 "err top level string" (eoe {|"e1739"|});
   (* K finish mapping (20) *)
   let fin r tc = Turn.finish_reason_to_string (G1739.map_finish_reason r tc) in
   p1739 "fin stop no tools" (fin (Some "STOP") false);
   p1739 "fin max tokens tools" (fin (Some "MAX_TOKENS") true);
   p1739 "fin safety no tools" (fin (Some "SAFETY") true);
   p1739 "fin recitation" (fin (Some "RECITATION") false);
   p1739 "fin blocklist" (fin (Some "BLOCKLIST") true);
   p1739 "fin prohibited content" (fin (Some "PROHIBITED_CONTENT") false);
   p1739 "fin spii" (fin (Some "SPII") false);
   p1739 "fin image prohibited" (fin (Some "IMAGE_PROHIBITED_CONTENT") false);
   p1739 "fin image other" (fin (Some "IMAGE_OTHER") true);
   p1739 "fin other" (fin (Some "OTHER") false);
   p1739 "fin unspecified no tools" (fin None false);
   p1739 "terminal stop" (match G1739.terminal_finish_reason (Some "MAX_TOKENS") with None -> "none" | Some s -> s);
   p1739 "terminal max tokens" (match G1739.terminal_finish_reason (Some "RECITATION") with None -> "none" | Some s -> s);
   p1739 "terminal other" (match G1739.terminal_finish_reason (Some "BLOCKLIST") with None -> "none" | Some s -> s);
   p1739 "terminal none" (match G1739.terminal_finish_reason None with None -> "none" | Some s -> s);
   p1739 "filtered recitation" (b1739 (G1739.content_filtered (Some "IMAGE_SAFETY")));
   p1739 "filtered blocklist" (b1739 (G1739.content_filtered (Some "SPII")));
   p1739 "filtered spii" (b1739 (G1739.content_filtered (Some "BLOCKLIST")));
   p1739 "filtered none" (b1739 (G1739.content_filtered (Some "MAX_TOKENS")));
   p1739 "filter lists lengths" (Printf.sprintf "%d/%d/%d" (List.length G1739.content_filter_reasons)
   (List.length G1739.error_finish_reasons) (List.length G1739.recoverable_finish_reasons));
   (* L usage continued (20) *)
   let mu s = usage1739 (G1739.map_usage (Stream.Json.parse_opt s)) in
   p1739 "usage prompt only" (mu {|{"promptTokenCount":3478,"candidatesTokenCount":1739}|});
   p1739 "usage candidates only" (mu {|{"candidatesTokenCount":3478,"thoughtsTokenCount":1739}|});
   p1739 "usage total only" (mu {|{"totalTokenCount":3478,"promptTokenCount":1739}|});
   p1739 "usage thoughts only" (mu {|{"promptTokenCount":1739,"cachedContentTokenCount":3478,"thoughtsTokenCount":1739}|});
   p1739 "usage cached only" (mu {|{"toolUsePromptTokenCount":1739,"thoughtsTokenCount":1739,"candidatesTokenCount":1739}|});
   p1739 "usage tooluse only" (mu {|{"promptTokenCount":-1739,"candidatesTokenCount":1739}|});
   p1739 "usage negative prompt" (mu {|{"totalTokenCount":1739.9,"promptTokenCount":3478.5}|});
   p1739 "usage float counts" (mu {|{"promptTokenCount":1739,"cost":1739}|});
   p1739 "usage cost string" (mu {|{"trafficType":"ON_DEMAND1739","promptTokenCount":1739}|});
   p1739 "usage empty object" (mu {|null|});
   p1739 "usage null json" (mu {|{"promptTokenCount":1739,"candidatesTokenCount":1739,"totalTokenCount":3478,"cachedContentTokenCount":1739,"thoughtsTokenCount":1739,"toolUsePromptTokenCount":1739,"cost":1.739}|});
   p1739 "usage extra fields" (mu {|{"candidatesTokenCount":1739,"totalTokenCount":1739}|});
   let cont ss = usage1739 (G1739.map_continued_usage (List.map
   (fun s -> match Stream.Json.parse_opt s with | Some j -> j | None -> Message.Null) ss)) in
   p1739 "continued empty" (cont [ {|{"candidatesTokenCount":1739,"cost":2.739}|} ]);
   p1739 "continued single" (cont [ {|{"promptTokenCount":1739,"candidatesTokenCount":5}|}; {|{"promptTokenCount":3478,"candidatesTokenCount":6}|}; {|{"promptTokenCount":1739,"candidatesTokenCount":7}|} ]);
   p1739 "continued three cost" (cont
   [ {|{"promptTokenCount":1739,"cachedContentTokenCount":100,"candidatesTokenCount":1}|};
   {|{"cachedContentTokenCount":50,"candidatesTokenCount":2}|} ]);
   p1739 "continued prompt last diff" (cont
   [ {|{"thoughtsTokenCount":1739,"totalTokenCount":3478}|}; {|{"thoughtsTokenCount":50,"totalTokenCount":1739}|} ]);
   p1739 "continued cached sum" (cont
   [ {|{"promptTokenCount":1739,"cost":1.739}|}; {|{"promptTokenCount":3478,"cost":0.444}|} ]);
   p1739 "continued thoughts none" (cont
   [ {|{"candidatesTokenCount":1739}|}; {|{"candidatesTokenCount":3478}|} ]);
   p1739 "sum tokens empty" (match G1739.sum_tokens [ Some 3478.; Some (-1739.) ] with None -> "none" | Some f -> string_of_float f);
   p1739 "sum tokens single neg" (match G1739.sum_tokens [ None; Some 0. ] with
   None -> "none" | Some f -> string_of_float f);
   (* M parser step parts (28) *)
   p1739 "step text finish same" (seq1739
   [ {|{"candidates":[{"finishReason":"STOP","content":{"role":"model","parts":[{"text":"hi1739","thought":true}]}}]}|} ]);
   p1739 "step call finish same" (seq1739
   [ {|{"candidates":[{"finishReason":"MAX_TOKENS","content":{"role":"model","parts":[{"text":"pre1739"},{"functionCall":{"id":"c1739","name":"f","args":{"x":1739}}}]}}]}|} ]);
   p1739 "step reasoning only frame" (step1_1739 (cand1739 {|{"thoughtSignature":"ts1739"}|}));
   p1739 "step two calls same frame" (step1_1739 (cand1739
   {|{"functionCall":{"id":"c1","name":"f","args":{}}},{"functionCall":{"id":"c2","name":"g","args":{"y":1739}}}|}));
   p1739 "step thought sig only part" (step1_1739 (cand1739 {|{"text":"t1739","thought":true,"thoughtSignature":"sig1739"}|}));
   p1739 "step text empty no thought" (seq1739 [ cand1739 {|{"text":""}|};
   {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1739 "step call args string" (step1_1739 (cand1739 {|{"functionCall":{"id":"c1739","name":"f","args":"1739"}}|}));
   p1739 "step call args int" (step1_1739 (cand1739 {|{"functionCall":{"id":"c1739","name":"f","args":[1739]}}|}));
   p1739 "step call args null" (step1_1739 (cand1739 {|{"functionCall":{"id":"c1739","name":"f","args":null}}|}));
   p1739 "step call args array" (step1_1739 (cand1739 {|{"functionCall":{"id":1739,"name":"f","args":{}}}|}));
   p1739 "step call id numeric" (step1_1739 (cand1739 {|{"functionCall":{"id":"c1739","name":1739,"args":{}}}|}));
   p1739 "step call name numeric" (step1_1739 (cand1739 {|{"functionCall":{"id":"c1739","name":"f"}}|}));
   p1739 "step executable code part" (step1_1739 (cand1739 {|{"executableCode":{"language":"PYTHON","code":"x=1739"}}|}));
   p1739 "step inline missing mime" (step1_1739 (cand1739 {|{"inlineData":{"data":"AA1739"}}|}));
   p1739 "step inline missing data" (step1_1739 (cand1739 {|{"inlineData":{"mimeType":"image/png","data":1739}}|}));
   p1739 "step file data part" (step1_1739 (cand1739 {|{"fileData":{"fileUri":"gs://b1739/v1739.mp4"}}|}));
   p1739 "step candidate index" (step1_1739
   {|{"candidates":[{"index":1,"finishReason":"SAFETY"}]}|});
   p1739 "step finish numeric" (seq1739 [ {|{"candidates":[{"finishReason":1739}]}|} ]);
   p1739 "step usage only frame" (seq1739 [ {|{"usageMetadata":"u1739"}|} ]);
   p1739 "step feedback other" (seq1739 [ {|{"promptFeedback":{"blockReason":"BLOCKLIST"}}|} ]);
   p1739 "step error code string" (step1_1739 {|{"error":{"message":"m1739","code":503,"status":"UNAVAILABLE"}}|});
   p1739 "step candidates empty" (seq1739 [ {|{"candidates":[{}]}|} ]);
   p1739 "step candidates null" (seq1739 [ {|{"candidates":[1739]}|} ]);
   p1739 "step top array" (step1_1739 {|[]|});
   p1739 "step top number" (step1_1739 {|1739|});
   p1739 "step role MODEL caps" (step1_1739 {|{"candidates":[{"content":{"role":"model","parts":[{"text":"hi1739"}]}}]}|});
   p1739 "step text thought false" (step1_1739 (cand1739 {|{"text":"hi1739","thought":"true"}|}));
   p1739 "step text thought string" (step1_1739 (cand1739 {|{"text":"hi1739"},{"functionCall":{"id":"c1739","name":"f","args":{}},"thoughtSignature":"cs1739"}|}));
   (* N seq finish next sse (16) *)
   p1739 "seq text then error" (seq1739 [ cand1739 {|{"text":"hi1739","thought":true}|};
   {|{"candidates":[{"finishReason":"RECITATION"}]}|} ]);
   p1739 "seq call finish max" (seq1739 [ cand1739 {|{"functionCall":{"id":"c1739","name":"f","args":{}}}|};
   {|{"error":{"message":"m1739","code":500}}|} ]);
   p1739 "seq next before any" (seqnr1739 [ `N; `S {|{"text":"hi1739"}|}; `N ]);
   p1739 "seq next after finish" (seqnr1739 [ `S {|{"candidates":[{"finishReason":"STOP"}]}|}; `N; `S {|{"text":"late1739"}|} ]);
   p1739 "sse crlf" (evs1739 (G1739.parse_sse ("data: " ^ cand1739 {|{"text":"hi1739"}|} ^ "\r\n\r\n")));
   p1739 "sse multiline data" (evs1739 (G1739.parse_sse ("event: message1739\ndata: " ^ cand1739 {|{"text":"hi1739"}|} ^ "\n\n")));
   p1739 "sse done marker" (evs1739 (G1739.parse_sse "data: [DONE] \n\n"));
   p1739 "sse empty body" (evs1739 (G1739.parse_sse ": only1739\n\n"));
   p1739 "sse include raw error" (evs1739 (G1739.parse_sse ~include_raw:true
   "data: {\"error\":{\"message\":\"m1739\",\"code\":503}}\n\n"));
   p1739 "seq two finishes" (seq1739 [ {|{"candidates":[{"finishReason":"STOP"}]}|};
   {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1739 "seq feedback then finish" (seq1739 [ {|{"promptFeedback":{"blockReason":"BLOCKLIST"}}|};
   {|{"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1739 "seq usage twice finish" (seq1739
   [ {|{"usageMetadata":{"promptTokenCount":1739,"candidatesTokenCount":1}}|};
   {|{"usageMetadata":{"promptTokenCount":3478,"candidatesTokenCount":2},"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1739 "sse custom route valid" (evs1739 (G1739.parse_sse ~route:"vertex/generate1739"
   ("data: " ^ cand1739 {|{"text":"hi1739"}|} ^ "\n\n")));
   p1739 "sse custom metadata key" (evs1739 (G1739.parse_sse ~metadata_key:"vertex1739"
   ("data: " ^ cand1739 {|{"text":"hi1739"}|} ^ "\n\n")));
   p1739 "seq reasoning call sig" (seq1739 [ cand1739 {|{"text":"r1739","thought":true,"thoughtSignature":"rs1739"}|};
   cand1739 {|{"functionCall":{"id":"c1739","name":"f","args":{}},"thoughtSignature":"cs1739"}|};
   {|{"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1739 "finish events empty parser" (evs1739 (Ok (G1739.finish_events (G1739.create_parser ()))))
   end in
   let all1739 = List.rev !M1739.collected1739 in
   let slice1739 a1739 b1739 =
     List.filteri (fun i1739 _ -> i1739 >= a1739 && i1739 < b1739) all1739
   in
   check "D1739 1 path consts"
     (slice1739 0 8 =
      [
        "/models/m1739;x:streamGenerateContent?alt=sse";
        "/models/m1739(y):streamGenerateContent?alt=sse";
        "/models/m1739&x:streamGenerateContent?alt=sse";
        "/models/m1739%q:streamGenerateContent?alt=sse";
        "/models/models//m1739:streamGenerateContent?alt=sse";
        "skip_thought_signature_validator|3990|https://generativelanguage.googleapis.com/v1beta";
        "thinkingConfig;serviceTier;safetySettings;cachedContent";
        "gemini1739 false true true" ])
   ;
   check "D1739 2 legacy suffix punct"
     (slice1739 8 16 =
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
   check "D1739 3 legacy version caps"
     (slice1739 16 24 =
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
   check "D1739 4 omits majors"
     (slice1739 24 32 =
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
   check "D1739 5 omits live gemma"
     (slice1739 32 40 =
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
   check "D1739 6 fit escape wrap"
     (slice1739 40 48 =
      [
        "869";
        "1739";
        "512";
        "512";
        "32768";
        "32767";
        "-1739";
        "5" ])
   ;
   check "D1739 7 escape tool schema"
     (slice1739 48 56 =
      [
        "512";
        "65536";
        "131073";
        "512";
        "\"1739\"&amp;&lt;&gt;";
        "&amp;quot;1739&amp;quot;";
        "<system-update>\\n \\t \\n</system-update>";
        "<system-update>\\n\\ra1739\\nb1739\\n</system-update>" ])
   ;
   check "D1739 8 tool config media"
     (slice1739 56 64 =
      [
        "{\"text\":\"v1739 \",\"thoughtSignature\":\" \"}";
        "{\"text\":\"\",\"thoughtSignature\":\"s1739\"}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":[\"1739\"]}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":false}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":\"1739\"}";
        "{\"functionCallingConfig\":{\"mode\":\"ANY\",\"allowedFunctionNames\":[\"f1739 \"]}}";
        "{\"functionCallingConfig\":{\"mode\":\"AUTO\"}}";
        "{\"functionCallingConfig\":{\"mode\":\"ANY\",\"allowedFunctionNames\":[\" f1739\"]}}" ])
   ;
   check "D1739 9 media ref bytes"
     (slice1739 64 72 =
      [
        "\240\159\152\128&amp;1739";
        "<system-update>\\n&lt;&lt;1739&gt;&gt;\\n</system-update>";
        "{\"name\":\"f1739\",\"description\":\"\",\"parametersJsonSchema\":{\"type\":\"string1739\"}}";
        "{\"text\":\" \"}";
        "{\"fileData\":{\"mimeType\":\"video/x-msvideo\",\"fileUri\":\"gs://b1739/v1739.avi\"}}";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first" ])
   ;
   check "D1739 10 media types gs"
     (slice1739 72 80 =
      [
        "{\"fileData\":{\"mimeType\":\"image/png\",\"fileUri\":\"files/1739\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"iVBORzE3Mzk=\"}}";
        "{\"inlineData\":{\"mimeType\":\"application/json\",\"data\":\"AA1739\"}}";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "{\"inlineData\":{\"mimeType\":\"image/bmp\",\"data\":\"AA1739\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"====\"}}";
        "{\"inlineData\":{\"mimeType\":\"/png\",\"data\":\"AA1739\"}}";
        "{\"inlineData\":{\"mimeType\":\"audio/ogg\",\"data\":\"\"}}" ])
   ;
   check "D1739 11 contents system sig"
     (slice1739 80 88 =
      [
        "Failure: Gemini requires inline media (bytes or base64); ref sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "{\"inlineData\":{\"mimeType\":\"image/x-icon\",\"data\":\"AA1739\"}}";
        "{\"fileData\":{\"mimeType\":\"video/mp4\",\"fileUri\":\"gs://b1739/v1739.mp4?x=1739#y\"}}";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\ns1739\\n</system-update>\"},{\"text\":\"<system-update>\\nt1739\\n</system-update>\"},{\"text\":\"<system-update>\\nu1739\\n</system-update>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"u1739\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"v1739\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"r1739\",\"thought\":true}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"r1739\",\"thought\":true},{\"text\":\"t1739\"}]}]" ])
   ;
   check "D1739 12 contents empty lists"
     (slice1739 88 96 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1739\"}},{\"text\":\"x1739\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1739\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1739\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1739\"}}}]},{\"role\":\"model\",\"parts\":[{\"text\":\"a1739\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\ns1739\\n</system-update>\"}]},{\"role\":\"model\",\"parts\":[{\"text\":\"a1739\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\nt1739\\n</system-update>\"}]}]";
        "[{\"role\":\"model\",\"parts\":[]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\n\\n</system-update>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"\\r1739\\t\"}]}]" ])
   ;
   check "D1739 13 contents omit emoji"
     (slice1739 96 104 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1739\"}}},{\"functionResponse\":{\"id\":\"c2\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"s1739\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[]}]";
        "[{\"role\":\"model\",\"parts\":[]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"id1739\",\"name\":\"f\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"name\":\"f\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\n\240\159\152\1281739 &amp; \\\"q\\\"\\n</system-update>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\" 1739 \"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"\\n1739\\t\",\"thought\":true}]}]" ])
   ;
   check "D1739 14 calls signed inputs"
     (slice1739 104 112 =
      [
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s2\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c3\",\"name\":\"c\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1739\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\" \"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"\\t\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1739\",\"name\":\"f\",\"args\":\"1739\"},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1739\",\"name\":\"f\",\"args\":1739},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1739\",\"name\":\"f\",\"args\":true},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1739\",\"name\":\"f\",\"args\":[1739,\"x1739\"]},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1739\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\" \"}}}]}]" ])
   ;
   check "D1739 15 call inputs results"
     (slice1739 112 120 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1739\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"{\\\"x\\\":1739}\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1739\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1739\"}}},{\"functionResponse\":{\"id\":\"c1739\",\"name\":\"g\",\"response\":{\"name\":\"g\",\"content\":\"r1739\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1739\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1739\"}}]}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"a1739\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1739\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1739\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"fileData\":{\"mimeType\":\"video/mp4\",\"fileUri\":\"gs://b1739/v1739.mp4\"}}]},{\"role\":\"model\",\"parts\":[{\"text\":\"next1739\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1739\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1739\"}}]}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"u1739\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1739\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1739\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1739\"}}}]}]" ])
   ;
   check "D1739 16 tool content pending"
     (slice1739 120 128 =
      [
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1739\",\"name\":\"f1739/g\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\" c1739 \",\"name\":\"f1739\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1739\",\"name\":\"\",\"response\":{\"name\":\"\",\"content\":\"r1739\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1739\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1739\"}},{\"inlineData\":{\"mimeType\":\"image/jpeg\",\"data\":\"BB1739\"}}]}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1739\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"pre1739\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1739\"}}]}}]}]";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1739\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"cap1739\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"fileData\":{\"mimeType\":\"image/png\",\"fileUri\":\"files/1739\"}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"t1739\"},{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]" ])
   ;
   check "D1739 17 result omit keep"
     (slice1739 128 136 =
      [
        "{\"temperature\":1.739}";
        "{\"temperature\":-1.0}";
        "{\"topP\":1.0}";
        "{\"topK\":0}";
        "{\"seed\":-1739}";
        "{\"maxOutputTokens\":0}";
        "{\"frequencyPenalty\":-1.739,\"presencePenalty\":1.739}";
        "{\"stopSequences\":[\"\",\"\"]}" ])
   ;
   check "D1739 18 tool content order"
     (slice1739 136 144 =
      [
        "{\"stopSequences\":[\"a1739\",\"a1739\",\"b1739\"]}";
        "{\"thinkingConfig\":{\"thinkingBudget\":0,\"includeThoughts\":true,\"thinkingLevel\":\"low\"}}";
        "{\"thinkingConfig\":{\"thinkingBudget\":-1739,\"includeThoughts\":true,\"thinkingLevel\":\"medium\"}}";
        "{\"thinkingConfig\":{\"thinkingBudget\":32768,\"includeThoughts\":false,\"thinkingLevel\":\"minimal\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"low1739\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"LOW\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"\"}}";
        "{\"cachedContent\":\"cachedContents/abc1739\",\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1739\"}]}]}" ])
   ;
   check "D1739 19 gen temp top seed"
     (slice1739 144 152 =
      [
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1739\"}]}],\"serviceTier\":\"flex1739\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1739\"}]}],\"serviceTier\":\"priority\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1739\"}]}],\"labels\":{\"\":\"v1739\",\"k1739\":\"\"}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1739\"}]}],\"safetySettings\":[]}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1739\"}]}],\"safetySettings\":null}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1739\"}]}],\"safetySettings\":1739}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1739\"}]}],\"systemInstruction\":{\"parts\":[{\"text\":\"\"},{\"text\":\"\"}]}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1739\"}]}],\"tools\":[{\"functionDeclarations\":[{\"name\":\"f1739\",\"description\":\"d-f1739\",\"parametersJsonSchema\":{\"type\":\"object\"}},{\"name\":\"g1739\",\"description\":\"d-g1739\",\"parametersJsonSchema\":{\"type\":\"object\"}}]}]}" ])
   ;
   check "D1739 20 gen budget level body"
     (slice1739 152 160 =
      [
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1739\"}]}]}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1739\"}]}],\"tools\":[{\"functionDeclarations\":[{\"name\":\"f1739\",\"description\":\"d-f1739\",\"parametersJsonSchema\":{\"type\":\"object\"}}]}],\"toolConfig\":{\"functionCallingConfig\":{\"mode\":\"ANY\",\"allowedFunctionNames\":[\"f1739\"]}}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1739\"}]}]}";
        "{\"maxOutputTokens\":3478,\"temperature\":-0.0,\"topP\":2.0,\"topK\":-1,\"seed\":1739,\"stopSequences\":[\"x1739\"]}";
        "problem=invalid-request message=ia1739 status=400 code=INVALID_ARGUMENT body={\"error\":{\"message\":\"ia1739\",\"code\":400,\"status\":\"INVALID_ARGUMENT\"}} cause=-";
        "problem=auth message=ua1739 status=401 code=UNAUTHENTICATED body={\"error\":{\"message\":\"ua1739\",\"code\":401,\"status\":\"UNAUTHENTICATED\"}} cause=-";
        "problem=auth message=pd1739 status=403 code=- body={\"error\":{\"message\":\"pd1739\",\"code\":403}} cause=-";
        "problem=rate-limit message=rl1739 status=429 code=- body={\"error\":{\"message\":\"rl1739\",\"code\":429}} cause=-" ])
   ;
   check "D1739 21 body tier labels safety"
     (slice1739 160 168 =
      [
        "problem=internal message=int1739 status=500 code=- body={\"error\":{\"message\":\"int1739\",\"code\":500}} cause=-";
        "problem=internal message=bg1739 status=502 code=- body={\"error\":{\"message\":\"bg1739\",\"code\":502}} cause=-";
        "problem=internal message=de1739 status=504 code=DEADLINE_EXCEEDED body={\"error\":{\"message\":\"de1739\",\"code\":504,\"status\":\"DEADLINE_EXCEEDED\"}} cause=-";
        "problem=invalid-request message=cc1739 status=499 code=- body={\"error\":{\"message\":\"cc1739\",\"code\":499}} cause=-";
        "problem=invalid-request message=Gemini provider error status=400 code=- body={\"error\":{\"message\":\"\",\"code\":400}} cause=-";
        "problem=unknown message=m1739 status=- code=429 body={\"error\":{\"message\":\"m1739\",\"code\":\"429\"}} cause=-";
        "problem=invalid-request message=m1739 status=400 code=- body={\"error\":{\"message\":\"m1739\",\"code\":400.5}} cause=-";
        "problem=unknown message=Gemini provider error status=- code=- body={\"error\":[]} cause=-" ])
   ;
   check "D1739 22 body system tools choice"
     (slice1739 168 176 =
      [
        "problem=unknown message=Gemini provider error status=- code=- body={\"error\":1739} cause=-";
        "problem=invalid-request message=m1739 status=400 code=- body={\"error\":{\"message\":\"m1739\",\"code\":400,\"details\":[{\"x\":1739}]}} cause=-";
        "problem=invalid-request message=m1739 status=400 code=invalid_argument body={\"error\":{\"message\":\"m1739\",\"code\":400,\"status\":\"invalid_argument\"}} cause=-";
        "problem=unknown message=Gemini provider error status=- code=- body=\"e1739\" cause=-";
        "stop";
        "length";
        "content-filter";
        "content-filter" ])
   ;
   check "D1739 23 error codes status"
     (slice1739 176 184 =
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
   check "D1739 24 error fields top"
     (slice1739 184 192 =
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
   check "D1739 25 finish mapping terminal"
     (slice1739 192 200 =
      [
        "in=3478. out=1739. noncached=3478. cached=- reasoning=- total=5217. cost=- src=-";
        "in=- out=5217. noncached=- cached=- reasoning=1739. total=5217. cost=- src=-";
        "in=1739. out=- noncached=1739. cached=- reasoning=- total=3478. cost=- src=-";
        "in=1739. out=- noncached=0. cached=3478. reasoning=1739. total=1739. cost=- src=-";
        "in=1739. out=3478. noncached=1739. cached=- reasoning=1739. total=5217. cost=- src=-";
        "in=-1739. out=1739. noncached=-1739. cached=- reasoning=- total=0. cost=- src=-";
        "in=3478.5 out=- noncached=3478.5 cached=- reasoning=- total=1739.9 cost=- src=-";
        "in=1739. out=- noncached=1739. cached=- reasoning=- total=1739. cost=1739. src=provider" ])
   ;
   check "D1739 26 filtered usage single"
     (slice1739 200 208 =
      [
        "in=1739. out=- noncached=1739. cached=- reasoning=- total=1739. cost=- src=-";
        "None";
        "in=3478. out=3478. noncached=1739. cached=1739. reasoning=1739. total=3478. cost=1.739 src=provider";
        "in=- out=1739. noncached=- cached=- reasoning=- total=1739. cost=- src=-";
        "in=- out=1739. noncached=- cached=- reasoning=- total=1739. cost=2.739 src=provider";
        "in=1739. out=18. noncached=1739. cached=- reasoning=- total=1757. cost=- src=-";
        "in=1739. out=3. noncached=1639. cached=100. reasoning=- total=1742. cost=- src=-";
        "in=- out=- noncached=- cached=- reasoning=1789. total=- cost=- src=-" ])
   ;
   check "D1739 27 usage combos continued"
     (slice1739 208 216 =
      [
        "in=1739. out=- noncached=1739. cached=- reasoning=- total=1739. cost=2.183 src=provider";
        "in=- out=5217. noncached=- cached=- reasoning=- total=5217. cost=- src=-";
        "1739.";
        "0.";
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 hi1739 native=None ;; finish: Ok[2] Reasoning_end reasoning-0 native=None | Finish stop raw=STOP usage=None native=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 pre1739 native=None | Text_end text-0 native=None | Tool_call c1739 f {\"x\":1739} native=None ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[0] ";
        "Ok[2] Tool_call c1 f {} native=None | Tool_call c2 g {\"y\":1739} native=None" ])
   ;
   check "D1739 28 continued sum parser"
     (slice1739 216 224 =
      [
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 t1739 native=google={\"thoughtSignature\":\"sig1739\"}";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[1] Tool_call c1739 f \"1739\" native=None";
        "Ok[1] Tool_call c1739 f [1739] native=None";
        "Ok[1] Tool_call c1739 f null native=None";
        "Ok[1] Tool_call tool_GEN f {} native=None";
        "Error problem=unknown message=Invalid google/generate-content stream event status=- code=- body=- cause=-";
        "Ok[1] Tool_call c1739 f {} native=None" ])
   ;
   check "D1739 29 parser calls args"
     (slice1739 224 232 =
      [
        "Ok[0] ";
        "Ok[1] Raw {\"inlineData\":{\"data\":\"AA1739\"}}";
        "Ok[1] Raw {\"inlineData\":{\"mimeType\":\"image/png\",\"data\":1739}}";
        "Ok[0] ";
        "Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[1] Finish content-filter raw=BLOCKLIST usage=None native=google={\"promptFeedback\":{\"blockReason\":\"BLOCKLIST\"}}" ])
   ;
   check "D1739 30 parser parts candidates"
     (slice1739 232 240 =
      [
        "Error problem=internal message=m1739 status=503 code=UNAVAILABLE body={\"error\":{\"message\":\"m1739\",\"code\":503,\"status\":\"UNAVAILABLE\"}} cause=-";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0] ";
        "Ok[0] ";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1739 native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1739 native=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 hi1739 native=None | Text_end text-0 native=None | Tool_call c1739 f {} native=google={\"thoughtSignature\":\"cs1739\"}" ])
   ;
   check "D1739 31 seq next sse"
     (slice1739 240 248 =
      [
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 hi1739 native=None ;; Ok[0]  ;; finish: Ok[2] Reasoning_end reasoning-0 native=None | Finish content-filter raw=RECITATION usage=None native=None";
        "Ok[1] Tool_call c1739 f {} native=None ;; Error problem=internal message=m1739 status=500 code=- body={\"error\":{\"message\":\"m1739\",\"code\":500}} cause=- ;; finish: Ok[0] ";
        "next:Ok[0]  ;; Ok[0]  ;; next:Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=- native=None";
        "Ok[0]  ;; next:Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=- native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1739 native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1739 native=None";
        "Error problem=unknown message=Invalid google/generate-content stream event status=- code=- body=- cause=-";
        "Ok[0] " ])
   ;
   check "D1739 32 sse seq text finish"
     (slice1739 248 256 =
      [
        "Error problem=internal message=m1739 status=503 code=- body={\"error\":{\"message\":\"m1739\",\"code\":503}} cause=-";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=None native=google={\"promptFeedback\":{\"blockReason\":\"BLOCKLIST\"}}";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=in=3478. out=2. noncached=3478. cached=- reasoning=- total=3480. cost=- src=- native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1739 native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1739 native=None";
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1739 native=google={\"thoughtSignature\":\"rs1739\"} ;; Ok[2] Reasoning_end reasoning-0 native=google={\"thoughtSignature\":\"rs1739\"} | Tool_call c1739 f {} native=google={\"thoughtSignature\":\"cs1739\"} ;; Ok[0]  ;; finish: Ok[1] Finish tool-calls raw=STOP usage=None native=None";
        "Ok[0] " ]))
  ;
  print_endline "test_serve_slice_c ok"
